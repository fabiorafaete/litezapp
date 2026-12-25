## Length of an audio file, read from its headers without decoding it. WhatsApp sends it with the audio.
import std/[os, streams, strutils]

const
  OGG_TAIL = 128 * 1024        ## an Ogg page has at most 64 KB, so the last one starts here
  OPUS_RATE = 48000            ## the positions of an Opus file always count at this rate
  MPEG1_KBPS = [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 0]   # layer III
  MPEG2_KBPS = [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160, 0]
  MPEG1_RATES = [44100, 48000, 32000, 0]
  AAC_RATES = [96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050, 16000, 12000, 11025, 8000, 7350]
  AMR_NB = [12, 13, 15, 17, 19, 20, 26, 31, 5, 0, 0, 0, 0, 0, 0, 0]
  AMR_WB = [17, 23, 32, 36, 40, 46, 50, 58, 60, 5, 0, 0, 0, 0, 0, 0]
  MAX_AMR = 32 * 1024 * 1024

proc part(s: Stream, start: int64, size: int): string =
  s.setPosition(int(start))
  s.readStr(size)

proc big(data: string, at, size: int): int64 =
  if at < 0 or at + size > data.len: return 0
  for i in 0 ..< size: result = (result shl 8) or int64(ord(data[at + i]))

proc little(data: string, at, size: int): int64 =
  if at < 0 or at + size > data.len: return 0
  for i in countdown(size - 1, 0): result = (result shl 8) or int64(ord(data[at + i]))

proc isOpusFile*(path: string): bool =
  try:
    let s = newFileStream(path, fmRead)
    if s == nil: return
    defer: s.close()
    let start = s.part(0, 64)
    result = start.startsWith("OggS") and "OpusHead" in start
  except CatchableError: discard

proc oggSeconds(s: Stream, size: int64): float =
  let start = s.part(0, 128)
  let opus = start.find("OpusHead")
  let vorbis = start.find("\x01vorbis")
  let tail = s.part(max(0, size - OGG_TAIL), OGG_TAIL)
  let last = tail.rfind("OggS")
  if last < 0: return
  let position = little(tail, last + 6, 8)
  if opus >= 0: float(position - little(start, opus + 10, 2)) / OPUS_RATE
  elif vorbis >= 0 and little(start, vorbis + 12, 4) > 0: float(position) / float(little(start, vorbis + 12, 4))
  else: 0.0

proc mp3Seconds(s: Stream, size: int64): float =
  var begin = 0'i64
  let id3 = s.part(0, 10)
  if id3.len == 10 and id3.startsWith("ID3"):
    for i in 6 .. 9: begin = (begin shl 7) or int64(ord(id3[i]) and 0x7F)
    begin += 10
  let data = s.part(begin, 64 * 1024)
  for i in 0 ..< data.len - 4:
    let (b1, b2) = (ord(data[i + 1]), ord(data[i + 2]))
    if data[i] != '\xFF' or (b1 and 0xE6) != 0xE2: continue          # sync of layer III
    let version = (b1 shr 3) and 3                                    # 3 = MPEG 1, 2 = MPEG 2, 0 = MPEG 2.5
    let kbps = if version == 3: MPEG1_KBPS[b2 shr 4] else: MPEG2_KBPS[b2 shr 4]
    var rate = MPEG1_RATES[(b2 shr 2) and 3]
    if version == 1 or kbps == 0 or rate == 0: continue
    if version == 2: rate = rate div 2
    elif version == 0: rate = rate div 4
    let samples = if version == 3: 1152 else: 576
    for mark in ["Xing", "Info"]:                                     # variable rate: the header tells the frames
      let at = data.find(mark, i, min(data.high, i + 64))
      if at >= 0 and (big(data, at + 4, 4) and 1) != 0:
        return float(big(data, at + 8, 4) * samples) / float(rate)
    return float(size - begin - i) * 8 / float(kbps * 1000)

