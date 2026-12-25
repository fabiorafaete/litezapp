## Ogg files that the iPhone does not play become M4A, in stereo and with the same length.
import std/[math, os, unittest]
import winim/lean
import audio_convert, audio_duration, audio_native

let folder = getTempDir() / "litezapp-test-audio-convert"
createDir(folder)
const RATE = 48000

proc tone(name: string, channels: int): string =
  ## 440 Hz on the left and 880 Hz on the right, for 3 seconds.
  result = folder / name
  var pcm = newSeq[int16](RATE * 3 * channels)
  for i in 0 ..< RATE * 3:
    for c in 0 ..< channels: pcm[i * channels + c] = int16(9000 * sin(2 * PI * float(440 * (c + 1) * i) / RATE))
  check gravar_pcm_para_ogg_opus(result.cstring, pcm[0].addr, pcm.len.csize_t, RATE, channels.cint) == 0

proc strength(samples: ptr UncheckedArray[int16], channel: int, hertz: float): float =
  var (a, b) = (0.0, 0.0)
  for i in 0 ..< 44100:
    let v = float(samples[(i + 44100) * 2 + channel])
    a += v * cos(2 * PI * hertz * float(i) / 44100)
    b += v * sin(2 * PI * hertz * float(i) / 44100)
  sqrt(a * a + b * b) / 22050

suite "audio that the iPhone plays":
  test "only Ogg in stereo has to change":
    check needsConversion(tone("stereo.ogg", 2))
    check not needsConversion(tone("mono.ogg", 1))
    writeFile(folder / "song.mp3", "ID3 and the rest")
    check not needsConversion(folder / "song.mp3")
    check not needsConversion(folder / "missing.ogg")

  test "the M4A keeps the length and each side of the stereo":
    let target = folder / "ação.m4a"
    check convertToAac(tone("stereo.ogg", 2), target)
    check audioSeconds(target) == 3
    let wide = newWideCString(target)
    var pcm: pointer
    var frames: ma_uint64
    var channels, rate: ma_uint32
    check mf_decode_file_to_pcm(cast[ptr WCHAR](wide[0].addr), pcm.addr, frames.addr, channels.addr, rate.addr) == 0
    let samples = cast[ptr UncheckedArray[int16]](pcm)
    check strength(samples, 0, 440) > 8000 and strength(samples, 1, 880) > 8000
    check strength(samples, 0, 880) < 300 and strength(samples, 1, 440) < 300
    mf_free_pcm(pcm)

  test "a file that is not valid leaves nothing behind":
    writeFile(folder / "bad.ogg", "OggS nothing here, only text that is long enough to be read")
    check not convertToAac(folder / "bad.ogg", folder / "bad.m4a")
    check not fileExists(folder / "bad.m4a")

removeDir(folder)
