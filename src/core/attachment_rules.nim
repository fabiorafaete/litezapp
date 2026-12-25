## Attachment rules: categories, MIME types, size limits and how each file is sent.
## Pure module (no windows, no network), shared by the interface and the WhatsApp connection.
import std/[os, strutils]
import i18n
import ../utils/audio_duration

const
  ## Category ids. They travel in the send commands and are stored with the message, so they are never
  ## translated. Use `categoryLabel` for what the user sees or hears.
  CATEGORY_DOCUMENT* = "Documento"   # i18n-ok: category id
  CATEGORY_IMAGE* = "Imagem"    # i18n-ok: category id
  CATEGORY_VIDEO* = "Vídeo"     # i18n-ok: category id
  CATEGORY_AUDIO* = "Áudio"     # i18n-ok: category id

  MAX_MEDIA_BYTES* = 100'i64 * 1024 * 1024            ## video and audio sent as media; above it, as a document
  MAX_IMAGE_BYTES* = 16'i64 * 1024 * 1024             ## image sent as a photo; above it, as a document
  MAX_DOCUMENT_BYTES* = 2'i64 * 1024 * 1024 * 1024    ## official WhatsApp limit for any file

  GENERIC_MIME* = "application/octet-stream"
  OPUS_MIME* = "audio/ogg; codecs=opus"

proc extensionOf(path: string): string = path.splitFile().ext.toLowerAscii()

proc categoryOf*(path: string): string =
  ## Only the formats WhatsApp plays natively become image, video or audio. Everything else goes as a
  ## document, which keeps the original file untouched.
  case extensionOf(path)
  of ".jpg", ".jpeg", ".png", ".webp": CATEGORY_IMAGE
  of ".mp4", ".mov", ".3gp", ".m4v": CATEGORY_VIDEO
  of ".mp3", ".ogg", ".opus", ".m4a", ".aac", ".amr": CATEGORY_AUDIO
  else: CATEGORY_DOCUMENT

proc categoryLabel*(category: string): string =
  case category
  of CATEGORY_IMAGE: t("Imagem", "Image", "Imagen")
  of CATEGORY_VIDEO: t("Vídeo", "Video", "Video")
  of CATEGORY_AUDIO: t("Áudio", "Audio", "Audio")
  else: t("Documento", "Document", "Documento")

proc mimeFromExtension*(path: string): string =
  case extensionOf(path)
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
  else: GENERIC_MIME

proc mimeForSending*(path, category: string): string =
  ## Always the real one, also in a document: with a generic MIME the other side saves the file as ".bin". What makes
  ## it a document is the type of the message. Opus needs the codec, as in the official app.
  result = mimeFromExtension(path)
  if category == CATEGORY_AUDIO and isOpusFile(path): result = OPUS_MIME

proc uploadKind*(category: string, size: int64): int =
  ## Index the DLL upload expects: 0 photo, 1 video, 2 audio, 3 document. Media over its limit goes as a document.
  case category
  of CATEGORY_IMAGE: (if size <= MAX_IMAGE_BYTES: 0 else: 3)
  of CATEGORY_VIDEO: (if size <= MAX_MEDIA_BYTES: 1 else: 3)
  of CATEGORY_AUDIO: (if size <= MAX_MEDIA_BYTES: 2 else: 3)
  else: 3

proc decimalText*(value: float, places = 1): string =
  ## Number with the decimal separator of the interface language: "2,4" in Portuguese and Spanish, "2.4" in English.
  formatFloat(value, ffDecimal, places).replace(".", t(",", ".", ","))

proc formatFileSize*(bytes: int64): string =
  const
    KB = 1024'i64
    MB = 1024 * KB
    GB = 1024 * MB
  if bytes < KB: $bytes & " bytes"
  elif bytes < MB: $((bytes + KB div 2) div KB) & " KB"
  elif bytes < GB: decimalText(bytes.float / MB.float) & " MB"
  else: decimalText(bytes.float / GB.float) & " GB"
