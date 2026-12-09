## LiteZapp — REGRAS das ligações de voz e vídeo.
##
## Este é o ÚNICO lugar para ajustar o comportamento das ligações: limites, atalhos, o que é permitido,
## o que é falado e quando uma ligação é considerada encerrada. Não depende de tela nem de rede, então
## qualquer mudança aqui não mexe em wppapi.nim, janelachamada.nim ou chatview.nim.
##
## A ligação em si (sinalização e mídia) é da DLL do Neonize (meowcaller + malgo): áudio mono 16 kHz em Opus,
## microfone e alto-falante abertos em modo COMPARTILHADO do WASAPI (não tira o microfone de outros programas)
## e fechados na hora ao encerrar. Os eventos dela ("evento|id|peer|video|mudo|detalhe") viram aqui eventos da
## janela (traduzirEventoNeonize), sem estado próprio: o estado é o da janela (Chamada).
##
## Quem usa este módulo:
##   wppapi.nim        -> valida e executa os pedidos (ligar, atender, encerrar, microfone) e vigia a conexão
##   janelachamada.nim -> mostra a janela, fala, toca e registra os atalhos (Chamada, textos, atalhos)
##   chatview.nim      -> botões e atalhos para ligar (validarInicio, rótulos)
import std/strutils

const
  SEP_CH* = '\x1f'   ## separador dos campos do evento (igual ao SEP_CAMPO do wppapi)

  # ---- Política --------------------------------------------------------------------------------
  FECHAR_JANELA_RECUSA* = true       ## fechar a janela (Alt+F4) enquanto toca equivale a recusar; em ligação, a encerrar
  INICIAR_MICROFONE_MUDO* = false    ## true: ao conectar, o microfone já começa desativado (Control D ativa)

  # ---- Tempos (segundos) -----------------------------------------------------------------------
  ESPERA_FIM_FORCADO_SEG* = 6.0      ## encerrar/cancelar sem resposta: a janela fecha sozinha depois disto
  TEMPO_MAX_CHAMANDO_SEG* = 60.0     ## feita sem atender: desliga ("não atendeu"); o meowcaller não tem limite próprio
  TEMPO_MAX_TOQUE_SEG* = 75.0        ## recebida sem atender: reserva para o aviso de fim perdido. Maior que o limite
                                     ## de quem liga, para o fim normal (vindo da rede) chegar antes
  TOLERANCIA_RECONEXAO_SEG* = 20.0   ## sem conexão com o WhatsApp por mais que isto: a ligação é encerrada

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
  ROTULO_ATALHO_CAMERA_JANELA* = "Control E"      ## idem, liga/desliga a câmera (e na conversa, em ligação)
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
    aeMudoOutro  ## o microfone do OUTRO lado mudou (mudo)
    aeCamera     ## a DLL confirmou a câmera local ligada/desligada (camera)
    aeVideoOutro ## a câmera do OUTRO lado mudou (camera; pedidoVideo = pediu para passar a vídeo)
    aeOrientacao ## o vídeo do outro lado girou (orientacao: quartos de volta, sentido horário)
    aeQuadroChave ## o outro lado perdeu quadros: o próximo enviado deve ser quadro-chave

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
    camera*: bool              ## aeCamera / aeVideoOutro: câmera ligada
    pedidoVideo*: bool         ## aeVideoOutro: o outro lado pediu para passar a ligação a vídeo
    orientacao*: int           ## aeVideoOutro / aeOrientacao

# ==============================================================================
# Codificação dos eventos (thread do servidor / webhook  ->  janela)
# ==============================================================================
proc bit(b: bool): string = (if b: "1" else: "0")

proc codificar*(ev: EventoChamada): string =
  [$ord(ev.acao), ev.id, $ord(ev.direcao), bit(ev.video), bit(ev.grupo), ev.peer, ev.grupoId,
   $ord(ev.fase), bit(ev.mudo), bit(ev.porMim), bit(ev.conectou), $ev.duracaoSeg,
   ev.resultado.replace(SEP_CH, ' '), ev.texto.replace(SEP_CH, ' '),
   bit(ev.camera), bit(ev.pedidoVideo), $ev.orientacao].join($SEP_CH)

proc inteiroEmFaixa(s: string, alto: int): int =
  try: result = parseInt(s)
  except ValueError: return -1
  if result < 0 or result > alto: result = -1

