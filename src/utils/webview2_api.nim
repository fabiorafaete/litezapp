## The part of WebView2 (the Edge of Windows) that LiteZapp uses: COM tables, ids, and the objects WebView2 calls.
## Nothing here knows about videos.

import winim/lean
import i18n
from registro import registrarExcecao

type
  Hr* = HRESULT
  Token* = object
    value*: int64
  StrOut* = proc(s: pointer, v: ptr LPWSTR): Hr {.stdcall.}
  StrIn* = proc(s: pointer, v: LPCWSTR): Hr {.stdcall.}
  BoolOut* = proc(s: pointer, v: ptr BOOL): Hr {.stdcall.}
  BoolIn* = proc(s: pointer, v: BOOL): Hr {.stdcall.}
  IntOut* = proc(s: pointer, v: ptr int32): Hr {.stdcall.}
  IntIn* = proc(s: pointer, v: int32): Hr {.stdcall.}
  IdOut* = proc(s: pointer, v: ptr uint64): Hr {.stdcall.}
  PtrOut* = proc(s: pointer, v: ptr pointer): Hr {.stdcall.}
  PtrIn* = proc(s: pointer, v: pointer): Hr {.stdcall.}
  Simples* = proc(s: pointer): Hr {.stdcall.}
  AddEvt* = proc(s: pointer, h: pointer, t: ptr Token): Hr {.stdcall.}
  Script* = proc(s: pointer, js: LPCWSTR, h: pointer): Hr {.stdcall.}
  QiProc* = proc(s: pointer, r: ptr GUID, p: ptr pointer): Hr {.stdcall.}
  UnkProc* = proc(s: pointer): ULONG {.stdcall.}

  Com*[V] = object
    vt*: ptr V

  # Tables of WebView2.h (Microsoft.Web.WebView2 1.0.4402): only the fields in use, the rest is padding.
  UnkVt* = object
    qi*: QiProc
    addRef*, release*: UnkProc

  SettingsVt* = object
    pad0*: array[8, pointer]
    putScriptDialogs*: BoolIn       # 8
    pad1*: pointer
    putStatusBar*: BoolIn           # 10
    pad2*: pointer
    putDevTools*: BoolIn            # 12
    pad3*: pointer
    putMenus*: BoolIn               # 14
    pad4*: pointer
    putHostObjects*: BoolIn         # 16
    pad5*: pointer
    putZoom*: BoolIn                # 18
    pad6*: pointer
    putPaginaErro*: BoolIn          # 20

  WebReqVt* = object
    pad0*: array[3, pointer]
    getUri*: StrOut

  WebResReqVt* = object
    pad0*: array[3, pointer]
    getRequest*: PtrOut             # 3
    getResponse*: pointer
    putResponse*: PtrIn             # 5
    pad1*: pointer
    getContexto*: IntOut            # 7

  NovaJanelaVt* = object
    pad0*: array[6, pointer]
    putHandled*: BoolIn             # 6

  NavInicioVt* = object
    pad0*: array[3, pointer]
    getUri*: StrOut                 # 3
    pad1*: array[4, pointer]
    putCancel*: BoolIn              # 8
    getId*: IdOut                   # 9

  NavFimVt* = object
    pad0*: array[3, pointer]
    getSucesso*: BoolOut            # 3
    getErro*: IntOut                # 4
    getId*: IdOut                   # 5

  MensagemVt* = object
    pad0*: array[5, pointer]
    tryGetString*: StrOut           # 5

  PermissaoVt* = object
    pad0*: array[7, pointer]
    putEstado*: IntIn               # 7

  DownloadVt* = object
    pad0*: array[5, pointer]
    putCancel*: BoolIn              # 5
    pad1*: array[3, pointer]
    putHandled*: BoolIn             # 9

  OpcoesControleVt* = object
    pad0*: array[6, pointer]
    putInPrivate*: BoolIn           # 6

  AmbienteVt* = object              # ICoreWebView2Environment10
    pad0*: array[4, pointer]
    criarResposta*: proc(s, conteudo: pointer, codigo: int32, motivo, cabecalhos: LPCWSTR,
                        resp: ptr pointer): Hr {.stdcall.}                                # 4
    pad1*: array[15, pointer]
    criarOpcoesControle*: PtrOut                                                           # 20
    criarControle*: proc(s: pointer, w: HWND, opcoes, h: pointer): Hr {.stdcall.}          # 21

  ControleVt* = object
    pad0*: array[4, pointer]
    putIsVisible*: BoolIn           # 4
    pad1*: pointer
    putBounds*: proc(s: pointer, r: RECT): Hr {.stdcall.}                                  # 6
    pad2*: array[17, pointer]
    close*: Simples                 # 24
    getCore*: PtrOut                # 25

  CoreVt* = object                  # ICoreWebView2; addDownload only in ICoreWebView2_4
    qi*: QiProc
    pad0*: array[2, pointer]
    getSettings*: PtrOut            # 3
    pad1*: pointer
    navigate*: StrIn                # 5
    pad2*: pointer
    addNavegacaoInicio*: AddEvt     # 7
    pad3*: array[7, pointer]
    addNavegacaoFim*: AddEvt        # 15
    pad4*: pointer
    addQuadroInicio*: AddEvt        # 17
    pad5*: array[5, pointer]
    addPermissao*: AddEvt           # 23
    pad6*: pointer
    addProcessoCaiu*: AddEvt        # 25
    pad7*: pointer
    addScriptAoCriar*: Script       # 27
    pad8*: pointer
    executarScript*: Script         # 29
    pad9*: array[4, pointer]
    addMensagem*: AddEvt            # 34
    pad10*: array[2, pointer]
    getPidNavegador*: IntOut        # 37
    pad11*: array[6, pointer]
    addNovaJanela*: AddEvt          # 44
    pad12*: array[10, pointer]
    addPedidoRecurso*: AddEvt       # 55
    pad13*: pointer
    addFiltroRecurso*: proc(s: pointer, uri: LPCWSTR, ctx: int32): Hr {.stdcall.}          # 57
    pad14*: array[17, pointer]
    addDownload*: AddEvt            # 75

  Ambiente* = Com[AmbienteVt]
  Controle* = Com[ControleVt]
  Core* = Com[CoreVt]

