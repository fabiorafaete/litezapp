## Audio files: where they are kept, which format they have and how they are decoded.

import std/[os, strutils]
import winim/lean, i18n, opus_decoder, audio_native
from media_storage import pastaCategoria, cmVoz

proc pastaCacheMidia*(): string =
  ## Áudios ficam em <dados>\media\voice (a mesma pasta da sincronização inicial).
  pastaCategoria(cmVoz)

proc nomeSeguroId*(msgId: string): string =
  result = ""
  for c in msgId:
    if c in {'a'..'z', 'A'..'Z', '0'..'9', '_', '-'}:
      result.add(c)
    else:
      result.add('_')
  if result.len > 120:
    result = result[^120 .. ^1]

proc caminhoCacheParaId*(msgId: string): string =
  let dir = pastaCacheMidia()
  let prefixo = nomeSeguroId(msgId)
  for ext in [".ogg", ".opus", ".mp3", ".m4a", ".wav", ".mp4", ".aac"]:
    let cand = dir / (prefixo & ext)
    if fileExists(cand) and getFileSize(cand) > 64:
      return cand
  ""

proc arquivoEhOggOpus*(caminho: string): bool =
  try:
    var f = open(caminho, fmRead)
    defer: f.close()
    var cab = newString(128)
    let n = f.readBuffer(addr cab[0], 128)
    cab.setLen(max(n, 0))
    return ehOggOpus(cab)
  except Exception:
    return false

proc arquivoEhOgg*(caminho: string): bool =
  ## Contêiner Ogg pelo CONTEÚDO (não pela extensão): começa com "OggS".
  try:
    var f = open(caminho, fmRead)
    defer: f.close()
    var cab = newString(4)
    let n = f.readBuffer(addr cab[0], 4)
    return n == 4 and cab == "OggS"
  except Exception:
    return false

proc decodificarOggVorbis*(bytes: string, pcm: var pointer, frames: var uint64,
                          canais, taxa: var uint32): bool {.gcsafe.} =
  ## OGG Vorbis (stb_vorbis) -> PCM s16 intercalado. O buffer vem de malloc e é liberado com mf_free_pcm (free).
  if bytes.len < 32 or bytes[0 .. 3] != "OggS": return false
  var ch, tx: cint
  var saida: ptr int16 = nil
  let n = stb_vorbis_decode_memory(cast[ptr uint8](bytes[0].unsafeAddr), bytes.len.cint,
                                   ch.addr, tx.addr, saida.addr)
  if n > 0 and saida != nil and ch >= 1 and ch <= 2 and tx > 0:
    pcm = saida
    frames = n.uint64
    canais = ch.uint32
    taxa = tx.uint32
    return true
  if saida != nil: mf_free_pcm(saida)
  false

proc decodificarAudioPara16kMono*(caminho: string, saida: var seq[float32], erro: var string): bool {.gcsafe.} =
  ## Decodifica arquivo de áudio (OGG/Opus nativo em memória, ou Vorbis/Media Foundation) para 16 kHz mono float32.
  saida.setLen(0)
  erro = ""
  if caminho.len == 0 or not fileExists(caminho):
    erro = t("Arquivo de áudio não encontrado.", "Audio file not found.", "Archivo de audio no encontrado.")
    return false

  var cab = ""
  try:
    let f = open(caminho, fmRead)
    defer: f.close()
    cab = newString(64)
    cab.setLen(max(f.readChars(cab), 0))
  except CatchableError as e:
    erro = t("Não foi possível ler o áudio: ", "Could not read the audio: ", "No se pudo leer el audio: ") & e.msg
    return false

  if cab.len < 32:
    erro = t("Arquivo de áudio inválido ou vazio.", "Invalid or empty audio file.", "Archivo de audio no válido o vacío.")
    return false

  if ehOggOpus(cab) or (cab.len >= 4 and cab[0 .. 3] == "OggS"):
    var bytes = ""
    try:
      bytes = readFile(caminho)
    except CatchableError as e:
      erro = t("Não foi possível ler o áudio: ", "Could not read the audio: ", "No se pudo leer el audio: ") & e.msg
      return false
    if ehOggOpus(bytes):
      let r = decodificarOpus16kMono(bytes, saida)
      if r == 0 and saida.len > 0:
        return true
      erro = mensagemErroOpus(r)
      return false
    var pcm: pointer = nil
    var frames: uint64 = 0
    var ch, rate: uint32 = 0
    if decodificarOggVorbis(bytes, pcm, frames, ch, rate):
      try:
        saida = pcmInt16ParaMono16k(pcm, frames, ch, rate)
      finally:
        mf_free_pcm(pcm)
      if saida.len > 0: return true

  var wCaminho = newWideCString(caminho)
  var pcm: pointer = nil
  var frames: ma_uint64 = 0
  var ch, rate: ma_uint32 = 0
  let rc = mf_decode_file_to_pcm(cast[ptr WCHAR](wCaminho[0].addr), pcm.addr, frames.addr, ch.addr, rate.addr)
  if rc == 0 and pcm != nil and frames > 0:
    try:
      saida = pcmInt16ParaMono16k(pcm, frames.uint64, ch.uint32, rate.uint32)
    finally:
      mf_free_pcm(pcm)
    if saida.len > 0: return true

  erro = t("Formato de áudio não suportado para transcrição.", "Audio format not supported for transcription.", "Formato de audio no compatible con la transcripción.")
  false

proc extensaoPorMime*(mime: string): string =
  let m = mime.toLowerAscii()
  if "ogg" in m or "opus" in m: ".ogg"
  elif "mp3" in m or "mpeg" in m: ".mp3"
  elif "mp4" in m or "video" in m: ".mp4"
  elif "m4a" in m or "aac" in m: ".m4a"
  elif "wav" in m: ".wav"
  else: ".ogg"
