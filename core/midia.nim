## Armazenamento híbrido: o SQLite guarda só o caminho RELATIVO; os arquivos reais ficam em
## %LOCALAPPDATA%\ZapAcessivel\media\{images,voice,video,docs}\<id-seguro>.<ext>
## Módulo puro (sem Windows e sem banco): usado pelo banco, pelo motor de lotes e pelo WPPConnect.
import std/[os, strutils, json, base64]
import dados

type
  CategoriaMidia* = enum
    cmImagem, cmVoz, cmVideo, cmDocumento

const NOMES_PASTA = ["images", "voice", "video", "docs"]

proc nomePasta*(c: CategoriaMidia): string = NOMES_PASTA[ord(c)]

proc pastaMidia*(): string = dirDados() / "media"

proc pastaCategoria*(c: CategoriaMidia): string =
  result = pastaMidia() / nomePasta(c)
  if not dirExists(result):
    try: createDir(result)
    except CatchableError: discard

proc nomeArquivoSeguro*(msgId: string): string =
  ## Mesma regra que o audio.nim sempre usou, para os nomes continuarem batendo.
  for c in msgId:
    result.add(if c in {'a'..'z', 'A'..'Z', '0'..'9', '_', '-'}: c else: '_')
  if result.len > 120: result = result[^120 .. ^1]

proc caminhoAbsoluto*(rel: string): string =
  pastaMidia() / rel.replace('/', DirSep)

proc extensaoDeMime*(mime: string): string =
  let m = mime.toLowerAscii()
  if "ogg" in m or "opus" in m: ".ogg"
  elif "mp3" in m or "mpeg" in m: ".mp3"
  elif "mp4" in m or "video" in m: ".mp4"
  elif "m4a" in m or "aac" in m: ".m4a"
  elif "wav" in m: ".wav"
  elif "jpeg" in m or "jpg" in m: ".jpg"
  elif "png" in m: ".png"
  elif "webp" in m: ".webp"
  elif "gif" in m: ".gif"
  elif "pdf" in m: ".pdf"
  elif "wordprocessingml" in m: ".docx"
  elif "spreadsheetml" in m: ".xlsx"
  elif "presentationml" in m: ".pptx"
  elif "msword" in m: ".doc"
  elif "zip" in m: ".zip"
  elif "text/plain" in m: ".txt"
  else: ".bin"

proc categoriaMidiaDe*(tipo: string, ehAudio: bool, cat: var CategoriaMidia): bool =
  ## true se a mensagem tem mídia baixável. Figurinha, localização, contato etc. não têm.
  result = true
  if ehAudio: cat = cmVoz
  else:
    case tipo
    of "image": cat = cmImagem
    of "video": cat = cmVideo
    of "document": cat = cmDocumento
    else: result = false

proc salvarBytes*(msgId, mime, bytes: string, cat: CategoriaMidia): string =
  ## Grava o arquivo (escrita atômica: .tmp e renomeia). Devolve o caminho RELATIVO
  ## (ex.: "voice/false_5591..._3EB0.ogg") ou "" se falhar.
  if bytes.len < 32: return ""
  let arquivo = nomeArquivoSeguro(msgId) & extensaoDeMime(mime)
  let destino = pastaCategoria(cat) / arquivo
  let tmp = destino & ".tmp"
  try:
    writeFile(tmp, bytes)
    if fileExists(destino): removeFile(destino)
    moveFile(tmp, destino)
    result = nomePasta(cat) & "/" & arquivo
  except CatchableError:
    result = ""
    try:
      if fileExists(tmp): removeFile(tmp)
    except CatchableError: discard

proc primeiroNaoVazioM(xs: varargs[string]): string =
  for x in xs:
    if x.len > 0: return x

proc decodificarRespostaMidia*(corpo: string, bytes: var string, mime: var string): bool =
  ## Entende as respostas do WPPConnect: corpo OGG cru, arquivo cru (JPEG/PNG/PDF),
  ## string base64 ou JSON {base64|response|data, mimetype}, com ou sem prefixo data:.
  mime = ""
  bytes = ""
  if corpo.len >= 4 and corpo[0 .. 3] == "OggS":
    bytes = corpo
    mime = "audio/ogg"
    return true
  var b64 = ""
  try:
    let j = parseJson(corpo)
    case j.kind
    of JString: b64 = j.getStr()
    of JObject:
      b64 = primeiroNaoVazioM(j{"base64"}.getStr(), j{"response", "base64"}.getStr(),
                              j{"response", "data"}.getStr(), j{"response"}.getStr(),
                              j{"data"}.getStr())
      mime = primeiroNaoVazioM(j{"mimetype"}.getStr(), j{"response", "mimetype"}.getStr())
    else: return false
  except CatchableError:
    if corpo.len > 32 and (corpo.startsWith("\xFF\xD8") or corpo.startsWith("\x89PNG") or
                           corpo.startsWith("%PDF") or corpo.startsWith("RIFF")):
      bytes = corpo
      mime = if corpo.startsWith("\xFF\xD8"): "image/jpeg"
             elif corpo.startsWith("\x89PNG"): "image/png"
             elif corpo.startsWith("%PDF"): "application/pdf"
             else: "audio/wav"
      return true
    return false
  let i = b64.find("base64,")
  if i >= 0:
    if b64.startsWith("data:") and mime.len == 0:
      let fim = b64.find(';')
      if fim > 5: mime = b64[5 ..< fim]
    b64 = b64[i + 7 .. ^1]
  b64 = b64.replace("\r", "").replace("\n", "").strip()
  if b64.len == 0: return false
  try:
    bytes = decode(b64)
  except CatchableError:
    return false
  if mime.len == 0: mime = "application/octet-stream"
  bytes.len > 0
