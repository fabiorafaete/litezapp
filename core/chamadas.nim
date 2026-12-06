## LiteZapp — REGRAS das ligações de voz e vídeo.
##
## Este é o ÚNICO lugar para ajustar o comportamento das ligações: limites, atalhos, o que é permitido,
## o que é falado e quando uma ligação é considerada encerrada. Não depende de tela nem de rede, então
## qualquer mudança aqui não mexe em wppapi.nim, janelachamada.nim ou chatview.nim.
##
## Quem usa este módulo:
##   wppapi.nim        -> valida o pedido, consulta o servidor e transforma a resposta em eventos (Monitor)
##   janelachamada.nim -> mostra a janela, fala, toca e registra os atalhos (Chamada, textos, atalhos)
##   chatview.nim      -> botões e atalhos para ligar (validarInicio, rótulos)
##
## Rotas do servidor (criadas por patchchamadas.nim; a recusa de uma 2ª ligação usa a rota que já existe):
##   POST /api/{sessao}/call-offer   {phone, isVideo, maxParticipantes, bloquearSoAdmin, permitirProprio, esperaMs}
##                                   -> ok:true só com a chamada já no CallStore (traz o id)
##   POST /api/{sessao}/call-accept  {callId, video}
##   POST /api/{sessao}/call-end     {callId, recusar}
##   POST /api/{sessao}/call-mute    {callId, mudo}
##   POST /api/{sessao}/call-state   {}
##   POST /api/{sessao}/call-share-audio {pcm: base64 de PCM s16 mono 48 kHz} ou {parar: true}
##                                   -> ok, ouvindo (a mistura da página está puxando o áudio)
##   POST /api/{sessao}/reject-call  {callId}       (já existe no wppconnect-server)
## A ligação RECEBIDA não precisa de rota: o servidor já avisa pelo webhook com o evento "incomingcall".
import std/[strutils, json, base64]

const
  SEP_CH* = '\x1f'   ## separador dos campos do evento (igual ao SEP_CAMPO do wppapi)

  # ---- Política --------------------------------------------------------------------------------
  MAX_PARTICIPANTES_GRUPO* = 32      ## limite do WhatsApp para ligação em grupo
  PERMITIR_LIGAR_PARA_SI* = false    ## impede ligar para o próprio número (evita desconectar os aparelhos)
  BLOQUEAR_GRUPO_SO_ADMIN* = false   ## true: em grupo "só administradores enviam", quem não é admin não liga
  FECHAR_JANELA_RECUSA* = true       ## fechar a janela (Alt+F4) enquanto toca equivale a recusar; em ligação, a encerrar
  ATENDER_VIDEO_COM_CAMERA* = true   ## ao atender chamada de vídeo, tenta abrir a câmera (se falhar, atende só com áudio)
  TOQUE_PROPRIO_NA_ENTRADA* = false  ## false: quem toca ao receber (e ao chamar) é o próprio WhatsApp Web no Chrome do servidor; o LiteZapp não toca nada (sem toque duplicado e sem bip do Windows)
  INICIAR_MICROFONE_MUDO* = false    ## true: ao conectar, o microfone já começa desativado (Control D ativa)

  # ---- Áudio da ligação (o servidor aplica isto no getUserMedia do Chrome; WhatsApp Web faz o resto) ----
  AUDIO_DISPOSITIVO* = "default"     ## microfone padrão do Windows (o que está definido em Configurações > Som)
  AUDIO_CANAIS* = 2                  ## estéreo; se o microfone for mono o Chrome entrega mono, sem erro
  AUDIO_TAXA_HZ* = 48000             ## taxa nativa do Opus: sem reamostragem, menos processamento
  AUDIO_CANCELAR_ECO* = true         ## evita eco quando o som sai pelo alto-falante
  AUDIO_REDUZIR_RUIDO* = true
  AUDIO_GANHO_AUTOMATICO* = true
  COMPARTILHAR_AUDIO_NA_CHAMADA* = true  ## prepara a mistura microfone + áudio compartilhado ao ligar/atender (só onde o
                                         ## Windows captura áudio por aplicativo); false = microfone puro, como antes

  # ---- Tempos (segundos) -----------------------------------------------------------------------
  INTERVALO_CONSULTA_SEG* = 1.0      ## de quanto em quanto tempo o servidor é consultado durante a ligação
  TEMPO_ESPERA_INICIO_SEG* = 40.0    ## quanto esperar o servidor registrar uma ligação que acabamos de pedir (o pedido tenta o botão nativo e depois a API)
  TEMPO_PEDIDO_HTTP_MS* = 45000      ## limite do POST call-offer (preparo + botão nativo + ESPERA_OFERTA_MS + diagnóstico de falha)
  ESPERA_OFERTA_MS* = 12000           ## quanto o servidor espera a chamada aparecer no WhatsApp Web pela API interna
  ESPERA_FIM_FORCADO_SEG* = 6.0      ## encerrar/cancelar sem resposta do servidor: a janela fecha sozinha depois disto
  INTERVALO_SONDA_ENTRADA_SEG* = 5.0 ## sem ligação: consulta o servidor para achar uma recebida cujo webhook se perdeu
  CONSULTAS_INATIVAS_PARA_FIM* = 2   ## "sem ligação" seguidas até considerar encerrada (sem aviso explícito do fim)
  MAX_FALHAS_CONSULTA* = 6           ## consultas sem resposta seguidas até desistir da ligação

  # ---- Atalhos ---------------------------------------------------------------------------------
  # Modificadores (valores do RegisterHotKey). Os atalhos globais só existem enquanto há ligação.
  MOD_ALT_CH*     = 0x0001
  MOD_CTRL_CH*    = 0x0002
  MOD_SHIFT_CH*   = 0x0004
  MOD_SEMREPETIR* = 0x4000

