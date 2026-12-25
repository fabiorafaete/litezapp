## Armazenamento híbrido: o SQLite guarda só o caminho RELATIVO; os arquivos reais ficam em
## %LOCALAPPDATA%\liteZapp\media\{images,voice,audio,video,docs}\<id-seguro>.<ext>
## Módulo puro (sem Windows e sem banco): usado pelo banco e pelo thread do Neonize.
import std/[os, strutils]
import app_data

type
  CategoriaMidia* = enum
    cmImagem
    cmVoz        ## voice message, recorded in WhatsApp
    cmAudio      ## audio file that somebody sent
    cmVideo, cmDocumento

const
  NOMES_PASTA = ["images", "voice", "audio", "video", "docs"]   ## also written in config.cfg and in the database
  AUDIO_EXTENSIONS = [".ogg", ".opus", ".mp3", ".m4a", ".wav", ".mp4", ".aac"]

proc nomePasta*(c: CategoriaMidia): string = NOMES_PASTA[ord(c)]

proc pastaMidia*(): string = dirDados() / "media"

proc pastaCategoria*(c: CategoriaMidia): string =
  result = pastaMidia() / nomePasta(c)
  if not dirExists(result):
    try: createDir(result)
    except CatchableError: discard

proc tamanhoMidiaBaixada*(): int64 =
  ## Quanto as mídias baixadas ocupam no disco, somando todas as pastas.
  for c in CategoriaMidia:
    try:
      for arquivo in walkFiles(pastaCategoria(c) / "*"):
        try: result += getFileSize(arquivo)
        except OSError: discard
    except OSError: discard

proc removePartialDownloads*(folder = pastaMidia()) =
  ## Files of downloads that were running when the program was closed by force.
  for path in walkFiles(folder / "*.part"):
    try: removeFile(path)
    except OSError: discard

proc nomeArquivoSeguro*(msgId: string): string =
  ## Mesma regra que o audio.nim sempre usou, para os nomes continuarem batendo.
  for c in msgId:
    result.add(if c in {'a'..'z', 'A'..'Z', '0'..'9', '_', '-'}: c else: '_')
  if result.len > 120: result = result[^120 .. ^1]

const PROGRAM_FILES = [".exe", ".com", ".scr", ".pif", ".cpl", ".msi", ".msp", ".msix", ".msixbundle", ".appx", ".appxbundle",
  ".appinstaller", ".application", ".appref-ms", ".bat", ".cmd", ".ps1", ".psm1", ".psd1", ".ps1xml", ".vbs", ".vbe", ".vb",
  ".js", ".jse", ".ws", ".wsf", ".wsh", ".wsc", ".sct", ".hta", ".jar", ".jnlp", ".reg", ".inf", ".lnk", ".url", ".scf", ".dll",
  ".sys", ".ocx", ".gadget", ".msc", ".chm", ".hlp", ".iso", ".img", ".vhd", ".vhdx", ".settingcontent-ms", ".library-ms",
  ".search-ms", ".website", ".diagcab", ".theme", ".themepack", ".py", ".pyw", ".pyz", ".rdp", ".xll", ".iqy", ".slk", ".wll"]
  ## They run something as soon as they open.

proc runsWhenOpened*(name: string): bool =
  ## Windows ignores spaces and dots at the end of a name. A file without an extension asks what to open it with.
  splitFile(name.strip(leading = false, chars = {' ', '.'})).ext.toLowerAscii().strip() in PROGRAM_FILES

proc openedFolder*(): string = pastaMidia() / "opened"   ## copies of documents, with their real names

proc clearOpened*() =
  ## What is still open in another program stays for the next time.
  try:
    for path in walkDirRec(openedFolder()): discard tryRemoveFile(path)
    removeDir(openedFolder())
  except OSError: discard

proc copyToOpen*(source, id, name: string): string =
  ## The file kept here has a code as its name; the program that opens it must show the real one. The copy is read-only,
  ## so nobody loses what they write in it, and Windows knows that it came from the internet.
  let folder = openedFolder() / nomeArquivoSeguro(id)
  result = folder / name
  if fileExists(result) and getFileSize(result) == getFileSize(source): return
  createDir(folder)
  discard tryRemoveFile(result)
  copyFile(source, result)
  try: writeFile(result & ":Zone.Identifier", "[ZoneTransfer]\r\nZoneId=3\r\n")
  except IOError: discard                    # a disk that is not NTFS has no such mark
  setFilePermissions(result, {fpUserRead, fpGroupRead, fpOthersRead})

proc apagarMidiaBaixada*() =
  ## Apaga os arquivos de todas as pastas; as pastas ficam (pastaCategoria as recria se faltar).
  clearOpened()
  for c in CategoriaMidia:
    try:
      for arquivo in walkFiles(pastaCategoria(c) / "*"):
        try: removeFile(arquivo)
        except OSError: discard
    except OSError: discard

proc cachedAudio*(msgId: string): string =
  ## File of a voice message or audio already on this computer ("" = none). Both folders: old versions kept the audio
  ## files with the voice messages.
  let name = nomeArquivoSeguro(msgId)
  for c in [cmVoz, cmAudio]:
    for ext in AUDIO_EXTENSIONS:
      let path = pastaCategoria(c) / (name & ext)
      if fileExists(path) and getFileSize(path) > 64: return path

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

proc extensionOfMedia*(mime, originalName: string): string =
  ## With the dot. An unknown MIME keeps the extension of the original name.
  result = extensaoDeMime(mime)
  if result == ".bin":
    let ext = splitFile(originalName).ext.toLowerAscii()
    if ext.len in 2 .. 9 and ext[1 .. ^1].allCharsInSet(Letters + Digits): result = ext

proc categoriaMidiaDe*(tipo: string, ehAudio: bool, cat: var CategoriaMidia): bool =
  ## true se a mensagem tem mídia baixável. Figurinha, localização, contato etc. não têm.
  ## The type decides. ehAudio is also true for videos, so it only counts for the old messages without a type.
  result = true
  case tipo
  of "image": cat = cmImagem
  of "ptt", "audio_sticker": cat = cmVoz
  of "audio": cat = cmAudio
  of "video", "ptv": cat = cmVideo
  of "document": cat = cmDocumento
  else:
    cat = cmVoz
    result = ehAudio

