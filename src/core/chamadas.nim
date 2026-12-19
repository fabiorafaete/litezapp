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
import std/[strutils, algorithm, unicode, tables]
import i18n, nomecontato

const
  SEP_CH* = '\x1f'   ## separador dos campos do evento (igual ao SEP_CAMPO do wppapi)

  # ---- Política --------------------------------------------------------------------------------
  FECHAR_JANELA_RECUSA* = true       ## fechar a janela (Alt+F4) enquanto toca equivale a recusar; em ligação, a encerrar
  INICIAR_MICROFONE_MUDO* = false    ## true: ao conectar, o microfone já começa desativado (Control D ativa)

  # ---- Tempos (segundos) -----------------------------------------------------------------------
  ESPERA_MUDO_SEG* = 3.0             ## depois de alguém entrar ou sair, o microfone só atualiza a lista, sem fala
  ESPERA_FIM_FORCADO_SEG* = 6.0      ## encerrar/cancelar sem resposta: a janela fecha sozinha depois disto
  TEMPO_MAX_CHAMANDO_SEG* = 60.0     ## feita sem atender: desliga ("não atendeu"); o meowcaller não tem limite próprio
  TEMPO_MAX_TOQUE_SEG* = 75.0        ## recebida sem atender: reserva para o aviso de fim perdido. Maior que o limite
                                     ## de quem liga, para o fim normal (vindo da rede) chegar antes
  TOLERANCIA_RECONEXAO_SEG* = 20.0   ## mídia UDP também em reconexão sem conexão com o WhatsApp: encerra após isto
  TOLERANCIA_SINALIZACAO_COM_MIDIA_SEG* = 120.0 ## sinalização caiu, mas a mídia UDP segue viva: tolera até 120 s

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
  # Principal e uma alternativa: se o principal já pertence a outro programa, a alternativa é usada.
  ATALHOS_GLOBAIS*: array[AcaoAtalho, array[2, Atalho]] = [
    atAtender: [Atalho(mods: MOD_ALT_CH, tecla: ord('A'), rotulo: "Alt A"),
                Atalho(mods: MOD_CTRL_CH or MOD_SHIFT_CH, tecla: ord('A'), rotulo: "Control Shift A")],
    atRecusar: [Atalho(mods: MOD_ALT_CH, tecla: ord('R'), rotulo: "Alt R"),
                Atalho(mods: MOD_CTRL_CH or MOD_SHIFT_CH, tecla: ord('R'), rotulo: "Control Shift R")],
    atMicrofone: [Atalho(mods: MOD_CTRL_CH or MOD_SHIFT_CH, tecla: ord('D'), rotulo: "Control Shift D"),
                  Atalho(mods: MOD_CTRL_CH or MOD_SHIFT_CH, tecla: 0x7A, rotulo: "Control Shift F11")]]
  QUANTIDADE_ATALHOS_GLOBAIS*: array[AcaoAtalho, int] = [
    atAtender: 2,
    atRecusar: 2,
    atMicrofone: 2]

  ROTULO_ATALHO_MICROFONE_JANELA* = "Control D"   ## dentro da janela da ligação (tratado em janelachamada.nim)
  ROTULO_ATALHO_CAMERA_JANELA* = "Control E"      ## idem, liga/desliga a câmera (e na conversa, em ligação)
  ROTULO_ATALHO_LIGAR_VOZ* = "Control L"          ## na conversa aberta (tratado em chatview.nim)
  ROTULO_ATALHO_LIGAR_VIDEO* = "Control Shift L"

template ROTULO_ITEM_VOZ*: string =     ## 1º item depois do nome (seta para o lado ou para baixo)
  t("Ligação de voz, ", "Voice call, ", "Llamada de voz, ") & ROTULO_ATALHO_LIGAR_VOZ
template ROTULO_ITEM_VIDEO*: string =   ## 2º item
  t("Ligação de vídeo, ", "Video call, ", "Videollamada, ") & ROTULO_ATALHO_LIGAR_VIDEO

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
    aeParticipantes    ## chamada em grupo: lista nova da DLL em `texto` ("jid,pn,estado;...")
    aeMudoParticipante ## microfone de um participante (peer = quem; mudo)
    aeAdicaoFalhou     ## o convite para `peer` não saiu (texto = erro da DLL, ver textoFalhaAdicionar)
    aeReconexao        ## a conexão DESTA ponta caiu e está sendo refeita (conectou = false) ou voltou (true)
    aeVideoParticipante ## G3: vídeo em grupo fixado automaticamente no participante `peer` (1º IDR)
    aeAvisoCodec       ## QL1: servidor negociou codec diferente de MLow (use_mlow_codec_v1=false)
    aeSalaEspera       ## chamada por link: quem aguarda aprovação (texto = "admin;jid,pn,estado;...")
    aeMao              ## mão levantada (texto "1") ou abaixada ("0") de `peer` (você incluído)
    aeLimite           ## o servidor informou quantas pessoas cabem na chamada (texto = número, você incluído)
    aeModeracao        ## resposta do servidor a silenciar/remover `peer` (texto = "mute"/"remove"; conectou = aceito)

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
  elif ',' in id: alvoGrupo     # ligação em grupo feita só com contatos: "a,b,c"
  elif id.endsWith("@c.us") or id.endsWith("@lid") or id.endsWith("@s.whatsapp.net"): alvoIndividual
  else: alvoInvalido

template TEXTO_PROPRIO_NUMERO*: string =
  t("O WhatsApp não permite ligar para o próprio número.", "WhatsApp doesn't let you call your own number.", "WhatsApp no permite llamar a tu propio número.")

proc validarInicio*(c: ContextoInicio): Permissao =
  ## Regras que dispensam o servidor. As que dependem do WhatsApp (grupo grande, não participa mais,
  ## contato bloqueado...) são conferidas no servidor e voltam como código (textoNegativa).
  if c.alvo.len == 0:
    return Permissao(motivo: t("Abra uma conversa para ligar.", "Open a chat to call.", "Abre un chat para llamar."))
  if classificarAlvo(c.alvo) == alvoInvalido:
    return Permissao(motivo: t("Esta conversa não permite ligação.", "This chat doesn't allow calls.", "Este chat no permite llamadas."))
  if c.proprio:
    return Permissao(motivo: TEXTO_PROPRIO_NUMERO)
  if not c.conectado:
    return Permissao(motivo: t("O WhatsApp não está conectado.", "WhatsApp isn't connected.", "WhatsApp no está conectado."))
  if c.reconectando:
    return Permissao(motivo: t("Sem conexão com o WhatsApp agora. Tente novamente em alguns instantes.", "No connection to WhatsApp right now. Try again in a moment.", "Sin conexión con WhatsApp ahora. Inténtalo de nuevo en unos instantes."))
  if c.emChamada:
    return Permissao(motivo: t("Você já está em uma ligação.", "You're already in a call.", "Ya estás en una llamada."))
  Permissao(permitido: true)

proc ehErroMicrofone*(detalhe: string): bool =
  let d = detalhe.toLowerAscii()
  for p in ["microfone", "alto-falante", "device", "dispositivo", "malgo", "permission", "notfound", "wasapi"]:
    if p in d: return true

template TEXTO_ERRO_MICROFONE: string =
  t("Não foi possível usar o microfone ou o alto-falante. Confira os dispositivos de som padrão do Windows.", "Couldn't use the microphone or the speaker. Check the default Windows sound devices.", "No se pudo usar el micrófono o el altavoz. Revisa los dispositivos de sonido predeterminados de Windows.")

