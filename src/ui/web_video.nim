## Player of the link video inside the conversation (WebView2, the Edge of Windows), a single isolated instance.
##
## The rules (addresses, network filters, flags, scripts) are in core/player_rules.nim and the conversation side
## (button, shortcuts, labels) in link_video_player.nim. The parts of the player are in webvideo_*.nim.
##   - Nothing exists before iniciarVideoWeb; pararVideoWeb destroys everything and the Edge process ends.
##   - No video on disk: InPrivate profile in a folder of its own, deleted on closing; downloads are cancelled.
##   - The player gets no focus and no keys: the panel is disabled and the keyboard stays in the conversation.
##
## WebView2 needs a COM STA thread and the one of the interface is MTA because of the audio (miniaudio). So each
## video has its own thread, which owns every WebView2 object and ends with the video. The interface only sends
## commands (queue + PostThreadMessage) and reads the published state, under the same lock. Nothing here makes the
## interface wait. The conversation is told by WM_VIDEO_WEB.

import winim/lean
import std/[dynlib, locks, os]
import i18n, player_rules, webvideo_events, webvideo_page, webvideo_profile, webvideo_state, webview2_api
from app_log import registrarExcecao

export estadoVideoWeb, videoWebAtivo, tomarTituloDaPagina, posicaoVideoWeb, EstadoVideoWeb, WM_VIDEO_WEB

const
  DLL_NAME = "WebView2Loader.dll"
  LOW_MEMORY_MB = 6 * 1024
  WM_WAKE_UP = (WM_APP + 1).UINT  ## only inside the video thread: there is a command or a request to stop

type
  PlayerStart = object
    ## What the video thread gets when it starts.
    sessao: int
    info: InfoVideo
    painel: HWND
    pasta: string
    volume: int
    anterior: HANDLE               ## thread of the previous video: the new one waits for it to end

  PlayerCommand = enum
    acPausar, acTocar, acSaltar, acVolume, acTamanho

var
  playerThread: DWORD  ## thread of the current session, once it can receive messages
  commands: seq[(PlayerCommand, int)]
  webViewDll: LibHandle
  chosenVolume = 100  ## kept until the program closes, also for the next video
  threads: seq[ref Thread[PlayerStart]]
  leftoversDeleted = false
  openingEdge = false  ## the controller was requested and did not arrive yet
  cancelledPid = 0'i32  ## Edge that arrived after the video was closed
  controller: ptr Controle
  videoWindow: HWND  ## window of the video thread, inside the panel of the conversation

proc releaseWebView(): int32 =
  ## Releases every WebView2 object. Returns the Edge process that is still to close.
  stopTimer(waitTimer)
  stopTimer(endTimer)
  let k = webView
  let c = controller
  let a = environment
  webView = nil
  controller = nil
  environment = nil
  if k != nil: discard k.vt.getPidNavegador(k, addr result)
  if c != nil: discard c.vt.close(c)
  releaseCom(k)
  releaseCom(c)
  releaseCom(a)
  shellHtml = ""

proc fitVideoWindow() =
  ## The video fills the panel of the conversation.
  var rc: RECT
  discard GetClientRect(GetParent(videoWindow), rc.addr)
  discard SetWindowPos(videoWindow, 0, 0, 0, rc.right, rc.bottom, SWP_NOACTIVATE or SWP_NOZORDER)
  if controller == nil: return
  discard controller.vt.putBounds(controller, rc)

proc onControllerCreated(hr: HRESULT, p: pointer) =
  openingEdge = false
  if videoEnded:  # the video was closed while Edge was opening
    if p != nil:
      let c = cast[ptr Controle](p)
      var k: ptr Core
      if SUCCEEDED(c.vt.getCore(c, cast[ptr pointer](addr k))) and k != nil:
        discard k.vt.getPidNavegador(k, addr cancelledPid)
        releaseCom(k)
      discard c.vt.close(c)
    return
  if FAILED(hr) or p == nil:
    fail()
    return
  controller = cast[ptr Controle](p)
  discard cast[ptr Com[UnkVt]](p).vt.addRef(p)
  if FAILED(controller.vt.getCore(controller, cast[ptr pointer](addr webView))) or webView == nil:
    fail()
    return
  discard controller.vt.putIsVisible(controller, TRUE)
  fitVideoWindow()
  configureWebView()
  openVideo(currentVideo)

proc onEnvironmentCreated(hr: HRESULT, p: pointer) =
  if videoEnded: return
  if FAILED(hr) or p == nil:
    fail()
    return
  var iid = IidAmbiente10
  if FAILED(cast[ptr Com[UnkVt]](p).vt.qi(p, addr iid, cast[ptr pointer](addr environment))) or environment == nil:
    fail()  # without InPrivate the video would go to the disk
    return
  var op: pointer
  if FAILED(environment.vt.criarOpcoesControle(environment, addr op)) or op == nil:
    fail()
    return
  let o = cast[ptr Com[OpcoesControleVt]](op)
  let privado = o.vt.putInPrivate(o, TRUE)
  if FAILED(privado):
    releaseCom(op)
    fail()
    return
  let ouvinte = newListener(IidControlePronto, proc(a, b: pointer) = onControllerCreated(cast[HRESULT](a), b))
  openingEdge = true
  let r = environment.vt.criarControle(environment, videoWindow, op, ouvinte)
  if FAILED(r): openingEdge = false
  discard listenerRelease(ouvinte)
  releaseCom(op)
  if FAILED(r): fail()

