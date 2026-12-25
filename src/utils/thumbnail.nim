## Small JPEG of an image or of a video, with the GDI+ and the thumbnails that come with Windows.

import std/[os, strutils]
import winim/lean
import winim/inc/[gdiplus, objbase, shellapi]

const
  RGB24 = 0x00021808'i32              ## PixelFormat24bppRGB: a JPEG has no transparency
  WHITE = cast[ARGB](0xFFFFFFFF'u32)
  HIGH_QUALITY_BICUBIC = 7'i32
  MAX_PIXELS = 50_000_000'i64         ## a small file may open as a huge image and take all the memory
  ORIENTATION = 0x0112                ## EXIF: how the camera was held
  TURNS = [0'i32, 0, 4, 2, 6, 5, 1, 7, 3]   ## orientation 1..8 -> RotateFlipType

type ImageLook* = tuple[thumbnail: string, width, height: int]   ## "" and 0 = unknown

proc memoryStream(data: pointer, size: UINT): ptr IStream {.stdcall, dynlib: "shlwapi", importc: "SHCreateMemStream".}

proc readAll(stream: ptr IStream): string =
  var start: LARGE_INTEGER
  discard stream.Seek(start, 0, nil)
  var chunk = newString(16 * 1024)
  while true:
    var count: ULONG
    if stream.Read(addr chunk[0], chunk.len.ULONG, addr count) < 0 or count == 0: return
    result.add chunk[0 ..< count.int]

proc turnUpright(image: ptr GpImage) =
  var size: UINT
  if GdipGetPropertyItemSize(image, ORIENTATION, addr size) != 0 or size.int < sizeof(PropertyItem): return
  var buffer = newString(size.int)
  let item = cast[ptr PropertyItem](addr buffer[0])
  if GdipGetPropertyItem(image, ORIENTATION, size, item) != 0 or item.length < 2 or item.value == nil: return
  let orientation = cast[ptr uint16](item.value)[].int
  if orientation in 2 .. 8: discard GdipImageRotateFlip(image, cast[RotateFlipType](TURNS[orientation]))

proc smallJpeg(original: ptr GpBitmap, w, h, side: int): string =
  var small: ptr GpBitmap
  let scale = min(1.0, side / max(w, h))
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

template withGdiplus(body: untyped) =
  var token: ULONG_PTR
  var input = GdiplusStartupInput(GdiplusVersion: 1)
  if GdiplusStartup(addr token, addr input, nil) != 0: return
  defer: GdiplusShutdown(token)
  body

proc sizeOf(image: ptr GpImage): tuple[w, h: int] =
  var w, h: UINT
  discard GdipGetImageWidth(image, addr w)
  discard GdipGetImageHeight(image, addr h)
  (w.int, h.int)

proc lookOfImage*(image: string, side: int): ImageLook =
  ## The size of the image, and the image inside a square of `side` pixels, keeping its shape and upright.
  if image.len == 0: return
  withGdiplus:
    let source = memoryStream(unsafeAddr image[0], image.len.UINT)
    if source == nil: return
    defer: discard source.Release()
    var original: ptr GpBitmap
    if GdipCreateBitmapFromStream(source, addr original) != 0: return
    let img = cast[ptr GpImage](original)
    defer: discard GdipDisposeImage(img)
    var (w, h) = sizeOf(img)
    if w == 0 or h == 0 or w.int64 * h.int64 > MAX_PIXELS: return
    turnUpright(img)
    (w, h) = sizeOf(img)
    result = (smallJpeg(original, w, h, side), w, h)

proc makeThumbnail*(image: string, side: int): string =
  ## "" when it is not an image that Windows reads.
  lookOfImage(image, side).thumbnail

proc thumbnailOfFile*(path: string, side: int): string =
  ## The one that the Windows Explorer shows, for videos and the images that GDI+ does not read. "" = it has none.
  ## Not for the window thread: it opens the file.
  let started = CoInitializeEx(nil, COINIT_APARTMENTTHREADED)
  defer: (if started >= 0: CoUninitialize())
  var factory: ptr IShellItemImageFactory
  var id = IID_IShellItemImageFactory
  let wide = newWideCString(absolutePath(path).replace('/', '\\'))      # the only form that Windows takes here
  if SHCreateItemFromParsingName(cast[PCWSTR](wide[0].addr), nil, addr id, cast[ptr PVOID](addr factory)) < 0: return
  defer: discard factory.Release()
  var bitmap: HBITMAP
  if factory.GetImage(SIZE(cx: side.LONG, cy: side.LONG), SIIGBF_THUMBNAILONLY, addr bitmap) < 0 or bitmap == 0: return
  defer: discard DeleteObject(bitmap)
  withGdiplus:
    var original: ptr GpBitmap
    if GdipCreateBitmapFromHBITMAP(bitmap, 0, addr original) != 0: return
    let img = cast[ptr GpImage](original)
    defer: discard GdipDisposeImage(img)
    let (w, h) = sizeOf(img)
    if w > 0 and h > 0: result = smallJpeg(original, w, h, side)
