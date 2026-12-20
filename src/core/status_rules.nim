## Regras puras e validação binária (magic numbers + duração MP4/3GP) para Status do WhatsApp.
## Módulo único de validação usado pela interface e pela camada core.
import std/[os, strutils, math, unicode, json, algorithm]
import i18n, message_status

const
  MAX_TEXTO_STATUS* = 700
  AVISO_CONTADOR_TEXTO_STATUS* = 650
  MAX_LEGENDA_STATUS* = 1024
  MAX_DURACAO_VIDEO_STATUS_SEG* = 90
  MAX_BYTES_IMAGEM_STATUS* = 16'i64 * 1024 * 1024
  MAX_BYTES_VIDEO_STATUS* = 100'i64 * 1024 * 1024

  CORES_FUNDO_STATUS* = [
    (nome: "verde-escuro", hex: "#075E54"),
    (nome: "azul-marinho", hex: "#1F4E79"),
    (nome: "roxo", hex: "#5E35B1"),
    (nome: "rosa-escuro", hex: "#AD1457"),
    (nome: "vermelho-escuro", hex: "#B71C1C"),
    (nome: "laranja-escuro", hex: "#BF360C"),
    (nome: "marrom", hex: "#4E342E"),
    (nome: "cinza-chumbo", hex: "#37474F"),
    (nome: "azul-petróleo", hex: "#00695C"),
    (nome: "preto", hex: "#1C1C1C")
  ]

  FONTES_STATUS* = [
    (id: 0), (id: 1), (id: 2), (id: 3), (id: 4), (id: 5)   # names: statusFontName
  ]

proc msgFormatoInvalidoStatus*(): string =
  t("Este tipo de arquivo não é compatível com o status do WhatsApp. Use fotos em JPG, PNG ou WebP, ou vídeos em MP4 ou 3GP.",
    "This file type is not supported for WhatsApp status. Use JPG, PNG or WebP photos, or MP4 or 3GP videos.",
    "Este tipo de archivo no es compatible con los estados de WhatsApp. Usa fotos JPG, PNG o WebP, o videos MP4 o 3GP.")

proc statusColorName*(idx: int): string =
  ## Spoken name of the background color at `idx` in CORES_FUNDO_STATUS (the `nome` field is the Portuguese one).
  case idx
  of 0: t("verde-escuro", "dark green", "verde oscuro")
  of 1: t("azul-marinho", "navy blue", "azul marino")
  of 2: t("roxo", "purple", "morado")
  of 3: t("rosa-escuro", "dark pink", "rosa oscuro")
  of 4: t("vermelho-escuro", "dark red", "rojo oscuro")
  of 5: t("laranja-escuro", "dark orange", "naranja oscuro")
  of 6: t("marrom", "brown", "marrón")
  of 7: t("cinza-chumbo", "charcoal gray", "gris plomo")
  of 8: t("azul-petróleo", "teal", "azul petróleo")
  of 9: t("preto", "black", "negro")
  else: ""

proc statusFontName*(idx: int): string =
  ## Spoken name of the text font at `idx` in FONTES_STATUS.
  case idx
  of 0: t("padrão", "default", "predeterminada")
  of 1: t("serifada", "serif", "con serifa")
  of 2: t("manuscrita", "handwritten", "manuscrita")
  of 3: t("caligráfica", "calligraphic", "caligráfica")
  of 4: t("maiúscula", "uppercase", "mayúsculas")
  of 5: t("negrito pesado", "heavy bold", "negrita gruesa")
  else: ""

type
  TipoMidiaStatus* = enum
    tmsInvalido
    tmsImagem
    tmsVideo

  ValidacaoMidiaStatus* = object
    ok*: bool
    tipo*: TipoMidiaStatus
    mime*: string
    formato*: string
    extensaoCanonica*: string
    tamanho*: int64
    duracaoSeg*: int
    temVideo*: bool
    erro*: string

const
  BRANDS_3GP = ["3gp4", "3gp5", "3gp6", "3gp7", "3gp8", "3gp9", "3g2a", "3ge6", "3ge9", "3gr6", "3gs6"]
  BRANDS_MP4 = ["isom", "iso2", "iso3", "iso4", "iso5", "iso6", "mp41", "mp42", "avc1", "hvc1", "M4V ", "m4v ", "mp71"]

proc lerBe32(b: openArray[byte], i: int): uint32 {.inline.} =
  (uint32(b[i]) shl 24) or (uint32(b[i + 1]) shl 16) or (uint32(b[i + 2]) shl 8) or uint32(b[i + 3])

proc lerBe64(b: openArray[byte], i: int): uint64 {.inline.} =
  (uint64(lerBe32(b, i)) shl 32) or uint64(lerBe32(b, i + 4))