type
  AcaoAtalho* = enum
    atAtender       ## atender a ligação que está tocando
    atRecusar       ## recusar (tocando) ou encerrar (em ligação / chamando)
    atMicrofone     ## ativar/desativar o microfone em ligação

  Atalho* = object
    mods*: int
    tecla*: int       ## código de tecla virtual (letras: código ASCII maiúsculo)
    rotulo*: string   ## como falar

const
  # Se um atalho já pertence a outro programa, os próximos conjuntos são tentados em ordem.
  ATALHOS_GLOBAIS*: array[AcaoAtalho, array[3, Atalho]] = [
    atAtender: [Atalho(mods: MOD_ALT_CH, tecla: ord('A'), rotulo: "Alt A"),
                Atalho(mods: MOD_CTRL_CH or MOD_SHIFT_CH, tecla: ord('A'), rotulo: "Control Shift A"),
                Atalho(mods: MOD_CTRL_CH or MOD_SHIFT_CH, tecla: 0x78, rotulo: "Control Shift F9")],
    atRecusar: [Atalho(mods: MOD_ALT_CH, tecla: ord('R'), rotulo: "Alt R"),
                Atalho(mods: MOD_CTRL_CH or MOD_SHIFT_CH, tecla: ord('R'), rotulo: "Control Shift R"),
                Atalho(mods: MOD_CTRL_CH or MOD_SHIFT_CH, tecla: 0x79, rotulo: "Control Shift F10")],
    atMicrofone: [Atalho(mods: MOD_CTRL_CH or MOD_SHIFT_CH, tecla: ord('D'), rotulo: "Control Shift D"),
                  Atalho(mods: MOD_CTRL_CH or MOD_SHIFT_CH, tecla: 0x7A, rotulo: "Control Shift F11"),
                  Atalho(mods: 0, tecla: 0, rotulo: "")]]
  QUANTIDADE_ATALHOS_GLOBAIS*: array[AcaoAtalho, int] = [
    atAtender: 3,
    atRecusar: 3,
    atMicrofone: 2]

  ROTULO_ATALHO_MICROFONE_JANELA* = "Control D"   ## dentro da janela da ligação (tratado em janelachamada.nim)
  ROTULO_ATALHO_COMPARTILHAR_JANELA* = "Control Shift C"   ## idem: abre o compartilhamento de áudio ou para
  ROTULO_ATALHO_LIGAR_VOZ* = "Control L"          ## na conversa aberta (tratado em chatview.nim)
  ROTULO_ATALHO_LIGAR_VIDEO* = "Control Shift L"
  ROTULO_ITEM_VOZ* = "Chamada de voz, " & ROTULO_ATALHO_LIGAR_VOZ           ## 1º item depois do nome (seta para o lado ou para baixo)
  ROTULO_ITEM_VIDEO* = "Chamada de vídeo, " & ROTULO_ATALHO_LIGAR_VIDEO     ## 2º item