proc textoFalhaLigar*(detalhe: string): string =
  ## Motivo devolvido pela DLL ao ligar -> frase falada.
  let d = detalhe.toLowerAscii()
  if ehErroMicrofone(detalhe): TEXTO_ERRO_MICROFONE
  elif "não faz ligações" in d: detalhe
  elif "not on whatsapp" in d or "no devices" in d: t("Este contato não pode receber ligação.", "This contact can't receive calls.", "Este contacto no puede recibir llamadas.")
  elif "timeout" in d or "deadline" in d: t("A ligação não começou: o WhatsApp não respondeu. Verifique a internet.", "The call didn't start: WhatsApp didn't respond. Check your internet connection.", "La llamada no empezó: WhatsApp no respondió. Revisa tu conexión a internet.")
  elif "not connected" in d or "nao inicializado" in d or "não conectado" in d: t("O WhatsApp não está conectado.", "WhatsApp isn't connected.", "WhatsApp no está conectado.")
  elif detalhe.len > 0: t("Não foi possível ligar. ", "Couldn't call. ", "No se pudo llamar. ") & detalhe
  else: t("Não foi possível ligar.", "Couldn't call.", "No se pudo llamar.")

proc textoFalhaAtender*(detalhe: string): string =
  if ehErroMicrofone(detalhe): TEXTO_ERRO_MICROFONE
  elif "nenhuma chamada" in detalhe.toLowerAscii(): t("A ligação não está mais disponível.", "The call is no longer available.", "La llamada ya no está disponible.")
  elif detalhe.len > 0: t("Não foi possível atender. ", "Couldn't answer. ", "No se pudo contestar. ") & detalhe
  else: t("Não foi possível atender a ligação.", "Couldn't answer the call.", "No se pudo contestar la llamada.")

# ==============================================================================
# Textos
# ==============================================================================
proc duracaoPorExtenso*(s: int): string =
  var p: seq[string]
  let h = s div 3600
  let mi = (s mod 3600) div 60
  let se = s mod 60
  if h > 0: p.add $h & (if h == 1: t(" hora", " hour", " hora") else: t(" horas", " hours", " horas"))
  if mi > 0: p.add $mi & (if mi == 1: t(" minuto", " minute", " minuto") else: t(" minutos", " minutes", " minutos"))
  if se > 0 or p.len == 0: p.add $se & (if se == 1: t(" segundo", " second", " segundo") else: t(" segundos", " seconds", " segundos"))
  p.join(t(" e ", " and ", " y "))

proc rotuloTipo*(video, grupo: bool): string =
  if grupo: (if video: t("ligação de vídeo em grupo", "group video call", "videollamada grupal")
             else: t("ligação de voz em grupo", "group voice call", "llamada de voz grupal"))
  elif video: t("ligação de vídeo", "video call", "videollamada")
  else: t("ligação de voz", "voice call", "llamada de voz")

proc tituloLigacao*(nome: string, direcao: Direcao, video, grupo: bool): string =
  ## Título da janela e da fala inicial.
  case direcao
  of dirEntrada:
    let tipo = capitalizeAscii(rotuloTipo(video, grupo))
    tipo & t(" de ", " from ", " de ") & nome
  of dirSaida: t("Ligando para ", "Calling ", "Llamando a ") & nome & " (" & rotuloTipo(video, grupo) & ")"

proc textoAvisoEntrada*(nome: string, video, grupo: bool, atalhoAtender, atalhoRecusar: string): string =
  ## Fala ao chegar a ligação.
  tituloLigacao(nome, dirEntrada, video, grupo) & t(". Para atender, ", ". To answer, ", ". Para contestar, ") & atalhoAtender &
    t(". Para recusar, ", ". To decline, ", ". Para rechazar, ") & atalhoRecusar & "."

proc textoFase*(f: Fase, nome: string): string =
  case f
  of faseChamando: t("Chamando ", "Calling ", "Llamando a ") & nome & "."
  of faseTocando: t("Tocando no aparelho de ", "Ringing on the device of ", "Sonando en el dispositivo de ") & nome & "."
  of faseRecebendo: nome & t(" está ligando.", " is calling.", " está llamando.")
  of faseConectando: ""   # momento curto entre atender e conectar: a janela já falou "Atendendo."
  of faseEmLigacao: t("Em ligação com ", "In a call with ", "En llamada con ") & nome & "."
  of faseNenhuma: ""

template TEXTO_RECONECTANDO*: string =
  t("Reconectando...", "Reconnecting...", "Reconectando...")
template TEXTO_RECONECTADO*: string =
  t("Conexão restabelecida.", "Connection restored.", "Conexión restablecida.")

proc textoAtendida*(direcao: Direcao, nome: string): string =
  ## Ligação conectada: na feita, quem atendeu; na recebida, a confirmação de que a ligação começou.
  if direcao == dirSaida: nome & t(" atendeu.", " answered.", " contestó.") else: textoFase(faseEmLigacao, nome)

proc textoMicrofoneOutro*(nome: string, mudo: bool): string =
  nome & (if mudo: t(" desativou o microfone.", " turned the microphone off.", " desactivó el micrófono.") else: t(" ativou o microfone.", " turned the microphone on.", " activó el micrófono."))

proc textoMicrofone*(mudo: bool): string =
  if mudo: t("Microfone desativado.", "Microphone off.", "Micrófono desactivado.") else: t("Microfone ativado.", "Microphone on.", "Micrófono activado.")

proc rotuloMicrofone*(mudo: bool): string =
  if mudo: t("Microfone desativado", "Microphone off", "Micrófono desactivado") else: t("Microfone ativado", "Microphone on", "Micrófono activado")

template TEXTO_SEM_CAMERA_LIGAR*: string =
  t("Nenhuma câmera encontrada. Iniciando ligação de voz.", "No camera found. Starting a voice call.", "No se encontró ninguna cámara. Iniciando llamada de voz.")
template TEXTO_SEM_CAMERA_ATENDER*: string =
  t("Ligação de vídeo atendida sem câmera local.", "Video call answered without a local camera.", "Videollamada contestada sin cámara local.")
template TEXTO_SEM_CAMERA*: string =
  t("Nenhuma câmera encontrada.", "No camera found.", "No se encontró ninguna cámara.")
template TEXTO_CAMERA_FALHOU*: string =
  t("Não foi possível usar a câmera. Ela pode estar em uso por outro programa.", "Couldn't use the camera. It may be in use by another program.", "No se pudo usar la cámara. Puede que otro programa la esté usando.")
template TEXTO_CAMERA_GRUPO_VOZ*: string =
  t("Esta chamada em grupo é só de voz: a câmera não liga nela. Para vídeo, crie um link de chamada de vídeo.",
    "This group call is voice only: the camera can't be turned on. For video, create a video call link.",
    "Esta llamada grupal es solo de voz: la cámara no se puede encender. Para video, crea un enlace de videollamada.")
template TEXTO_VIDEO_INDISPONIVEL*: string =
  t("Esta versão do programa não faz ligação de vídeo.", "This version of the program doesn't make video calls.", "Esta versión del programa no hace videollamadas.")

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
    if r == rvdSemSuporte: TEXTO_VIDEO_INDISPONIVEL & t(" Iniciando ligação de voz.", " Starting a voice call.", " Iniciando llamada de voz.") else: TEXTO_SEM_CAMERA_LIGAR
  of mvAtender: TEXTO_SEM_CAMERA_ATENDER
  of mvAlternar:
    if r == rvdSemSuporte: TEXTO_VIDEO_INDISPONIVEL else: TEXTO_SEM_CAMERA

