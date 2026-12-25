## The iPhone only plays an Ogg file when it is Opus with one channel. The others become M4A (AAC), still in stereo.
import std/[os, strutils]
import winim/lean, opus_decoder, audio_duration, audio_native, audio_files

const MAX_CONVERT_SECONDS* = 30 * 60   ## all of the sound is in memory while it converts: 345 MB at this length

proc needsConversion*(path: string): bool =
  try:
    let f = open(path, fmRead)
    defer: f.close()
    var start = newString(128)
    start.setLen(max(0, f.readChars(start)))
    if not start.startsWith("OggS"): return false
    let opus = start.find("OpusHead")
    result = if opus >= 0: opus + 9 < start.len and ord(start[opus + 9]) != 1 else: "\x01vorbis" in start
  except CatchableError: return false
  if result: result = audioSeconds(path) in 1 .. MAX_CONVERT_SECONDS

proc convertToAac*(source, target: string): bool {.gcsafe.} =
  ## false: Windows has no encoder, or the file is not valid. Nothing is left in target then.
  var pcm = PcmOpus()
  var vorbis = false
  try:
    let data = readFile(source)
    if ehOggOpus(data): (if decodificarOggOpus(data, pcm) != 0: return false)
    else:
      vorbis = decodificarOggVorbis(data, pcm.dados, pcm.frames, pcm.canais, pcm.taxa)
      if not vorbis: return false
  except CatchableError: return false
  defer: (if vorbis: mf_free_pcm(pcm.dados) else: liberarPcmOpus(pcm.dados))
  let wide = newWideCString(target)
  result = mf_encode_aac(cast[ptr WCHAR](wide[0].addr), pcm.dados, pcm.frames, pcm.canais, pcm.taxa) == 0
  if not result: discard tryRemoveFile(target)
