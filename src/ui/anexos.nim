## Anexos: categorias, fila de arquivos a enviar, leitura de arquivos da área de transferência
## (Ctrl+C no Explorer / caminho copiado) e controles da fila (arquivo + botão Remover).
import winim/lean
import winim/inc/commdlg
import winim/inc/shellapi
import std/[os, strutils]
import registro, i18n, teclasacesso

const
  CATEGORIAS* = ["Documento", "Imagem", "Vídeo", "Áudio"]
  MAX_FILA* = 10
  LIMITE_BYTES* = 100 * 1024 * 1024       ## vídeo e áudio como mídia (acima disso vão como documento)
  LIMITE_IMAGEM_BYTES* = 16'i64 * 1024 * 1024   ## imagem como foto (acima disso vai como documento)
  LIMITE_DOC_BYTES* = 2'i64 * 1024 * 1024 * 1024   ## documentos: 2 GB (limite oficial do WhatsApp)
  ID_REMOVER_BASE* = 500        ## botões Remover: 500 + índice na fila
  ALTURA_LINHA = 30
  LARG_REMOVER = 190

type
  Anexo* = object
    caminho*, nome*, categoria*: string
    tamanho*: int64

var
  pastasIgnoradas*: int               ## pastas encontradas na última leitura da área de transferência
  fila*: seq[Anexo]
  ctlItens*, ctlRemover*: seq[HWND]   ## controles dinâmicos: "Arquivo N: ..." e "Remover"

# ---------- tipos de arquivo ----------

proc categoriaDe*(caminho: string): string =
  ## Categoria conforme o protocolo do WhatsApp: só formatos nativos viram Imagem/Vídeo/Áudio;
  ## todo o resto (qualquer extensão) vai como Documento, sem perder o arquivo original.
  case caminho.splitFile().ext.toLowerAscii()
  of ".jpg", ".jpeg", ".png", ".webp": "Imagem"
  of ".mp4", ".mov", ".3gp", ".m4v": "Vídeo"
  of ".mp3", ".ogg", ".opus", ".m4a", ".aac", ".amr": "Áudio"
  else: "Documento"

proc mimePorExt*(caminho: string): string =
  case caminho.splitFile().ext.toLowerAscii()
  of ".jpg", ".jpeg": "image/jpeg"
  of ".png": "image/png"
  of ".gif": "image/gif"
  of ".webp": "image/webp"
  of ".bmp": "image/bmp"
  of ".heic": "image/heic"
  of ".heif": "image/heif"
  of ".tif", ".tiff": "image/tiff"
  of ".ico": "image/x-icon"
  of ".svg": "image/svg+xml"
  of ".mp4", ".m4v": "video/mp4"
  of ".mov": "video/quicktime"
  of ".3gp": "video/3gpp"
  of ".mkv": "video/x-matroska"
  of ".avi": "video/x-msvideo"
  of ".webm": "video/webm"
  of ".mp3": "audio/mpeg"
  of ".ogg", ".opus": "audio/ogg"
  of ".m4a": "audio/mp4"
  of ".aac": "audio/aac"
  of ".amr": "audio/amr"
  of ".wav": "audio/wav"
  of ".flac": "audio/flac"
  of ".wma": "audio/x-ms-wma"
  of ".mpeg", ".mpg": "video/mpeg"
  of ".wmv": "video/x-ms-wmv"
  of ".flv": "video/x-flv"
  of ".pdf": "application/pdf"
  of ".doc": "application/msword"
  of ".docx": "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
  of ".xls": "application/vnd.ms-excel"
  of ".xlsx": "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
  of ".ppt": "application/vnd.ms-powerpoint"
  of ".pptx": "application/vnd.openxmlformats-officedocument.presentationml.presentation"
  of ".odt": "application/vnd.oasis.opendocument.text"
  of ".ods": "application/vnd.oasis.opendocument.spreadsheet"
  of ".rtf": "application/rtf"
  of ".txt", ".log": "text/plain"
  of ".csv": "text/csv"
  of ".json": "application/json"
  of ".xml": "application/xml"
  of ".html", ".htm": "text/html"
  of ".zip": "application/zip"
  of ".rar": "application/vnd.rar"
  of ".7z": "application/x-7z-compressed"
  of ".gz": "application/gzip"
  of ".tar": "application/x-tar"
  of ".epub": "application/epub+zip"
  of ".apk": "application/vnd.android.package-archive"
  of ".md": "text/markdown"
  of ".vcf": "text/vcard"
  else: "application/octet-stream"