static:
  doAssert offsetof(SettingsVt, putPaginaErro) == 20 * sizeof(pointer)
  doAssert offsetof(AmbienteVt, criarControle) == 21 * sizeof(pointer)
  doAssert offsetof(ControleVt, getCore) == 25 * sizeof(pointer)
  doAssert offsetof(CoreVt, addPedidoRecurso) == 55 * sizeof(pointer)
  doAssert offsetof(CoreVt, addDownload) == 75 * sizeof(pointer)

let
  IidUnknown* = DEFINE_GUID("00000000-0000-0000-C000-000000000046")
  IidAmbientePronto* = DEFINE_GUID("4E8A3389-C9D8-4BD2-B6B5-124FEE6CC14D")
  IidAmbiente10* = DEFINE_GUID("EE0EB9DF-6F12-46CE-B53F-3F47B9C928E0")
  IidControlePronto* = DEFINE_GUID("6C4819F3-C9B7-4260-8127-C9F5BDE7F68C")
  IidNavegacaoInicio* = DEFINE_GUID("9ADBE429-F36D-432B-9DDC-F8881FBD76E3")
  IidNavegacaoFim* = DEFINE_GUID("D33A35BF-1C49-4F98-93AB-006E0533FE1C")
  IidNovaJanela* = DEFINE_GUID("D4C185FE-C81C-4989-97AF-2D3FA7AB5651")
  IidMensagem* = DEFINE_GUID("57213F19-00E6-49FA-8E07-898EA01ECBD2")
  IidPermissao* = DEFINE_GUID("15E1C6A3-C72A-4DF3-91D7-D097FBEC6BFD")
  IidProcessoCaiu* = DEFINE_GUID("79E0AEA4-990B-42D9-AA1D-0FCC2E5BC7F1")
  IidDownload* = DEFINE_GUID("EFEDC989-C396-41CA-83F7-07F845A55724")
  IidCore4* = DEFINE_GUID("20D02D59-6DF2-42DC-BD06-F98A694B1302")
  IidOpcoes* = DEFINE_GUID("2FDE08A8-1E9A-4766-8C05-95A9CEB9D1C5")
  IidPedidoRecurso* = DEFINE_GUID("AB00B74C-15F1-4646-80E8-E76341D25D71")

proc coInitializeEx*(reservado: pointer, modelo: DWORD): HRESULT {.stdcall, dynlib: "ole32", importc: "CoInitializeEx".}
proc coUninitialize*() {.stdcall, dynlib: "ole32", importc: "CoUninitialize".}
proc coTaskMemAlloc*(n: SIZE_T): pointer {.stdcall, dynlib: "ole32", importc: "CoTaskMemAlloc".}
proc coTaskMemFree*(p: pointer) {.stdcall, dynlib: "ole32", importc: "CoTaskMemFree".}
proc shCreateMemStream*(p: pointer, n: UINT): pointer {.stdcall, dynlib: "shlwapi", importc: "SHCreateMemStream".}

var browserArgs* = ""          ## command line of Edge

proc wide*(s: string): WideCStringObj = newWideCString(s)

