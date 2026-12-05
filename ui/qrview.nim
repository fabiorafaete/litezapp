## Janela filha que desenha o QR Code (PNG) via GDI+.
## O controle STATIC do Windows NÃO renderiza HTML/base64 — por isso o QR antigo nunca aparecia.
import winim/lean
import std/os
import winutil

type
  GdiplusStartupInput = object
    GdiplusVersion: uint32
    DebugEventCallback: pointer
    SuppressBackgroundThread: int32
    SuppressExternalCodecs: int32

proc GdiplusStartup(token: ptr uint, input: ptr GdiplusStartupInput,
                    output: pointer): int32
  {.stdcall, dynlib: "gdiplus.dll", importc: "GdiplusStartup".}
proc GdiplusShutdown(token: uint)
  {.stdcall, dynlib: "gdiplus.dll", importc: "GdiplusShutdown".}
proc GdipCreateBitmapFromFile(filename: pointer, bitmap: ptr pointer): int32
  {.stdcall, dynlib: "gdiplus.dll", importc: "GdipCreateBitmapFromFile".}
proc GdipCreateHBITMAPFromBitmap(bitmap: pointer, hbm: ptr HBITMAP, background: uint32): int32
  {.stdcall, dynlib: "gdiplus.dll", importc: "GdipCreateHBITMAPFromBitmap".}
proc GdipDisposeImage(image: pointer): int32
  {.stdcall, dynlib: "gdiplus.dll", importc: "GdipDisposeImage".}

var
  gdipToken: uint
  gdipOk = false
  hbmQr: HBITMAP = 0
  hwndQr: HWND = 0

proc iniciarGdiplus*() =
  var si = GdiplusStartupInput(GdiplusVersion: 1)
  gdipOk = GdiplusStartup(gdipToken.addr, si.addr, nil) == 0

proc gdiplusPronto*(): bool = gdipOk

proc encerrarGdiplus*() =
  if hbmQr != 0: discard DeleteObject(hbmQr)
  if gdipOk: GdiplusShutdown(gdipToken)

proc definirQrPng*(png: string): bool =
  ## Recebe os bytes de um PNG e passa a exibi-lo. Devolve false se não conseguir decodificar.
  if not gdipOk or png.len == 0: return false
  let arq = getTempDir() / "zapacessivel_qr.png"
  try: writeFile(arq, png)
  except CatchableError: return false
  var wp = utf8ToWchar(arq)
  var bmp: pointer = nil
  if GdipCreateBitmapFromFile(cast[pointer](wp[0].addr), bmp.addr) != 0 or bmp == nil:
    return false
  var h: HBITMAP = 0
  # fundo branco opaco (ARGB) — QR precisa de contraste total para a câmera ler
  let st = GdipCreateHBITMAPFromBitmap(bmp, h.addr, 0xFFFFFFFF'u32)
  discard GdipDisposeImage(bmp)
  if st != 0 or h == 0: return false
  if hbmQr != 0: discard DeleteObject(hbmQr)
  hbmQr = h
  if hwndQr != 0: discard InvalidateRect(hwndQr, nil, TRUE)
  true

proc limparQr*() =
  if hbmQr != 0:
    discard DeleteObject(hbmQr)
    hbmQr = 0
  if hwndQr != 0: discard InvalidateRect(hwndQr, nil, TRUE)

proc qrProc(hwnd: HWND, msg: UINT, wParam: WPARAM, lParam: LPARAM): LRESULT {.stdcall.} =
  case msg
  of WM_ERASEBKGND:
    return 1
  of WM_PAINT:
    var ps: PAINTSTRUCT
    let dc = BeginPaint(hwnd, ps.addr)
    var rc: RECT
    discard GetClientRect(hwnd, rc.addr)
    discard FillRect(dc, rc.addr, cast[HBRUSH](GetStockObject(WHITE_BRUSH)))
    if hbmQr != 0:
      var bm: BITMAP
      discard GetObjectW(hbmQr, sizeof(BITMAP).int32, bm.addr)
      let lado = min(rc.right, rc.bottom).int
      # escala INTEIRA: cada módulo do QR vira um bloco nítido (leitura mais confiável)
      var esc = lado div max(bm.bmWidth.int, 1)
      if esc < 1: esc = 1
      let tam = (bm.bmWidth.int * esc).int32
      let x = ((rc.right - tam) div 2).int32
      let y = ((rc.bottom - tam) div 2).int32
      let mem = CreateCompatibleDC(dc)
      let antigo = SelectObject(mem, hbmQr)
      discard SetStretchBltMode(dc, COLORONCOLOR)
      discard StretchBlt(dc, x, y, tam, tam, mem, 0, 0, bm.bmWidth, bm.bmHeight, SRCCOPY)
      discard SelectObject(mem, antigo)
      discard DeleteDC(mem)
    discard EndPaint(hwnd, ps.addr)
    return 0
  else:
    return DefWindowProc(hwnd, msg, wParam, lParam)

proc criarQrView*(pai: HWND, hInst: HINSTANCE): HWND =
  var wc = WNDCLASSW(
    lpfnWndProc: qrProc,
    hInstance: hInst,
    lpszClassName: "ZapQrView",
    hCursor: LoadCursor(0, IDC_ARROW),
    hbrBackground: cast[HBRUSH](GetStockObject(WHITE_BRUSH))
  )
  discard RegisterClassW(wc.addr)
  hwndQr = CreateWindowExW(WS_EX_CLIENTEDGE, "ZapQrView", "", WS_CHILD,
    0, 0, 0, 0, pai, 0, hInst, nil)
  hwndQr