proc decodificar*(s: string, ev: var EventoChamada): bool =
  let f = s.split(SEP_CH, 16)
  if f.len < 17: return false
  let a = inteiroEmFaixa(f[0], ord(high(AcaoEv)))
  let d = inteiroEmFaixa(f[2], ord(high(Direcao)))
  let fa = inteiroEmFaixa(f[7], ord(high(Fase)))
  if a < 0 or d < 0 or fa < 0: return false
  ev = EventoChamada(acao: AcaoEv(a), id: f[1], direcao: Direcao(d), video: f[3] == "1", grupo: f[4] == "1",
                     peer: f[5], grupoId: f[6], fase: Fase(fa), mudo: f[8] == "1", porMim: f[9] == "1",
                     conectou: f[10] == "1", resultado: f[12], texto: f[13], camera: f[14] == "1",
                     pedidoVideo: f[15] == "1", orientacao: max(0, inteiroEmFaixa(f[16], 3)))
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

proc ehErroMicrofone*(detalhe: string): bool =
  let d = detalhe.toLowerAscii()
  for p in ["microfone", "alto-falante", "device", "dispositivo", "malgo", "permission", "notfound", "wasapi"]:
    if p in d: return true

const TEXTO_ERRO_MICROFONE = "Não foi possível usar o microfone ou o alto-falante. Confira os dispositivos de som padrão do Windows."

proc textoFalhaLigar*(detalhe: string): string =
  ## Motivo devolvido pela DLL ao ligar -> frase falada.
  let d = detalhe.toLowerAscii()
  if ehErroMicrofone(detalhe): TEXTO_ERRO_MICROFONE
  elif "não faz ligações" in d: detalhe
  elif "not on whatsapp" in d or "no devices" in d: "Este contato não pode receber ligação."
  elif "timeout" in d or "deadline" in d: "A ligação não começou: o WhatsApp não respondeu. Verifique a internet."
  elif "not connected" in d or "nao inicializado" in d or "não conectado" in d: "O WhatsApp não está conectado."
  elif detalhe.len > 0: "Não foi possível ligar. " & detalhe
  else: "Não foi possível ligar."

proc textoFalhaAtender*(detalhe: string): string =
  if ehErroMicrofone(detalhe): TEXTO_ERRO_MICROFONE
  elif "nenhuma chamada" in detalhe.toLowerAscii(): "A ligação não está mais disponível."
  elif detalhe.len > 0: "Não foi possível atender. " & detalhe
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
  of dirEntrada:
    let tipo = (if video: "Chamada de vídeo" else: "Chamada de voz") &
               (if grupo: " em grupo" else: "")
    tipo & " de " & nome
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
  of faseConectando: ""   # momento curto entre atender e conectar: a janela já falou "Atendendo."
  of faseEmLigacao: "Em ligação com " & nome & "."
  of faseNenhuma: ""

proc textoAtendida*(direcao: Direcao, nome: string): string =
  ## Ligação conectada: na feita, quem atendeu; na recebida, a confirmação de que a ligação começou.
  if direcao == dirSaida: nome & " atendeu." else: textoFase(faseEmLigacao, nome)

proc textoMicrofoneOutro*(nome: string, mudo: bool): string =
  nome & (if mudo: " desativou o microfone." else: " ativou o microfone.")

proc textoMicrofone*(mudo: bool): string =
  if mudo: "Microfone desativado." else: "Microfone ativado."

proc rotuloMicrofone*(mudo: bool): string =
  if mudo: "Microfone desativado" else: "Microfone ativado"

const
  TEXTO_SEM_CAMERA_LIGAR* = "Nenhuma câmera encontrada. Iniciando chamada de voz."
  TEXTO_SEM_CAMERA_ATENDER* = "Chamada de vídeo atendida sem câmera local."
  TEXTO_SEM_CAMERA* = "Nenhuma câmera encontrada."
  TEXTO_CAMERA_FALHOU* = "Não foi possível usar a câmera. Ela pode estar em uso por outro programa."
  TEXTO_VIDEO_INDISPONIVEL* = "Esta versão do programa não faz chamada de vídeo."

type
  RecursoVideo* = enum
    rvdOk          ## DLL com vídeo e câmera presente
    rvdSemSuporte  ## a DLL do Neonize não tem os exports de vídeo
    rvdSemCamera   ## nenhuma câmera no Windows

  MomentoVideo* = enum
    mvLigar     ## pedido de chamada de vídeo: sem recurso, vira voz
    mvAtender   ## chamada de vídeo recebida: atende só recebendo o vídeo
    mvAlternar  ## Control E em ligação

proc avaliarVideo*(dllTemVideo: bool, temCamera: proc(): bool): RecursoVideo =
  ## Padrão do WhatsApp: sem câmera a ligação segue (voz ao ligar; só recebendo ao atender), nunca falha.
  if not dllTemVideo: rvdSemSuporte
  elif not temCamera(): rvdSemCamera
  else: rvdOk

