## Length of audio files, read from the headers. The files are made here, with only what the reader looks at.
import std/[os, strutils, unittest]
import audio_duration, attachment_rules, media_storage, pb_send, pb_message, pb_replies

let folder = getTempDir() / "litezapp-test-audio-duration"
createDir(folder)

proc file(name, data: string): string =
  result = folder / name
  writeFile(result, data)

proc little(value: int64, size: int): string =
  for i in 0 ..< size: result.add char((value shr (8 * i)) and 0xFF)

proc big(value: int64, size: int): string =
  for i in countdown(size - 1, 0): result.add char((value shr (8 * i)) and 0xFF)

proc page(position: int64, data: string): string =
  "OggS\0\0" & little(position, 8) & repeat('\0', 13) & data

suite "length of audio files":
  let opus = page(0, "OpusHead\x01\x02" & little(312, 2) & little(48000, 4) & "\0\0\0") & repeat('x', 200_000) &
             page(312 + 48000 * 84, "end")

  test "Ogg Opus and its MIME":
    let song = file("song.ogg", opus)
    check audioSeconds(song) == 84
    check mimeForSending(song, CATEGORY_AUDIO) == "audio/ogg; codecs=opus"
    check mimeForSending(song, CATEGORY_DOCUMENT) == "audio/ogg"

  test "Ogg Vorbis is not called Opus":
    let song = file("vorbis.ogg", page(0, "\x01vorbis" & little(0, 4) & "\x02" & little(44100, 4)) & page(44100 * 7, "end"))
    check audioSeconds(song) == 7
    check mimeForSending(song, CATEGORY_AUDIO) == "audio/ogg"

  test "MP3 with constant rate, after an ID3 tag":
    let tag = "ID3\x04\0\0\0\0\x01\0" & repeat('\0', 128)
    check audioSeconds(file("song.mp3", tag & "\xFF\xFB\x90\x00" & repeat('\0', 16_000 * 5 - 4))) == 5

  test "MP3 with variable rate":
    let frame = "\xFF\xFB\x90\x00" & repeat('\0', 32) & "Xing" & big(1, 4) & big(44100 * 10 div 1152, 4)
    check audioSeconds(file("vbr.mp3", frame & repeat('\0', 5000))) == 10

  test "M4A":
    let mvhd = big(32, 4) & "mvhd" & big(0, 12) & big(1000, 4) & big(61_200, 4)
    let song = big(16, 4) & "ftypM4A " & big(0, 4) & big(24, 4) & "mdat" & repeat('x', 16) & big(mvhd.len + 8, 4) & "moov" & mvhd
    check audioSeconds(file("song.m4a", song)) == 61

  test "MP3 is recognized by its content, whatever its name":
    check audioSeconds(file("song.bin", "\xFF\xFB\x90\x00" & repeat('\0', 16_000 * 5 - 4))) == 5

  test "WAV, FLAC, AAC and AMR":
    let wav = "RIFF" & little(0, 4) & "WAVE" & "LIST" & little(3, 4) & "abc\0" & "fmt " & little(16, 4) & little(1, 2) &
              little(2, 2) & little(48000, 4) & little(192_000, 4) & little(0, 4) & "data" & little(192_000 * 3, 4)
    check audioSeconds(file("a.wav", wav & repeat('\0', 192_000 * 3))) == 3
    let flac = "fLaC\0" & big(34, 3) & repeat('\0', 10) & big(44100 shl 4, 3) & big((15'i64 shl 36) or (44100 * 9), 5)
    check audioSeconds(file("a.flac", flac)) == 9
    let frame = "\xFF\xF1\x4C\x80" & big((100 shl 5) or 0x1F, 2) & "\xFC" & repeat('\0', 93)      # 48 kHz, 100 bytes
    check audioSeconds(file("a.aac", repeat(frame, 469))) == 10
    check audioSeconds(file("a.amr", "#!AMR\n" & repeat("\x3C" & repeat('\0', 31), 200))) == 4

  test "unknown, cut or missing files have no length":
    check audioSeconds(file("cut.ogg", "OggS")) == 0
    check audioSeconds(file("empty.mp3", "")) == 0
    check audioSeconds(file("text.mp3", repeat("not audio ", 50))) == 0
    check audioSeconds(folder / "missing.ogg") == 0

  test "an audio file is sent with its length and marked as not a voice message":
    let up = PbUploadRet(url: "u", directPath: "d", mediaKey: "k", fileSha256: "a", fileEncSha256: "b", fileLength: 10)
    let raw = codificarMensagemMidia(up, 2, "audio/ogg; codecs=opus", "", "", 1, 84)
    check "\x28\x54\x30\x00" in raw                      # seconds (5) = 84, PTT (6) = false
    check decodificarE2EMessage(raw).kind == "audio"
    check "\x30\x00" in codificarMensagemMidia(up, 2, "audio/aac", "", "", 1)

  test "a received document keeps the extension of its name":
    check extensionOfMedia("application/octet-stream", "Project.RPP") == ".rpp"
    check extensionOfMedia("application/pdf", "a.txt") == ".pdf"
    check extensionOfMedia("application/octet-stream", "no extension") == ".bin"
    check extensionOfMedia("application/octet-stream", "a.b/../c") == ".bin"

removeDir(folder)
