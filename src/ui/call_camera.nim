## Camera of the call. A video call without a camera on this computer becomes a voice call, or is answered
## only receiving the video.

import winim/lean
import acessibilidade, call_screen, call_state, chamadas, i18n, registro, somdopc, videochamada, wppapi

proc videoSupport(m: MomentoVideo): RecursoVideo =
  ## DLL com vídeo e câmera presente? O motivo de não poder vai para o log.
  result = avaliarVideo(videoDisponivel(), existeCamera)
  if result != rvdOk: escreverLog("LIGACAO video: " & $result & " (" & $m & ")")

proc noVideoReason*(m: MomentoVideo): string = textoSemVideo(videoSupport(m), m)

proc requestCamera(ligar: bool) =
  if call.id.len > 0:
    enviarComando(CMD_CHAMADA_CAMERA, call.id & SEP_CH & (if ligar: "1" else: "0") & SEP_CH & (if call.video: "1" else: "0"))

proc turnCameraOn*(avisarRede: bool): bool =
  ## Abre a câmera e começa a enviar. avisarRede = false só na chamada de vídeo feita (a oferta já é de vídeo).
  if not ligarCamera(call.id): return false
  call.camera = true
  if avisarRede: requestCamera(true)
  updateScreen()
  true

proc turnCameraOff*(falarResultado: bool) =
  desligarCamera()
  wantsCamera = false
  cameraStartedByApp = false
  if call.camera:
    call.camera = false
    requestCamera(false)
  updateScreen()
  if falarResultado and GetFocus() != cameraButton: falar(textoCamera(false))

proc toggleCamera*() =
  ## Control E e o botão da câmera.
  if not podeCamera(call):
    if call.ativa and grupoSoDeVoz(call): falar(TEXTO_CAMERA_GRUPO_VOZ)
    elif call.ativa: falar(t("Atenda a ligação para usar a câmera.", "Answer the call to use the camera.", "Contesta la llamada para usar la cámara."))
    return
  if call.camera or wantsCamera:
    turnCameraOff(true)
    return
  let aviso = noVideoReason(mvAlternar)
  if aviso.len > 0:
    falar(aviso)
    return
  cameraStartedByApp = false
  if call.id.len == 0:
    wantsCamera = true
    updateScreen()
    if GetFocus() != cameraButton: falar(textoCamera(true))
  elif not turnCameraOn(true):
    falar(TEXTO_CAMERA_FALHOU)

proc onCameraStopped*(codigo, geracaoMsg: int) =
  ## A thread da câmera terminou sem ser pedida: câmera ocupada, desconectada ou sem codificador.
  if geracaoMsg != geracaoCamera() or not cameraLigada(): return
  let automatica = cameraStartedByApp
  escreverLog("LIGACAO video: câmera parou, código " & $codigo)
  turnCameraOff(false)
  falar(textoFalhaCamera(automatica, call.direcao, codigo == CAM_SEM_CAMERA))

proc startConnectedVideo*(): string =
  ## Chamada de vídeo conectada: o outro lado começa com a câmera ligada; a sua segue cameraAoConectar.
  ## Devolve o aviso a falar depois do "em ligação" (vazio = nada).
  if videoStarted or not call.video: return ""
  videoStarted = true
  call.cameraOutro = true
  case cameraAoConectar(call.video, call.camera, call.direcao, proc(): RecursoVideo = videoSupport(mvAtender))
  of ccNada: ""
  of ccLigar:
    if turnCameraOn(true):
      cameraStartedByApp = true
      ""
    else:
      requestCamera(false)
      TEXTO_SEM_CAMERA_ATENDER
  of ccSoReceber:
    requestCamera(false)
    TEXTO_SEM_CAMERA_ATENDER

proc alternarCameraLigacao*() =
  ## Control E na conversa e na janela da ligação.
  toggleCamera()
