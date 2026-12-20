## Loads libmpv only when a video is about to play. Shared by Status, link videos and calls.

import std/[dynlib, os]
import i18n

type
  MpvEvent {.bycopy.} = object
    eventId*: cint
    error*: cint
    replyUserdata*: uint64
    data*: pointer

  FnMpvCreate = proc (): pointer {.cdecl, gcsafe.}

  FnMpvInit = proc (ctx: pointer): cint {.cdecl, gcsafe.}

  FnMpvTerminate = proc (ctx: pointer) {.cdecl, gcsafe.}

  FnMpvSetOptStr = proc (ctx: pointer, name, data: cstring): cint {.cdecl, gcsafe.}

  FnMpvSetProp = proc (ctx: pointer, name: cstring, format: cint, data: pointer): cint {.cdecl, gcsafe.}

  FnMpvGetProp = proc (ctx: pointer, name: cstring, format: cint, data: pointer): cint {.cdecl, gcsafe.}

  FnMpvCmd = proc (ctx: pointer, args: ptr cstring): cint {.cdecl, gcsafe.}

  FnMpvWaitEv = proc (ctx: pointer, timeout: cdouble): ptr MpvEvent {.cdecl, gcsafe.}

  ApiMpv* = object
    lib*: LibHandle
    create*: FnMpvCreate
    init*: FnMpvInit
    terminate*: FnMpvTerminate
    setOptStr*: FnMpvSetOptStr
    setProp*: FnMpvSetProp
    getProp*: FnMpvGetProp
    cmd*: FnMpvCmd
    waitEv*: FnMpvWaitEv

var
  mpvApi*: ApiMpv
  mpvLoaded = false

proc loadMpv*(erroOut: var string): bool =
  ## Checks every function the program needs before accepting the DLL.
  erroOut = ""
  if mpvLoaded and mpvApi.lib != nil: return true
  let baseApp = getAppDir()
  var cands: seq[string]
  for nome in ["mpv-2.dll", "libmpv-2.dll", "mpv-1.dll", "libmpv-1.dll"]:
    cands.add(baseApp / "bin" / nome)
    cands.add(parentDir(baseApp) / "bin" / nome)
    cands.add(baseApp / nome)
    cands.add(baseApp / "lib" / nome)
    cands.add(baseApp / "services" / "lib" / nome)
    cands.add(nome)
  for c in cands:
    let h = loadLib(c)
    if h != nil:
      mpvApi.lib = h
      break
  if mpvApi.lib == nil:
    erroOut = t("Não foi possível carregar o componente de vídeo (libmpv). Verifique se mpv-2.dll ou libmpv-2.dll está na pasta do programa.",
      "Could not load the video component (libmpv). Check that mpv-2.dll or libmpv-2.dll is in the program folder.",
      "No se pudo cargar el componente de video (libmpv). Comprueba que mpv-2.dll o libmpv-2.dll esté en la carpeta del programa.")
    return false

  template pegaSimbolo(campo: untyped, nome: string): bool =
    mpvApi.campo = cast[typeof(mpvApi.campo)](symAddr(mpvApi.lib, nome))
    mpvApi.campo != nil

  let ok =
    pegaSimbolo(create, "mpv_create") and
    pegaSimbolo(init, "mpv_initialize") and
    pegaSimbolo(terminate, "mpv_terminate_destroy") and
    pegaSimbolo(setOptStr, "mpv_set_option_string") and
    pegaSimbolo(setProp, "mpv_set_property") and
    pegaSimbolo(getProp, "mpv_get_property") and
    pegaSimbolo(cmd, "mpv_command") and
    pegaSimbolo(waitEv, "mpv_wait_event")
  if not ok:
    unloadLib(mpvApi.lib)
    mpvApi = ApiMpv()
    erroOut = t("Componente de vídeo (libmpv) incompatível ou incompleto: símbolos obrigatórios ausentes.",
      "Video component (libmpv) is incompatible or incomplete: required symbols are missing.",
      "El componente de video (libmpv) es incompatible o está incompleto: faltan símbolos obligatorios.")
    return false
  mpvLoaded = true
  true

proc mpvFunctions*(erroOut: var string): ApiMpv =
  ## The functions of libmpv. lib == nil: it could not be loaded.
  if loadMpv(erroOut): result = mpvApi