proc textoCamera*(ligada: bool): string =
  if ligada: t("Câmera ligada.", "Camera on.", "Cámara activada.") else: t("Câmera desligada.", "Camera off.", "Cámara desactivada.")

proc rotuloCamera*(ligada: bool): string =
  if ligada: t("Câmera ligada", "Camera on", "Cámara activada") else: t("Câmera desligada", "Camera off", "Cámara desactivada")

proc textoCameraOutro*(nome: string, ligada, pedido: bool): string =
  if not ligada: nome & t(" desligou a câmera.", " turned the camera off.", " desactivó la cámara.")
  elif pedido: nome & t(" ligou a câmera. Para ligar a sua, ", " turned the camera on. To turn yours on, ", " activó la cámara. Para activar la tuya, ") & ROTULO_ATALHO_CAMERA_JANELA & "."
  else: nome & t(" ligou a câmera.", " turned the camera on.", " activó la cámara.")

proc rotuloBotaoA*(f: Fase, mudo: bool): string =
  ## Botão da esquerda (padrão do WhatsApp): Atender ao receber; microfone nas demais fases; "" = escondido.
  case f
  of faseRecebendo: t("Atender", "Answer", "Contestar")
  of faseChamando, faseTocando, faseConectando, faseEmLigacao: rotuloMicrofone(mudo)
  of faseNenhuma: ""

proc rotuloBotaoB*(f: Fase, direcao: Direcao): string =
  case f
  of faseRecebendo: t("Recusar", "Decline", "Rechazar")
  of faseChamando, faseTocando, faseConectando, faseEmLigacao: t("Encerrar", "End", "Colgar")
  of faseNenhuma: ""

proc textoFim*(direcao: Direcao, resultado: string, nome: string, porMim, conectou: bool,
               duracaoSeg: int, perdida: var bool): string =
  ## `resultado`: canceled, missed, unavailable, rejected, connected, accepted_elsewhere, failed,
  ## connected_lonely (nomes do wa-js) ou vazio quando o servidor não soube dizer.
  perdida = false
  case resultado
  of "connected", "connected_lonely":
    return t("Ligação com ", "Call with ", "Llamada con ") & nome & t(" encerrada. Duração: ", " ended. Duration: ", " finalizada. Duración: ") & duracaoPorExtenso(max(duracaoSeg, 0)) & "."
  of "rejected":
    if direcao == dirSaida: return nome & t(" recusou a ligação.", " declined the call.", " rechazó la llamada.")
    return t("Ligação recusada.", "Call declined.", "Llamada rechazada.")
  of "accepted_elsewhere":
    return t("Ligação atendida em outro aparelho.", "Call answered on another device.", "Llamada contestada en otro dispositivo.")
  of "failed":
    return t("A ligação falhou.", "The call failed.", "La llamada falló.")
  of "unavailable":
    if direcao == dirSaida: return nome & t(" está indisponível.", " is unavailable.", " no está disponible.")
    perdida = true
    return t("Ligação perdida de ", "Missed call from ", "Llamada perdida de ") & nome & "."
  of "canceled", "missed":
    if direcao == dirSaida:
      return (if porMim: t("Ligação cancelada.", "Call canceled.", "Llamada cancelada.") else: nome & t(" não atendeu.", " did not answer.", " no contestó."))
    if porMim: return t("Ligação recusada.", "Call declined.", "Llamada rechazada.")
    perdida = true
    return t("Ligação perdida de ", "Missed call from ", "Llamada perdida de ") & nome & "."
  else:
    if conectou: return t("Ligação encerrada. Duração: ", "Call ended. Duration: ", "Llamada finalizada. Duración: ") & duracaoPorExtenso(max(duracaoSeg, 0)) & "."
    if direcao == dirEntrada and not porMim:
      perdida = true
      return t("Ligação perdida de ", "Missed call from ", "Llamada perdida de ") & nome & "."
    return t("Ligação encerrada.", "Call ended.", "Llamada finalizada.")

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
    inicio*: float          ## epochTime do pedido, do toque ou da entrada (vai para o registro)
    conectouEm*: float      ## epochTime da conexão (0 = ainda não conectou)
    reconectando*: bool     ## a conexão desta ponta caiu e a DLL está refazendo (aeReconexao)
    reentrada*: bool        ## entrando de novo numa chamada em grupo em andamento (aba Ligações)
    porLink*: bool          ## entrando pela chamada de um link de chamada (aba Ligações)
    naEspera*: bool         ## entrou pelo link de outra pessoa e aguarda o criador aprovar (sala de espera)
    limite*: int            ## pessoas que cabem na chamada, você incluído (connected-limit; 0 = LIMITE_CHAMADA_GRUPO)
    minhaMao*: bool         ## você está com a mão levantada (Alt+H)

proc nomeExibido*(c: Chamada): string =
  if c.grupo and c.quem.len > 0 and c.quem != c.nome: c.nome & t(", iniciada por ", ", started by ", ", iniciada por ") & c.quem
  else: c.nome

proc podeAtender*(c: Chamada): bool = c.ativa and c.direcao == dirEntrada and c.fase == faseRecebendo
proc podeMudo*(c: Chamada): bool =
  c.ativa and c.fase in {faseChamando, faseTocando, faseConectando, faseEmLigacao}
proc grupoSoDeVoz*(c: Chamada): bool =
  ## Chamada em grupo (ou de link) de voz: o servidor decide o tipo pela lista e não há passagem a vídeo
  ## (meowcaller: "group call is not a video call").
  (c.grupo or c.porLink) and not c.video

proc podeCamera*(c: Chamada): bool =
  ## Em ligação sempre (voz de duas pessoas pode passar a vídeo); antes de atender, só na chamada de vídeo
  ## feita. Nunca na chamada em grupo de voz.
  c.ativa and not grupoSoDeVoz(c) and (c.fase in {faseConectando, faseEmLigacao} or
               (c.video and c.direcao == dirSaida and c.fase in {faseChamando, faseTocando}))
proc temVideo*(c: Chamada): bool = c.ativa and (c.camera or c.cameraOutro)
proc podeSomPc*(c: Chamada): bool =
  ## Só com a ligação conectada e com id: a mistura usa o áudio já aberto da ligação, na DLL.
  c.ativa and c.fase == faseEmLigacao and c.id.len > 0

proc podeAdicionarParticipante*(c: Chamada): bool =
  ## Convidar alguém só com a ligação atendida (a DLL recusa antes disso).
  c.ativa and c.fase == faseEmLigacao and c.id.len > 0

# ==============================================================================
# Chamada em grupo: lista "Participantes da ligação" (janelachamada.nim; eventos group/pmute da DLL)
# ==============================================================================
const
  TEMPO_MAX_CONVITE_SEG* = 60.0   ## convidado que não aparece na lista do servidor nesse tempo: "não atendeu"
  LIMITE_CHAMADA_GRUPO* = 32      ## pessoas numa chamada em grupo, contando você (connected-limit do servidor)

template ROTULO_PARTICIPANTES*: string =
  t("Participantes da ligação", "Call participants", "Participantes de la llamada")
template ROTULO_ADICIONAR_PARTICIPANTE*: string =
  t("Adicionar participante", "Add participant", "Añadir participante")
template ROTULO_ADICIONAR_A_LIGACAO*: string =
  t("Adicionar à ligação", "Add to the call", "Añadir a la llamada")

proc limiteDaChamada*(c: Chamada): int =
  ## O limite informado pelo servidor ou, antes de ele chegar, o padrão.
  if c.limite > 0: c.limite else: LIMITE_CHAMADA_GRUPO

