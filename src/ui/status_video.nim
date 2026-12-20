## Video of a Status: the libmpv instance inside the player.

import winim/lean
import audio, i18n, mpv_lib, status_media, status_player_state

const
  VIDEO_POLL_MS = 45.UINT
  # From client.h of libmpv
  MPV_FORMAT_FLAG = 3.cint
  MPV_FORMAT_DOUBLE = 5.cint
  MPV_EVENT_NONE = 0.cint
  MPV_EVENT_SHUTDOWN = 1.cint
  MPV_EVENT_END_FILE = 7.cint
  MPV_END_FILE_REASON_EOF = 0.cint
  MPV_END_FILE_REASON_ERROR = 4.cint

type
  VideoEvent* = enum
    veNone, veEnded, veFailed

  MpvEndFileData {.bycopy.} = object
    reason: cint
    error: cint

var
  videoPaused = false
  mpvContext: pointer = nil

proc sendCommand(args: openArray[string]): bool =
  if mpvContext == nil or mpvApi.cmd == nil: return false
  var cstrs = newSeq[cstring](args.len + 1)
  for i, a in args: cstrs[i] = a.cstring
  cstrs[args.len] = nil
  mpvApi.cmd(mpvContext, cast[ptr cstring](cstrs[0].addr)) >= 0

proc stopVideo*(ocultarHost = true) =
  if hwndCanvas != 0:
    discard KillTimer(hwndCanvas, TIMER_VIDEO)
  if mpvContext != nil:
    discard sendCommand(["stop"])
  videoPaused = false
  if ocultarHost and videoHost != 0:
    discard ShowWindow(videoHost, SW_HIDE)

proc destroyVideo*() =
  stopVideo(true)
  if mpvContext != nil and mpvApi.terminate != nil:
    mpvApi.terminate(mpvContext)
    mpvContext = nil

proc ensureVideoInstance(erroOut: var string): bool =
  if not loadMpv(erroOut): return false
  if mpvContext != nil: return true
  if videoHost == 0:
    erroOut = t("Área de vídeo indisponível.", "Video area unavailable.", "Área de video no disponible.")
    return false
  let ctx = mpvApi.create()
  if ctx == nil:
    erroOut = t("Não consegui criar a instância do reprodutor de vídeo.", "Could not create the video player instance.", "No pude crear la instancia del reproductor de video.")
    return false
  let widStr = $cast[int64](videoHost)
  discard mpvApi.setOptStr(ctx, "wid", widStr.cstring)
  discard mpvApi.setOptStr(ctx, "hwdec", "auto-safe")
  discard mpvApi.setOptStr(ctx, "cache", "yes")
  discard mpvApi.setOptStr(ctx, "demuxer-max-bytes", "8388608")
  discard mpvApi.setOptStr(ctx, "demuxer-max-back-bytes", "4194304")
  discard mpvApi.setOptStr(ctx, "keep-open", "no")
  discard mpvApi.setOptStr(ctx, "osc", "no")
  discard mpvApi.setOptStr(ctx, "terminal", "no")
  discard mpvApi.setOptStr(ctx, "msg-level", "all=no")
  discard mpvApi.setOptStr(ctx, "input-default-bindings", "no")
  discard mpvApi.setOptStr(ctx, "input-vo-keyboard", "no")
  discard mpvApi.setOptStr(ctx, "volume", ($max(0, min(100, volumeReproducao))).cstring)
  if mpvApi.init(ctx) < 0:
    mpvApi.terminate(ctx)
    erroOut = t("Não consegui inicializar a saída de vídeo do libmpv.", "Could not start the libmpv video output.", "No pude iniciar la salida de video de libmpv.")
    return false
  mpvContext = ctx
  true

proc mpvDefinirVolume*(vol: int) =
  if mpvContext == nil or mpvApi.setProp == nil: return
  var v = cdouble(max(0, min(100, vol)))
  discard mpvApi.setProp(mpvContext, "volume", MPV_FORMAT_DOUBLE, v.addr)

proc playVideoFile*(caminho: string, erroOut: var string): bool =
  if not ensureVideoInstance(erroOut): return false
  if videoHost != 0:
    discard ShowWindow(videoHost, SW_SHOW)
  mpvDefinirVolume(volumeReproducao)
  var pFlag: cint = 0
  discard mpvApi.setProp(mpvContext, "pause", MPV_FORMAT_FLAG, pFlag.addr)
  videoPaused = false
  # GIF: repeats as in WhatsApp and does not move on by itself, like a picture.
  discard sendCommand(["set", "loop-file", (if ehStatusGifTipo(currentItem.tipo): "inf" else: "no")])
  if not sendCommand(["loadfile", caminho, "replace"]):
    erroOut = t("O componente de vídeo não conseguiu abrir este arquivo.", "The video component could not open this file.", "El componente de video no pudo abrir este archivo.")
    stopVideo(true)
    return false
  if hwndCanvas != 0:
    discard SetTimer(hwndCanvas, TIMER_VIDEO, VIDEO_POLL_MS, nil)
  true

proc pollVideo*(): VideoEvent =
  ## What happened to the video since the last call.
  if mpvContext == nil or mpvApi.waitEv == nil: return veNone
  while true:
    let ev = mpvApi.waitEv(mpvContext, 0.0)
    if ev == nil or ev.eventId == MPV_EVENT_NONE: break
    case ev.eventId
    of MPV_EVENT_SHUTDOWN:
      destroyVideo()
      break
    of MPV_EVENT_END_FILE:
      if ev.data != nil:
        case cast[ptr MpvEndFileData](ev.data).reason
        of MPV_END_FILE_REASON_EOF: return veEnded
        of MPV_END_FILE_REASON_ERROR: return veFailed
        else: discard
    else: discard

proc setVideoPaused*(on: bool): bool =
  if mpvContext == nil or mpvApi.setProp == nil: return false
  if videoPaused != on:
    videoPaused = on
    var flag: cint = if on: 1 else: 0
    discard mpvApi.setProp(mpvContext, "pause", MPV_FORMAT_FLAG, flag.addr)
  true

proc isVideoPaused*(): bool = videoPaused

proc seekVideo*(deltaSeg: float): bool =
  if mpvContext == nil: return false
  sendCommand(["seek", (if deltaSeg >= 0: "+" else: "") & $int(deltaSeg), "relative"])
