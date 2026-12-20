## Player of Statuses. Voice and audio are played by audio.nim and the network is reached through the callbacks.
## Downloads, video and drawing are in status_download.nim, status_video.nim and status_drawing.nim.

import winim/lean
import std/[os, strutils]
import acessibilidade, audio, i18n, registro, status_download, status_drawing, status_media,
  status_player_state, status_video, winutil

export pastaCacheStatus, ehStatusDeAudioTipo, ehStatusDeVideoTipo, ehStatusGifTipo, ehStatusDeImagemTipo,
  rotuloTipoStatus, textoSeguroExibicao, textoCaixaStatusAtual, textoLeituraAtual, mpvDefinirVolume,
  cancelarDownloadsStatus, agendarPrefetchStatus, ModoCanvasStatus, ItemPlayerStatus, CallbackBaixarMidia,
  CallbackMarcarVisto, CallbackFimMidia, hwndCanvas, WM_STATUS_PRONTO

var
  fileInUse = ""
  markedAsViewed = false
  speechPrefix = ""
  speakInterrupting = true
  cbMarcarVisto*: CallbackMarcarVisto
  cbFimMidia*: CallbackFimMidia
  cbEstadoMudou*: CallbackFimMidia

proc notifyWinEvent(event: DWORD, hwnd: HWND, idObject, idChild: int32)
  {.stdcall, dynlib: "user32", importc: "NotifyWinEvent".}

proc readerSeesCanvas(): bool =
  hwndCanvas != 0 and (leitorDeTelaAtivo() or nvdaAtivo())

proc setAccessibleName(desc: string, emitirEvento: bool = false) =
  if hwndCanvas == 0: return
  setWinText(hwndCanvas, desc)
  if emitirEvento:
    notifyWinEvent(DWORD(0x800C), hwndCanvas, -4'i32, 0'i32)

proc pararMidiaStatus*() =
  cancelarDownloadsStatus()
  stopVideo(true)
  pararReproducao()
  releasePicture()
  fileInUse = ""

proc limparCacheStatus*() =
  ## Deletes the cached files on closing, except one still in use.
  let pasta = pastaCacheStatus()
  if not dirExists(pasta): return
  let emUsoNorm = if fileInUse.len > 0: fileInUse.toLowerAscii() else: ""
  try:
    for arq in walkFiles(pasta / "*"):
      if emUsoNorm.len > 0 and arq.toLowerAscii() == emUsoNorm: continue
      try: removeFile(arq)
      except CatchableError: discard
  except CatchableError: discard

proc encerrarStatusPlayer*() =
  ## The program is closing: ends libmpv, the download thread and the cache.
  pararMidiaStatus()
  destroyVideo()
  stopDownloadWorker()
  limparCacheStatus()

proc atualizarReacaoItemAtualPlayer*(statusId, emoji: string) =
  if statusId.len == 0 or currentItem.messageId != statusId: return
  currentItem.reacaoMinha = emoji
  if currentMode in {mcsTexto, mcsImagem, mcsAudio, mcsVideo, mcsCarregando} and
     hwndCanvas != 0 and GetFocus() != hwndCanvas:
    setAccessibleName(textoLeituraAtual(), emitirEvento = false)
  if hwndCanvas != 0: discard InvalidateRect(hwndCanvas, nil, FALSE)

proc atualizarCurtidasItemAtualPlayer*(statusId: string, curtidasCount: int) =
  if statusId.len == 0 or currentItem.messageId != statusId: return
  currentItem.curtidasCount = max(0, curtidasCount)
  if currentMode in {mcsTexto, mcsImagem, mcsAudio, mcsVideo, mcsCarregando} and
     hwndCanvas != 0 and GetFocus() != hwndCanvas:
    setAccessibleName(textoLeituraAtual(), emitirEvento = false)
  if hwndCanvas != 0: discard InvalidateRect(hwndCanvas, nil, FALSE)