proc mimeParaEnvio*(caminho, categoria: string): string =
  ## O envio escolhe o tipo da mensagem pelo MIME. Para "Documento", mídia
  ## (imagem/vídeo/áudio) recebe MIME genérico para chegar como documento, sem compressão.
  result = mimePorExt(caminho)
  if categoria == "Documento" and
     (result.startsWith("image/") or result.startsWith("video/") or result.startsWith("audio/")):
    result = "application/octet-stream"

proc limiteDe*(categoria: string): int64 =
  ## Qualquer categoria aceita até 2 GB: o que passa do limite da mídia vai como documento (ver tipoDeEnvio).
  LIMITE_DOC_BYTES.int64

proc tipoDeEnvio*(categoria: string, tam: int64): int =
  ## Como o arquivo vai para o WhatsApp: 0 foto, 1 vídeo, 2 áudio, 3 documento (o índice do Upload da DLL).
  case categoria
  of "Imagem": (if tam <= LIMITE_IMAGEM_BYTES: 0 else: 3)
  of "Vídeo": (if tam <= LIMITE_BYTES: 1 else: 3)
  of "Áudio": (if tam <= LIMITE_BYTES: 2 else: 3)
  else: 3

proc tamanhoTexto*(b: int64): string =
  if b < 1024: return $b & " bytes"
  if b < 1024 * 1024: return $((b + 512) div 1024) & " KB"
  formatFloat(b.float / (1024.0 * 1024.0), ffDecimal, 1).replace('.', ',') & " MB"

# ---------- fila ----------

proc adicionarAnexo*(caminho: string, categoria: string = ""): string =
  ## Devolve "" se entrou na fila; senão, o motivo (já em texto falável).
  if fila.len >= MAX_FILA:
    return t("A fila já tem ", "The queue already has ", "La cola ya tiene ") & $MAX_FILA &
      t(" arquivos.", " files.", " archivos.")
  if not fileExists(caminho):
    return t("Arquivo não encontrado.", "File not found.", "Archivo no encontrado.")
  for a in fila:
    if cmpIgnoreCase(a.caminho, caminho) == 0:
      return t("Este arquivo já está na fila.", "This file is already in the queue.", "Este archivo ya está en la cola.")
  let catFinal = if categoria.len > 0: categoria else: categoriaDe(caminho)
  var tam = 0'i64
  try:
    tam = getFileSize(caminho)
  except Exception:
    return t("Não consegui ler ", "Could not read ", "No pude leer ") & extractFilename(caminho) & "."
  if tam == 0:
    return extractFilename(caminho) & t(" está vazio.", " is empty.", " está vacío.")
  if tam > limiteDe(catFinal):
    let lim = limiteDe(catFinal)
    return extractFilename(caminho) & t(" excede o limite de ", " is over the limit of ", " supera el límite de ") &
      (if lim >= 1024 * 1024 * 1024: $(lim div (1024 * 1024 * 1024)) & t(" gigabytes.", " gigabytes.", " gigabytes.")
       else: $(lim div (1024 * 1024)) & t(" megabytes.", " megabytes.", " megabytes."))
  fila.add Anexo(caminho: caminho, nome: extractFilename(caminho), categoria: catFinal, tamanho: tam)
  ""

proc removerAnexo*(i: int) =
  if i >= 0 and i < fila.len: fila.delete(i)

proc alturaFila*(): int = fila.len * ALTURA_LINHA

# ---------- controles da fila ----------

proc destruirControles() =
  for h in ctlItens: discard DestroyWindow(h)
  for h in ctlRemover: discard DestroyWindow(h)
  ctlItens.setLen(0)
  ctlRemover.setLen(0)

proc limparFila*() =
  fila.setLen(0)
  destruirControles()