type
  Direcao* = enum dirEntrada, dirSaida

  Fase* = enum
    faseNenhuma
    faseChamando    ## saída: pedido enviado, ainda não toca do outro lado
    faseTocando     ## saída: o aparelho do outro lado está tocando
    faseRecebendo   ## entrada: tocando aqui, esperando o usuário
    faseConectando  ## aceita, conectando o áudio
    faseEmLigacao   ## conectada

  AcaoEv* = enum
    aeNova     ## ligação recebida: abrir a janela e tocar
    aeFase     ## mudou a fase (ou o servidor revelou o id da ligação)
    aeMudo     ## microfone ligado/desligado
    aeFim      ## a ligação acabou
    aeNegada   ## pedido de atender/encerrar/microfone não cumprido: a ligação em curso continua
    aeNaoIniciou  ## pedido de ligar recusado (regra ou servidor): fechar a janela já aberta
    aeCompartilhamento  ## compartilhamento de áudio começou/parou (compartilhando) com a frase em texto

  EventoChamada* = object
    acao*: AcaoEv
    id*: string
    direcao*: Direcao
    video*, grupo*: bool
    peer*: string       ## id de quem liga / de quem foi chamado
    grupoId*: string    ## só em ligação de grupo
    fase*: Fase
    mudo*: bool
    porMim*, conectou*: bool   ## aeFim: quem encerrou e se chegou a conectar
    duracaoSeg*: int           ## aeFim: tempo conectado
    resultado*: string         ## aeFim: canceled, missed, rejected, connected... (nomes do wa-js; vazio = não informado)
    texto*: string             ## aeNegada (ou fim sem detalhe): frase pronta para falar
    compartilhando*: bool      ## aeCompartilhamento: o áudio de um aplicativo está indo para a ligação

# ==============================================================================
# Codificação dos eventos (thread do servidor / webhook  ->  janela)
# ==============================================================================
proc bit(b: bool): string = (if b: "1" else: "0")

proc codificar*(ev: EventoChamada): string =
  [$ord(ev.acao), ev.id, $ord(ev.direcao), bit(ev.video), bit(ev.grupo), ev.peer, ev.grupoId,
   $ord(ev.fase), bit(ev.mudo), bit(ev.porMim), bit(ev.conectou), $ev.duracaoSeg,
   ev.resultado.replace(SEP_CH, ' '), ev.texto.replace(SEP_CH, ' '), bit(ev.compartilhando)].join($SEP_CH)

proc inteiroEmFaixa(s: string, alto: int): int =
  try: result = parseInt(s)
  except ValueError: return -1
  if result < 0 or result > alto: result = -1

proc decodificar*(s: string, ev: var EventoChamada): bool =
  let f = s.split(SEP_CH, 14)
  if f.len < 15: return false
  let a = inteiroEmFaixa(f[0], ord(high(AcaoEv)))
  let d = inteiroEmFaixa(f[2], ord(high(Direcao)))
  let fa = inteiroEmFaixa(f[7], ord(high(Fase)))
  if a < 0 or d < 0 or fa < 0: return false
  ev = EventoChamada(acao: AcaoEv(a), id: f[1], direcao: Direcao(d), video: f[3] == "1", grupo: f[4] == "1",
                     peer: f[5], grupoId: f[6], fase: Fase(fa), mudo: f[8] == "1", porMim: f[9] == "1",
                     conectou: f[10] == "1", resultado: f[12], texto: f[13], compartilhando: f[14] == "1")
  try: ev.duracaoSeg = parseInt(f[11])
  except ValueError: ev.duracaoSeg = 0
  true

# ==============================================================================
# Quem pode ser chamado, e quando se pode ligar
# ==============================================================================
type
  Alvo* = enum alvoIndividual, alvoGrupo, alvoInvalido

  ContextoInicio* = object
    alvo*: string          ## id da conversa
    proprio*: bool         ## conversa consigo mesmo (não pode ligar)
    conectado*: bool       ## sessão do WhatsApp conectada
    reconectando*: bool    ## sem internet / reconectando
    emChamada*: bool       ## já existe uma ligação em andamento

  Permissao* = object
    permitido*: bool
    motivo*: string        ## frase falada quando não é permitido

proc classificarAlvo*(id: string): Alvo =
  ## Individual (@c.us, @lid), grupo (@g.us) ou algo que não recebe ligação (status, listas, canais).
  if id.endsWith("@g.us"): alvoGrupo
  elif id.endsWith("@c.us") or id.endsWith("@lid") or id.endsWith("@s.whatsapp.net"): alvoIndividual
  else: alvoInvalido

const
  TEXTO_PROPRIO_NUMERO* = "O WhatsApp não permite ligar para o próprio número."