proc vagasNaChamada*(participantes, outrosSemLista: int, limite = LIMITE_CHAMADA_GRUPO): int =
  ## Quantos ainda cabem: o limite menos você, quem já está na lista e, na 1:1 sem lista, a outra pessoa.
  max(0, limite - 1 - participantes - outrosSemLista)

type
  EstadoParticipante* = enum epLigando, epConectado,
    epReconectando   ## estava na chamada e a conexão dela caiu; o servidor ainda a mantém na lista

  ParticipanteChamada* = object
    id*, pn*: string          ## jid (lid) e telefone (pn), sem aparelho
    perfil*: string           ## nome que a pessoa definiu (perfil, ou o digitado por quem entra pelo navegador)
    convidado*: bool          ## entrou pelo navegador, sem conta do WhatsApp: sem conversa nem bloqueio
    estado*: EstadoParticipante
    mudo*: bool
    local*: bool              ## convidado por aqui e ainda não confirmado pela lista do servidor
    desde*: float             ## epochTime do convite (local)
    entrouEm*: float          ## epochTime em que conectou (ou voltou); 0 = já estava antes de haver lista
    maoLevantada*: bool       ## está com a mão levantada
    ordemMao*: int            ## ordem em que levantou (1 = primeiro); 0 = mão abaixada

  TipoMudanca* = enum
    mpEntrouLigando, mpEntrou, mpAtendeu, mpSaiu, mpRecusou, mpNaoAtendeu, mpReconectando, mpVoltou

  MudancaParticipante* = object
    tipo*: TipoMudanca
    p*: ParticipanteChamada

  ClasseEstado = enum ceLigando, ceConectado, ceSaiu, ceRecusou, ceNaoAtendeu

proc classeEstado(estado: string): ClasseEstado =
  ## Estados do servidor (meowcaller GroupCallParticipant.State) -> o que a lista mostra.
  let e = estado.toLowerAscii()
  if e == "connected": ceConectado
  elif "reject" in e or "declin" in e or "busy" in e: ceRecusou
  elif "timeout" in e or "miss" in e or "answer" in e: ceNaoAtendeu
  # "outgoing" -> "receipt" (tocando no aparelho) -> "invited": parou de tocar sem atender (logs de 13/12/2026).
  # Continua convidado no servidor: adicionar de novo faz tocar outra vez.
  elif e == "invited": ceNaoAtendeu
  elif "left" in e or "leave" in e or "terminat" in e or "end" in e or "removed" in e: ceSaiu
  else: ceLigando              # outgoing, ringing, invited, receipt...

proc chaveJid*(j: string): string =
  ## Forma única de um jid para comparar: sem aparelho (":n"), minúsculo e com "@c.us" como "@s.whatsapp.net".
  ## O convite sai com o número da agenda ("...@c.us") e a lista do servidor traz "...@s.whatsapp.net" ou o lid.
  let t = j.strip().toLowerAscii()
  if t.len == 0: return ""
  let arroba = t.rfind('@')
  var usuario = if arroba >= 0: t[0 ..< arroba] else: t
  var dominio = if arroba >= 0: t[arroba + 1 .. ^1] else: "s.whatsapp.net"
  let dois = usuario.find(':')
  if dois >= 0: usuario = usuario[0 ..< dois]
  if dominio == "c.us": dominio = "s.whatsapp.net"
  usuario & "@" & dominio

proc mesmoParticipante*(p: ParticipanteChamada, id, pn: string): bool =
  ## O convite local usa o telefone; a lista do servidor, o lid com o telefone ao lado.
  let (a, b) = (chaveJid(id), chaveJid(pn))
  let (pi, pp) = (chaveJid(p.id), chaveJid(p.pn))
  (a.len > 0 and (pi == a or pp == a)) or (b.len > 0 and (pi == b or pp == b))

proc acharParticipante*(v: seq[ParticipanteChamada], id: string; pn = ""): int =
  for i, p in v:
    if mesmoParticipante(p, id, pn): return i
  -1

proc marcarMao*(v: var seq[ParticipanteChamada], i: int, levantada: bool): bool =
  ## Levanta ou abaixa a mão de v[i]. Quem levanta vai para o fim da fila das mãos (ordem de chegada); quem
  ## abaixa sai dela e volta ao lugar de antes na lista. true = mudou.
  if i < 0 or i >= v.len or v[i].maoLevantada == levantada: return false
  v[i].maoLevantada = levantada
  if levantada:
    var maior = 0
    for p in v: maior = max(maior, p.ordemMao)
    v[i].ordemMao = maior + 1
  else: v[i].ordemMao = 0
  true

var
  perfisNaChamada: Table[string, string]   ## chaveJid -> nome que a pessoa definiu (informado pela DLL)
  aoNovoPerfil*: proc(chave, nome: string) {.nimcall.}   ## nome novo ou mudado: guardar no banco (janelachamada)

proc lembrarPerfil*(id, pn, perfil: string) =
  ## Guarda o nome que a pessoa definiu (perfil, ou o digitado por quem entra pelo navegador): a aba Ligações e
  ## o registro mostram o nome depois que a chamada acaba, e também depois de reabrir o programa.
  let p = perfil.strip()
  if p.len == 0: return
  for j in [id, pn]:
    let k = chaveJid(j)
    if k.len == 0 or perfisNaChamada.getOrDefault(k) == p: continue
    perfisNaChamada[k] = p
    if aoNovoPerfil != nil: aoNovoPerfil(k, p)

proc carregarPerfis*(pares: openArray[(string, string)]) =
  ## Os nomes guardados no banco (abertura da aba Ligações); não volta a gravá-los.
  for (k, nome) in pares:
    if k.len > 0 and nome.len > 0 and not perfisNaChamada.hasKey(k): perfisNaChamada[k] = nome

proc perfilConhecido*(id, pn: string): string =
  for j in [id, pn]:
    if j.len > 0: result = perfisNaChamada.getOrDefault(chaveJid(j))
    if result.len > 0: return

proc ordemExibicao*(v: openArray[ParticipanteChamada]): seq[int] =
  ## Índices de `v` na ordem da lista: mãos levantadas no topo, por ordem de chegada; depois os demais, na
  ## ordem de sempre da chamada.
  var maos: seq[tuple[ordem, i: int]]
  for i, p in v:
    if p.maoLevantada: maos.add (p.ordemMao, i)
  maos.sort()
  for m in maos: result.add m.i
  for i, p in v:
    if not p.maoLevantada: result.add i