proc reconstruirControles*(pai: HWND, hFont: HFONT, visivel: bool) =
  destruirControles()
  let hInst = GetModuleHandle(nil)
  let vis = if visivel: WS_VISIBLE.DWORD else: 0.DWORD
  for i, a in fila:
    let catVis = case a.categoria
      of "Imagem": t("Imagem", "Image", "Imagen")
      of "Vídeo": t("Vídeo", "Video", "Video")
      of "Áudio": t("Áudio", "Audio", "Audio")
      else: t("Documento", "Document", "Documento")
    let item = CreateWindowExW(0, "EDIT", t("Arquivo ", "File ", "Archivo ") & $(i + 1) & ": " & a.nome & " (" & catVis & ", " & tamanhoTexto(a.tamanho) & ")",
      WS_CHILD or vis or WS_TABSTOP or ES_READONLY or ES_AUTOHSCROLL, 0, 0, 0, 0, pai, 0, hInst, nil)
    let rem = CreateWindowExW(0, "BUTTON", t("Remover ", "Remove ", "Quitar ") & escaparTecla(a.nome),
      WS_CHILD or vis or WS_TABSTOP or BS_PUSHBUTTON, 0, 0, 0, 0, pai,
      cast[HMENU](ID_REMOVER_BASE + i), hInst, nil)
    for h in [item, rem]:
      discard SendMessageW(h, WM_SETFONT, cast[WPARAM](hFont), 1)
    ctlItens.add item
    ctlRemover.add rem

proc posicionarFila*(x, y, w: int) =
  for i in 0 ..< ctlItens.len:
    let yy = (y + i * ALTURA_LINHA).int32
    discard MoveWindow(ctlItens[i], x.int32, yy, max(w - LARG_REMOVER, 1).int32, (ALTURA_LINHA - 2).int32, TRUE)
    discard MoveWindow(ctlRemover[i], (x + w - LARG_REMOVER).int32, yy, LARG_REMOVER.int32, (ALTURA_LINHA - 2).int32, TRUE)

# ---------- diálogos e arquivos ----------

proc paraWide(s: string): seq[WCHAR] =
  result = newSeq[WCHAR](s.len + 2)
  let n = MultiByteToWideChar(CP_UTF8, 0, s.cstring, s.len.int32, cast[LPWSTR](result[0].addr), (s.len + 1).int32)
  result.setLen(n + 2)

proc daWide(p: ptr WCHAR, n: int): string =
  if n <= 0: return ""
  let sz = WideCharToMultiByte(CP_UTF8, 0, p, n.int32, nil, 0, nil, nil)
  if sz <= 0: return ""
  result = newString(sz)
  discard WideCharToMultiByte(CP_UTF8, 0, p, n.int32, cast[LPSTR](result[0].addr), sz, nil, nil)

proc filtroDe(tipo: string): string =
  let todos = t("Todos os arquivos", "All files", "Todos los archivos") & "\x00*.*\x00"
  case tipo
  of "Midia": t("Fotos e vídeos", "Photos and videos", "Fotos y videos") &
    "\x00*.jpg;*.jpeg;*.png;*.webp;*.mp4;*.3gp;*.mov;*.m4v\x00" & todos
  of "StatusMidia": t("Fotos e vídeos para Status", "Photos and videos for Status", "Fotos y videos para estados") &
    "\x00*.jpg;*.jpeg;*.png;*.webp;*.mp4;*.3gp\x00" & todos
  of "Áudio": t("Áudios", "Audio", "Audios") &
    "\x00*.mp3;*.ogg;*.opus;*.m4a;*.aac;*.amr\x00" & todos
  of "Documento": t("Documentos", "Documents", "Documentos") &
    "\x00*.pdf;*.doc;*.docx;*.xls;*.xlsx;*.ppt;*.pptx;*.txt;*.csv;*.zip;*.rar;*.7z\x00" & todos
  else: todos

