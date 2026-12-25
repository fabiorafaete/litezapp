## What WhatsApp sends along with a photo or a video, besides the file: size, length and a small image.
import std/[os, streams]
import audio_duration, thumbnail

type MediaLook* = object
  width*, height*, seconds*: int   ## 0 = unknown
  thumbnail*: string               ## JPEG, "" = none

const
  THUMBNAIL_SIDE = 200
  MAX_PHOTO = 64 * 1024 * 1024

proc big(data: string, at, size: int): int64 =
  if at + size > data.len: return 0
  for i in 0 ..< size: result = (result shl 8) or int64(ord(data[at + i]))

proc findSize(s: Stream, start, stop: int64, depth: int, look: var MediaLook) =
  ## moov > trak > tkhd: the track with a size is the image. A quarter turn swaps the sides.
  var at = start
  while at + 8 <= stop and look.width == 0:
    s.setPosition(int(at))
    let head = s.readStr(16)
    var (length, header) = (big(head, 0, 4), 8'i64)
    if length == 1: (length, header) = (big(head, 8, 8), 16'i64)
    elif length == 0: length = stop - at
    if head.len < 8 or length < header or length > stop - at: return
    case head[4 .. 7]
    of "moov", "trak":
      if depth < 2: findSize(s, at + header, at + length, depth + 1, look)
    of "tkhd":
      s.setPosition(int(at + header))
      let box = s.readStr(96)
      let matrix = if box.len > 0 and box[0] == '\x01': 52 else: 40
      let (w, h) = (int(big(box, matrix + 36, 2)), int(big(box, matrix + 40, 2)))
      if w > 0 and h > 0:
        let turned = big(box, matrix, 4) == 0 and big(box, matrix + 4, 4) != 0
        (look.width, look.height) = if turned: (h, w) else: (w, h)
    else: discard
    at += length

proc lookOfVideo*(path: string): MediaLook =
  try:
    result.seconds = audioSeconds(path)
    let s = newFileStream(path, fmRead)
    if s != nil:
      defer: s.close()
      findSize(s, 0, getFileSize(path), 0, result)
    result.thumbnail = thumbnailOfFile(path, THUMBNAIL_SIDE)
  except CatchableError: discard

proc lookOfPhoto*(path: string): MediaLook =
  try:
    if getFileSize(path) <= MAX_PHOTO:
      (result.thumbnail, result.width, result.height) = lookOfImage(readFile(path), THUMBNAIL_SIDE)
    if result.thumbnail.len == 0: result.thumbnail = thumbnailOfFile(path, THUMBNAIL_SIDE)
  except CatchableError: discard