proc validarInicio*(c: ContextoInicio): Permissao =
  ## Regras que dispensam o servidor. As que dependem do WhatsApp (grupo grande, não participa mais,
  ## contato bloqueado...) são conferidas no servidor e voltam como código (textoNegativa).
  if c.alvo.len == 0:
    return Permissao(motivo: "Abra uma conversa para ligar.")
  if classificarAlvo(c.alvo) == alvoInvalido:
    return Permissao(motivo: "Esta conversa não permite ligação.")
  if c.proprio:
    return Permissao(motivo: TEXTO_PROPRIO_NUMERO)
  if not c.conectado:
    return Permissao(motivo: "O WhatsApp não está conectado.")
  if c.reconectando:
    return Permissao(motivo: "Sem conexão com o WhatsApp agora. Tente novamente em alguns instantes.")
  if c.emChamada:
    return Permissao(motivo: "Você já está em uma ligação.")
  Permissao(permitido: true)

proc recusarNovaEntrada*(emChamada: bool): bool =
  ## Chegou outra ligação com uma em andamento: recusa a nova sozinha (não há ligação em espera).
  emChamada

proc ehErroMicrofone*(detalhe: string): bool =
  let d = detalhe.toLowerAscii()
  for p in ["notallowed", "permission", "notfound", "device not found", "requested device", "notreadable", "could not start audio",
            "overconstrained", "getusermedia"]:
    if p in d: return true

proc textoNegativa*(codigo, detalhe: string, participantes: int = 0): string =
  ## Códigos devolvidos pelo servidor (patchchamadas.nim) -> frase falada.
  case codigo
  of "GRUPO_GRANDE":
    "Este grupo tem " & $participantes & " participantes. O WhatsApp só permite ligação em grupos de até " &
      $MAX_PARTICIPANTES_GRUPO & "."
  of "NAO_MEMBRO": "Você não participa mais deste grupo."
  of "GRUPO_SEM_OUTROS": "Não há outros participantes neste grupo para ligar."
  of "GRUPO_COMUNIDADE": "Grupos de avisos de comunidade não permitem ligação."
  of "GRUPO_SUSPENSO": "Este grupo está suspenso e não permite ligação."
  of "GRUPO_SO_ADMIN": "Neste grupo só administradores podem ligar."
  of "BLOQUEADO": "Este contato está bloqueado. Desbloqueie para ligar."
  of "PROPRIO_NUMERO": TEXTO_PROPRIO_NUMERO
  of "ALVO_INVALIDO": "Esta conversa não permite ligação."
  of "JA_EM_CHAMADA": "Você já está em uma ligação."
  of "SEM_VOIP":
    if detalhe.len > 0: "Este WhatsApp Web não conseguiu usar a voz neste servidor: " & detalhe & ". Atualize o servidor do LiteZapp."
    else: "Este WhatsApp Web ainda não oferece ligações neste servidor. Atualize o servidor do LiteZapp."
  of "SEM_PAGINA": "O navegador do WhatsApp não está disponível agora."
  of "SEM_CHAMADA": "A ligação não está mais disponível."
  of "CANCELADA": "Ligação cancelada."
  of "NAO_INICIOU":
    if detalhe.len > 0: "A ligação não começou. " & detalhe & "."
    else: "A ligação não começou. Tente novamente."
  else:
    if ehErroMicrofone(detalhe):
      "Não foi possível usar o microfone. Confira se há um microfone padrão ativo no Windows e tente de novo."
    elif detalhe.len > 0: "Não foi possível ligar. " & detalhe
    else: "Não foi possível completar a operação da ligação."

proc textoFalhaAtender*(codigo, detalhe: string): string =
  ## Resposta de call-accept com ok=false.
  if codigo in ["SEM_VOIP", "SEM_PAGINA", "SEM_CHAMADA"]: return textoNegativa(codigo, detalhe)
  if ehErroMicrofone(detalhe):
    return "Não foi possível usar o microfone. Confira se há um microfone padrão ativo no Windows."
  if detalhe.len > 0: "Não foi possível atender. " & detalhe
  else: "Não foi possível atender a ligação."

# ==============================================================================
# Textos
# ==============================================================================
proc duracaoPorExtenso*(s: int): string =
  var p: seq[string]
  let h = s div 3600
  let mi = (s mod 3600) div 60
  let se = s mod 60
  if h > 0: p.add $h & (if h == 1: " hora" else: " horas")
  if mi > 0: p.add $mi & (if mi == 1: " minuto" else: " minutos")
  if se > 0 or p.len == 0: p.add $se & (if se == 1: " segundo" else: " segundos")
  p.join(" e ")