proc repetirLeituraStatus*() =
  case currentMode
  of mcsVazio: falar(t("Nenhum status em reprodução.", "No status playing.", "Ningún estado en reproducción."))
  of mcsResumo:
    if summaryText.len > 0: falar(summaryText)
    else: falar(t("Selecione um contato na lista de status.", "Select a contact in the status list.", "Selecciona un contacto en la lista de estados."))
  of mcsCarregando:
    falar(textoLeituraAtual() & t(". Carregando.", ". Loading.", ". Cargando."))
  of mcsErro:
    falar(if errorText.len > 0: errorText else: t("Erro ao abrir status.", "Error opening status.", "Error al abrir el estado."))
  else:
    falar(textoLeituraAtual())

proc playerTemMidiaTemporal*(): bool =
  currentMode in {mcsVideo, mcsAudio}

proc playerStatusPausado*(): bool =
  case currentMode
  of mcsVideo: isVideoPaused()
  of mcsAudio: pausado
  else: false

proc playerPodePausar*(): bool =
  currentMode in {mcsVideo, mcsAudio}

proc definirPausaPlayerStatus*(pausar: bool, anunciar: bool = false): bool =
  ## Speaks the new state only when asked to.
  case currentMode
  of mcsAudio:
    if pausar and not pausado:
      if not pausarReproducao(): return false
    elif not pausar and pausado:
      if not retomarReproducao(): return false
    if anunciar: falar(if pausado: t("Pausado.", "Paused.", "Pausado.") else: t("Retomado.", "Resumed.", "Reanudado."))
    return true
  of mcsVideo:
    if setVideoPaused(pausar):
      if anunciar: falar(if pausar: t("Pausado.", "Paused.", "Pausado.") else: t("Retomado.", "Resumed.", "Reanudado."))
      return true
  else: discard
  false

proc alternarPausaPlayerStatus*(): bool =
  definirPausaPlayerStatus(not playerStatusPausado(), anunciar = true)

proc buscarPlayerStatus*(deltaSeg: float): bool =
  case currentMode
  of mcsAudio:
    if tocando:
      discard buscarRelativo(deltaSeg)
      falar(textoPosicaoAudio(), false)
      return true
  of mcsVideo:
    if seekVideo(deltaSeg):
      falar(if deltaSeg >= 0: t("Avançou ", "Skipped forward ", "Avanzaste ") & $int(deltaSeg) & t(" segundos.", " seconds.", " segundos.")
            else: t("Voltou ", "Went back ", "Retrocediste ") & $int(-deltaSeg) & t(" segundos.", " seconds.", " segundos."), false)
      return true
  else: discard
  false

proc exibirResumoStatus*(texto: string) =
  pararMidiaStatus()
  currentMode = mcsResumo
  summaryText = texto
  errorText = ""
  setAccessibleName(texto)
  if hwndCanvas != 0: discard InvalidateRect(hwndCanvas, nil, FALSE)
  if cbEstadoMudou != nil: cbEstadoMudou()

proc markViewed(it: ItemPlayerStatus) =
  if markedAsViewed: return
  markedAsViewed = true
  if cbMarcarVisto != nil: cbMarcarVisto(it.chatId, it.messageId)

proc presentStatus(comCarregando, garantirFoco, interromperSeFalar: bool) =
  let pref = speechPrefix
  speechPrefix = ""
  var nome = pref & textoLeituraAtual()
  if comCarregando: nome &= t(". Carregando.", ". Loading.", ". Cargando.")
  let precisouFocar = garantirFoco and hwndCanvas != 0 and GetFocus() != hwndCanvas
  if precisouFocar:
    # The text is set before the focus, so the screen reader says focus and content only once.
    setAccessibleName(nome, emitirEvento = false)
    discard SetFocus(hwndCanvas)
    if hwndCanvas != 0: discard InvalidateRect(hwndCanvas, nil, FALSE)
    if not readerSeesCanvas():
      falar(nome, interromperSeFalar)
  elif hwndCanvas != 0 and GetFocus() == hwndCanvas:
    let jaIgual = getWinText(hwndCanvas) == nome
    setAccessibleName(nome, emitirEvento = false)
    if hwndCanvas != 0: discard InvalidateRect(hwndCanvas, nil, FALSE)
    if not readerSeesCanvas() or jaIgual:
      falar(nome, true)
  else:
    setAccessibleName(nome, emitirEvento = false)
    if hwndCanvas != 0: discard InvalidateRect(hwndCanvas, nil, FALSE)
    falar(nome, true)