proc strEm(b: openArray[byte], i, n: int): string {.inline.} =
  result = newString(n)
  for k in 0 ..< n: result[k] = char(b[i + k])

proc contarCaracteresStatus*(s: string): int =
  ## Conta caracteres Unicode visíveis do texto ou legenda do Status.
  try:
    result = runeLen(s)
  except CatchableError:
    result = s.len

proc textoCabeNoLimite*(s: string, limite: int): bool =
  contarCaracteresStatus(s) <= limite

proc formatarDuracaoFalada*(seg: int): string =
  duracaoFalada(seg)

proc mensagemVideoLongoStatus*(duracaoSeg: int): string =
  t("Vídeo com ", "Video with ", "Video de ") & formatarDuracaoFalada(duracaoSeg) &
    t(". O limite de um status é ", ". The limit for a status is ", ". El límite de un estado es de ") &
    $MAX_DURACAO_VIDEO_STATUS_SEG & t(" segundos. Escolha outro vídeo.", " seconds. Choose another video.", " segundos. Elige otro video.")

proc hexParaColorRef*(hexStr: string): uint32 =
  ## Converte "#RRGGBB" para COLORREF BGR do Win32.
  let s = hexStr.strip().strip(chars = {'#'})
  if s.len != 6: return 0x00545E07'u32
  try:
    let r = parseHexInt(s[0 .. 1]).uint32
    let g = parseHexInt(s[2 .. 3]).uint32
    let b = parseHexInt(s[4 .. 5]).uint32
    return r or (g shl 8) or (b shl 16)
  except ValueError:
    0x00545E07'u32

proc detectarFtyp(b: openArray[byte]): tuple[ok, eh3gp: bool] =
  ## Verifica box ISO BMFF `ftyp` aceitando exclusivamente MP4 ou 3GP (rejeita MOV/M4A/AVIF/HEIC).
  if b.len < 16 or strEm(b, 4, 4) != "ftyp":
    return (false, false)
  let major = strEm(b, 8, 4)
  if major in ["M4A ", "m4a ", "qt  ", "avif", "avis", "heic", "heix", "mif1", "msf1"]:
    return (false, false)
  let boxTam = min(b.len, max(16, int(lerBe32(b, 0))))
  var viuMp4 = major in BRANDS_MP4
  var viu3gp = major in BRANDS_3GP
  var off = 16
  while off + 4 <= boxTam:
    let br = strEm(b, off, 4)
    if br in BRANDS_3GP: viu3gp = true
    elif br in BRANDS_MP4: viuMp4 = true
    off += 4
  if viu3gp and major in BRANDS_3GP: return (true, true)
  if viuMp4: return (true, false)
  if viu3gp: return (true, true)
  (false, false)

proc validarCabecalhoMidiaStatus*(cabecalho: openArray[byte]): ValidacaoMidiaStatus =
  ## Classifica apenas pelos bytes iniciais (magic numbers), ignorando extensão e MIME.
  if cabecalho.len >= 3 and cabecalho[0] == 0xFF'u8 and cabecalho[1] == 0xD8'u8 and cabecalho[2] == 0xFF'u8:
    return ValidacaoMidiaStatus(ok: true, tipo: tmsImagem, mime: "image/jpeg",
                                formato: "JPG", extensaoCanonica: ".jpg")
  if cabecalho.len >= 8 and cabecalho[0] == 0x89'u8 and cabecalho[1] == 0x50'u8 and
     cabecalho[2] == 0x4E'u8 and cabecalho[3] == 0x47'u8 and cabecalho[4] == 0x0D'u8 and
     cabecalho[5] == 0x0A'u8 and cabecalho[6] == 0x1A'u8 and cabecalho[7] == 0x0A'u8:
    return ValidacaoMidiaStatus(ok: true, tipo: tmsImagem, mime: "image/png",
                                formato: "PNG", extensaoCanonica: ".png")
  if cabecalho.len >= 12 and strEm(cabecalho, 0, 4) == "RIFF" and strEm(cabecalho, 8, 4) == "WEBP":
    return ValidacaoMidiaStatus(ok: true, tipo: tmsImagem, mime: "image/webp",
                                formato: "WebP", extensaoCanonica: ".webp")

  let ftyp = detectarFtyp(cabecalho)
  if ftyp.ok:
    if ftyp.eh3gp:
      return ValidacaoMidiaStatus(ok: true, tipo: tmsVideo, mime: "video/3gpp",
                                  formato: "3GP", extensaoCanonica: ".3gp")
    return ValidacaoMidiaStatus(ok: true, tipo: tmsVideo, mime: "video/mp4",
                                formato: "MP4", extensaoCanonica: ".mp4")

  ValidacaoMidiaStatus(ok: false, tipo: tmsInvalido, erro: msgFormatoInvalidoStatus())