proc rotuloTipo*(video, grupo: bool): string =
  "ligação de " & (if video: "vídeo" else: "voz") & (if grupo: " em grupo" else: "")

proc tituloLigacao*(nome: string, direcao: Direcao, video, grupo: bool): string =
  ## Título da janela e da fala inicial.
  case direcao
  of dirEntrada: nome & " está fazendo uma " & rotuloTipo(video, grupo)
  of dirSaida: "Ligando para " & nome & " (" & rotuloTipo(video, grupo) & ")"

proc textoAvisoEntrada*(nome: string, video, grupo: bool, atalhoAtender, atalhoRecusar: string): string =
  ## Fala ao chegar a ligação.
  tituloLigacao(nome, dirEntrada, video, grupo) & ". Para atender, " & atalhoAtender &
    ". Para recusar, " & atalhoRecusar & "."

proc textoFase*(f: Fase, nome: string): string =
  case f
  of faseChamando: "Chamando " & nome & "."
  of faseTocando: "Tocando no aparelho de " & nome & "."
  of faseRecebendo: nome & " está ligando."
  of faseConectando: "Conectando."
  of faseEmLigacao: "Em ligação com " & nome & ". " & "Para o microfone, " & ROTULO_ATALHO_MICROFONE_JANELA & "."
  of faseNenhuma: ""

proc textoMicrofone*(mudo: bool): string =
  if mudo: "Microfone desativado." else: "Microfone ativado."

proc rotuloMicrofone*(mudo: bool): string =
  if mudo: "Microfone desativado" else: "Microfone ativado"

proc rotuloBotaoA*(f: Fase, mudo: bool): string =
  ## Botão da esquerda (padrão do WhatsApp): Atender ao receber; microfone nas demais fases; "" = escondido.
  case f
  of faseRecebendo: "Atender"
  of faseChamando, faseTocando, faseConectando, faseEmLigacao: rotuloMicrofone(mudo)
  of faseNenhuma: ""

proc rotuloBotaoB*(f: Fase, direcao: Direcao): string =
  case f
  of faseRecebendo: "Recusar"
  of faseChamando, faseTocando, faseConectando, faseEmLigacao: "Encerrar"
  of faseNenhuma: ""

proc textoFim*(direcao: Direcao, resultado: string, nome: string, porMim, conectou: bool,
               duracaoSeg: int, perdida: var bool): string =
  ## `resultado`: canceled, missed, unavailable, rejected, connected, accepted_elsewhere, failed,
  ## connected_lonely (nomes do wa-js) ou vazio quando o servidor não soube dizer.
  perdida = false
  case resultado
  of "connected", "connected_lonely":
    return "Ligação com " & nome & " encerrada. Duração: " & duracaoPorExtenso(max(duracaoSeg, 0)) & "."
  of "rejected":
    if direcao == dirSaida: return nome & " recusou a ligação."
    return "Ligação recusada."
  of "accepted_elsewhere":
    return "Ligação atendida em outro aparelho."
  of "failed":
    return "A ligação falhou."
  of "unavailable":
    if direcao == dirSaida: return nome & " está indisponível."
    perdida = true
    return "Ligação perdida de " & nome & "."
  of "canceled", "missed":
    if direcao == dirSaida:
      return (if porMim: "Ligação cancelada." else: nome & " não atendeu.")
    if porMim: return "Ligação recusada."
    perdida = true
    return "Ligação perdida de " & nome & "."
  else:
    if conectou: return "Ligação encerrada. Duração: " & duracaoPorExtenso(max(duracaoSeg, 0)) & "."
    if direcao == dirEntrada and not porMim:
      perdida = true
      return "Ligação perdida de " & nome & "."
    return "Ligação encerrada."

# ==============================================================================
# Estado da ligação na janela
# ==============================================================================
type
  Chamada* = object
    ativa*: bool
    id*: string
    direcao*: Direcao
    video*, grupo*: bool
    peer*, grupoId*: string
    nome*: string           ## nome mostrado (grupo: nome do grupo)
    quem*: string           ## grupo: quem iniciou
    fase*: Fase
    mudo*: bool
    atendeu*: bool          ## o usuário pediu para atender
    conectouEm*: float      ## epochTime da conexão (0 = ainda não conectou)

proc nomeExibido*(c: Chamada): string =
  if c.grupo and c.quem.len > 0 and c.quem != c.nome: c.nome & ", iniciada por " & c.quem
  else: c.nome