proc aplicarListaParticipantes*(v: var seq[ParticipanteChamada], texto: string,
                                souEu: proc(id, pn: string): bool, agora = 0.0): seq[MudancaParticipante] =
  ## Junta a lista da DLL ("jid,pn,estado,mão,nome,convidado;...") à da janela e devolve o que mudou (para falar).
  ## Mão, nome e convidado são opcionais (DLL antiga manda só os três primeiros).
  ## Convidados locais só saem pela lista depois de aparecerem nela (ou pelo tempo, na janela).
  var vistos: seq[int]
  for item in texto.split(';'):
    let f = item.split(',')
    if f.len < 3 or f[0].len == 0: continue
    let (id, pn, classe) = (f[0], f[1], classeEstado(f[2]))
    let mao = f.len >= 4 and f[3] == "1"
    let perfil = if f.len >= 5: f[4].strip() else: ""
    let convidado = f.len >= 6 and f[5] == "1"
    lembrarPerfil(id, pn, perfil)
    if souEu != nil and souEu(id, pn): continue
    let i = acharParticipante(v, id, pn)
    case classe
    of ceLigando, ceConectado:
      let est = if classe == ceConectado: epConectado else: epLigando
      if i < 0:
        let novo = ParticipanteChamada(id: id, pn: pn, perfil: perfil, convidado: convidado, estado: est,
                                       entrouEm: (if est == epConectado: agora else: 0.0))
        v.add novo
        vistos.add v.high
        if mao: discard marcarMao(v, v.high, true)
        result.add MudancaParticipante(tipo: (if est == epConectado: mpEntrou else: mpEntrouLigando), p: novo)
      else:
        vistos.add i
        discard marcarMao(v, i, mao)
        v[i].local = false
        v[i].id = id
        if pn.len > 0: v[i].pn = pn
        if perfil.len > 0: v[i].perfil = perfil
        if convidado: v[i].convidado = true
        if est == epConectado and v[i].estado == epLigando:
          v[i].estado = epConectado
          v[i].entrouEm = agora
          result.add MudancaParticipante(tipo: mpAtendeu, p: v[i])
        elif est == epConectado and v[i].estado == epReconectando:
          v[i].estado = epConectado
          v[i].entrouEm = agora
          result.add MudancaParticipante(tipo: mpVoltou, p: v[i])
        elif est == epLigando and v[i].estado == epConectado and not v[i].local:
          # Já estava na chamada e deixou de estar conectada sem sair da lista: a conexão dela caiu e o
          # aparelho dela está voltando (padrão do WhatsApp: "Reconectando...", não "Ligando...").
          v[i].estado = epReconectando
          result.add MudancaParticipante(tipo: mpReconectando, p: v[i])
    of ceSaiu, ceRecusou, ceNaoAtendeu:
      if i < 0: continue
      # Quem estava na chamada e sai volta a "invited" no servidor (log de 15/12/2026): saiu, não "não atendeu".
      let tipo = if classe == ceRecusou: mpRecusou
                 elif v[i].estado in {epConectado, epReconectando}: mpSaiu
                 else: mpNaoAtendeu
      result.add MudancaParticipante(tipo: tipo, p: v[i])
      v.delete(i)
      for k in 0 ..< vistos.len:
        if vistos[k] > i: dec vistos[k]
  # Quem sumiu da lista (e não é convite local ainda não confirmado) saiu ou não atendeu.
  var i = v.high
  while i >= 0:
    if i notin vistos and not v[i].local:
      result.add MudancaParticipante(tipo: (if v[i].estado in {epConectado, epReconectando}: mpSaiu else: mpNaoAtendeu),
                                     p: v[i])
      v.delete(i)
    dec i

type PresencaChamada* = object
  ## Quem já estava conectado na última lista do servidor, para só anunciar quem entrou depois.
  iniciada: bool
  presentes: seq[ParticipanteChamada]

proc comecarPresenca*(pr: var PresencaChamada, peer: string) =
  ## Ligação 1:1 que vira grupo: a outra pessoa já estava; qualquer outra entrou agora.
  if pr.iniciada: return
  pr = PresencaChamada(iniciada: true, presentes: @[ParticipanteChamada(id: peer, estado: epConectado)])

proc entrouAgora*(pr: PresencaChamada, p: ParticipanteChamada): bool =
  ## Falso na primeira lista: quem está nela já estava na chamada quando você entrou.
  pr.iniciada and acharParticipante(pr.presentes, p.id, p.pn) < 0

proc atualizarPresenca*(pr: var PresencaChamada, v: openArray[ParticipanteChamada]) =
  pr.iniciada = true
  pr.presentes.setLen(0)
  for p in v:
    if p.estado in {epConectado, epReconectando}: pr.presentes.add p

proc deveAnunciar*(pr: PresencaChamada, m: MudancaParticipante, fase: Fase): bool =
  ## Quem já estava na chamada quando você entrou não é anunciado, nem quem entra enquanto ela só toca aqui.
  m.tipo != mpEntrou or (fase in {faseConectando, faseEmLigacao} and entrouAgora(pr, m.p))

proc rotuloParticipante*(nome: string, p: ParticipanteChamada, vendoVideo = false): string =
  if p.maoLevantada and p.estado == epConectado:
    # "João com a mão levantada, microfone ativado" / "..., silenciado".
    result = nome & t(" com a mão levantada, ", " with hand raised, ", " con la mano levantada, ") &
             (if p.mudo: t("silenciado", "muted", "silenciado") else: t("microfone ativado", "microphone on", "micrófono activado"))
    if vendoVideo: result.add t(", vendo vídeo", ", viewing video", ", viendo video")
    return
  result = nome & " — " & (case p.estado
                           of epLigando: t("Ligando...", "Calling...", "Llamando...")
                           of epReconectando: TEXTO_RECONECTANDO
                           of epConectado: (if p.mudo: t("Silenciado", "Muted", "Silenciado") else: t("Microfone ativado", "Microphone on", "Micrófono activado")))
  if vendoVideo and p.estado == epConectado:
    result.add t(", vendo vídeo", ", viewing video", ", viendo video")

proc rotuloVerVideoDe*(nome: string): string =
  t("Ver vídeo de ", "View video of ", "Ver video de ") & nome

proc textoVerVideoDe*(nome: string): string =
  t("Ver vídeo de ", "View video of ", "Ver video de ") & nome & "."

proc textoAvisoCodec*(codec: string): string =
  let c = codec.strip()
  if c.len > 0:
    t("Aviso: o servidor negociou o codec de áudio ", "Warning: the server negotiated the audio codec ", "Aviso: el servidor negoció el códec de audio ") & c &
      t(" em vez de MLow. O áudio desta ligação pode não funcionar.", " instead of MLow. Audio in this call may not work.", " en lugar de MLow. El audio de esta llamada puede no funcionar.")
  else:
    t("Aviso: o servidor negociou um codec de áudio incompatível com MLow. O áudio desta ligação pode não funcionar.", "Warning: the server negotiated an audio codec that isn't compatible with MLow. Audio in this call may not work.", "Aviso: el servidor negoció un códec de audio incompatible con MLow. El audio de esta llamada puede no funcionar.")

proc textoMudancaParticipante*(nome: string, t: TipoMudanca): string =
  ## "" = nada a falar (quem entrou ligando foi convidado agora). Para mpEntrou, ver também entrouAgora.
  case t
  of mpEntrouLigando: ""
  of mpEntrou, mpAtendeu: nome & i18n.t(" entrou na ligação.", " joined the call.", " entró en la llamada.")
  of mpSaiu: nome & i18n.t(" saiu da ligação.", " left the call.", " salió de la llamada.")
  of mpRecusou: nome & i18n.t(" recusou a ligação.", " declined the call.", " rechazó la llamada.")
  of mpNaoAtendeu: nome & i18n.t(" não atendeu.", " did not answer.", " no contestó.")
  of mpReconectando: nome & i18n.t(" está reconectando.", " is reconnecting.", " se está reconectando.")
  of mpVoltou: nome & i18n.t(" voltou à ligação.", " is back in the call.", " volvió a la llamada.")