proc escolherArquivosInterno(pai: HWND, tipo: string): seq[string] =
  ## Diálogo com seleção múltipla. Devolve os caminhos completos escolhidos.
  var buf: array[32768, WCHAR]
  var filtro = paraWide(filtroDe(tipo))
  var ofn: OPENFILENAMEW
  ofn.lStructSize = sizeof(ofn).DWORD
  ofn.hwndOwner = pai
  ofn.lpstrFilter = cast[LPWSTR](filtro[0].addr)
  ofn.nFilterIndex = 1
  ofn.lpstrFile = cast[LPWSTR](buf[0].addr)
  ofn.nMaxFile = 32768
  ofn.Flags = OFN_FILEMUSTEXIST or OFN_PATHMUSTEXIST or OFN_EXPLORER or OFN_HIDEREADONLY or OFN_ALLOWMULTISELECT
  if GetOpenFileNameW(ofn.addr) == 0: return
  var n = 0
  while n < 32767 and buf[n] != 0: inc n
  let primeiro = daWide(buf[0].addr, n)
  var pos = n + 1
  if pos >= 32767 or buf[pos] == 0:
    result.add primeiro          # um único arquivo: já é o caminho completo
    return
  while pos < 32767 and buf[pos] != 0:   # vários: primeiro = pasta, depois os nomes
    var m = 0
    while pos + m < 32767 and buf[pos + m] != 0: inc m
    result.add primeiro / daWide(buf[pos].addr, m)
    pos += m + 1

proc abrirAreaDeTransferencia(): bool =
  ## Tenta algumas vezes: outro programa pode estar com a área de transferência aberta.
  for t in 0 ..< 8:
    if OpenClipboard(0) != 0: return true
    Sleep(15)
  false