proc playerAguardandoConexao*(): bool =
  if currentMode != mcsErro: return false
  let baixo = errorText.toLowerAscii()
  # i18n-ok: compara o texto que o core manda (hoje em português) e a versão traduzida
  "carregando status" in baixo or "loading status" in baixo or "cargando estados" in baixo   # i18n-ok: comparação

proc showError(msg: string) =
  let mesmoErro = currentMode == mcsErro and errorText == msg
  currentMode = mcsErro
  errorText = msg
  let leitorLeraSetText =
    hwndCanvas != 0 and GetFocus() == hwndCanvas and (leitorDeTelaAtivo() or nvdaAtivo())
  if hwndCanvas != 0:
    setWinText(hwndCanvas, errorText)
    discard InvalidateRect(hwndCanvas, nil, FALSE)
  if cbEstadoMudou != nil: cbEstadoMudou()
  if not mesmoErro and not leitorLeraSetText:
    falar(errorText)

proc mediaStarted(modo: ModoCanvasStatus, caminho: string,
                  imediato = false, garantirFoco = false) =
  fileInUse = caminho
  currentMode = modo
  markViewed(currentItem)
  if cbEstadoMudou != nil: cbEstadoMudou()
  presentStatus(comCarregando = false, garantirFoco = garantirFoco,
    interromperSeFalar = if imediato: speakInterrupting else: true)

proc playDownloaded(caminho: string, imediato = false, garantirFoco = false) =
  var erro = ""
  if ehStatusDeAudioTipo(currentItem.tipo):
    if tocarArquivoLocal(caminho, currentItem.messageId, erro):
      mediaStarted(mcsAudio, caminho, imediato, garantirFoco)
    else:
      showError(if erro.len > 0: erro else: t("Erro ao reproduzir áudio do Status.", "Error playing Status audio.", "Error al reproducir el audio del estado."))
  elif ehStatusDeVideoTipo(currentItem.tipo):
    if playVideoFile(caminho, erro):
      mediaStarted(mcsVideo, caminho, imediato, garantirFoco)
    else:
      showError(erro)
  elif ehStatusDeImagemTipo(currentItem.tipo) or not currentItem.media:
    if loadPicture(caminho, erro):
      mediaStarted(mcsImagem, caminho, imediato, garantirFoco)
    else:
      showError(erro)
  else:
    showError(t("Tipo de mídia de Status não suportado: ", "Unsupported Status media type: ", "Tipo de archivo de estado no compatible: ") & currentItem.tipo)

proc iniciarItemStatus*(it: ItemPlayerStatus, nextChatId, nextMessageId: string,
                        cbBaixar: CallbackBaixarMidia, prefixoFala = "", focoMudou = false,
                        caminhoCache = "") =
  ## Shows text and cached media at once. Anything else is downloaded first.
  pararMidiaStatus()
  currentItem = it
  markedAsViewed = it.jaVisto
  speechPrefix = prefixoFala
  speakInterrupting = not focoMudou
  errorText = ""

  if not it.media or it.tipo.toLowerAscii() in ["chat", "text"]:
    currentMode = mcsTexto
    markViewed(it)
    presentStatus(comCarregando = false, garantirFoco = true,
      interromperSeFalar = speakInterrupting)
    agendarPrefetchStatus(nextChatId, nextMessageId, cbBaixar)
    return

  if it.messageId.len == 0 or it.chatId.len == 0:
    if hwndCanvas != 0 and GetFocus() != hwndCanvas:
      discard SetFocus(hwndCanvas)
    showError(t("O WhatsApp não forneceu um identificador válido para este Status.",
      "WhatsApp did not provide a valid id for this Status.",
      "WhatsApp no dio un identificador válido para este estado."))
    return
  # Viewed on opening, as in WhatsApp: does not wait for the download to end or fail.
  markViewed(it)

  if caminhoCache.len > 0 and fileExists(caminhoCache) and not isDownloading(it.messageId):
    playDownloaded(caminhoCache, imediato = true, garantirFoco = true)
    if nextMessageId.len > 0:
      agendarPrefetchStatus(nextChatId, nextMessageId, cbBaixar)
    return

  currentMode = mcsCarregando
  presentStatus(comCarregando = true, garantirFoco = true,
    interromperSeFalar = speakInterrupting)
  requestDownload(it.chatId, it.messageId, cbBaixar)
  if nextMessageId.len > 0:
    agendarPrefetchStatus(nextChatId, nextMessageId, cbBaixar)

