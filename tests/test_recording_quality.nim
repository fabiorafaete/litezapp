## The sound of the computer goes through Opus without a loss that can be heard.
import std/[math, os, unittest]
import audio_native, opus_decoder

proc OggDecode(data: pointer, size: csize_t, pcm: ptr pointer, frames: ptr uint64, channels, rate: ptr cuint): cint
  {.importc: "ogg_opus_decode_memory".}

const FREQS = [440.0, 5000.0, 12000.0, 16000.0]

proc strength(pcm: ptr UncheckedArray[int16], first, count, channel: int, freq: float): float =
  var s, c = 0.0
  for i in 0 ..< count:
    let w = 2 * PI * freq * i.float / 48000
    s += pcm[(first + i) * 2 + channel].float * sin(w)
    c += pcm[(first + i) * 2 + channel].float * cos(w)
  2 * sqrt(s * s + c * c) / count.float

test "stereo keeps the high tones, the two sides and the whole length":
  const N = 48000 * 2
  var pcm = newSeq[int16](N * 2)
  for i in 0 ..< N:
    for k, f in FREQS:       # two tones on each side
      pcm[i * 2 + k mod 2] += int16(6000 * sin(2 * PI * f * i.float / 48000))
  let path = getTempDir() / "litezapp_quality.ogg"
  check gravar_pcm_para_ogg_opus(path.cstring, pcm[0].addr, csize_t(pcm.len), 48000, 2) == 0
  let data = readFile(path)
  removeFile(path)
  var output: pointer
  var frames: uint64
  var channels, rate: cuint
  check OggDecode(data[0].unsafeAddr, csize_t(data.len), output.addr, frames.addr, channels.addr, rate.addr) == 0
  check channels == 2 and rate == 48000 and frames.int == N
  let decoded = cast[ptr UncheckedArray[int16]](output)
  for k, f in FREQS:
    checkpoint $f
    check abs(strength(decoded, 24000, 48000, k mod 2, f) - 6000) < 600