proc runCommands() =
  var fila: seq[(PlayerCommand, int)]
  withStateLock:
    if sessao != currentSession:
      videoEnded = true
      return
    swap(fila, commands)
  for (acao, n) in fila:
    case acao
    of acPausar, acTocar:
      playState = if acao == acPausar: vwPausado else: vwTocando
      lastCommandAt = GetTickCount64().uint64
      runScript(scriptComando(if acao == acPausar: "pause" else: "play"))
    of acSaltar:
      runScript(scriptComando("seek", delta = n, tempo = currentTime))
      if currentTime >= 0:
        currentTime = max(0.0, currentTime + n.float)
        if currentDuration > 0: currentTime = min(currentTime, currentDuration)
        publishPosition()
    of acVolume:
      volume = n
      runScript(scriptComando("volume", volume = n))
    of acTamanho: fitVideoWindow()

proc runPlayer(p: PlayerStart) =
  ## Creates WebView2 and runs the message loop until the video ends or the conversation stops it.
  type Criar = proc(pasta, dados: LPCWSTR, opcoes, h: pointer): Hr {.stdcall.}
  videoWindow = CreateWindowExW(WS_EX_NOPARENTNOTIFY, "STATIC", "",
    WS_CHILD or WS_VISIBLE or WS_DISABLED or WS_CLIPCHILDREN or SS_BLACKRECT, 0, 0, 0, 0, p.painel, 0,
    GetModuleHandleW(nil), nil)
  if videoWindow == 0:
    fail()
    return
  fitVideoWindow()
  let criar = cast[Criar](webViewDll.symAddr("CreateCoreWebView2EnvironmentWithOptions"))
  if criar == nil:
    fail()
    return
  let ouvinte = newListener(IidAmbientePronto, proc(a, b: pointer) = onEnvironmentCreated(cast[HRESULT](a), b))
  let hr = criar(nil, wide(p.pasta), addr environmentOptions, ouvinte)
  discard listenerRelease(ouvinte)
  if FAILED(hr):
    fail()
    return
  var m: MSG
  while not videoEnded and GetMessageW(m.addr, 0, 0, 0) > 0:
    if m.hwnd == 0 and m.message == WM_WAKE_UP: runCommands()
    else:
      discard TranslateMessage(m.addr)
      discard DispatchMessageW(m.addr)
  # Closed while Edge was opening: waits for it, to close it and delete the profile.
  let limite = GetTickCount64().int64 + PROCESS_WAIT_MS
  while openingEdge and GetTickCount64().int64 < limite:
    discard MsgWaitForMultipleObjects(0, nil, FALSE, 100, QS_ALLINPUT)
    while PeekMessageW(m.addr, 0, 0, 0, PM_REMOVE) != 0: discard DispatchMessageW(m.addr)

proc playerMain(p: PlayerStart) {.thread.} =
  {.cast(gcsafe).}:
    if p.anterior != 0:
      discard WaitForSingleObject(p.anterior, INFINITE)
      discard CloseHandle(p.anterior)
    if not leftoversDeleted:
      leftoversDeleted = true
      try: deleteLeftovers(profilesFolder())
      except CatchableError: discard
    sessao = p.sessao
    videoEnded = false
    openingEdge = false
    cancelledPid = 0
    playState = vwCarregando
    currentVideo = p.info
    volume = p.volume
    playbackStarted = false
    currentTime = -1.0
    currentDuration = -1.0
    lastCommandAt = 0
    changeSince = 0
    var m: MSG
    discard PeekMessageW(m.addr, 0, WM_USER, WM_USER, PM_NOREMOVE)   # creates the queue of this thread
    withStateLock:
      if sessao == currentSession: playerThread = GetCurrentThreadId()
      else: videoEnded = true
    if videoEnded: return
    let com = coInitializeEx(nil, 2)        # 2 = COINIT_APARTMENTTHREADED
    try: runPlayer(p)
    except Exception:
      registrarExcecao("Player do vídeo de link")
      fail()
    let pid = releaseWebView()
    if videoWindow != 0: discard DestroyWindow(videoWindow)
    videoWindow = 0
    while PeekMessageW(m.addr, 0, 0, 0, PM_REMOVE) != 0: discard DispatchMessageW(m.addr)
    waitForBrowser(if pid > 0: pid else: cancelledPid)
    if SUCCEEDED(com): coUninitialize()
    deleteProfile(p.pasta)