proc podeAtender*(c: Chamada): bool = c.ativa and c.direcao == dirEntrada and c.fase == faseRecebendo
proc podeEncerrar*(c: Chamada): bool = c.ativa and c.fase != faseRecebendo and c.fase != faseNenhuma
proc podeMudo*(c: Chamada): bool =
  c.ativa and c.fase in {faseChamando, faseTocando, faseConectando, faseEmLigacao}

# ==============================================================================
# Resposta das rotas do servidor
# ==============================================================================
type
  RespostaAcao* = object
    lida*: bool
    ok*: bool
    codigo*: string
    detalhe*: string
    id*: string
    participantes*: int

proc lerRespostaAcao*(corpo: string): RespostaAcao =
  ## {"status":"success","response":{"ok":true|false,"codigo":"...","detalhe":"...","participantes":N}}
  try:
    let j = parseJson(corpo)
    let r = j{"response"}
    if r.isNil or r.kind != JObject: return
    result.lida = true
    result.ok = r{"ok"}.getBool(false)
    result.codigo = r{"codigo"}.getStr("")
    result.detalhe = r{"detalhe"}.getStr("")
    result.id = r{"id"}.getStr("")
    result.participantes = r{"participantes"}.getInt(0)
  except Exception:
    discard

type
  Snapshot* = object
    valido*: bool        ## a resposta foi lida
    ativa*: bool         ## há uma ligação ativa no WhatsApp Web
    id*: string
    entrada*, video*, grupo*: bool
    tocando*: bool       ## saída: o outro aparelho está tocando
    aceita*: bool        ## alguém aceitou (conectando ou conectada)
    conectada*: bool
    mudo*: bool
    peer*, grupoId*: string
    ultimaId*: string          ## última ligação encerrada que o servidor viu
    ultimaResultado*: string   ## canceled, missed, rejected, connected...
    ultimaPorMim*: bool
    ultimaAtivaSeg*: int       ## duração conectada, em segundos

proc idDeWid*(n: JsonNode): string =
  ## Id do WhatsApp vindo como texto ou como objeto ({_serialized} ou {user, server}).
  if n.isNil: return ""
  case n.kind
  of JString: return n.getStr()
  of JObject:
    let s = n{"_serialized"}.getStr("")
    if s.len > 0: return s
    let u = n{"user"}.getStr("")
    let sv = n{"server"}.getStr("")
    if u.len > 0 and sv.len > 0: return u & "@" & sv
    return u
  else: return ""

proc lerSnapshot*(corpo: string): Snapshot =
  try:
    let j = parseJson(corpo)
    let r = j{"response"}
    if r.isNil or r.kind != JObject: return
    result.valido = true
    result.ativa = r{"ativa"}.getBool(false)
    result.id = r{"id"}.getStr("")
    result.entrada = r{"entrada"}.getBool(false)
    result.video = r{"video"}.getBool(false)
    result.grupo = r{"grupo"}.getBool(false)
    result.tocando = r{"tocando"}.getBool(false)
    result.aceita = r{"aceita"}.getBool(false)
    result.conectada = r{"conectada"}.getBool(false)
    result.mudo = r{"mudo"}.getBool(false)
    result.peer = r{"peer"}.getStr("")
    result.grupoId = r{"grupoId"}.getStr("")
    let u = r{"ultima"}
    if not u.isNil and u.kind == JObject:
      result.ultimaId = u{"id"}.getStr("")
      result.ultimaResultado = u{"resultado"}.getStr("").toLowerAscii()
      result.ultimaPorMim = u{"porMim"}.getBool(false)
      result.ultimaAtivaSeg = int(u{"ativaMs"}.getFloat(0.0) / 1000.0)
  except Exception:
    result = Snapshot()

proc eventoDoWebhook*(j: JsonNode, ev: var EventoChamada): bool =
  ## Webhook "incomingcall" do wppconnect-server: {id, isGroup, isVideo, sender, peerJid, groupJid, offerTime}.
  let id = j{"id"}.getStr("")
  if id.len == 0: return false
  var peer = idDeWid(j{"peerJid"})
  if peer.len == 0: peer = idDeWid(j{"sender"})
  if peer.len == 0: peer = idDeWid(j{"from"})
  let grupoId = idDeWid(j{"groupJid"})
  ev = EventoChamada(acao: aeNova, id: id, direcao: dirEntrada, video: j{"isVideo"}.getBool(false),
                     grupo: j{"isGroup"}.getBool(false) or grupoId.len > 0, peer: peer, grupoId: grupoId,
                     fase: faseRecebendo)
  true