proc mp4Seconds(s: Stream, size: int64): float =
  ## moov > mvhd
  var (at, stop) = (0'i64, size)
  for _ in 0 ..< 10_000:
    if at + 8 > stop: return
    let head = s.part(at, 16)
    var (length, header) = (big(head, 0, 4), 8'i64)
    if length == 1: (length, header) = (big(head, 8, 8), 16'i64)
    elif length == 0: length = stop - at
    if length < header: return
    case head[4 .. 7]
    of "moov": (at, stop) = (at + header, at + length)
    of "mvhd":
      let box = s.part(at + header, 32)
      let long = box.len > 0 and box[0] == '\x01'
      let scale = big(box, (if long: 20 else: 12), 4)
      let duration = if long: big(box, 24, 8) else: big(box, 16, 4)
      return if scale > 0: float(duration) / float(scale) else: 0.0
    else: at += length

proc wavSeconds(s: Stream, size: int64): float =
  var (at, rate) = (12'i64, 0'i64)
  for _ in 0 ..< 1000:
    let head = s.part(at, 20)
    if head.len < 8: return
    let length = little(head, 4, 4)
    if head.startsWith("fmt "): rate = little(head, 16, 4)                 # bytes per second
    elif head.startsWith("data"): return (if rate > 0: float(min(length, size - at - 8)) / float(rate) else: 0.0)
    at += 8 + length + (length and 1)

proc flacSeconds(s: Stream): float =
  let info = s.part(0, 26)
  let rate = big(info, 18, 3) shr 4
  if rate > 0: float(big(info, 21, 5) and 0xF_FFFF_FFFF) / float(rate) else: 0.0

proc aacSeconds(s: Stream, size: int64): float =
  ## ADTS: 1024 samples in each frame. The size of the first ones tells how many there are.
  let data = s.part(0, 256 * 1024)
  var (at, frames) = (0, 0)
  while at + 7 <= data.len and data[at] == '\xFF' and (ord(data[at + 1]) and 0xF6) == 0xF0:
    let length = int((big(data, at + 3, 3) shr 5) and 0x1FFF)
    if length < 7: return
    at += length
    inc frames
  let index = (ord(data[2]) shr 2) and 15
  if frames < 2 or index > AAC_RATES.high: return
  float(size) / (float(at) / float(frames)) * 1024 / float(AAC_RATES[index])

proc amrSeconds(s: Stream, size: int64): float =
  ## A frame each 20 ms, and its first byte tells its size.
  let wide = s.part(0, 9) == "#!AMR-WB\n"
  var at = if wide: 9'i64 else: 6'i64
  if size > MAX_AMR: return
  let data = s.part(0, int(size))
  while at < data.len:
    at += 1 + (if wide: AMR_WB else: AMR_NB)[(ord(data[at]) shr 3) and 15]
    result += 0.02

proc audioSeconds*(path: string): int =
  ## 0 = unknown. A real length is never less than 1.
  try:
    let size = getFileSize(path)
    let s = newFileStream(path, fmRead)
    if s == nil: return
    defer: s.close()
    let start = s.part(0, 12)
    let seconds =
      if start.startsWith("OggS"): oggSeconds(s, size)
      elif start.len == 12 and start[4 .. 7] == "ftyp": mp4Seconds(s, size)
      elif start.startsWith("RIFF") and start.endsWith("WAVE"): wavSeconds(s, size)
      elif start.startsWith("fLaC"): flacSeconds(s)
      elif start.startsWith("#!AMR"): amrSeconds(s, size)
      elif start.len > 1 and start[0] == '\xFF' and (ord(start[1]) and 0xF6) == 0xF0: aacSeconds(s, size)
      elif start.startsWith("ID3") or (start.len > 1 and start[0] == '\xFF' and (ord(start[1]) and 0xE6) == 0xE2) or
           splitFile(path).ext.toLowerAscii() == ".mp3": mp3Seconds(s, size)
      else: 0.0
    if seconds > 0 and seconds < 1e6: result = max(1, int(seconds + 0.5))
  except CatchableError: discard