type CameraAoConectar* = enum
  ccNada         ## voz, já decidida, ou feita por mim (a câmera já abriu ao chamar)
  ccLigar        ## recebida de vídeo com câmera: liga e envia
  ccSoReceber    ## recebida de vídeo sem câmera: atende só recebendo (aviso TEXTO_SEM_CAMERA_ATENDER)

proc cameraAoConectar*(video, cameraLigada: bool, direcao: Direcao, recurso: proc(): RecursoVideo): CameraAoConectar =
  ## Padrão do WhatsApp ao conectar uma chamada de vídeo. `recurso` só é consultado quando precisa (abre o MF).
  if not video or cameraLigada or direcao == dirSaida: ccNada
  elif recurso() == rvdOk: ccLigar
  else: ccSoReceber

proc textoFalhaCamera*(automatica: bool, direcao: Direcao, semDispositivo: bool): string =
  ## A câmera parou sozinha (ocupada, desconectada, sem codificador).
  if automatica and direcao == dirEntrada: TEXTO_SEM_CAMERA_ATENDER
  elif semDispositivo: TEXTO_SEM_CAMERA
  else: TEXTO_CAMERA_FALHOU

proc textoSemVideo*(r: RecursoVideo, m: MomentoVideo): string =
  if r == rvdOk: return ""
  case m
  of mvLigar:
    if r == rvdSemSuporte: TEXTO_VIDEO_INDISPONIVEL & " Iniciando chamada de voz." else: TEXTO_SEM_CAMERA_LIGAR
  of mvAtender: TEXTO_SEM_CAMERA_ATENDER
  of mvAlternar:
    if r == rvdSemSuporte: TEXTO_VIDEO_INDISPONIVEL else: TEXTO_SEM_CAMERA

proc textoCamera*(ligada: bool): string =
  if ligada: "Câmera ligada." else: "Câmera desligada."

proc rotuloCamera*(ligada: bool): string =
  if ligada: "Câmera ligada" else: "Câmera desligada"

proc textoCameraOutro*(nome: string, ligada, pedido: bool): string =
  if not ligada: nome & " desligou a câmera."
  elif pedido: nome & " ligou a câmera. Para ligar a sua, " & ROTULO_ATALHO_CAMERA_JANELA & "."
  else: nome & " ligou a câmera."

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
    outroMudo*: bool        ## microfone do outro lado (último estado informado pela rede)
    camera*: bool           ## câmera local ligada (enviando vídeo)
    cameraOutro*: bool      ## câmera do outro lado ligada (recebendo vídeo)
    conectouEm*: float      ## epochTime da conexão (0 = ainda não conectou)

proc nomeExibido*(c: Chamada): string =
  if c.grupo and c.quem.len > 0 and c.quem != c.nome: c.nome & ", iniciada por " & c.quem
  else: c.nome

proc podeAtender*(c: Chamada): bool = c.ativa and c.direcao == dirEntrada and c.fase == faseRecebendo
proc podeMudo*(c: Chamada): bool =
  c.ativa and c.fase in {faseChamando, faseTocando, faseConectando, faseEmLigacao}
proc podeCamera*(c: Chamada): bool =
  ## Em ligação sempre (voz pode passar a vídeo); antes de atender, só na chamada de vídeo feita.
  c.ativa and (c.fase in {faseConectando, faseEmLigacao} or
               (c.video and c.direcao == dirSaida and c.fase in {faseChamando, faseTocando}))
proc temVideo*(c: Chamada): bool = c.ativa and (c.camera or c.cameraOutro)

# ==============================================================================
# Eventos da DLL (SetCallCallback) -> eventos da janela
# ==============================================================================
type
  EventoNeonizeCh* = object
    nome*: string      ## incoming, state, peer_accept, ready, mute, ended, video, video_orient, keyframe
    id*, peer*: string
    video*, mudo*: bool
    detalhe*: string   ## state: calling/ringing/connecting/active...; ended: motivo; video: "estado,orientação,pedido"

proc lerEventoNeonizeCh*(raw: string, ev: var EventoNeonizeCh): bool =
  let f = raw.split('|', 5)
  if f.len < 6 or f[0].len == 0 or f[1].len == 0: return false
  ev = EventoNeonizeCh(nome: f[0].strip(), id: f[1].strip(), peer: f[2].strip(), video: f[3] == "1",
                       mudo: f[4] == "1", detalhe: f[5].strip())
  true