proc eventoDoSnapshot*(s: Snapshot, ev: var EventoChamada): bool =
  ## Ligação recebida e ainda não atendida vista na consulta do servidor (reserva quando o webhook se perde).
  if not (s.valido and s.ativa and s.entrada and not s.aceita and s.id.len > 0): return false
  ev = EventoChamada(acao: aeNova, id: s.id, direcao: dirEntrada, video: s.video, grupo: s.grupo,
                     peer: s.peer, grupoId: s.grupoId, fase: faseRecebendo)
  true

# ==============================================================================
# Acompanhamento da ligação (consulta periódica -> eventos)
# ==============================================================================
type
  Monitor* = object
    ativo*: bool
    id*: string
    direcao*: Direcao
    video*, grupo*: bool
    peer*, grupoId*: string
    fase*: Fase
    mudo*: bool
    idAnunciado*: bool
    atendendo*: bool            ## o usuário já pediu para atender
    porMimPedido*: bool         ## o usuário pediu para recusar/encerrar (decide o texto do fim)
    criadaEm*, proxConsulta*, conectouEm*: float
    inativasSeguidas*, falhasSeguidas*: int

proc iniciarMonitorEntrada*(ev: EventoChamada, agora: float): Monitor =
  Monitor(ativo: true, id: ev.id, direcao: dirEntrada, video: ev.video, grupo: ev.grupo, peer: ev.peer,
          grupoId: ev.grupoId, fase: faseRecebendo, idAnunciado: true, criadaEm: agora, proxConsulta: agora)

proc iniciarMonitorSaida*(alvo: string, video: bool, agora: float): Monitor =
  Monitor(ativo: true, direcao: dirSaida, video: video, grupo: classificarAlvo(alvo) == alvoGrupo,
          peer: (if classificarAlvo(alvo) == alvoGrupo: "" else: alvo),
          grupoId: (if classificarAlvo(alvo) == alvoGrupo: alvo else: ""),
          fase: faseChamando, criadaEm: agora, proxConsulta: agora + 0.5)

proc eventoBase*(m: Monitor, acao: AcaoEv): EventoChamada =
  EventoChamada(acao: acao, id: m.id, direcao: m.direcao, video: m.video, grupo: m.grupo,
                peer: m.peer, grupoId: m.grupoId, fase: m.fase, mudo: m.mudo)

proc faseDe(m: Monitor, s: Snapshot): Fase =
  if s.conectada: faseEmLigacao
  elif s.aceita or m.atendendo: faseConectando
  elif m.direcao == dirEntrada: faseRecebendo
  elif s.tocando: faseTocando
  else: faseChamando

proc encerrarMonitor(m: var Monitor) =
  m = Monitor()

proc avancar*(m: var Monitor, s: Snapshot, agora: float): seq[EventoChamada] =
  ## Compara a resposta do servidor com o que já foi anunciado e devolve os eventos novos.
  ## A frase de fim (com o nome de quem ligou) é montada pela janela, que conhece os nomes (textoFim).
  if not m.ativo: return
  m.proxConsulta = agora + INTERVALO_CONSULTA_SEG
  if not s.valido:
    inc m.falhasSeguidas
    if m.falhasSeguidas >= MAX_FALHAS_CONSULTA:
      var ev = eventoBase(m, aeFim)
      ev.texto = "A ligação foi interrompida: o servidor não respondeu."
      result.add ev
      encerrarMonitor(m)
    return
  m.falhasSeguidas = 0

  if s.ativa and (m.id.len == 0 or s.id == m.id):
    m.inativasSeguidas = 0
    if m.id.len == 0:
      m.id = s.id
      if s.peer.len > 0 and m.peer.len == 0: m.peer = s.peer
    let nova = faseDe(m, s)
    if nova == faseEmLigacao and m.conectouEm == 0.0: m.conectouEm = agora
    if nova != m.fase or not m.idAnunciado:
      m.fase = nova
      m.idAnunciado = true
      result.add eventoBase(m, aeFase)
    if s.mudo != m.mudo:
      m.mudo = s.mudo
      result.add eventoBase(m, aeMudo)
    return

  # Sem ligação ativa (ou é outra ligação, não a nossa).
  if m.id.len == 0:
    if agora - m.criadaEm > TEMPO_ESPERA_INICIO_SEG:
      var ev = eventoBase(m, aeNaoIniciou)
      ev.texto = "A ligação não começou. Tente novamente."
      result.add ev
      encerrarMonitor(m)
    return
  inc m.inativasSeguidas
  let confirmada = s.ultimaId == m.id
  if not confirmada and m.inativasSeguidas < CONSULTAS_INATIVAS_PARA_FIM: return

  var ev = eventoBase(m, aeFim)
  ev.conectou = m.conectouEm > 0.0
  ev.duracaoSeg = if confirmada and s.ultimaAtivaSeg > 0: s.ultimaAtivaSeg
                  elif ev.conectou: int(agora - m.conectouEm)
                  else: 0
  ev.resultado = if confirmada: s.ultimaResultado else: ""
  ev.porMim = m.porMimPedido or (confirmada and s.ultimaPorMim)
  result.add ev
  encerrarMonitor(m)