proc takeString*(p: LPWSTR): string =
  if p == nil: return ""
  result = $cast[WideCString](p)
  coTaskMemFree(p)

proc releaseCom*(p: pointer) =
  if p != nil: discard cast[ptr Com[UnkVt]](p).vt.release(p)

proc sameGuid*(a: ptr GUID, b: GUID): bool =
  var g = b
  equalMem(a, addr g, sizeof(GUID))

type
  ComCallback* = proc(a, b: pointer) {.closure.}
  CallbackBox = ref object
    cb: ComCallback
  Listener* = object
    vt: ptr ListenerVt
    refs: ULONG
    iid: GUID
    caixa: CallbackBox
  ListenerVt = object
    qi: proc(s: ptr Listener, r: ptr GUID, p: ptr pointer): Hr {.stdcall.}
    addRef: proc(s: ptr Listener): ULONG {.stdcall.}
    release: proc(s: ptr Listener): ULONG {.stdcall.}
    invoke: proc(s: ptr Listener, a, b: pointer): Hr {.stdcall.}

proc listenerQi(s: ptr Listener, r: ptr GUID, p: ptr pointer): Hr {.stdcall.} =
  if sameGuid(r, IidUnknown) or sameGuid(r, s.iid):
    p[] = s
    inc s.refs
    return S_OK
  p[] = nil
  E_NOINTERFACE

proc listenerAddRef(s: ptr Listener): ULONG {.stdcall.} =
  inc s.refs
  s.refs

proc listenerRelease*(s: ptr Listener): ULONG {.stdcall.} =
  dec s.refs
  result = s.refs
  if result == 0:
    s.caixa = nil
    dealloc(s)

proc listenerInvoke(s: ptr Listener, a, b: pointer): Hr {.stdcall.} =
  let caixa = s.caixa     # closing the player inside the callback may free this object
  try: caixa.cb(a, b)
  except Exception: registrarExcecao("Aviso do WebView2")
  S_OK

var listenerVt = ListenerVt(qi: listenerQi, addRef: listenerAddRef, release: listenerRelease, invoke: listenerInvoke)

proc newListener*(iid: GUID, cb: ComCallback): ptr Listener =
  result = cast[ptr Listener](alloc0(sizeof(Listener)))
  result.vt = addr listenerVt
  result.refs = 1
  result.iid = iid
  result.caixa = CallbackBox(cb: cb)

proc listen*(add: AddEvt, objeto: pointer, iid: GUID, cb: ComCallback) =
  var tok: Token
  let o = newListener(iid, cb)
  discard add(objeto, o, addr tok)
  discard listenerRelease(o)          # from here on WebView2 holds it

type
  OpcoesVt = object
    qi: QiProc
    addRef, release: UnkProc
    getArgs: StrOut
    putArgs: StrIn
    getIdioma: StrOut
    putIdioma: StrIn
    getVersao: StrOut
    putVersao: StrIn
    getSso: BoolOut
    putSso: BoolIn

proc comString(s: string): LPWSTR =
  let w = wide(s)
  let bytes = (w.len + 1) * 2
  result = cast[LPWSTR](coTaskMemAlloc(SIZE_T(bytes)))
  if result != nil: copyMem(result, cast[pointer](toWideCString(w)), bytes)

proc opQi(s: pointer, r: ptr GUID, p: ptr pointer): Hr {.stdcall.} =
  if sameGuid(r, IidUnknown) or sameGuid(r, IidOpcoes):
    p[] = s
    return S_OK
  p[] = nil
  E_NOINTERFACE
proc opRef(s: pointer): ULONG {.stdcall.} = 1
proc opArgs(s: pointer, v: ptr LPWSTR): Hr {.stdcall.} = v[] = comString(browserArgs)
proc opIdioma(s: pointer, v: ptr LPWSTR): Hr {.stdcall.} = v[] = comString(t("pt-BR", "en-US", "es-ES"))
proc opVersao(s: pointer, v: ptr LPWSTR): Hr {.stdcall.} = v[] = comString("86.0.616.0")
proc opSso(s: pointer, v: ptr BOOL): Hr {.stdcall.} = v[] = FALSE
proc opPutStr(s: pointer, v: LPCWSTR): Hr {.stdcall.} = S_OK
proc opPutBool(s: pointer, v: BOOL): Hr {.stdcall.} = S_OK

var
  opcoesVt = OpcoesVt(qi: opQi, addRef: opRef, release: opRef, getArgs: opArgs, putArgs: opPutStr,
                      getIdioma: opIdioma, putIdioma: opPutStr, getVersao: opVersao, putVersao: opPutStr,
                      getSso: opSso, putSso: opPutBool)
  environmentOptions* = Com[OpcoesVt](vt: addr opcoesVt)
