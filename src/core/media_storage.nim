## Armazenamento híbrido: o SQLite guarda só o caminho RELATIVO; os arquivos reais ficam em
## %LOCALAPPDATA%\liteZapp\media\{images,voice,video,docs}\<id-seguro>.<ext>
## Módulo puro (sem Windows e sem banco): usado pelo banco e pelo thread do Neonize.
import std/[os, strutils]
import app_data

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

proc tamanhoMidiaBaixada*(): int64 =
  ## Quanto as mídias baixadas ocupam no disco, somando as quatro pastas.
  for c in CategoriaMidia:
    try:
      for arquivo in walkFiles(pastaCategoria(c) / "*"):
        try: result += getFileSize(arquivo)
        except OSError: discard
    except OSError: discard

proc apagarMidiaBaixada*() =
  ## Apaga os arquivos das quatro pastas; as pastas ficam (pastaCategoria as recria se faltar).
  for c in CategoriaMidia:
    try:
      for arquivo in walkFiles(pastaCategoria(c) / "*"):
        try: removeFile(arquivo)
        except OSError: discard
    except OSError: discard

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