proc handleVideoEvents() =
  if currentMode != mcsVideo: return
  case pollVideo()
  of veNone: discard
  of veEnded:
    stopVideo(true)
    fileInUse = ""
    if cbFimMidia != nil: cbFimMidia()
  of veFailed:
    stopVideo(true)
    fileInUse = ""
    showError(t("Erro ao reproduzir o vídeo deste Status.", "Error playing this Status video.", "Error al reproducir el video de este estado."))

proc onDownloadReady(geracaoMsg: int) =
  var cam, err = ""
  if not takeDownload(geracaoMsg, cam, err): return

  if err.len > 0 or cam.len == 0:
    showError(if err.len > 0: err else: t("Não foi possível carregar este Status.", "Could not load this Status.", "No se pudo cargar este estado."))
    return

  playDownloaded(cam)

proc canvasProc(hwnd: HWND, msg: UINT, wParam: WPARAM, lParam: LPARAM): LRESULT {.stdcall.} =
  try:
    case msg
    of WM_ERASEBKGND:
      return 1
    of WM_PAINT:
      paintCanvas(hwnd)
      return 0
    of WM_SIZE:
      if videoHost != 0:
        var rc: RECT
        discard GetClientRect(hwnd, rc.addr)
        let yVid = 34'i32
        discard MoveWindow(videoHost, 0, yVid, max(1, rc.right), max(1, rc.bottom - yVid), TRUE)
      return 0
    of WM_GETDLGCODE:
      return DLGC_WANTARROWS
    of WM_KILLFOCUS:
      if currentMode in {mcsTexto, mcsImagem, mcsAudio, mcsVideo, mcsCarregando}:
        setWinText(hwnd, textoLeituraAtual())
      return 0
    of WM_TIMER:
      if wParam == TIMER_VIDEO:
        handleVideoEvents()
        return 0
    of WM_STATUS_PRONTO:
      onDownloadReady(wParam.int)
      return 0
    of WM_DESTROY:
      pararMidiaStatus()
      destroyVideo()
      videoHost = 0
      hwndCanvas = 0
      return 0
    else: discard
    DefWindowProcW(hwnd, msg, wParam, lParam)
  except Exception:
    registrarExcecao("Erro no canvas do player de Status")
    DefWindowProcW(hwnd, msg, wParam, lParam)

proc criarCanvasStatus*(pai: HWND, inst: HINSTANCE, x, y, w, h, idCtrl: int): HWND =
  let nomeClasse = "LiteZappStatusCanvas"
  var wc = WNDCLASSW(
    lpfnWndProc: canvasProc,
    hInstance: inst,
    lpszClassName: nomeClasse,
    hCursor: LoadCursor(0, IDC_ARROW),
    hbrBackground: cast[HBRUSH](GetStockObject(BLACK_BRUSH))
  )
  discard RegisterClassW(wc.addr)
  hwndCanvas = CreateWindowExW(WS_EX_CLIENTEDGE, nomeClasse, t("Player de Status", "Status player", "Reproductor de estados"),
    WS_CHILD or WS_VISIBLE or WS_TABSTOP or WS_CLIPCHILDREN,
    x.int32, y.int32, max(1, w).int32, max(1, h).int32, pai, cast[HMENU](idCtrl), inst, nil)
  if hwndCanvas != 0:
    videoHost = CreateWindowExW(0, "STATIC", "",
      WS_CHILD or SS_BLACKRECT, 0, 34, max(1, w).int32, max(1, h - 34).int32, hwndCanvas, 0, inst, nil)
  hwndCanvas