proc loadWebViewDll(): bool =
  if webViewDll != nil: return true
  let base = getAppDir()
  for c in [base / "bin" / DLL_NAME, parentDir(base) / "bin" / DLL_NAME, base / DLL_NAME]:
    if fileExists(c):
      webViewDll = loadLib(c)
      if webViewDll != nil: return true
  false

proc buildBrowserArgs() =
  if browserArgs.len > 0: return
  var args = ArgsBase
  var mem = MEMORYSTATUSEX(dwLength: DWORD(sizeof(MEMORYSTATUSEX)))
  if GlobalMemoryStatusEx(addr mem) != 0 and int(mem.ullTotalPhys div (1024 * 1024)) <= LOW_MEMORY_MB:
    args.add ArgsPoucaRam
  browserArgs = args

proc sendToPlayer(acao: PlayerCommand, n = 0) =
  withStateLock:
    if playerThread != 0:
      commands.add (acao, n)
      discard PostThreadMessageW(playerThread, WM_WAKE_UP, 0, 0)

proc pararVideoWeb*() =
  ## Closes the video; its thread then releases everything. Without a video, does nothing.
  withStateLock:
    if shownState != vwParado:
      inc currentSession
      shownState = vwParado
      commands.setLen(0)
      pageTitle = ""
      shownTime = -1.0
      shownDuration = -1.0
      if playerThread != 0: discard PostThreadMessageW(playerThread, WM_WAKE_UP, 0, 0)
      playerThread = 0

proc webPlayerMissing*(): string =
  ## Spoken when iniciarVideoWeb returns false: the file comes with LiteZapp, it is not a part of Windows.
  t("Erro ao reproduzir: não foi possível abrir o arquivo " & DLL_NAME & ". Confira se ele está na pasta bin do LiteZapp.",
    "Playback error: couldn't open the file " & DLL_NAME & ". Check that it is in LiteZapp's bin folder.",
    "Error al reproducir: no se pudo abrir el archivo " & DLL_NAME & ". Comprueba que esté en la carpeta bin de LiteZapp.")

proc iniciarVideoWeb*(info: InfoVideo, painel, aviso: HWND): bool =
  ## Opens the video in the panel. Another one is fully closed first.
  ## false = webPlayerMissing(); what fails later arrives as vwFalhou.
  pararVideoWeb()
  if not loadWebViewDll(): return false
  buildBrowserArgs()
  discard EnableWindow(painel, FALSE)  # no click and no focus: the conversation is in charge

  var p = PlayerStart(info: info, painel: painel, volume: chosenVolume)
  for i in countdown(threads.high, 0):
    if running(threads[i][]): continue
    joinThread(threads[i][])
    threads.del(i)
  if threads.len > 0:
    # Copy of the handle: the new thread waits for it and closes it, without needing this object.
    discard DuplicateHandle(GetCurrentProcess(), cast[HANDLE](handle(threads[^1][])), GetCurrentProcess(),
                            addr p.anterior, 0, FALSE, DUPLICATE_SAME_ACCESS)
  withStateLock:
    inc currentSession
    p.sessao = currentSession
    shownState = vwCarregando
    noticeWindow = aviso
  p.pasta = profilesFolder() / ($GetCurrentProcessId() & "-" & $p.sessao)
  let thr = new(Thread[PlayerStart])
  try: createThread(thr[], playerMain, p)
  except CatchableError:
    if p.anterior != 0: discard CloseHandle(p.anterior)
    pararVideoWeb()
    return false
  threads.add thr
  true

proc encerrarVideoWeb*() =
  ## The program is closing: waits for the Edge of the player to end (a few seconds at worst).
  ## Answers sent messages while it waits: the video window is a child of ours and talks to it to close.
  pararVideoWeb()
  let limite = GetTickCount64().int64 + PROCESS_WAIT_MS + 3000
  for thr in threads:
    while running(thr[]) and GetTickCount64().int64 < limite:
      var h = cast[HANDLE](handle(thr[]))
      discard MsgWaitForMultipleObjects(1, addr h, FALSE, 50, QS_SENDMESSAGE)
      var m: MSG
      discard PeekMessageW(m.addr, 0, 0, 0, PM_NOREMOVE or (QS_SENDMESSAGE shl 16))

proc alternarVideoWeb*() =
  ## Pauses or goes on. The state changes now; the page confirms it next.
  let pausar = estadoVideoWeb() == vwTocando
  withStateLock:
    if shownState notin {vwTocando, vwPausado}: return
    shownState = if pausar: vwPausado else: vwTocando
  sendToPlayer(if pausar: acPausar else: acTocar)

proc saltarVideoWeb*(segundos: int) =
  if estadoVideoWeb() in {vwTocando, vwPausado}: sendToPlayer(acSaltar, segundos)

proc ajustarVolumeVideoWeb*(delta: int): int =
  ## Changes at once and returns the new volume (0 to 100).
  chosenVolume = max(0, min(100, chosenVolume + delta))
  sendToPlayer(acVolume, chosenVolume)
  chosenVolume

proc ajustarVideoWeb*() = sendToPlayer(acTamanho)   ## the panel changed size
