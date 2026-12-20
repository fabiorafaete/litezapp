## Opens the page of the link video, from the lightest way to the heaviest, and follows what the page tells.

import winim/lean
import std/strutils
import regras_player, webvideo_state, webview2_api
from registro import registrarExcecao

const
  LIGHT_WAIT_MS = 15_000
  LIGHT_MEDIA_WAIT_MS = 12_000
  EMBED_WAIT_MS = 20_000
  LAST_WAIT_MS = 25_000
  END_WAIT_MS = 2_500  ## "ended" must last: after an ad the video goes on
  CHANGE_WAIT_MS = 1_500  ## a pause nobody asked for must last to change the label: the screen reader reads each change
  COMMAND_GRACE_MS = 700  ## after Pause/Play, an old message of the page does not undo the label

var
  finalAddress = ""  ## where the short link led to (light mode)

proc stopTimer*(t: var UINT_PTR) =
  if t != 0: discard KillTimer(0, t)
  t = 0

proc tryAlternative()

proc onTimer(h: HWND, msg: UINT, id: UINT_PTR, t: DWORD) {.stdcall.} =
  try:
    if id == endTimer:
      stopTimer(endTimer)
      finish(vwTerminou)
    elif id == waitTimer:
      stopTimer(waitTimer)
      if not playbackStarted: tryAlternative()
  except Exception: registrarExcecao("Espera do vídeo de link")

proc startWaiting*(ms: int) =
  stopTimer(waitTimer)
  waitTimer = SetTimer(0, 0, ms.UINT, onTimer)

proc navigateTo(destino: string) =
  if webView == nil: return
  if FAILED(webView.vt.navigate(webView, wide(destino))): fail()

proc openInShell(html: string) =
  shellHtml = html
  startWaiting(LAST_WAIT_MS)
  navigateTo(SHELL_ADDRESS)

proc openVideo*(info: InfoVideo) =
  currentVideo = info
  lightModeReady = false
  playbackStarted = false
  if info.leve:
    startWaiting(LIGHT_WAIT_MS)
    finalAddress = ""
    navigateTo(info.urlPagina.split('#')[0] & "#lz-leve")
    return
  case info.modo
  of modoEmbed:
    if embedDireto(info):
      startWaiting(EMBED_WAIT_MS)
      navigateTo(info.url)
    else:
      openInShell(paginaCasca(info.wrapper, info.url, info.urlPagina))
  of modoMidia: openInShell(paginaMidia(info.url))
  of modoPagina:
    startWaiting(LAST_WAIT_MS)
    navigateTo(info.url)

proc tryAlternative() =
  var outra: InfoVideo
  if alternativa(currentVideo, finalAddress, outra): openVideo(outra)
  else: fail()

proc runScript*(js: string) =
  if webView != nil: discard webView.vt.executarScript(webView, wide(js), nil)

proc onStatus(p: seq[string]) =
  ## "st|paused|time|duration|ended", once a second and on every change.
  if p.len < 5: return
  var pos, dur: float
  try:
    pos = parseFloat(p[2])
    dur = parseFloat(p[3])
  except ValueError: return
  let pausado = p[1] == "1"
  if videoEnded: return
  if not playbackStarted:
    if pausado or (pos <= 0 and dur <= 0): return   # the video was found but did not start yet
    playbackStarted = true
    stopTimer(waitTimer)
    if volume != 100: runScript(scriptComando("volume", volume = volume))
  currentTime = pos
  currentDuration = dur
  publishPosition()
  if p[4] == "1":
    if endTimer == 0: endTimer = SetTimer(0, 0, END_WAIT_MS, onTimer)
    return
  stopTimer(endTimer)
  let agora = GetTickCount64().uint64
  let novo = if pausado: vwPausado else: vwTocando
  if novo == playState or agora - lastCommandAt < COMMAND_GRACE_MS: changeSince = 0
  elif playState == vwCarregando: changeState(novo)
  elif changeSince == 0: changeSince = agora  # loading or an ad: it must last to count
  elif agora - changeSince >= CHANGE_WAIT_MS:
    changeSince = 0
    changeState(novo)

proc onMessage*(msg: string) =
  let p = msg.split('|')
  let resto = if p.len > 1: p[1 .. ^1].join("|") else: ""
  case p[0]
  of "st": onStatus(p)
  of "tl":
    let titulo = limparTitulo(resto)
    if titulo.len > 0: publish(titulo)
  of "lv":
    if not currentVideo.leve: return
    if p.len > 1 and p[1] == "em":
      finalAddress = p[2 .. ^1].join("|")
      return
    if p.len > 1 and p[1] == "ok":
      lightModeReady = true
      if not playbackStarted: startWaiting(LIGHT_MEDIA_WAIT_MS)
    else: tryAlternative()
  of "eb":
    if embedDireto(currentVideo) and not playbackStarted: tryAlternative()
  of "mf": fail()
  of "fb":
    # The shell already went to the original page by itself.
    if not playbackStarted: startWaiting(LAST_WAIT_MS)
  else: discard