proc lerCabBox(f: File, fim: int64, tipo: var string, payloadTam, proxPos: var int64): bool =
  let posBox = getFilePos(f)
  if posBox + 8 > fim: return false
  var cab: array[16, byte]
  if f.readBytes(cab, 0, 8) < 8: return false
  let sz32 = lerBe32(cab, 0)
  tipo = strEm(cab, 4, 4)
  var tamBox: int64 = sz32.int64
  var cabLen = 8'i64
  if sz32 == 1'u32:
    if posBox + 16 > fim or f.readBytes(cab, 8, 8) < 8: return false
    tamBox = cast[int64](lerBe64(cab, 8))
    cabLen = 16
  elif sz32 == 0'u32:
    tamBox = fim - posBox
  if tamBox < cabLen or posBox + tamBox > fim: return false
  payloadTam = tamBox - cabLen
  proxPos = posBox + tamBox
  true

proc lerSubBoxMoov(f: File, fimMoov: int64, duracaoExataSeg: var float, temFaixaVideo: var bool): bool =
  ## Lê `mvhd` e `trak/.../hdlr` dentro do box `moov` sem carregar o arquivo inteiro na RAM.
  var achouMvhd = false
  var tipo = ""
  var payloadTam, proxPos = 0'i64
  while lerCabBox(f, fimMoov, tipo, payloadTam, proxPos):
    if tipo == "mvhd" and payloadTam >= 20:
      var mb: array[32, byte]
      let ler = min(32, payloadTam.int)
      if f.readBytes(mb, 0, ler) >= 20:
        let ver = mb[0]
        if ver == 0'u8 and ler >= 20:
          let ts = lerBe32(mb, 12)
          let dur = lerBe32(mb, 16)
          if ts > 0'u32:
            duracaoExataSeg = dur.float / ts.float
            achouMvhd = true
        elif ver == 1'u8 and ler >= 32:
          let ts = lerBe32(mb, 20)
          let dur = lerBe64(mb, 24)
          if ts > 0'u32:
            duracaoExataSeg = dur.float / ts.float
            achouMvhd = true
    elif tipo in ["trak", "mdia"] and payloadTam > 8:
      discard lerSubBoxMoov(f, proxPos, duracaoExataSeg, temFaixaVideo)
    elif tipo == "hdlr" and payloadTam >= 12:
      var hb: array[12, byte]
      if f.readBytes(hb, 0, 12) == 12 and strEm(hb, 8, 4) == "vide":
        temFaixaVideo = true
    setFilePos(f, proxPos)
  achouMvhd

proc inspecionarVideoIsoBmff(caminho: string, duracaoExataSeg: var float, temFaixaVideo: var bool): bool =
  duracaoExataSeg = 0.0
  temFaixaVideo = false
  var f: File
  if not open(f, caminho, fmRead): return false
  defer: f.close()
  let tamArq = getFileSize(f)
  var tipo = ""
  var payloadTam, proxPos = 0'i64
  while lerCabBox(f, tamArq, tipo, payloadTam, proxPos):
    if tipo == "moov":
      return lerSubBoxMoov(f, proxPos, duracaoExataSeg, temFaixaVideo)
    setFilePos(f, proxPos)
  false

proc validarArquivoStatus*(caminho: string): ValidacaoMidiaStatus =
  ## Valida arquivo real pelo cabeçalho binário + metadados de vídeo (sem confiar em extensão/MIME).
  if caminho.len == 0 or not fileExists(caminho):
    return ValidacaoMidiaStatus(ok: false, tipo: tmsInvalido, erro: t("Arquivo não encontrado.", "File not found.", "Archivo no encontrado."))
  var tam = 0'i64
  try:
    tam = getFileSize(caminho)
  except CatchableError:
    return ValidacaoMidiaStatus(ok: false, tipo: tmsInvalido, erro: msgFormatoInvalidoStatus())
  if tam < 12:
    return ValidacaoMidiaStatus(ok: false, tipo: tmsInvalido, erro: msgFormatoInvalidoStatus())

  var f: File
  if not open(f, caminho, fmRead):
    return ValidacaoMidiaStatus(ok: false, tipo: tmsInvalido, erro: t("Não foi possível abrir o arquivo.", "Could not open the file.", "No se pudo abrir el archivo."))
  var cab = newSeq[byte](min(128, tam.int))
  let lidos = f.readBytes(cab, 0, cab.len)
  f.close()
  if lidos < 12:
    return ValidacaoMidiaStatus(ok: false, tipo: tmsInvalido, erro: msgFormatoInvalidoStatus())
  cab.setLen(lidos)

  result = validarCabecalhoMidiaStatus(cab)
  result.tamanho = tam
  if not result.ok: return

  if result.tipo == tmsImagem:
    if tam > MAX_BYTES_IMAGEM_STATUS:
      result.ok = false
      result.erro = t("A imagem ultrapassa o limite de 16 MB para status.", "The image exceeds the 16 MB limit for status.", "La imagen supera el límite de 16 MB para estados.")
    return

  if result.tipo == tmsVideo:
    if tam > MAX_BYTES_VIDEO_STATUS:
      result.ok = false
      result.erro = t("O vídeo ultrapassa o limite de 100 MB para envio.", "The video exceeds the 100 MB limit for sending.", "El video supera el límite de 100 MB para el envío.")
      return
    var durExata = 0.0
    var temVideo = false
    if not inspecionarVideoIsoBmff(caminho, durExata, temVideo) or not temVideo:
      result.ok = false
      result.erro = msgFormatoInvalidoStatus()
      return
    result.temVideo = temVideo
    result.duracaoSeg = int(round(durExata))
    if durExata > float(MAX_DURACAO_VIDEO_STATUS_SEG) + 0.05:
      result.ok = false
      result.erro = mensagemVideoLongoStatus(max(MAX_DURACAO_VIDEO_STATUS_SEG + 1, result.duracaoSeg))