proc arquivosDaAreaDeTransferenciaInterno(): seq[string] =
  ## Arquivos copiados no Explorer (CF_HDROP, qualquer extensão) ou caminhos copiados como texto.
  pastasIgnoradas = 0
  if IsClipboardFormatAvailable(CF_HDROP) == 0 and IsClipboardFormatAvailable(CF_UNICODETEXT) == 0:
    return
  if not abrirAreaDeTransferencia(): return
  defer: discard CloseClipboard()

  if IsClipboardFormatAvailable(CF_HDROP) != 0:
    let h = GetClipboardData(CF_HDROP)
    if h != 0:
      let hd = cast[HDROP](h)
      let n = DragQueryFileW(hd, -1'i32, nil, 0)
      for i in 0 ..< n:
        let tam = DragQueryFileW(hd, i.int32, nil, 0)
        if tam <= 0: continue
        var buf = newSeq[WCHAR](tam.int + 2)
        let lido = DragQueryFileW(hd, i.int32, cast[LPWSTR](buf[0].addr), (tam + 1).int32)
        if lido > 0:
          let p = daWide(buf[0].addr, lido.int)
          if fileExists(p): result.add p
          elif dirExists(p): inc pastasIgnoradas
    return

  if IsClipboardFormatAvailable(CF_UNICODETEXT) != 0:
    let h = GetClipboardData(CF_UNICODETEXT)
    if h == 0: return
    let p = cast[ptr UncheckedArray[WCHAR]](GlobalLock(cast[HGLOBAL](h)))
    if p == nil: return
    var n = 0
    while n < 32768 and p[n] != 0: inc n
    let longo = n >= 32768
    let txt = if longo: "" else: daWide(p[0].addr, n)
    discard GlobalUnlock(cast[HGLOBAL](h))
    if longo: return
    for linha in txt.splitLines():
      let c = linha.strip().strip(chars = {'"'})
      if c.len == 0: continue
      # só consulta o disco se parece um caminho (C:\... ou \\servidor\...): colar texto comum fica rápido
      let pareceCaminho = c.len >= 3 and c.len < 32000 and (c[1] == ':' or c.startsWith("\\\\"))
      if pareceCaminho and fileExists(c):
        result.add c
      else:
        result.setLen(0)
        return

proc escolherArquivos*(pai: HWND, tipo: string): seq[string] =
  ## Diálogo com seleção múltipla. Qualquer falha inesperada vira lista vazia (e vai para o log).
  try:
    result = escolherArquivosInterno(pai, tipo)
  except Exception:
    registrarExcecao("Erro ao escolher arquivos")
    result = @[]

proc arquivosDaAreaDeTransferencia*(): seq[string] =
  ## Arquivos copiados no Explorer ou caminhos copiados como texto. Falha inesperada = lista vazia.
  try:
    result = arquivosDaAreaDeTransferenciaInterno()
  except Exception:
    registrarExcecao("Erro ao ler a área de transferência")
    pastasIgnoradas = 0
    result = @[]

proc gdipBitmapDeHbitmap(hbm: HBITMAP, hpal: HPALETTE, bmp: ptr pointer): int32
  {.stdcall, dynlib: "gdiplus.dll", importc: "GdipCreateBitmapFromHBITMAP".}
proc gdipSalvarImagem(img: pointer, arq: pointer, clsid: ptr GUID, params: pointer): int32
  {.stdcall, dynlib: "gdiplus.dll", importc: "GdipSaveImageToFile".}
proc gdipDescartarImg(img: pointer): int32
  {.stdcall, dynlib: "gdiplus.dll", importc: "GdipDisposeImage".}

proc escolherArquivoUnico*(pai: HWND, tipo: string): string =
  ## Seletor de arquivo único (sem seleção múltipla) reutilizando os filtros de `anexos.nim`.
  var buf: array[32768, WCHAR]
  var filtro = paraWide(filtroDe(tipo))
  var ofn: OPENFILENAMEW
  ofn.lStructSize = sizeof(ofn).DWORD
  ofn.hwndOwner = pai
  ofn.lpstrFilter = cast[LPWSTR](filtro[0].addr)
  ofn.nFilterIndex = 1
  ofn.lpstrFile = cast[LPWSTR](buf[0].addr)
  ofn.nMaxFile = 32768
  ofn.Flags = OFN_FILEMUSTEXIST or OFN_PATHMUSTEXIST or OFN_EXPLORER or OFN_HIDEREADONLY
  if GetOpenFileNameW(ofn.addr) == 0: return ""
  var n = 0
  while n < 32767 and buf[n] != 0: inc n
  daWide(buf[0].addr, n)

proc textoDaAreaDeTransferencia*(): string =
  ## Lê texto Unicode atual da área de transferência ("" se não houver texto).
  if IsClipboardFormatAvailable(CF_UNICODETEXT) == 0: return ""
  if not abrirAreaDeTransferencia(): return ""
  defer: discard CloseClipboard()
  let h = GetClipboardData(CF_UNICODETEXT)
  if h == 0: return ""
  let p = cast[ptr UncheckedArray[WCHAR]](GlobalLock(cast[HGLOBAL](h)))
  if p == nil: return ""
  defer: discard GlobalUnlock(cast[HGLOBAL](h))
  var n = 0
  while n < 65536 and p[n] != 0: inc n
  daWide(p[0].addr, n)

proc imagemClipboardParaTemp*(): string =
  ## Se houver bitmap/imagem na área de transferência (CF_BITMAP), exporta como PNG temporário.
  if IsClipboardFormatAvailable(CF_BITMAP) == 0: return ""
  if not abrirAreaDeTransferencia(): return ""
  defer: discard CloseClipboard()
  let hbm = cast[HBITMAP](GetClipboardData(CF_BITMAP))
  if hbm == 0: return ""
  var bmp: pointer = nil
  if gdipBitmapDeHbitmap(hbm, 0, bmp.addr) != 0 or bmp == nil: return ""
  defer: discard gdipDescartarImg(bmp)
  var clsidPng = GUID(
    Data1: 0x557CF406'i32, Data2: 0x1A04'u16, Data3: 0x11D3'u16,
    Data4: [0x9A'u8, 0x73, 0x00, 0x00, 0xF8, 0x1E, 0xF3, 0x2E]
  )
  let dest = getTempDir() / "lz_clipboard_status.png"
  try:
    if fileExists(dest): removeFile(dest)
  except CatchableError: discard
  var wDest = paraWide(dest)
  if gdipSalvarImagem(bmp, cast[pointer](wDest[0].addr), clsidPng.addr, nil) == 0 and fileExists(dest):
    return dest
  ""