proc textoFalhaAdicionar*(nome, erro: string): string =
  ## Fala da falha ao convidar. `erro` vem da DLL (CallAddParticipant); quem não atendeu antes já recebe o toque
  ## de novo na própria DLL, então sobra "já está na ligação" e as falhas de rede ou de conta.
  if "already connected" in erro: nome & t(" já está na ligação.", " is already in the call.", " ya está en la llamada.")
  elif "no lid" in erro.toLowerAscii() or "not on whatsapp" in erro.toLowerAscii() or
       "unreachable" in erro.toLowerAscii():
    nome & t(" não usa o WhatsApp ou não pôde ser alcançado.", " doesn't use WhatsApp or couldn't be reached.", " no usa WhatsApp o no se pudo contactar.")
  elif "call is full" in erro: t("A ligação já está no limite de ", "The call is already at the limit of ", "La llamada ya está en el límite de ") & $LIMITE_CHAMADA_GRUPO & t(" pessoas.", " people.", " personas.")
  else: t("Não foi possível adicionar ", "Couldn't add ", "No se pudo añadir a ") & nome & t(" à ligação.", " to the call.", " a la llamada.")

proc anuncioEspera*(c: Chamada, t: TipoMudanca): bool =
  ## Entradas e saídas antes de "em ligação" esperam a fala "Você entrou..." / "Fulano atendeu.", que interrompe
  ## o leitor de tela e as cortaria. Na ligação feita, recusa e falta de resposta são ditas na hora.
  if c.fase == faseEmLigacao: return false
  if c.direcao == dirEntrada or c.reentrada: return c.fase == faseConectando
  t in {mpEntrou, mpAtendeu, mpSaiu}

proc deveFalarMudo*(p: ParticipanteChamada, conectouEm, mudouEm, agora: float): bool =
  ## Só quem já estava na ligação e trocou o microfone. Logo depois de alguém entrar ou sair (`mudouEm`), ou de você
  ## conectar (`conectouEm`), os aparelhos mandam o estado em que já estavam: a lista mostra, mas não é troca.
  p.estado == epConectado and conectouEm > 0 and agora - max(p.entrouEm, max(conectouEm, mudouEm)) >= ESPERA_MUDO_SEG

# ---- Administrador da chamada: silenciar e remover alguém (como no WhatsApp) ----
proc rotuloSilenciar*(nome: string): string = t("Silenciar ", "Mute ", "Silenciar a ") & nome
proc rotuloRemover*(nome: string): string = t("Remover ", "Remove ", "Quitar a ") & nome

proc perguntaRemover*(nome: string): string =
  t("Remover " & nome & " da chamada?", "Remove " & nome & " from the call?", "¿Quitar a " & nome & " de la llamada?")

proc textoModeracaoEnviada*(acao, nome: string): string =
  ## Logo depois de escolher no menu; a confirmação do servidor vem depois.
  if acao == "remove": t("Removendo ", "Removing ", "Quitando a ") & nome & "."
  else: t("Pedido para silenciar ", "Asked to mute ", "Se pidió silenciar a ") & nome & "."

proc textoModeracaoFalhou*(acao, nome: string): string =
  ## Recusa do servidor (só o administrador da chamada pode) ou falha ao enviar. Sem nome: genérico.
  let quem = if nome.len > 0: " " & nome else: ""
  if acao == "remove":
    t("Não foi possível remover" & quem & ". Só o administrador da chamada pode remover.",
      "Couldn't remove" & quem & ". Only the call admin can remove people.",
      "No se pudo quitar" & (if nome.len > 0: " a " & nome else: "") & ". Solo el administrador de la llamada puede quitar.")
  else:
    t("Não foi possível silenciar" & quem & ".", "Couldn't mute" & quem & ".",
      "No se pudo silenciar" & (if nome.len > 0: " a " & nome else: "") & ".")

proc textoRemovidoDaChamada*(nome: string): string =
  nome & t(" foi removido da chamada.", " was removed from the call.", " fue quitado de la llamada.")

proc textoMudoParticipante*(nome: string, mudo: bool): string =
  if mudo: nome & t(" silenciado.", " muted.", " silenciado.") else: nome & t(" ativou o microfone.", " turned the microphone on.", " activó el micrófono.")

# ==============================================================================
# Mão levantada (Alt+H) e chamada por link: sala de espera ("Aguardando aprovação")
# ==============================================================================
const
  ROTULO_ATALHO_MAO* = "Alt H"                 ## na janela da ligação: levantar / abaixar a mão
  ROTULO_ATALHO_APROVAR* = "Control A"         ## na lista "Aguardando aprovação": aprova quem está selecionado
  ROTULO_ATALHO_APROVAR_TODOS* = "Control Shift A"
  ROTULO_ATALHO_RECUSAR_ENTRADA* = "Control R"   ## na lista "Aguardando aprovação": recusa quem está selecionado (ou Delete)

template ROTULO_AGUARDANDO*: string =
  t("Aguardando aprovação", "Waiting for approval", "Esperando aprobación")

proc textoMao*(nome: string, levantou: bool): string =
  if levantou: nome & t(" levantou a mão.", " raised their hand.", " levantó la mano.")
  else: nome & t(" abaixou a mão.", " lowered their hand.", " bajó la mano.")

proc rotuloBotaoMao*(levantada: bool): string =
  ## Botão da janela da chamada (antes de Encerrar): o que ele vai fazer.
  if levantada: t("Abaixar a mão", "Lower hand", "Bajar la mano")
  else: t("Levantar a mão", "Raise hand", "Levantar la mano")

proc textoMinhaMao*(levantada: bool): string =
  if levantada: t("Você levantou a mão.", "You raised your hand.", "Levantaste la mano.")
  else: t("Você abaixou a mão.", "You lowered your hand.", "Bajaste la mano.")

type PessoaEspera* = object
  id*, pn*: string     ## jid (lid) e telefone de quem pediu para entrar
  perfil*: string      ## nome que a pessoa definiu (quem vem pelo navegador digita um nome)

proc saiuDaEspera(estado: string): bool =
  ## Estados do servidor (meowcaller WaitingRoomUser.State) de quem já não espera: entrou, foi recusado ou saiu.
  let e = estado.toLowerAscii()
  ## Log de 19/12: depois de recusar, o servidor manda "waiting_room_terminated".
  for p in ["admit", "approv", "accept", "connected", "den", "reject", "declin", "left", "leave", "remov", "cancel",
            "terminat", "expir", "timeout"]:
    if p in e: return true

proc lerSalaEspera*(texto: string, admin, euNaEspera: var bool): seq[PessoaEspera] =
  ## Evento "waiting" da DLL: "admin,espera;jid,pn,estado,nome;..." (nome opcional). `euNaEspera` = você aguarda o criador aprovar
  ## (DLL antiga manda só "admin": fica false). Só quem ainda aguarda, sem repetir a mesma pessoa.
  let partes = texto.split(';')
  let flags = if partes.len > 0: partes[0].split(',') else: @[]
  admin = flags.len > 0 and flags[0] == "1"
  euNaEspera = flags.len > 1 and flags[1] == "1"
  for item in partes[1 .. ^1]:
    let f = item.split(',')
    if f.len < 3 or f[0].len == 0 or saiuDaEspera(f[2]): continue
    var repetido = false
    for p in result:
      if chaveJid(p.id) == chaveJid(f[0]): repetido = true
    let perfil = if f.len > 3: f[3].strip() else: ""
    lembrarPerfil(f[0], f[1], perfil)
    if not repetido: result.add PessoaEspera(id: f[0], pn: f[1], perfil: perfil)

proc lerSalaEspera*(texto: string, admin: var bool): seq[PessoaEspera] =
  var euNaEspera = false
  lerSalaEspera(texto, admin, euNaEspera)