# ---- Publicação e visualizações dos MEUS Status (Neonize) ----

const
  COR_TEXTO_STATUS_ARGB* = 0xFFFFFFFF'u32   ## texto branco, como no app oficial
  COR_FUNDO_VOZ_STATUS* = "#075E54"         ## fundo do Status de voz (o primeiro da paleta)

proc argbDeHex*(hexStr: string): uint32 =
  ## "#RRGGBB" → 0xFFRRGGBB (campo backgroundArgb/textArgb do WhatsApp). Inválido → verde-escuro.
  let h = hexStr.strip().strip(chars = {'#'})
  try:
    if h.len == 6: return 0xFF000000'u32 or uint32(parseHexInt(h))
  except ValueError: discard
  0xFF075E54'u32

proc fonteWhatsApp*(id: int): int32 =
  ## Fontes da tela (herdadas do WPPConnect) → ExtendedTextMessage.FontType atual do WhatsApp.
  ## padrão → SYSTEM, serifada → SYSTEM_TEXT, manuscrita → FB_SCRIPT, caligráfica → MORNINGBREEZE,
  ## maiúscula → CALISTOGA, negrito pesado → EXO2_EXTRABOLD.
  case id
  of 1: 1
  of 2: 2
  of 3: 7
  of 4: 8
  of 5: 9
  else: 0

proc destinatariosPrivacidade*(modo: string, contatos, selecionados: openArray[string]): seq[string] =
  ## Quem recebe o Status: "only" = os escolhidos; "contacts"/"except" = a lista já filtrada pela tela
  ## (todos os contatos, ou todos menos os excluídos). Vazio = a privacidade do Status no servidor.
  let fonte = if modo == "only": @selecionados else: @contatos
  for j in fonte:
    let t = j.strip()
    if t.len > 0 and t notin result: result.add t

type
  VisualizadorInfo* = object
    jid*, nome*, reacao*: string
    t*: int64

proc mesclarVisualizadores*(vistosJson, reacoesJson: string): seq[VisualizadorInfo] =
  ## "Quem viu": cada pessoa uma vez, com a curtida ao lado quando curtiu (curtir implica ter visto),
  ## do mais recente para o mais antigo.
  proc achar(lista: seq[VisualizadorInfo], jid: string): int =
    for i, v in lista:
      if v.jid.toLowerAscii() == jid.toLowerAscii(): return i
    -1
  for (txt, ehReacao) in [(vistosJson, false), (reacoesJson, true)]:
    if txt.len == 0: continue
    var arr: JsonNode
    try: arr = parseJson(txt)
    except CatchableError: continue
    if arr.kind != JArray: continue
    for it in arr:
      if it.kind != JObject: continue
      let jid = it{"jid"}.getStr().strip()
      if jid.len == 0: continue
      let emoji = if ehReacao: it{"emoji"}.getStr().strip() else: ""
      if ehReacao and emoji.len == 0: continue
      let i = achar(result, jid)
      if i < 0:
        result.add VisualizadorInfo(jid: jid, nome: it{"name"}.getStr(), reacao: emoji, t: it{"t"}.getBiggestInt(0))
      else:
        if emoji.len > 0: result[i].reacao = emoji
        if result[i].nome.len == 0: result[i].nome = it{"name"}.getStr()
  result.sort(proc (a, b: VisualizadorInfo): int = cmp(b.t, a.t))
