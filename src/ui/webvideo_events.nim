## Events of the WebView2 of the link video: blocks what is not needed, refuses windows, permissions and downloads.

import winim/lean
import std/strutils
import regras_player, webvideo_page, webvideo_state, webview2_api

const
  AFTER_ERROR_WAIT_MS = 2_000

var
  navigationId = 0'u64  ## the current page: the end of a previous one does not count

proc respond(args: ptr Com[WebResReqVt], codigo: int32, motivo, cabecalhos, corpo: string) =
  if environment == nil: return
  let fluxo = if corpo.len > 0: shCreateMemStream(corpo.cstring, corpo.len.UINT) else: nil
  var resp: pointer
  if SUCCEEDED(environment.vt.criarResposta(environment, fluxo, codigo, wide(motivo), wide(cabecalhos), addr resp)) and
     resp != nil:
    discard args.vt.putResponse(args, resp)
    releaseCom(resp)
  releaseCom(fluxo)

proc onResourceRequest(args: pointer) =
  let a = cast[ptr Com[WebResReqVt]](args)
  var ctx: int32
  discard a.vt.getContexto(a, addr ctx)
  if deveBloquearRecurso(ctx, currentVideo.leve, lightModeReady):
    respond(a, 403, "Blocked", "", "")
    return
  var req: pointer
  if FAILED(a.vt.getRequest(a, addr req)) or req == nil: return
  var uri: LPWSTR
  let r = cast[ptr Com[WebReqVt]](req)
  let url = if SUCCEEDED(r.vt.getUri(r, addr uri)): takeString(uri) else: ""
  releaseCom(req)
  if url.startsWith(SHELL_ADDRESS):
    respond(a, 200, "OK", "Content-Type: text/html; charset=utf-8\r\nCache-Control: no-store", shellHtml)
  elif dominioBloqueado(url):
    respond(a, 403, "Blocked", "", "")

proc onNavigationStart(args: pointer) =
  ## Only web pages: never an app ("intent:", "fb:"...) nor a file of the computer.
  let a = cast[ptr Com[NavInicioVt]](args)
  var uri: LPWSTR
  if FAILED(a.vt.getUri(a, addr uri)): return
  let url = takeString(uri).toLowerAscii()
  for ok in ["https:", "http:", "about:", "blob:", "data:"]:
    if url.startsWith(ok): return
  discard a.vt.putCancel(a, TRUE)

proc onPageNavigation(args: pointer) =
  let a = cast[ptr Com[NavInicioVt]](args)
  discard a.vt.getId(a, addr navigationId)
  onNavigationStart(args)

proc onNavigationEnd(args: pointer) =
  let a = cast[ptr Com[NavFimVt]](args)
  var ok: BOOL
  var erro: int32
  var id: uint64
  discard a.vt.getId(a, addr id)
  if id != navigationId: return
  discard a.vt.getSucesso(a, addr ok)
  discard a.vt.getErro(a, addr erro)
  # 14 = replaced by another navigation (window.stop, redirect)
  if ok != 0 or playbackStarted or lightModeReady or erro == 14: return
  startWaiting(AFTER_ERROR_WAIT_MS)

proc onNewWindow(args: pointer) =
  let a = cast[ptr Com[NovaJanelaVt]](args)
  discard a.vt.putHandled(a, TRUE)

proc onPermissionRequest(args: pointer) =
  let a = cast[ptr Com[PermissaoVt]](args)
  discard a.vt.putEstado(a, 2)  # 2 = deny

proc onDownload(args: pointer) =
  let a = cast[ptr Com[DownloadVt]](args)
  discard a.vt.putCancel(a, TRUE)
  discard a.vt.putHandled(a, TRUE)

proc onProcessFailed(args: pointer) = fail()

proc onWebMessage(args: pointer) =
  let a = cast[ptr Com[MensagemVt]](args)
  var p: LPWSTR
  if SUCCEEDED(a.vt.tryGetString(a, addr p)): onMessage(takeString(p))

proc whileRunning(tratar: proc(args: pointer) {.nimcall.}): ComCallback =
  ## After the end, what WebView2 still sends is ignored.
  result = proc(origem, args: pointer) =
    if not videoEnded: tratar(args)

proc configureWebView*() =
  var st: pointer
  if SUCCEEDED(webView.vt.getSettings(webView, addr st)) and st != nil:
    let s = cast[ptr Com[SettingsVt]](st)
    for desligar in [s.vt.putScriptDialogs, s.vt.putStatusBar, s.vt.putDevTools, s.vt.putMenus,
                     s.vt.putHostObjects, s.vt.putZoom, s.vt.putPaginaErro]:
      discard desligar(s, FALSE)
    releaseCom(st)

  for ctx in [2'i32, 3, 5, 6, 7, 8]: discard webView.vt.addFiltroRecurso(webView, wide("*"), ctx)
  discard webView.vt.addFiltroRecurso(webView, wide(SHELL_ADDRESS & "*"), 0)
  for d in DominiosBloqueados:
    discard webView.vt.addFiltroRecurso(webView, wide("*://*." & d & "/*"), 0)
    discard webView.vt.addFiltroRecurso(webView, wide("*://" & d & "/*"), 0)

  listen(webView.vt.addPedidoRecurso, webView, IidPedidoRecurso, whileRunning(onResourceRequest))
  listen(webView.vt.addNavegacaoInicio, webView, IidNavegacaoInicio, whileRunning(onPageNavigation))
  listen(webView.vt.addQuadroInicio, webView, IidNavegacaoInicio, whileRunning(onNavigationStart))
  listen(webView.vt.addNavegacaoFim, webView, IidNavegacaoFim, whileRunning(onNavigationEnd))
  listen(webView.vt.addNovaJanela, webView, IidNovaJanela, whileRunning(onNewWindow))
  listen(webView.vt.addPermissao, webView, IidPermissao, whileRunning(onPermissionRequest))
  listen(webView.vt.addProcessoCaiu, webView, IidProcessoCaiu, whileRunning(onProcessFailed))
  listen(webView.vt.addMensagem, webView, IidMensagem, whileRunning(onWebMessage))

  var c4: pointer
  var iid = IidCore4
  if SUCCEEDED(webView.vt.qi(webView, addr iid, addr c4)) and c4 != nil:
    let k = cast[ptr Core](c4)
    listen(k.vt.addDownload, k, IidDownload, whileRunning(onDownload))
    releaseCom(c4)

  for js in [scriptVolume(volume), ScriptLeve, ScriptFrames]:
    discard webView.vt.addScriptAoCriar(webView, wide(js), nil)