proc nomePeloPerfil*(perfil, pn: string): string =
  ## Quem não está salvo, como o WhatsApp mostra: "~Ana +55 11 99999-9999"; sem telefone (lid, ou convidado
  ## do navegador, que não tem conta), só "~Ana". Vazio = sem nome definido.
  let fone = if pn.len > 0 and not pn.endsWith("@lid"): pn.split('@')[0] else: ""
  remetenteGrupo(identidade("", perfil, fone))

template TEXTO_AGUARDANDO_HOST*: string =
  t("Aguardando o criador da chamada aprovar sua entrada.", "Waiting for the call creator to let you in.",
    "Esperando que el creador de la llamada apruebe tu entrada.")

template TEXTO_ENTRADA_APROVADA*: string =
  t("Sua entrada foi aprovada. Entrando na chamada.", "You were let in. Joining the call.", "Tu entrada fue aprobada. Entrando en la llamada.")

template TEXTO_ENTRADA_NAO_APROVADA*: string =
  t("Sua entrada não foi aprovada, ou a chamada terminou.", "You weren't let in, or the call ended.",
    "Tu entrada no fue aprobada, o la llamada terminó.")

proc novasNaEspera*(antes, agora: openArray[PessoaEspera]): seq[PessoaEspera] =
  ## Quem chegou à sala de espera desde a última lista (para o som e a fala).
  for p in agora:
    var ja = false
    for a in antes:
      if chaveJid(a.id) == chaveJid(p.id): ja = true
    if not ja: result.add p

proc textoPedidosEntrada*(novos: openArray[string], total: int): string =
  ## Uma pessoa nova: "João pediu para entrar na chamada."; várias juntas: "3 pessoas aguardando aprovação."
  if novos.len == 0: ""
  elif novos.len == 1 and total <= 1: novos[0] & t(" pediu para entrar na chamada.", " asked to join the call.", " pidió entrar en la llamada.")
  elif novos.len == 1: novos[0] & t(" pediu para entrar na chamada. ", " asked to join the call. ", " pidió entrar en la llamada. ") &
                         $total & t(" pessoas aguardando aprovação.", " people waiting for approval.", " personas esperando aprobación.")
  else: $total & t(" pessoas aguardando aprovação.", " people waiting for approval.", " personas esperando aprobación.")

proc textoAprovacao*(nome: string, aprovou: bool): string =
  if aprovou: nome & t(" aprovado para entrar.", " approved to join.", " aprobado para entrar.")
  else: nome & t(" recusado.", " declined.", " rechazado.")

proc textoAprovouTodos*(aprovados, ficaram: int): string =
  ## Ctrl+Shift+A: aprova quantos couberem na chamada.
  result = (if aprovados == 1: t("1 pessoa aprovada.", "1 person approved.", "1 persona aprobada.")
            else: $aprovados & t(" pessoas aprovadas.", " people approved.", " personas aprobadas."))
  if ficaram > 0:
    result.add t(" A chamada está cheia: ", " The call is full: ", " La llamada está llena: ") & $ficaram &
               (if ficaram == 1: t(" continua aguardando.", " is still waiting.", " sigue esperando.")
                else: t(" continuam aguardando.", " are still waiting.", " siguen esperando."))

template TEXTO_CHAMADA_CHEIA*: string =
  t("A chamada está cheia. Ninguém mais pode entrar agora.", "The call is full. No one else can join right now.", "La llamada está llena. Nadie más puede entrar ahora.")

proc listarNomes*(nomes: openArray[string]): string =
  ## "Ana", "Ana e Bia", "Ana, Bia e Caio".
  for i, n in nomes:
    if i > 0: result.add(if i == nomes.high: t(" e ", " and ", " y ") else: ", ")
    result.add n

proc nomesCurtos*(pessoas: openArray[tuple[nome: string, salvo: bool]]): seq[string] =
  ## Para as linhas da aba Ligações: primeiro os contatos salvos, pelo primeiro nome, depois os não salvos. O nome
  ## fica inteiro quando o primeiro se repete ou é curto demais para identificar ("Tia Ana", "Dr. Caio").
  proc primeiro(nome: string): string = strutils.splitWhitespace(nome)[0]
  var salvos, outros: seq[string]
  for p in pessoas:
    if p.nome.strip().len == 0: continue
    if p.salvo: salvos.add p.nome.strip() else: outros.add p.nome.strip()
  for i, nome in salvos:
    let curto = primeiro(nome)
    var serve = curto.runeLen > 3
    for k, outro in salvos:
      if k != i and cmpIgnoreCase(primeiro(outro), curto) == 0: serve = false
    result.add(if serve: curto else: nome)
  result.add outros

proc resumirNomes*(nomes: openArray[string]): string =
  ## Linha da aba Ligações: "Ana", "Ana e Bia" ou, de três em diante, "Ana, Bia e +3".
  if nomes.len <= 2: listarNomes(nomes)
  else: nomes[0] & ", " & nomes[1] & t(" e +", " and +", " y +") & $(nomes.len - 2)

proc tituloChamadaGrupo*(nomes: openArray[string]): string =
  ## "Ligação em grupo com Ana", "... com Ana e Bia", "... com Ana, Bia e Caio".
  t("Ligação em grupo com ", "Group call with ", "Llamada grupal con ") & listarNomes(nomes)

# ==============================================================================
# Som do PC na ligação (somdopc.nim + litezapp_somdopc.go na DLL)
# Limite do protocolo: a ligação envia MLow (codec de voz da Meta), 16 kHz mono, quadros de 60 ms. O som do PC é
# misturado ao microfone nesse formato: música chega com qualidade de ligação, sem ajuste de bitrate possível.
# ==============================================================================
const
  BUILD_MINIMO_SOM_PC_SEPARADO* = 20348   ## loopback por processo do WASAPI (Windows 11)

template ROTULO_SOM_PC_LIGAR*: string =
  t("Compartilhar som do PC", "Share PC sound", "Compartir el sonido del PC")
template ROTULO_SOM_PC_PARAR*: string =
  t("Parar som do PC", "Stop PC sound", "Detener el sonido del PC")
template TITULO_SELETOR_SOM_PC*: string =
  t("Compartilhar som do PC", "Share PC sound", "Compartir el sonido del PC")
template ROTULO_LISTA_SOM_PC*: string =
  t("Escolha o som que a outra pessoa vai ouvir", "Choose the sound the other person will hear", "Elige el sonido que oirá la otra persona")
template TEXTO_SOM_PC_PARADO*: string =
  t("Som do PC parado.", "PC sound stopped.", "Sonido del PC detenido.")
template TEXTO_SOM_PC_PAROU*: string =
  t("O som do PC parou de ser compartilhado.", "PC sound is no longer being shared.", "El sonido del PC dejó de compartirse.")
template TEXTO_SOM_PC_FALHOU*: string =
  t("Não foi possível capturar o som do PC.", "Couldn't capture the PC sound.", "No se pudo capturar el sonido del PC.")
template TEXTO_SOM_PC_SEM_AUDIO*: string =
  t("A ligação ainda não está com o áudio aberto. Tente de novo em instantes.", "The call audio isn't open yet. Try again in a moment.", "El audio de la llamada aún no está abierto. Inténtalo de nuevo en unos instantes.")
template TEXTO_SOM_PC_GERAL*: string =
  t("Este Windows não separa o som por aplicativo: vai todo o som do PC, inclusive o desta ligação, e o outro lado pode ouvir o eco da própria voz.", "This Windows can't separate sound by app: all PC sound is sent, including this call, and the other side may hear an echo of their own voice.", "Este Windows no separa el sonido por aplicación: se envía todo el sonido del PC, incluido el de esta llamada, y la otra parte puede oír el eco de su propia voz.")

