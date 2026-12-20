## Texts spoken and shown during a call, including camera and microphone.

import std/strutils
import i18n, call_model, shortcut_names, shortcut_rules

# Textos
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

type
  CameraAoConectar* = enum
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
  elif pedido and spokenKeys(saCamera).len > 0: nome & t(" ligou a câmera. Para ligar a sua, ", " turned the camera on. To turn yours on, ", " activó la cámara. Para activar la tuya, ") & spokenKeys(saCamera) & "."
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
