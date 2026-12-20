## Small JPEG of an image, with the GDI+ that comes with Windows.

import winim/lean
import winim/inc/[gdiplus, objbase]

const
  RGB24 = 0x00021808'i32              ## PixelFormat24bppRGB: a JPEG has no transparency
  WHITE = cast[ARGB](0xFFFFFFFF'u32)
  HIGH_QUALITY_BICUBIC = 7'i32
  MAX_PIXELS = 50_000_000'i64         ## a small file may open as a huge image and take all the memory

proc memoryStream(data: pointer, size: UINT): ptr IStream {.stdcall, dynlib: "shlwapi", importc: "SHCreateMemStream".}

proc readAll(stream: ptr IStream): string =
  var start: LARGE_INTEGER
  discard stream.Seek(start, 0, nil)
  var chunk = newString(16 * 1024)
  while true:
    var count: ULONG
    if stream.Read(addr chunk[0], chunk.len.ULONG, addr count) < 0 or count == 0: return
    result.add chunk[0 ..< count.int]

proc makeThumbnail*(image: string, side: int): string =
  ## The image inside a square of `side` pixels, keeping its shape. "" when it is not an image that Windows reads.
  if image.len == 0: return
  var token: ULONG_PTR
  var input = GdiplusStartupInput(GdiplusVersion: 1)
  if GdiplusStartup(addr token, addr input, nil) != 0: return
  defer: GdiplusShutdown(token)
  let source = memoryStream(unsafeAddr image[0], image.len.UINT)
  if source == nil: return
  defer: discard source.Release()
  var original, small: ptr GpBitmap
  if GdipCreateBitmapFromStream(source, addr original) != 0: return
  defer: discard GdipDisposeImage(cast[ptr GpImage](original))
  var w, h: UINT
  discard GdipGetImageWidth(cast[ptr GpImage](original), addr w)
  discard GdipGetImageHeight(cast[ptr GpImage](original), addr h)
  if w == 0 or h == 0 or w.int64 * h.int64 > MAX_PIXELS: return
  let scale = min(1.0, side / max(w.int, h.int))
  let (width, height) = (max(1, int(w.float * scale)).int32, max(1, int(h.float * scale)).int32)
  if GdipCreateBitmapFromScan0(width, height, 0, RGB24, nil, addr small) != 0: return
  defer: discard GdipDisposeImage(cast[ptr GpImage](small))
  var graphics: ptr GpGraphics
  if GdipGetImageGraphicsContext(cast[ptr GpImage](small), addr graphics) != 0: return
  discard GdipGraphicsClear(graphics, WHITE)
  discard GdipSetInterpolationMode(graphics, HIGH_QUALITY_BICUBIC)
  let drawn = GdipDrawImageRectI(graphics, cast[ptr GpImage](original), 0, 0, width, height)
  discard GdipDeleteGraphics(graphics)
  if drawn != 0: return
  let target = memoryStream(nil, 0)
  if target == nil: return
  defer: discard target.Release()
  var encoder = DEFINE_GUID("557CF401-1A04-11D3-9A73-0000F81EF32E")      # JPEG
  if GdipSaveImageToStream(cast[ptr GpImage](small), target, addr encoder, nil) == 0: result = readAll(target)
