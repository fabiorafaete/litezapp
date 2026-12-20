## State of the link video. The conversation and the video thread meet here: what both use is always read and
## changed under stateLock. The rest belongs to the video thread alone (there is one at a time).

import winim/lean
import std/locks
import regras_player, webview2_api

const
  WM_VIDEO_WEB* = (WM_APP + 44).UINT  ## the state of the video changed, or the page sent its title
  SHELL_ADDRESS* = "http://localhost/litezapp-player"  ## answered by onResourceRequest: never reaches the network
  PROCESS_WAIT_MS* = 5_000

type
  EstadoVideoWeb* = enum
    vwParado, vwCarregando, vwTocando, vwPausado, vwTerminou, vwFalhou

var
  stateLock: Lock
  currentSession* = 0  ## grows on every start and stop; the thread of another session ends itself
  shownState* = vwParado
  shownTime*, shownDuration* = -1.0
  pageTitle* = ""
  noticeWindow*: HWND
  sessao* = 0
  videoEnded* = false
  environment*: ptr Ambiente
  webView*: ptr Core
  waitTimer*, endTimer*: UINT_PTR
  playState* = vwParado
  currentVideo*: InfoVideo
  shellHtml* = ""  ## small page that holds the embed or the video file
  lightModeReady* = false  ## light mode: the page gave us the video file
  playbackStarted* = false  ## the video really started
  changeSince* = 0'u64  ## since when the page tells another state
  currentTime*, currentDuration* = -1.0
  lastCommandAt* = 0'u64
  volume* = 100

initLock(stateLock)

template withStateLock*(corpo: untyped) =
  acquire(stateLock)
  try: corpo
  finally: release(stateLock)

proc publish*(titulo = "") =
  ## From the video thread to the conversation. Silent if the conversation already stopped this video.
  {.cast(gcsafe).}:
    withStateLock:
      if sessao != currentSession: return
      shownState = playState
      shownTime = currentTime
      shownDuration = currentDuration
      if titulo.len > 0: pageTitle = titulo
      if noticeWindow != 0: discard PostMessageW(noticeWindow, WM_VIDEO_WEB, 0, 0)

proc publishPosition*() =
  withStateLock:
    if sessao == currentSession:
      shownTime = currentTime
      shownDuration = currentDuration

proc changeState*(novo: EstadoVideoWeb) =
  if playState == novo: return
  playState = novo
  publish()

proc estadoVideoWeb*(): EstadoVideoWeb =
  withStateLock: result = shownState

proc videoWebAtivo*(): bool = estadoVideoWeb() in {vwCarregando, vwTocando, vwPausado}

proc tomarTituloDaPagina*(): string =
  ## Title sent by the page of the video, given only once. "" if there is none.
  withStateLock:
    result = pageTitle
    pageTitle = ""

proc finish*(fim: EstadoVideoWeb) =
  ## Ended or failed: tells the conversation and ends the thread, which releases everything.
  if videoEnded: return
  videoEnded = true
  changeState(fim)

proc fail*() = finish(vwFalhou)

proc posicaoVideoWeb*(): tuple[tempo, duracao: float] =
  ## (-1, -1) until the video starts.
  withStateLock: result = (shownTime, shownDuration)
