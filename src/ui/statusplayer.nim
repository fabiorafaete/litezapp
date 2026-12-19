## Player interno leve de Status para LiteZapp (imagem GDI+, vídeo libmpv sob demanda e texto estilizado).
## Áudio/voz delega integralmente ao módulo `audio.nim` e acessos de rede passam pelos callbacks do Neonize.
import winim/lean
import std/[os, strutils, locks, dynlib]
import acessibilidade, winutil, audio, qrview, registro, i18n

const
  WM_STATUS_PRONTO* = (WM_APP + 41).UINT
  TIMER_MPV_STATUS = 901.UINT_PTR
  INTERVALO_MPV_MS = 45.UINT

  GDI_HALFTONE = 4'i32
  GDI_TRANSPARENT = 1'i32
  GDI_CLEARTYPE = 5.DWORD
  COR_TEXTO_PADRAO = 0x00545E07'u32   ## #075E54 em COLORREF (BGR)

  # Constantes oficiais de libmpv (client.h)
  MPV_FORMAT_FLAG = 3.cint
  MPV_FORMAT_DOUBLE = 5.cint
  MPV_EVENT_NONE = 0.cint
  MPV_EVENT_SHUTDOWN = 1.cint
  MPV_EVENT_END_FILE = 7.cint
  MPV_END_FILE_REASON_EOF = 0.cint
  MPV_END_FILE_REASON_ERROR = 4.cint

type
  ModoCanvasStatus* = enum
    mcsVazio
    mcsResumo
    mcsCarregando
    mcsTexto
    mcsImagem
    mcsVideo
    mcsAudio
    mcsErro

  ItemPlayerStatus* = object
    contato*, chatId*, tipo*, texto*, horario*, messageId*: string
    media*: bool
    jaVisto*: bool
    fromMe*: bool
    viewCount*: int
    curtidasCount*: int
    reacaoMinha*: string
    corFundo*, corTexto*: uint32
    indice*, total*: int

  CallbackBaixarMidia* = proc (chatId, messageId, pastaCache: string, erroOut: var string): string {.nimcall, gcsafe.}
  CallbackMarcarVisto* = proc (chatId, messageId: string)
  CallbackFimMidia* = proc ()

  BufStatus = object
    n: int
    buf: array[512, char]

  PedidoDownloadRaw = object
    geracao: int
    chatId, messageId, pastaCache: BufStatus
    hwndAlvo: HWND
    prefetch: bool
    baixarCb: CallbackBaixarMidia

  PedidoDownloadStatus = object
    geracao: int
    chatId, messageId, pastaCache: string
    hwndAlvo: HWND
    prefetch: bool
    baixarCb: CallbackBaixarMidia

  MpvEvent {.bycopy.} = object
    eventId: cint
    error: cint
    replyUserdata: uint64
    data: pointer

  MpvEndFileData {.bycopy.} = object
    reason: cint
    error: cint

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
    getProp: FnMpvGetProp
    cmd*: FnMpvCmd
    waitEv: FnMpvWaitEv

# GDI+ (gdiplus.dll já é inicializada por qrview.iniciarGdiplus na main)
proc gdipBitmapDeArquivo(filename: pointer, bitmap: ptr pointer): int32
  {.stdcall, dynlib: "gdiplus.dll", importc: "GdipCreateBitmapFromFile".}
proc gdipHbitmapDeBitmap(bitmap: pointer, hbm: ptr HBITMAP, background: uint32): int32
  {.stdcall, dynlib: "gdiplus.dll", importc: "GdipCreateHBITMAPFromBitmap".}
proc gdipLiberarImagem(image: pointer): int32
  {.stdcall, dynlib: "gdiplus.dll", importc: "GdipDisposeImage".}
proc notifyWinEventPlayer(event: DWORD, hwnd: HWND, idObject, idChild: int32)
  {.stdcall, dynlib: "user32", importc: "NotifyWinEvent".}

var
  hwndCanvas*: HWND
  hwndVideoHost: HWND
  modoAtual = mcsVazio
  itemAtual: ItemPlayerStatus
  textoResumo = ""
  textoErro = ""
  hbmImagem: HBITMAP = 0
  arquivoEmUso = ""
  statusMarcadoVisto = false
  prefixoFalaAtivo = ""
  falarInterrompendo = true
  videoPausado = false
  mpvCtx: pointer = nil
  mpvApi: ApiMpv
  mpvCarregou = false

  cbMarcarVisto*: CallbackMarcarVisto
  cbFimMidia*: CallbackFimMidia
  cbEstadoMudou*: CallbackFimMidia

  # Worker único de download com fila protegida por Lock/Cond (buffers não-GC entre threads)
  lockDl: Lock
  condDl: Cond
  workerIniciado = false
  encerrarWorker = false
  geracaoDl = 0
  temAtualDl = false
  reqAtualDl: PedidoDownloadRaw
  prefetchFilaDl: array[12, PedidoDownloadRaw]
  prefetchIniDl = 0
  prefetchCountDl = 0
  resTemDl = false
  resGeracaoDl = 0
  resCamDl, resErrDl, baixandoMsgIdDl: BufStatus
  workerThread: Thread[void]
  geracaoUi = 0

initLock(lockDl)
initCond(condDl)

proc gravarBuf(dst: var BufStatus, s: string) =
  dst.n = min(s.len, dst.buf.len)
  if dst.n > 0:
    copyMem(addr dst.buf[0], unsafeAddr s[0], dst.n)

proc lerBuf(src: BufStatus): string =
  if src.n <= 0: return ""
  result = newString(src.n)
  copyMem(addr result[0], unsafeAddr src.buf[0], src.n)

proc pastaCacheStatus*(): string =
  getTempDir() / "LiteZapp" / "Status"

proc ehStatusDeAudioTipo*(tipo: string): bool =
  tipo.toLowerAscii() in ["ptt", "audio"]

proc ehStatusDeVideoTipo*(tipo: string): bool =
  tipo.toLowerAscii() in ["video", "gif"]

proc ehStatusGifTipo*(tipo: string): bool =
  tipo.toLowerAscii() == "gif"

proc ehStatusDeImagemTipo*(tipo: string): bool =
  tipo.toLowerAscii() in ["image", "sticker"]