type
  FonteSomPc* = object
    pid*: uint32       ## 0 = todo o som do PC, exceto esta chamada
    tocando*: bool     ## tem sessão de áudio ativa agora
    titulo*, exe*: string

proc rotuloSomPc*(ativo: bool): string =
  if ativo: ROTULO_SOM_PC_PARAR else: ROTULO_SOM_PC_LIGAR

proc nomeFonteSomPc*(f: FonteSomPc): string =
  ## Nome curto para a fala: o título da janela ou, sem ele, o executável sem ".exe".
  if f.pid == 0: t("todo o som do PC", "all PC sound", "todo el sonido del PC")
  elif f.titulo.len > 0: f.titulo
  elif f.exe.toLowerAscii.endsWith(".exe"): f.exe[0 ..< f.exe.len - 4]
  else: f.exe

proc rotuloFonteSomPc*(f: FonteSomPc, separado, leitorDeTela: bool): string =
  ## Linha da lista do seletor. `separado` = o Windows captura por aplicativo (sem isso só existe "todo o som").
  if f.pid == 0:
    if not separado: return t("Todo o som do PC, inclusive esta ligação (este Windows não separa por aplicativo)", "All PC sound, including this call (this Windows can't separate by app)", "Todo el sonido del PC, incluida esta llamada (este Windows no separa por aplicación)")
    return t("Todo o som do PC, exceto esta ligação", "All PC sound, except this call", "Todo el sonido del PC, excepto esta llamada") & (if leitorDeTela: t(", inclusive a voz do leitor de tela", ", including the screen reader voice", ", incluida la voz del lector de pantalla") else: "")
  result = if f.titulo.len > 0 and f.exe.len > 0: f.titulo & ", " & f.exe
           elif f.titulo.len > 0: f.titulo
           else: f.exe
  if f.tocando: result.add t(", tocando som", ", playing sound", ", reproduciendo sonido")

proc ordenarFontesSomPc*(v: var seq[FonteSomPc]) =
  ## Quem está tocando primeiro; depois pelo nome, sem diferenciar maiúsculas.
  v.sort(proc(a, b: FonteSomPc): int =
    result = cmp(ord(b.tocando), ord(a.tocando))
    if result == 0: result = cmpIgnoreCase(nomeFonteSomPc(a), nomeFonteSomPc(b)))

proc textoSomPcIniciado*(f: FonteSomPc, geral: bool): string =
  ## Fala ao começar. `geral` = o Windows não separou por aplicativo (foi todo o som, com a chamada).
  if geral: return t("Compartilhando o som do PC. ", "Sharing PC sound. ", "Compartiendo el sonido del PC. ") & TEXTO_SOM_PC_GERAL
  if f.pid == 0: t("Compartilhando todo o som do PC.", "Sharing all PC sound.", "Compartiendo todo el sonido del PC.") else: t("Compartilhando o som de ", "Sharing the sound of ", "Compartiendo el sonido de ") & nomeFonteSomPc(f) & "."

proc textoSomPcFonteFechou*(f: FonteSomPc): string =
  nomeFonteSomPc(f) & t(" foi fechado. ", " was closed. ", " se cerró. ") & TEXTO_SOM_PC_PAROU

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
  of "group":
    ev.acao = aeParticipantes
    ev.texto = n.detalhe
    result.add ev
  of "reconnect":
    # Padrão do WhatsApp: a ligação não acaba na queda; mostra "Reconectando..." enquanto a DLL refaz a conexão.
    ev.acao = aeReconexao
    ev.conectou = n.detalhe != "1"
    result.add ev
  of "pmute":
    ev.acao = aeMudoParticipante
    ev.peer = n.peer
    ev.mudo = n.mudo
    result.add ev
  of "video_peer":
    ev.acao = aeVideoParticipante
    ev.peer = n.peer
    ev.video = true
    ev.camera = true
    result.add ev
  of "waiting":
    ev.acao = aeSalaEspera
    ev.texto = n.detalhe
    result.add ev
  of "hand":
    ev.acao = aeMao
    ev.peer = n.peer
    ev.texto = n.detalhe
    result.add ev
  of "moderation_ok", "moderation_failed":
    ev.acao = aeModeracao
    ev.peer = n.peer
    ev.texto = n.detalhe
    ev.conectou = n.nome == "moderation_ok"
    result.add ev
  of "limit":
    ev.acao = aeLimite
    ev.texto = n.detalhe
    result.add ev
  of "codec_warn":
    ev.acao = aeAvisoCodec
    ev.texto = textoAvisoCodec(n.detalhe)
    result.add ev
  of "ended":
    ev.acao = aeFim
    ev.conectou = c.conectouEm > 0.0
    ev.duracaoSeg = if ev.conectou: int(agora - c.conectouEm) else: 0
    ev.resultado = resultadoDoMotivo(n.detalhe)
    result.add ev
  else: discard

# ------------------------------------------------------------------------------------------------
# Chamada em grupo em andamento da qual você saiu (ou que não atendeu): "Ligação ativa" na aba Ligações
# ------------------------------------------------------------------------------------------------
type
  ChamadaAtiva* = object
    ## Evento "joinable" da DLL: a chamada continua com outras pessoas e dá para entrar de novo (CallJoin).
    id*, criador*: string
    video*: bool
    lista*: string   ## quem segue nela, no formato da DLL: "jid,pn,estado;..."

template TEXTO_LIGACAO_TERMINOU*: string =
  t("Essa ligação já terminou.", "That call has already ended.", "Esa llamada ya terminó.")

proc aplicarEventoChamadaAtiva*(v: var seq[ChamadaAtiva], n: EventoNeonizeCh): bool =
  ## "joinable" põe (ou atualiza) a chamada; "joinable_end" tira (acabou ou você entrou de novo).
  ## true = a lista mudou (a aba Ligações precisa ser redesenhada).
  if n.id.len == 0: return false
  var i = -1
  for k, a in v:
    if a.id == n.id:
      i = k
      break
  case n.nome
  of "joinable":
    let nova = ChamadaAtiva(id: n.id, criador: n.peer, video: n.video, lista: n.detalhe)
    if i < 0:
      v.insert(nova, 0)                       # a mais recente no topo
      return true
    if v[i] == nova: return false
    v[i] = nova
    return true
  of "joinable_end":
    if i < 0: return false
    v.delete(i)
    return true
  else: false

proc pessoasDaChamadaAtiva*(lista: string): seq[tuple[id, pn: string]] =
  ## Quem está conectado na chamada (a lista da DLL já vem sem você), sem repetir a mesma pessoa.
  for item in lista.split(';'):
    let f = item.split(',')
    if f.len < 3 or f[0].len == 0: continue
    if f.len >= 5: lembrarPerfil(f[0], f[1], f[4])   # o nome serve também a quem esperava ou saiu
    if classeEstado(f[2]) != ceConectado: continue
    var repetido = false
    for p in result:
      if chaveJid(p.id) == chaveJid(f[0]) or (f[1].len > 0 and chaveJid(p.pn) == chaveJid(f[1])):
        repetido = true
    if not repetido: result.add((f[0], f[1]))

proc textoFalhaEntrar*(erro: string): string =
  if "no longer active" in erro or "not joinable" in erro: TEXTO_LIGACAO_TERMINOU
  elif "already in this call" in erro: t("Você já está nessa ligação.", "You're already in this call.", "Ya estás en esa llamada.")
  else: t("Não foi possível entrar na ligação.", "Couldn't join the call.", "No se pudo entrar en la llamada.")