proc resultadoDoMotivo*(motivo: string): string =
  ## Motivo do fim (meowcaller / terminate_reason do WhatsApp) -> resultado entendido por textoFim.
  let m = motivo.toLowerAscii()
  if m.len == 0 or m == "hangup": ""                # vazio: o texto sai de porMim / conectou
  elif "accepted_elsewhere" in m: "accepted_elsewhere"
  elif "reject" in m: "rejected"
  elif "busy" in m: "unavailable"
  elif "timeout" in m: "missed"
  elif m.startsWith("server:") or "fail" in m: "failed"
  else: ""

proc faseDoNeonize(n: EventoNeonizeCh, direcao: Direcao, atual: Fase): Fase =
  ## Fases do meowcaller -> fases da janela, no padrão do WhatsApp:
  ##   feita:    calling = "Chamando"; ringing (o aparelho da pessoa recebeu) = "Tocando"; "connecting" é só a
  ##             mídia se preparando enquanto toca, NÃO é atendimento; peer_accept / active / ready = atendida.
  ##   recebida: ringing = tocando aqui; connecting (depois de atender) = conectando; active / ready = em ligação.
  case n.nome
  of "ready": faseEmLigacao
  of "peer_accept": (if atual in {faseChamando, faseTocando}: faseConectando else: atual)
  of "state":
    case n.detalhe
    of "active": faseEmLigacao
    of "ringing": (if direcao == dirEntrada: faseRecebendo elif atual == faseChamando: faseTocando else: atual)
    of "connecting": (if direcao == dirEntrada and atual == faseRecebendo: faseConectando else: atual)
    else: atual
  else: atual

proc traduzirEventoNeonize*(n: EventoNeonizeCh, c: Chamada, agora: float): seq[EventoChamada] =
  ## `c` é a ligação da janela. "incoming" com ligação em curso não vira evento: quem chama recusa (ocupado).
  ## Eventos de outra ligação são ignorados; a 1ª notícia da ligação que ACABAMOS de pedir revela o id dela.
  if n.nome == "incoming":
    if not c.ativa:
      result.add EventoChamada(acao: aeNova, id: n.id, direcao: dirEntrada, video: n.video, peer: n.peer,
                               fase: faseRecebendo)
    return
  if not c.ativa: return
  # Ligação feita ainda sem id (oferta saindo): adota o 1º evento DELA (mesma pessoa), nunca um fim, que pode
  # ser de outra ligação que chegou ou acabou nesse meio-tempo.
  let adotar = c.id.len == 0 and c.direcao == dirSaida and n.nome != "ended" and (c.grupo or n.peer == c.peer)
  if n.id != c.id and not adotar: return
  var ev = EventoChamada(id: n.id, direcao: c.direcao, video: c.video or n.video, grupo: c.grupo,
                         peer: (if n.peer.len > 0 and not c.grupo: n.peer else: c.peer), grupoId: c.grupoId,
                         fase: c.fase, mudo: c.mudo)
  case n.nome
  of "state", "peer_accept", "ready":
    let nova = faseDoNeonize(n, c.direcao, c.fase)
    if nova != c.fase or adotar:
      ev.acao = aeFase
      ev.fase = nova
      result.add ev
  of "mute":
    # Microfone do OUTRO lado. Ao atender a rede manda o estado inicial ("ativado"): não é mudança, não vira
    # evento. Só uma troca de estado de verdade é informada.
    if n.mudo != c.outroMudo:
      ev.acao = aeMudoOutro
      ev.mudo = n.mudo
      result.add ev
  of "video":
    # Estado da câmera do outro lado. `video` já vem como "ligada ou pedindo para ligar".
    let d = n.detalhe.split(',')
    ev.acao = aeVideoOutro
    ev.camera = n.video
    ev.pedidoVideo = d.len >= 3 and d[2] == "1"
    ev.orientacao = (if d.len >= 2: max(0, inteiroEmFaixa(d[1], 3)) else: 0)
    if ev.camera != c.cameraOutro or ev.pedidoVideo: result.add ev
    elif ev.camera:
      ev.acao = aeOrientacao
      result.add ev
  of "video_orient":
    ev.acao = aeOrientacao
    ev.orientacao = max(0, inteiroEmFaixa(n.detalhe, 3))
    result.add ev
  of "keyframe":
    ev.acao = aeQuadroChave
    result.add ev
  of "ended":
    ev.acao = aeFim
    ev.conectou = c.conectouEm > 0.0
    ev.duracaoSeg = if ev.conectou: int(agora - c.conectouEm) else: 0
    ev.resultado = resultadoDoMotivo(n.detalhe)
    result.add ev
  else: discard