# ---- Compartilhamento de áudio na ligação (textos falados) --------------------------------------
const
  VOLUME_COMPARTILHAR_PADRAO* = 100          ## % do áudio do aplicativo na ligação
  VOLUMES_COMPARTILHAR* = [25, 50, 75, 100, 125, 150, 200]
  TEXTO_COMPARTILHAR_SEM_SUPORTE* = "Este Windows não permite compartilhar o áudio de um aplicativo. É preciso o Windows 11."
  TEXTO_COMPARTILHAR_SEM_CHEGAR* = "O áudio compartilhado não está chegando na ligação. Ele só funciona em ligações " &
                                   "feitas ou atendidas com esta versão do LiteZapp. Encerre e ligue de novo."
  TEXTO_COMPARTILHAR_PAROU* = "Compartilhamento de áudio encerrado."
  TEXTO_COMPARTILHAR_SEM_SERVIDOR* = "O compartilhamento de áudio parou: o servidor do WhatsApp não respondeu."

proc rotuloBotaoCompartilhar*(compartilhando: bool): string =
  if compartilhando: "Parar compartilhamento de áudio" else: "Compartilhar áudio da área de trabalho..."

proc textoCompartilhando*(fonte: string, comLeitor: bool): string =
  "Compartilhando o áudio de " & fonte & (if comLeitor: ", com o NVDA" else: "") & "."

proc textoFonteFechou*(fonte: string): string =
  fonte & " foi fechado. O compartilhamento de áudio parou e a ligação continua."

proc textoFalhaCaptura*(fonte: string, codigo: int): string =
  "Não consegui capturar o áudio de " & fonte & ". Código " & $codigo & "."

proc opcoesAudio*(misturar = false): JsonNode =
  ## Como o microfone é pedido ao Chrome do servidor (vale para ligar e para atender).
  ## misturar: a trilha enviada passa a ser microfone + áudio compartilhado (call-share-audio).
  %* {"dispositivo": AUDIO_DISPOSITIVO, "canais": AUDIO_CANAIS, "taxa": AUDIO_TAXA_HZ,
     "eco": AUDIO_CANCELAR_ECO, "ruido": AUDIO_REDUZIR_RUIDO, "ganho": AUDIO_GANHO_AUTOMATICO,
     "misturar": misturar and COMPARTILHAR_AUDIO_NA_CHAMADA}

proc dadosParaServidor*(alvo: string, video: bool, misturar = false): JsonNode =
  ## Corpo do POST call-offer: a política (limites) segue daqui, o servidor só a aplica.
  %* {"phone": alvo, "isVideo": video, "isGroup": classificarAlvo(alvo) == alvoGrupo,
     "maxParticipantes": MAX_PARTICIPANTES_GRUPO, "bloquearSoAdmin": BLOQUEAR_GRUPO_SO_ADMIN,
     "permitirProprio": PERMITIR_LIGAR_PARA_SI, "esperaMs": ESPERA_OFERTA_MS, "ajustarMic": true,
     "usarInterface": true, "audio": opcoesAudio(misturar)}

proc dadosAtender*(id: string, video: bool, misturar = false): JsonNode =
  ## Corpo do POST call-accept. Vídeo só abre a câmera se a regra permitir (e o servidor cai para só áudio se falhar).
  %* {"callId": id, "video": video and ATENDER_VIDEO_COM_CAMERA, "ajustarMic": true,
     "audio": opcoesAudio(misturar)}

proc dadosCompartilharAudio*(pcm: string): JsonNode =
  ## Corpo do POST call-share-audio: um bloco de PCM s16 mono 48 kHz (ver capturaprocesso.lerBlocoMisturado).
  %* {"pcm": encode(pcm)}

proc dadosPararCompartilhamento*(): JsonNode =
  %* {"parar": true}

proc dadosEncerrar*(id: string, recusar: bool): JsonNode =
  %* {"callId": id, "recusar": recusar}

proc dadosMudo*(id: string, mudo: bool): JsonNode =
  %* {"callId": id, "mudo": mudo}