proc rotuloTipoStatus*(tipo: string): string =
  case tipo.toLowerAscii()
  of "image": t("Imagem", "Image", "Imagen")
  of "sticker": t("Figurinha", "Sticker", "Sticker")
  of "video": t("Vídeo", "Video", "Video")
  of "gif": "GIF"
  of "ptt": t("Mensagem de voz", "Voice message", "Mensaje de voz")
  of "audio": t("Áudio", "Audio", "Audio")
  of "chat", "text": t("Texto", "Text", "Texto")
  else: (if tipo.len > 0: tipo else: t("Status", "Status", "Estado"))

proc argbParaColorRef(argb: uint32, padrao: COLORREF): COLORREF =
  if argb == 0: return padrao
  let r = (argb shr 16) and 0xFF'u32
  let g = (argb shr 8) and 0xFF'u32
  let b = argb and 0xFF'u32
  COLORREF((b shl 16) or (g shl 8) or r)

proc corContrastePara(bg: COLORREF): COLORREF =
  let u = uint32(bg)
  let r = float(u and 0xFF'u32)
  let g = float((u shr 8) and 0xFF'u32)
  let b = float((u shr 16) and 0xFF'u32)
  let lum = 0.299 * r + 0.587 * g + 0.114 * b
  if lum > 155.0: COLORREF(0x00111111) else: COLORREF(0x00FFFFFF)

proc textoSeguroExibicao*(s: string): string =
  let t = s.strip()
  if t.len == 0: return ""
  if t.len > 256 and t.allCharsInSet({'A'..'Z', 'a'..'z', '0'..'9', '+', '/', '=', '-', '_'}):
    return "[conteúdo da mídia]"
  t

proc textoCaixaStatusAtual*(): string =
  ## Texto ou legenda do Status atual para leitura por caractere/palavra e cópia.
  if modoAtual in {mcsVazio, mcsResumo, mcsErro}: return ""
  let t = textoSeguroExibicao(itemAtual.texto)
  if t == "[conteúdo da mídia]": return ""
  t

proc leitorCanvasAtivo(): bool =
  hwndCanvas != 0 and (leitorDeTelaAtivo() or nvdaAtivo())

proc atualizarNomeAcessivel(desc: string, emitirEvento: bool = false) =
  if hwndCanvas == 0: return
  setWinText(hwndCanvas, desc)
  if emitirEvento:
    notifyWinEventPlayer(DWORD(0x800C), hwndCanvas, -4'i32, 0'i32)

proc liberarBitmapStatus() =
  if hbmImagem != 0:
    discard DeleteObject(hbmImagem)
    hbmImagem = 0

proc carregarLibMpv(erroOut: var string): bool =
  ## Carrega libmpv sob demanda verificando todos os símbolos necessários.
  erroOut = ""
  if mpvCarregou and mpvApi.lib != nil: return true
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
  mpvCarregou = true
  true

proc obterApiMpv*(erroOut: var string): ApiMpv =
  ## A mesma libmpv do player de Status, para outros módulos (vídeo da ligação). lib == nil: falhou.
  if carregarLibMpv(erroOut): result = mpvApi

proc cmdMpv(args: openArray[string]): bool =
  if mpvCtx == nil or mpvApi.cmd == nil: return false
  var cstrs = newSeq[cstring](args.len + 1)
  for i, a in args: cstrs[i] = a.cstring
  cstrs[args.len] = nil
  mpvApi.cmd(mpvCtx, cast[ptr cstring](cstrs[0].addr)) >= 0

proc pararVideoMpv(ocultarHost = true) =
  if hwndCanvas != 0:
    discard KillTimer(hwndCanvas, TIMER_MPV_STATUS)
  if mpvCtx != nil:
    discard cmdMpv(["stop"])
  videoPausado = false
  if ocultarHost and hwndVideoHost != 0:
    discard ShowWindow(hwndVideoHost, SW_HIDE)

proc destruirMpv*() =
  pararVideoMpv(true)
  if mpvCtx != nil and mpvApi.terminate != nil:
    mpvApi.terminate(mpvCtx)
    mpvCtx = nil

proc garantirInstanciaMpv(erroOut: var string): bool =
  if not carregarLibMpv(erroOut): return false
  if mpvCtx != nil: return true
  if hwndVideoHost == 0:
    erroOut = t("Área de vídeo indisponível.", "Video area unavailable.", "Área de video no disponible.")
    return false
  let ctx = mpvApi.create()
  if ctx == nil:
    erroOut = t("Não consegui criar a instância do reprodutor de vídeo.", "Could not create the video player instance.", "No pude crear la instancia del reproductor de video.")
    return false
  let widStr = $cast[int64](hwndVideoHost)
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
  mpvCtx = ctx
  true

proc mpvDefinirVolume*(vol: int) =
  if mpvCtx == nil or mpvApi.setProp == nil: return
  var v = cdouble(max(0, min(100, vol)))
  discard mpvApi.setProp(mpvCtx, "volume", MPV_FORMAT_DOUBLE, v.addr)

proc iniciarVideoMpv(caminho: string, erroOut: var string): bool =
  if not garantirInstanciaMpv(erroOut): return false
  if hwndVideoHost != 0:
    discard ShowWindow(hwndVideoHost, SW_SHOW)
  mpvDefinirVolume(volumeReproducao)
  var pFlag: cint = 0
  discard mpvApi.setProp(mpvCtx, "pause", MPV_FORMAT_FLAG, pFlag.addr)
  videoPausado = false
  # GIF / figurinha animada: repete como no WhatsApp e não avança sozinho (igual à imagem).
  discard cmdMpv(["set", "loop-file", (if ehStatusGifTipo(itemAtual.tipo): "inf" else: "no")])
  if not cmdMpv(["loadfile", caminho, "replace"]):
    erroOut = t("O componente de vídeo não conseguiu abrir este arquivo.", "The video component could not open this file.", "El componente de video no pudo abrir este archivo.")
    pararVideoMpv(true)
    return false
  if hwndCanvas != 0:
    discard SetTimer(hwndCanvas, TIMER_MPV_STATUS, INTERVALO_MPV_MS, nil)
  true

proc definirErroCanvas(msg: string)

proc processarEventosMpv() =
  if mpvCtx == nil or mpvApi.waitEv == nil or modoAtual != mcsVideo: return
  while true:
    let ev = mpvApi.waitEv(mpvCtx, 0.0)
    if ev == nil or ev.eventId == MPV_EVENT_NONE: break
    case ev.eventId
    of MPV_EVENT_SHUTDOWN:
      destruirMpv()
      break
    of MPV_EVENT_END_FILE:
      if ev.data != nil:
        let ef = cast[ptr MpvEndFileData](ev.data)
        if ef.reason == MPV_END_FILE_REASON_EOF:
          pararVideoMpv(true)
          arquivoEmUso = ""
          if cbFimMidia != nil: cbFimMidia()
          return
        elif ef.reason == MPV_END_FILE_REASON_ERROR:
          pararVideoMpv(true)
          arquivoEmUso = ""
          definirErroCanvas(t("Erro ao reproduzir o vídeo deste Status.", "Error playing this Status video.", "Error al reproducir el video de este estado."))
          return
    else: discard

proc lerPedidoRaw(r: PedidoDownloadRaw): PedidoDownloadStatus =
  PedidoDownloadStatus(
    geracao: r.geracao,
    chatId: lerBuf(r.chatId),
    messageId: lerBuf(r.messageId),
    pastaCache: lerBuf(r.pastaCache),
    hwndAlvo: r.hwndAlvo,
    prefetch: r.prefetch,
    baixarCb: r.baixarCb
  )

proc gravarPedidoRaw(ger: int, chatId, messageId, pasta: string,
                     hwndAlvo: HWND, prefetch: bool, cb: CallbackBaixarMidia): PedidoDownloadRaw =
  result.geracao = ger
  gravarBuf(result.chatId, chatId)
  gravarBuf(result.messageId, messageId)
  gravarBuf(result.pastaCache, pasta)
  result.hwndAlvo = hwndAlvo
  result.prefetch = prefetch
  result.baixarCb = cb

proc workerDownloadProc() {.thread.} =
  ## Thread única persistente: atende primeiro o item atual e depois o prefetch N+1 sem bloquear a UI.
  while true:
    var raw: PedidoDownloadRaw
    acquire(lockDl)
    try:
      while not encerrarWorker and not temAtualDl and prefetchCountDl == 0:
        wait(condDl, lockDl)
      if encerrarWorker: break
      if temAtualDl:
        raw = reqAtualDl
        temAtualDl = false
      else:
        raw = prefetchFilaDl[prefetchIniDl]
        prefetchIniDl = (prefetchIniDl + 1) mod prefetchFilaDl.len
        dec prefetchCountDl
      baixandoMsgIdDl = raw.messageId
    finally:
      release(lockDl)

    let req = lerPedidoRaw(raw)
    var erro = ""
    var caminho = ""
    try:
      if req.baixarCb != nil:
        try:
          caminho = req.baixarCb(req.chatId, req.messageId, req.pastaCache, erro)
        except CatchableError as ex:
          erro = t("Falha ao baixar a mídia: ", "Failed to download the media: ", "Error al descargar el archivo: ") & ex.msg
      else:
        erro = t("Callback de download não configurado.", "Download callback is not set.", "La función de descarga no está configurada.")
    finally:
      acquire(lockDl)
      baixandoMsgIdDl.n = 0
      release(lockDl)

    if req.prefetch: continue

    var postar = false
    acquire(lockDl)
    try:
      if req.geracao == geracaoDl and req.hwndAlvo != 0:
        resTemDl = true
        resGeracaoDl = req.geracao
        gravarBuf(resCamDl, caminho)
        gravarBuf(resErrDl, erro)
        postar = true
    finally:
      release(lockDl)
    if postar:
      discard PostMessageW(req.hwndAlvo, WM_STATUS_PRONTO, req.geracao.WPARAM, 0)

proc garantirWorkerDownload() =
  if workerIniciado: return
  workerIniciado = true
  encerrarWorker = false
  createThread(workerThread, workerDownloadProc)

proc cancelarDownloadsStatus*() =
  ## Invalida downloads obsoletos ao trocar de status ou fechar o player.
  inc geracaoUi
  acquire(lockDl)
  try:
    inc geracaoDl
    temAtualDl = false
    prefetchIniDl = 0
    prefetchCountDl = 0
    resTemDl = false
  finally:
    release(lockDl)

proc solicitarDownloadAtual(chatId, messageId: string, cb: CallbackBaixarMidia) =
  garantirWorkerDownload()
  inc geracaoUi
  let ger = geracaoUi
  acquire(lockDl)
  try:
    geracaoDl = ger
    temAtualDl = true
    reqAtualDl = gravarPedidoRaw(ger, chatId, messageId, pastaCacheStatus(), hwndCanvas, false, cb)
    signal(condDl)
  finally:
    release(lockDl)

proc agendarPrefetchStatus*(chatId, messageId: string, cb: CallbackBaixarMidia) =
  ## Pré-carrega em segundo plano a mídia dos próximos itens sem bloquear o item atual ou a UI.
  if chatId.len == 0 or messageId.len == 0 or cb == nil: return
  garantirWorkerDownload()
  acquire(lockDl)
  try:
    for i in 0 ..< prefetchCountDl:
      let slot = (prefetchIniDl + i) mod prefetchFilaDl.len
      if lerBuf(prefetchFilaDl[slot].messageId) == messageId:
        return
    if lerBuf(baixandoMsgIdDl) == messageId: return
    if prefetchCountDl >= prefetchFilaDl.len:
      prefetchIniDl = (prefetchIniDl + 1) mod prefetchFilaDl.len
      dec prefetchCountDl
    let fim = (prefetchIniDl + prefetchCountDl) mod prefetchFilaDl.len
    prefetchFilaDl[fim] = gravarPedidoRaw(geracaoDl, chatId, messageId, pastaCacheStatus(), 0, true, cb)
    inc prefetchCountDl
    signal(condDl)
  finally:
    release(lockDl)

proc pararMidiaStatus*() =
  cancelarDownloadsStatus()
  pararVideoMpv(true)
  pararReproducao()
  liberarBitmapStatus()
  arquivoEmUso = ""

proc limparCacheStatus*() =
  ## Remove arquivos em cache ao fechar, preservando o arquivo ainda em uso caso exista.
  let pasta = pastaCacheStatus()
  if not dirExists(pasta): return
  let emUsoNorm = if arquivoEmUso.len > 0: arquivoEmUso.toLowerAscii() else: ""
  try:
    for arq in walkFiles(pasta / "*"):
      if emUsoNorm.len > 0 and arq.toLowerAscii() == emUsoNorm: continue
      try: removeFile(arq)
      except CatchableError: discard
  except CatchableError: discard

proc encerrarStatusPlayer*() =
  ## Encerra libmpv, thread única de download e cache residual ao sair do aplicativo.
  pararMidiaStatus()
  destruirMpv()
  if workerIniciado:
    acquire(lockDl)
    try:
      encerrarWorker = true
      signal(condDl)
    finally:
      release(lockDl)
    joinThread(workerThread)
    workerIniciado = false
  limparCacheStatus()

proc carregarImagemGdiplus(caminho: string, erroOut: var string): bool =
  ## Decodifica a imagem com GDI+, converte para HBITMAP opaco e libera o objeto GDI+ imediatamente.
  erroOut = ""
  if not gdiplusPronto():
    erroOut = t("GDI+ não inicializado para exibir imagens.", "GDI+ is not ready to show images.", "GDI+ no está listo para mostrar imágenes.")
    return false
  if not fileExists(caminho):
    erroOut = t("Arquivo de imagem não encontrado.", "Image file not found.", "Archivo de imagen no encontrado.")
    return false
  var wp = utf8ToWchar(caminho)
  var bmp: pointer = nil
  if gdipBitmapDeArquivo(cast[pointer](wp[0].addr), bmp.addr) != 0 or bmp == nil:
    erroOut = t("Não consegui decodificar esta imagem.", "Could not decode this image.", "No pude decodificar esta imagen.")
    return false
  var h: HBITMAP = 0
  let st = gdipHbitmapDeBitmap(bmp, h.addr, 0xFF121212'u32)
  discard gdipLiberarImagem(bmp)
  if st != 0 or h == 0:
    erroOut = t("Falha ao preparar a imagem na tela.", "Failed to prepare the image on screen.", "Error al preparar la imagen en la pantalla.")
    return false
  liberarBitmapStatus()
  hbmImagem = h
  true

proc ehCoracaoReacao(s: string): bool {.inline.} =
  s in ["❤️", "❤", "💚", "🩷", "🩵", "💜", "💙", "🧡", "💛", "🖤", "🤍", "🤎"]

proc textoLeituraAtual*(): string =
  if itemAtual.fromMe:
    let viewsTxt =
      if itemAtual.viewCount == 1: t("1 visualização", "1 view", "1 visualización")
      else: $itemAtual.viewCount & t(" visualizações", " views", " visualizaciones")
    let curtTxt =
      if itemAtual.curtidasCount == 1: t(", 1 curtida ❤️", ", 1 like ❤️", ", 1 me gusta ❤️")
      elif itemAtual.curtidasCount > 1: ", " & $itemAtual.curtidasCount & t(" curtidas ❤️", " likes ❤️", " me gusta ❤️")
      else: ""
    let horaTxt = if itemAtual.horario.len > 0: ", " & itemAtual.horario else: ""
    let msg = textoSeguroExibicao(itemAtual.texto)
    result = t("Meu status, ", "My status, ", "Mi estado, ") & rotuloTipoStatus(itemAtual.tipo) & horaTxt & ", " & viewsTxt & curtTxt & "."
    if msg.len > 0: result &= " " & msg
    return
  let cab = itemAtual.contato & t(", status ", ", status ", ", estado ") & $itemAtual.indice & t(" de ", " of ", " de ") & $itemAtual.total &
    ". " & rotuloTipoStatus(itemAtual.tipo)
  let msg = textoSeguroExibicao(itemAtual.texto)
  result = cab
  if itemAtual.horario.len > 0: result &= ", " & itemAtual.horario
  if msg.len > 0: result &= ". " & msg
  if ehCoracaoReacao(itemAtual.reacaoMinha): result &= t(", curtido ❤️", ", liked ❤️", ", te gustó ❤️")

proc atualizarReacaoItemAtualPlayer*(statusId, emoji: string) =
  if statusId.len == 0 or itemAtual.messageId != statusId: return
  itemAtual.reacaoMinha = emoji
  if modoAtual in {mcsTexto, mcsImagem, mcsAudio, mcsVideo, mcsCarregando} and
     hwndCanvas != 0 and GetFocus() != hwndCanvas:
    atualizarNomeAcessivel(textoLeituraAtual(), emitirEvento = false)
  if hwndCanvas != 0: discard InvalidateRect(hwndCanvas, nil, FALSE)

proc atualizarCurtidasItemAtualPlayer*(statusId: string, curtidasCount: int) =
  if statusId.len == 0 or itemAtual.messageId != statusId: return
  itemAtual.curtidasCount = max(0, curtidasCount)
  if modoAtual in {mcsTexto, mcsImagem, mcsAudio, mcsVideo, mcsCarregando} and
     hwndCanvas != 0 and GetFocus() != hwndCanvas:
    atualizarNomeAcessivel(textoLeituraAtual(), emitirEvento = false)
  if hwndCanvas != 0: discard InvalidateRect(hwndCanvas, nil, FALSE)

proc repetirLeituraStatus*() =
  case modoAtual
  of mcsVazio: falar(t("Nenhum status em reprodução.", "No status playing.", "Ningún estado en reproducción."))
  of mcsResumo:
    if textoResumo.len > 0: falar(textoResumo)
    else: falar(t("Selecione um contato na lista de status.", "Select a contact in the status list.", "Selecciona un contacto en la lista de estados."))
  of mcsCarregando:
    falar(textoLeituraAtual() & t(". Carregando.", ". Loading.", ". Cargando."))
  of mcsErro:
    falar(if textoErro.len > 0: textoErro else: t("Erro ao abrir status.", "Error opening status.", "Error al abrir el estado."))
  else:
    falar(textoLeituraAtual())

proc playerTemMidiaTemporal*(): bool =
  modoAtual in {mcsVideo, mcsAudio}

proc playerStatusPausado*(): bool =
  case modoAtual
  of mcsVideo: videoPausado
  of mcsAudio: pausado
  else: false

proc playerPodePausar*(): bool =
  modoAtual in {mcsVideo, mcsAudio}

proc definirPausaPlayerStatus*(pausar: bool, anunciar: bool = false): bool =
  ## Pausa ou retoma o áudio/vídeo atual do Status, anunciando o novo estado apenas quando solicitado.
  case modoAtual
  of mcsAudio:
    if pausar and not pausado:
      if not pausarReproducao(): return false
    elif not pausar and pausado:
      if not retomarReproducao(): return false
    if anunciar: falar(if pausado: t("Pausado.", "Paused.", "Pausado.") else: t("Retomado.", "Resumed.", "Reanudado."))
    return true
  of mcsVideo:
    if mpvCtx != nil and mpvApi.setProp != nil:
      if videoPausado != pausar:
        videoPausado = pausar
        var flag: cint = if videoPausado: 1 else: 0
        discard mpvApi.setProp(mpvCtx, "pause", MPV_FORMAT_FLAG, flag.addr)
      if anunciar: falar(if videoPausado: t("Pausado.", "Paused.", "Pausado.") else: t("Retomado.", "Resumed.", "Reanudado."))
      return true
  else: discard
  false

proc alternarPausaPlayerStatus*(): bool =
  definirPausaPlayerStatus(not playerStatusPausado(), anunciar = true)

proc buscarPlayerStatus*(deltaSeg: float): bool =
  case modoAtual
  of mcsAudio:
    if tocando:
      discard buscarRelativo(deltaSeg)
      falar(textoPosicaoAudio(), false)
      return true
  of mcsVideo:
    if mpvCtx != nil:
      let sDelta = if deltaSeg >= 0: "+" & $int(deltaSeg) else: $int(deltaSeg)
      if cmdMpv(["seek", sDelta, "relative"]):
        falar(if deltaSeg >= 0: t("Avançou ", "Skipped forward ", "Avanzaste ") & $int(deltaSeg) & t(" segundos.", " seconds.", " segundos.")
              else: t("Voltou ", "Went back ", "Retrocediste ") & $int(-deltaSeg) & t(" segundos.", " seconds.", " segundos."), false)
        return true
  else: discard
  false

proc exibirResumoStatus*(texto: string) =
  pararMidiaStatus()
  modoAtual = mcsResumo
  textoResumo = texto
  textoErro = ""
  atualizarNomeAcessivel(texto)
  if hwndCanvas != 0: discard InvalidateRect(hwndCanvas, nil, FALSE)
  if cbEstadoMudou != nil: cbEstadoMudou()

proc marcarVistoAoReproduzir(it: ItemPlayerStatus) =
  if statusMarcadoVisto: return
  statusMarcadoVisto = true
  if cbMarcarVisto != nil: cbMarcarVisto(it.chatId, it.messageId)

proc apresentarStatusNoCanvas(comCarregando, garantirFoco, interromperSeFalar: bool) =
  let pref = prefixoFalaAtivo
  prefixoFalaAtivo = ""
  var nome = pref & textoLeituraAtual()
  if comCarregando: nome &= t(". Carregando.", ". Loading.", ". Cargando.")
  let precisouFocar = garantirFoco and hwndCanvas != 0 and GetFocus() != hwndCanvas
  if precisouFocar:
    # Define o texto antes do SetFocus para o leitor de tela anunciar foco+conteúdo uma única vez.
    atualizarNomeAcessivel(nome, emitirEvento = false)
    discard SetFocus(hwndCanvas)
    if hwndCanvas != 0: discard InvalidateRect(hwndCanvas, nil, FALSE)
    if not leitorCanvasAtivo():
      falar(nome, interromperSeFalar)
  elif hwndCanvas != 0 and GetFocus() == hwndCanvas:
    let jaIgual = getWinText(hwndCanvas) == nome
    atualizarNomeAcessivel(nome, emitirEvento = false)
    if hwndCanvas != 0: discard InvalidateRect(hwndCanvas, nil, FALSE)
    if not leitorCanvasAtivo() or jaIgual:
      falar(nome, true)
  else:
    atualizarNomeAcessivel(nome, emitirEvento = false)
    if hwndCanvas != 0: discard InvalidateRect(hwndCanvas, nil, FALSE)
    falar(nome, true)

proc definirErroCanvas(msg: string) =
  let mesmoErro = modoAtual == mcsErro and textoErro == msg
  modoAtual = mcsErro
  textoErro = msg
  let leitorLeraSetText =
    hwndCanvas != 0 and GetFocus() == hwndCanvas and (leitorDeTelaAtivo() or nvdaAtivo())
  if hwndCanvas != 0:
    setWinText(hwndCanvas, textoErro)
    discard InvalidateRect(hwndCanvas, nil, FALSE)
  if cbEstadoMudou != nil: cbEstadoMudou()
  if not mesmoErro and not leitorLeraSetText:
    falar(textoErro)

proc playerAguardandoConexao*(): bool =
  if modoAtual != mcsErro: return false
  let baixo = textoErro.toLowerAscii()
  # i18n-ok: compara o texto que o core manda (hoje em português) e a versão traduzida
  "carregando status" in baixo or "loading status" in baixo or "cargando estados" in baixo   # i18n-ok: comparação

proc emDownloadAgora(messageId: string): bool =
  if messageId.len == 0: return false
  acquire(lockDl)
  try:
    result = lerBuf(baixandoMsgIdDl) == messageId
  finally:
    release(lockDl)

proc concluirAtivacaoMidia(modo: ModoCanvasStatus, caminho: string,
                                   imediato = false, garantirFoco = false) =
  arquivoEmUso = caminho
  modoAtual = modo
  marcarVistoAoReproduzir(itemAtual)
  if cbEstadoMudou != nil: cbEstadoMudou()
  apresentarStatusNoCanvas(comCarregando = false, garantirFoco = garantirFoco,
    interromperSeFalar = if imediato: falarInterrompendo else: true)

proc ativarMidiaBaixada(caminho: string, imediato = false, garantirFoco = false) =
  var erro = ""
  if ehStatusDeAudioTipo(itemAtual.tipo):
    if tocarArquivoLocal(caminho, itemAtual.messageId, erro):
      concluirAtivacaoMidia(mcsAudio, caminho, imediato, garantirFoco)
    else:
      definirErroCanvas(if erro.len > 0: erro else: t("Erro ao reproduzir áudio do Status.", "Error playing Status audio.", "Error al reproducir el audio del estado."))
  elif ehStatusDeVideoTipo(itemAtual.tipo):
    if iniciarVideoMpv(caminho, erro):
      concluirAtivacaoMidia(mcsVideo, caminho, imediato, garantirFoco)
    else:
      definirErroCanvas(erro)
  elif ehStatusDeImagemTipo(itemAtual.tipo) or not itemAtual.media:
    if carregarImagemGdiplus(caminho, erro):
      concluirAtivacaoMidia(mcsImagem, caminho, imediato, garantirFoco)
    else:
      definirErroCanvas(erro)
  else:
    definirErroCanvas(t("Tipo de mídia de Status não suportado: ", "Unsupported Status media type: ", "Tipo de archivo de estado no compatible: ") & itemAtual.tipo)

proc iniciarItemStatus*(it: ItemPlayerStatus, nextChatId, nextMessageId: string,
                        cbBaixar: CallbackBaixarMidia, prefixoFala = "", focoMudou = false,
                        caminhoCache = "") =
  ## Inicia reprodução imediata de texto/mídia já em cache ou agenda download assíncrono.
  pararMidiaStatus()
  itemAtual = it
  statusMarcadoVisto = it.jaVisto
  prefixoFalaAtivo = prefixoFala
  falarInterrompendo = not focoMudou
  textoErro = ""

  if not it.media or it.tipo.toLowerAscii() in ["chat", "text"]:
    modoAtual = mcsTexto
    marcarVistoAoReproduzir(it)
    apresentarStatusNoCanvas(comCarregando = false, garantirFoco = true,
      interromperSeFalar = falarInterrompendo)
    agendarPrefetchStatus(nextChatId, nextMessageId, cbBaixar)
    return

  if it.messageId.len == 0 or it.chatId.len == 0:
    if hwndCanvas != 0 and GetFocus() != hwndCanvas:
      discard SetFocus(hwndCanvas)
    definirErroCanvas(t("O WhatsApp não forneceu um identificador válido para este Status.",
      "WhatsApp did not provide a valid id for this Status.",
      "WhatsApp no dio un identificador válido para este estado."))
    return
  # Visto ao abrir, como no WhatsApp: não espera a mídia terminar de baixar (nem falhar).
  marcarVistoAoReproduzir(it)

  if caminhoCache.len > 0 and fileExists(caminhoCache) and not emDownloadAgora(it.messageId):
    ativarMidiaBaixada(caminhoCache, imediato = true, garantirFoco = true)
    if nextMessageId.len > 0:
      agendarPrefetchStatus(nextChatId, nextMessageId, cbBaixar)
    return

  modoAtual = mcsCarregando
  apresentarStatusNoCanvas(comCarregando = true, garantirFoco = true,
    interromperSeFalar = falarInterrompendo)
  solicitarDownloadAtual(it.chatId, it.messageId, cbBaixar)
  if nextMessageId.len > 0:
    agendarPrefetchStatus(nextChatId, nextMessageId, cbBaixar)

proc tratarStatusPronto(geracaoMsg: int) =
  ## Ignora respostas obsoletas (de itens antigos após o usuário trocar de status).
  if geracaoMsg != geracaoUi: return
  var achou = false
  var cam, err = ""
  acquire(lockDl)
  try:
    if resTemDl and resGeracaoDl == geracaoMsg:
      cam = lerBuf(resCamDl)
      err = lerBuf(resErrDl)
      resTemDl = false
      achou = true
  finally:
    release(lockDl)
  if not achou: return

  if err.len > 0 or cam.len == 0:
    definirErroCanvas(if err.len > 0: err else: t("Não foi possível carregar este Status.", "Could not load this Status.", "No se pudo cargar este estado."))
    return

  ativarMidiaBaixada(cam)

proc criarFonteLegivel(tam: int, negrito = false): HFONT =
  var face = utf8ToWchar("Segoe UI")
  CreateFontW(tam.int32, 0, 0, 0, if negrito: 700.int32 else: 400.int32,
    0, 0, 0, DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS,
    GDI_CLEARTYPE, DEFAULT_PITCH or FF_SWISS, cast[LPWSTR](face[0].addr))

proc desenharTextoCentralizado(dc: HDC, texto: string, rc: var RECT, cor: COLORREF, tamFonte: int, flags: UINT) =
  if texto.len == 0: return
  let hf = criarFonteLegivel(tamFonte, negrito = false)
  let hfAnt = if hf != 0: SelectObject(dc, hf) else: 0
  discard SetTextColor(dc, cor)
  discard SetBkMode(dc, GDI_TRANSPARENT)
  var w = utf8ToWchar(texto)
  var box = rc
  var calc = rc
  let altTexto = DrawTextW(dc, cast[LPWSTR](w[0].addr), -1, calc.addr, flags or DT_CALCRECT)
  let altDisp = rc.bottom - rc.top
  if altTexto < altDisp:
    box.top = rc.top + (altDisp - altTexto) div 2
  discard DrawTextW(dc, cast[LPWSTR](w[0].addr), -1, box.addr, flags)
  if hfAnt != 0: discard SelectObject(dc, hfAnt)
  if hf != 0: discard DeleteObject(hf)

proc desenharBarraTexto(dc: HDC, texto: string, rc: RECT, bgCor, fgCor: COLORREF, tam: int, negrito = false) =
  let br = CreateSolidBrush(bgCor)
  discard FillRect(dc, rc.unsafeAddr, br)
  discard DeleteObject(br)
  if texto.len == 0: return
  let hf = criarFonteLegivel(tam, negrito = negrito)
  let hfAnt = if hf != 0: SelectObject(dc, hf) else: 0
  discard SetTextColor(dc, fgCor)
  discard SetBkMode(dc, GDI_TRANSPARENT)
  var rTxt = RECT(left: rc.left + 12, top: rc.top + 6, right: rc.right - 12, bottom: rc.bottom - 6)
  var w = utf8ToWchar(texto)
  discard DrawTextW(dc, cast[LPWSTR](w[0].addr), -1, rTxt.addr, DT_LEFT or DT_WORDBREAK or DT_NOPREFIX or DT_END_ELLIPSIS)
  if hfAnt != 0: discard SelectObject(dc, hfAnt)
  if hf != 0: discard DeleteObject(hf)

proc cabecalhoItemStatus(): string =
  itemAtual.contato & " (" & $itemAtual.indice & "/" & $itemAtual.total & ")" &
    (if itemAtual.horario.len > 0: " • " & itemAtual.horario else: "")

proc corCoracaoParaFundo(bgCor: COLORREF): COLORREF =
  let r = int(bgCor and 0xFF)
  let g = int((bgCor shr 8) and 0xFF)
  let b = int((bgCor shr 16) and 0xFF)
  let lum = (r * 299 + g * 587 + b * 114) div 1000
  if lum > 150: COLORREF(0x002828C6) else: COLORREF(0x005252FF)

proc desenharCabecalhoComCurtidas(dc: HDC, larg: int, bgCor, fgCor: COLORREF, altCab = 34) =
  # No canto do meu Status: o coração com o total, só quando já há curtidas (sem "❤️ 0").
  let curtTxt = if itemAtual.fromMe and itemAtual.curtidasCount > 0: "❤️ " & $itemAtual.curtidasCount else: ""
  let wCurt = if curtTxt.len > 0: 112 else: 0
  desenharBarraTexto(dc, cabecalhoItemStatus(),
    RECT(left: 0, top: 0, right: max(40, larg - wCurt).int32, bottom: altCab.int32),
    bgCor, fgCor, 14, true)
  if curtTxt.len > 0:
    let rcCurt = RECT(left: max(40, larg - wCurt).int32, top: 0, right: larg.int32, bottom: altCab.int32)
    let br = CreateSolidBrush(bgCor)
    discard FillRect(dc, rcCurt.unsafeAddr, br)
    discard DeleteObject(br)
    let hf = criarFonteLegivel(14, negrito = true)
    let hfAnt = if hf != 0: SelectObject(dc, hf) else: 0
    discard SetTextColor(dc, corCoracaoParaFundo(bgCor))
    discard SetBkMode(dc, GDI_TRANSPARENT)
    var rTxt = RECT(left: rcCurt.left + 4, top: rcCurt.top + 6, right: rcCurt.right - 12, bottom: rcCurt.bottom - 6)
    var w = utf8ToWchar(curtTxt)
    discard DrawTextW(dc, cast[LPWSTR](w[0].addr), -1, rTxt.addr, DT_RIGHT or DT_SINGLELINE or DT_VCENTER or DT_NOPREFIX)
    if hfAnt != 0: discard SelectObject(dc, hfAnt)
    if hf != 0: discard DeleteObject(hf)

proc pintarCanvasStatus(hwnd: HWND) =
  var ps: PAINTSTRUCT
  let dcTela = BeginPaint(hwnd, ps.addr)
  defer: discard EndPaint(hwnd, ps.addr)

  var rc: RECT
  discard GetClientRect(hwnd, rc.addr)
  let larg = max(1, rc.right.int)
  let alt = max(1, rc.bottom.int)

  # Double buffering para eliminar cintilação ao trocar textos, imagens ou foco
  let memDc = CreateCompatibleDC(dcTela)
  let memBmp = CreateCompatibleBitmap(dcTela, larg.int32, alt.int32)
  let bmpAnt = SelectObject(memDc, memBmp)
  defer:
    discard BitBlt(dcTela, 0, 0, larg.int32, alt.int32, memDc, 0, 0, SRCCOPY)
    discard SelectObject(memDc, bmpAnt)
    discard DeleteObject(memBmp)
    discard DeleteDC(memDc)

  case modoAtual
  of mcsTexto:
    let bg = argbParaColorRef(itemAtual.corFundo, COLORREF(COR_TEXTO_PADRAO))
    let fg =
      if itemAtual.corTexto != 0: argbParaColorRef(itemAtual.corTexto, corContrastePara(bg))
      else: corContrastePara(bg)
    let br = CreateSolidBrush(bg)
    discard FillRect(memDc, rc.addr, br)
    discard DeleteObject(br)

    desenharCabecalhoComCurtidas(memDc, larg, bg, fg, 34)

    let txt = textoSeguroExibicao(itemAtual.texto)
    let tam = if txt.len > 180: 20 elif txt.len > 80: 24 else: 28
    let curtido = not itemAtual.fromMe and ehCoracaoReacao(itemAtual.reacaoMinha)
    let altRodReac = if curtido: 30 else: 0
    var rMsg = RECT(left: 28, top: 44, right: max(60, larg - 28).int32, bottom: max(90, alt - 24 - altRodReac).int32)
    desenharTextoCentralizado(memDc, (if txt.len > 0: txt else: t("(Status sem texto)", "(Status with no text)", "(Estado sin texto)")), rMsg, fg, tam,
      DT_CENTER or DT_WORDBREAK or DT_NOPREFIX)
    if altRodReac > 0:
      desenharBarraTexto(memDc, t("❤️ Curtido", "❤️ Liked", "❤️ Te gustó"),
        RECT(left: 0, top: (alt - altRodReac).int32, right: larg.int32, bottom: alt.int32),
        bg, corCoracaoParaFundo(bg), 14, true)

  of mcsImagem:
    let bgEscuro = COLORREF(0x00121212)
    let br = CreateSolidBrush(bgEscuro)
    discard FillRect(memDc, rc.addr, br)
    discard DeleteObject(br)

    let legenda = textoSeguroExibicao(itemAtual.texto)
    let curtidoImg = not itemAtual.fromMe and ehCoracaoReacao(itemAtual.reacaoMinha)
    let rodReac = if curtidoImg: t("❤️ Curtido", "❤️ Liked", "❤️ Te gustó") else: ""
    let rodapeImg =
      if legenda.len > 0 and rodReac.len > 0: legenda & "  |  " & rodReac
      elif legenda.len > 0: legenda
      else: rodReac
    let altLeg = if rodapeImg.len > 0: 56 else: 0
    let altCab = 34
    if hbmImagem != 0:
      var bm: BITMAP
      discard GetObjectW(hbmImagem, sizeof(BITMAP).int32, bm.addr)
      let iw = max(1, bm.bmWidth.int)
      let ih = max(1, bm.bmHeight.int)
      let areaW = max(1, larg - 16)
      let areaH = max(1, alt - altCab - altLeg - 16)
      let esc = min(float(areaW) / float(iw), float(areaH) / float(ih))
      let dw = max(1, int(float(iw) * esc))
      let dh = max(1, int(float(ih) * esc))
      let dx = (larg - dw) div 2
      let dy = altCab + 8 + (areaH - dh) div 2
      let imgDc = CreateCompatibleDC(memDc)
      let antImg = SelectObject(imgDc, hbmImagem)
      discard SetStretchBltMode(memDc, GDI_HALFTONE)
      discard SetBrushOrgEx(memDc, 0, 0, nil)
      discard StretchBlt(memDc, dx.int32, dy.int32, dw.int32, dh.int32, imgDc, 0, 0, bm.bmWidth, bm.bmHeight, SRCCOPY)
      discard SelectObject(imgDc, antImg)
      discard DeleteDC(imgDc)

    desenharCabecalhoComCurtidas(memDc, larg, COLORREF(0x001E2025), COLORREF(0x00FFFFFF), altCab)
    if rodapeImg.len > 0:
      let corRod = if curtidoImg and legenda.len == 0: COLORREF(0x005252FF) else: COLORREF(0x00F5F5F5)
      desenharBarraTexto(memDc, rodapeImg, RECT(left: 0, top: (alt - altLeg).int32, right: larg.int32, bottom: alt.int32),
        COLORREF(0x001E2025), corRod, 15, curtidoImg and legenda.len == 0)

  of mcsCarregando, mcsAudio, mcsErro, mcsVideo:
    let br = CreateSolidBrush(COLORREF(0x00181A1F))
    discard FillRect(memDc, rc.addr, br)
    discard DeleteObject(br)
    if modoAtual in {mcsCarregando, mcsAudio, mcsVideo}:
      desenharCabecalhoComCurtidas(memDc, larg, COLORREF(0x001E2025), COLORREF(0x00FFFFFF), 34)
    let reacLin = if not itemAtual.fromMe and ehCoracaoReacao(itemAtual.reacaoMinha):
                    "\r\n\r\n" & t("❤️ Curtido", "❤️ Liked", "❤️ Te gustó") else: ""
    let corpo =
      case modoAtual
      of mcsCarregando: itemAtual.contato & "\r\n\r\n" & t("Carregando ", "Loading ", "Cargando ") & rotuloTipoStatus(itemAtual.tipo) & "..."
      of mcsAudio:
        itemAtual.contato & " (" & $itemAtual.indice & "/" & $itemAtual.total & ")\r\n" &
        rotuloTipoStatus(itemAtual.tipo) &
        (let msg = textoSeguroExibicao(itemAtual.texto); if msg.len > 0: "\r\n\r\n" & msg else: "") & reacLin
      of mcsErro: textoErro
      else: t("Reproduzindo vídeo...", "Playing video...", "Reproduciendo video...") & reacLin
    var rBox = RECT(left: 24, top: 44, right: max(60, larg - 24).int32, bottom: max(70, alt - 24).int32)
    let corTxt = if modoAtual == mcsErro: COLORREF(0x0080B0FF) else: COLORREF(0x00FFFFFF)
    desenharTextoCentralizado(memDc, corpo, rBox, corTxt, 18, DT_CENTER or DT_WORDBREAK or DT_NOPREFIX)

  of mcsResumo, mcsVazio:
    let br = CreateSolidBrush(COLORREF(0x00FFFFFF))
    discard FillRect(memDc, rc.addr, br)
    discard DeleteObject(br)
    let rTxt = RECT(left: 14, top: 12, right: max(40, larg - 14).int32, bottom: max(40, alt - 12).int32)
    let hf = criarFonteLegivel(15, false)
    let hfAnt = if hf != 0: SelectObject(memDc, hf) else: 0
    discard SetTextColor(memDc, COLORREF(0x00111111))
    discard SetBkMode(memDc, GDI_TRANSPARENT)
    var box = rTxt
    var w = utf8ToWchar(if textoResumo.len > 0: textoResumo else: t("Selecione um contato na lista.", "Select a contact in the list.", "Selecciona un contacto en la lista."))
    discard DrawTextW(memDc, cast[LPWSTR](w[0].addr), -1, box.addr, DT_LEFT or DT_WORDBREAK or DT_NOPREFIX)
    if hfAnt != 0: discard SelectObject(memDc, hfAnt)
    if hf != 0: discard DeleteObject(hf)

proc wndProcCanvasStatus(hwnd: HWND, msg: UINT, wParam: WPARAM, lParam: LPARAM): LRESULT {.stdcall.} =
  try:
    case msg
    of WM_ERASEBKGND:
      return 1
    of WM_PAINT:
      pintarCanvasStatus(hwnd)
      return 0
    of WM_SIZE:
      if hwndVideoHost != 0:
        var rc: RECT
        discard GetClientRect(hwnd, rc.addr)
        let yVid = 34'i32
        discard MoveWindow(hwndVideoHost, 0, yVid, max(1, rc.right), max(1, rc.bottom - yVid), TRUE)
      return 0
    of WM_GETDLGCODE:
      return DLGC_WANTARROWS
    of WM_KILLFOCUS:
      if modoAtual in {mcsTexto, mcsImagem, mcsAudio, mcsVideo, mcsCarregando}:
        setWinText(hwnd, textoLeituraAtual())
      return 0
    of WM_TIMER:
      if wParam == TIMER_MPV_STATUS:
        processarEventosMpv()
        return 0
    of WM_STATUS_PRONTO:
      tratarStatusPronto(wParam.int)
      return 0
    of WM_DESTROY:
      pararMidiaStatus()
      destruirMpv()
      hwndVideoHost = 0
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
    lpfnWndProc: wndProcCanvasStatus,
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
    hwndVideoHost = CreateWindowExW(0, "STATIC", "",
      WS_CHILD or SS_BLACKRECT, 0, 34, max(1, w).int32, max(1, h - 34).int32, hwndCanvas, 0, inst, nil)
  hwndCanvas
