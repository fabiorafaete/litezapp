## Size, length and small image that go with a photo or a video. The files are made here.
import std/[os, strutils, unittest]
import media_look, thumbnail, pb_send, pb_message, pb_replies

let folder = getTempDir() / "litezapp-test-media-look"
createDir(folder)

proc file(name, data: string): string =
  result = folder / name
  writeFile(result, data)

proc big(value: int64, size: int): string =
  for i in countdown(size - 1, 0): result.add char((value shr (8 * i)) and 0xFF)

proc little(value: int64, size: int): string =
  for i in 0 ..< size: result.add char((value shr (8 * i)) and 0xFF)

proc box(kind, data: string): string = big(data.len + 8, 4) & kind & data

proc video(turned: bool): string =
  let matrix = if turned: big(0, 4) & big(0x10000, 4) else: big(0x10000, 4) & big(0, 4)
  let picture = repeat('\0', 40) & matrix & repeat('\0', 28) & big(1280, 2) & "\0\0" & big(720, 2) & "\0\0"
  let sound = repeat('\0', 84)
  box("ftyp", "isom\0\0\0\0") & box("mdat", "xxxx") &
    box("moov", box("mvhd", repeat('\0', 12) & big(1000, 4) & big(12_000, 4) & repeat('\0', 80)) &
                box("trak", box("tkhd", sound)) & box("trak", box("tkhd", picture)))

proc bitmap(w, h: int): string =
  let row = (w * 3 + 3) div 4 * 4
  "BM" & little(54 + row * h, 4) & little(0, 4) & little(54, 4) & little(40, 4) & little(w, 4) & little(h, 4) &
    little(1, 2) & little(24, 2) & little(0, 24) & repeat('\x40', row * h)

suite "look of photos and videos":
  test "photo: its size and a small JPEG with the same shape":
    let look = lookOfPhoto(file("a.bmp", bitmap(600, 300)))
    check (look.width, look.height, look.seconds) == (600, 300, 0)
    check look.thumbnail.startsWith("\xFF\xD8")
    let small = lookOfImage(look.thumbnail, 200)
    check (small.width, small.height) == (200, 100)

  test "a photo that the camera took on its side is turned upright":
    let jpeg = lookOfImage(bitmap(80, 40), 200).thumbnail
    let exif = "Exif\0\0II*\0" & little(8, 4) & little(1, 2) & little(0x0112, 2) & little(3, 2) & little(1, 4) & little(6, 4) & little(0, 4)
    let turned = jpeg[0 .. 1] & "\xFF\xE1" & big(exif.len + 2, 2) & exif & jpeg[2 .. ^1]
    let look = lookOfImage(turned, 200)
    check (look.width, look.height) == (40, 80)

  test "video: size and length, also recorded with the phone upright":
    let flat = lookOfVideo(file("a.mp4", video(false)))
    check (flat.width, flat.height, flat.seconds) == (1280, 720, 12)
    let upright = lookOfVideo(file("b.mp4", video(true)))
    check (upright.width, upright.height) == (720, 1280)

  test "files that are not media, cut or missing":
    for path in [file("c.mp4", video(false)[0 .. 60]), file("text.jpg", "not an image"), file("empty.mp4", ""), folder / "missing.mp4"]:
      check lookOfVideo(path) == MediaLook()
      check lookOfPhoto(path) == MediaLook()

  test "the message carries them, and stays the same message":
    let up = PbUploadRet(url: "u", directPath: "d", mediaKey: "k", fileSha256: "a", fileEncSha256: "b", fileLength: 10)
    let look = MediaLook(width: 40, height: 80, seconds: 12, thumbnail: "JPEG")
    let photo = codificarMensagemMidia(up, 0, "image/jpeg", "", "Oi", 1, look = look)
    check "\x30\x50\x38\x28" in photo and "\x82\x01\x04JPEG" in photo       # height (6), width (7), image (16)
    let film = codificarMensagemMidia(up, 1, "video/mp4", "", "Oi", 1, look = look)
    check "\x28\x0C" in film and "\x48\x50\x50\x28" in film and "\x82\x01\x04JPEG" in film
    check decodificarE2EMessage(film).seconds == 12
    for (raw, kind) in [(photo, "image"), (film, "video")]:
      check decodificarE2EMessage(raw).kind == kind and decodificarE2EMessage(raw).caption == "Oi" and midiaTemEndereco(raw)
