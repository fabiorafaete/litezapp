## Draws the current Status: styled text, picture (GDI+), messages and the summary of a contact.

import winim/lean
import std/os
import i18n, qr_view, status_media, status_player_state, winutil

const
  GDI_HALFTONE = 4'i32
  GDI_TRANSPARENT = 1'i32
  GDI_CLEARTYPE = 5.DWORD
  DEFAULT_TEXT_BACKGROUND = 0x00545E07'u32   ## #075E54 as COLORREF (BGR)

var
  pictureBitmap: HBITMAP = 0

proc gdipBitmapFromFile(filename: pointer, bitmap: ptr pointer): int32
  {.stdcall, dynlib: "gdiplus.dll", importc: "GdipCreateBitmapFromFile".}

proc gdipHbitmapFromBitmap(bitmap: pointer, hbm: ptr HBITMAP, background: uint32): int32
  {.stdcall, dynlib: "gdiplus.dll", importc: "GdipCreateHBITMAPFromBitmap".}

proc gdipDisposeImage(image: pointer): int32
  {.stdcall, dynlib: "gdiplus.dll", importc: "GdipDisposeImage".}

proc toColorRef(argb: uint32, padrao: COLORREF): COLORREF =
  if argb == 0: return padrao
  let r = (argb shr 16) and 0xFF'u32
  let g = (argb shr 8) and 0xFF'u32
  let b = argb and 0xFF'u32
  COLORREF((b shl 16) or (g shl 8) or r)

proc contrastColor(bg: COLORREF): COLORREF =
  let u = uint32(bg)
  let r = float(u and 0xFF'u32)
  let g = float((u shr 8) and 0xFF'u32)
  let b = float((u shr 16) and 0xFF'u32)
  let lum = 0.299 * r + 0.587 * g + 0.114 * b
  if lum > 155.0: COLORREF(0x00111111) else: COLORREF(0x00FFFFFF)

proc releasePicture*() =
  if pictureBitmap != 0:
    discard DeleteObject(pictureBitmap)
    pictureBitmap = 0

proc loadPicture*(caminho: string, erroOut: var string): bool =
  ## Decodes the picture with GDI+ and keeps only an opaque HBITMAP.
  erroOut = ""
  if not gdiplusPronto():
    erroOut = t("GDI+ não inicializado para exibir imagens.", "GDI+ is not ready to show images.", "GDI+ no está listo para mostrar imágenes.")
    return false
  if not fileExists(caminho):
    erroOut = t("Arquivo de imagem não encontrado.", "Image file not found.", "Archivo de imagen no encontrado.")
    return false
  var wp = utf8ToWchar(caminho)
  var bmp: pointer = nil
  if gdipBitmapFromFile(cast[pointer](wp[0].addr), bmp.addr) != 0 or bmp == nil:
    erroOut = t("Não consegui decodificar esta imagem.", "Could not decode this image.", "No pude decodificar esta imagen.")
    return false
  var h: HBITMAP = 0
  let st = gdipHbitmapFromBitmap(bmp, h.addr, 0xFF121212'u32)
  discard gdipDisposeImage(bmp)
  if st != 0 or h == 0:
    erroOut = t("Falha ao preparar a imagem na tela.", "Failed to prepare the image on screen.", "Error al preparar la imagen en la pantalla.")
    return false
  releasePicture()
  pictureBitmap = h
  true

proc fillArea(dc: HDC, rc: RECT, color: COLORREF) =
  let br = CreateSolidBrush(color)
  discard FillRect(dc, rc.unsafeAddr, br)
  discard DeleteObject(br)

proc readableFont(tam: int, negrito = false): HFONT =
  var face = utf8ToWchar("Segoe UI")
  CreateFontW(tam.int32, 0, 0, 0, if negrito: 700.int32 else: 400.int32,
    0, 0, 0, DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS,
    GDI_CLEARTYPE, DEFAULT_PITCH or FF_SWISS, cast[LPWSTR](face[0].addr))

proc drawCenteredText(dc: HDC, texto: string, rc: var RECT, cor: COLORREF, tamFonte: int, flags: UINT) =
  if texto.len == 0: return
  let hf = readableFont(tamFonte, negrito = false)
  let hfAnt = if hf != 0: SelectObject(dc, hf) else: 0
  discard SetTextColor(dc, cor)
  discard SetBkMode(dc, GDI_TRANSPARENT)
  var w = utf8ToWchar(texto)
  var box = rc
  var calc = rc
  let altTexto = DrawTextW(dc, cast[LPWSTR](w[0].addr), -1, calc.addr, flags or DT_CALCRECT)
  let altDisp = rc.bottom - rc.top
  if altTexto < altDisp:
    box.top = rc.top + (altDisp - altTexto) div 2
  discard DrawTextW(dc, cast[LPWSTR](w[0].addr), -1, box.addr, flags)
  if hfAnt != 0: discard SelectObject(dc, hfAnt)
  if hf != 0: discard DeleteObject(hf)

proc drawTextBar(dc: HDC, texto: string, rc: RECT, bgCor, fgCor: COLORREF, tam: int, negrito = false) =
  fillArea(dc, rc, bgCor)
  if texto.len == 0: return
  let hf = readableFont(tam, negrito = negrito)
  let hfAnt = if hf != 0: SelectObject(dc, hf) else: 0
  discard SetTextColor(dc, fgCor)
  discard SetBkMode(dc, GDI_TRANSPARENT)
  var rTxt = RECT(left: rc.left + 12, top: rc.top + 6, right: rc.right - 12, bottom: rc.bottom - 6)
  var w = utf8ToWchar(texto)
  discard DrawTextW(dc, cast[LPWSTR](w[0].addr), -1, rTxt.addr, DT_LEFT or DT_WORDBREAK or DT_NOPREFIX or DT_END_ELLIPSIS)
  if hfAnt != 0: discard SelectObject(dc, hfAnt)
  if hf != 0: discard DeleteObject(hf)

proc headerText(): string =
  currentItem.contato & " (" & $currentItem.indice & "/" & $currentItem.total & ")" &
    (if currentItem.horario.len > 0: " • " & currentItem.horario else: "")

proc heartColor(bgCor: COLORREF): COLORREF =
  let r = int(bgCor and 0xFF)
  let g = int((bgCor shr 8) and 0xFF)
  let b = int((bgCor shr 16) and 0xFF)
  let lum = (r * 299 + g * 587 + b * 114) div 1000
  if lum > 150: COLORREF(0x002828C6) else: COLORREF(0x005252FF)

proc drawHeader(dc: HDC, larg: int, bgCor, fgCor: COLORREF, altCab = 34) =
  # In the corner of my Status: the heart and the total, only when there are likes.
  let curtTxt = if currentItem.fromMe and currentItem.curtidasCount > 0: "❤️ " & $currentItem.curtidasCount else: ""
  let wCurt = if curtTxt.len > 0: 112 else: 0
  drawTextBar(dc, headerText(),
    RECT(left: 0, top: 0, right: max(40, larg - wCurt).int32, bottom: altCab.int32),
    bgCor, fgCor, 14, true)
  if curtTxt.len > 0:
    let rcCurt = RECT(left: max(40, larg - wCurt).int32, top: 0, right: larg.int32, bottom: altCab.int32)
    fillArea(dc, rcCurt, bgCor)
    let hf = readableFont(14, negrito = true)
    let hfAnt = if hf != 0: SelectObject(dc, hf) else: 0
    discard SetTextColor(dc, heartColor(bgCor))
    discard SetBkMode(dc, GDI_TRANSPARENT)
    var rTxt = RECT(left: rcCurt.left + 4, top: rcCurt.top + 6, right: rcCurt.right - 12, bottom: rcCurt.bottom - 6)
    var w = utf8ToWchar(curtTxt)
    discard DrawTextW(dc, cast[LPWSTR](w[0].addr), -1, rTxt.addr, DT_RIGHT or DT_SINGLELINE or DT_VCENTER or DT_NOPREFIX)
    if hfAnt != 0: discard SelectObject(dc, hfAnt)
    if hf != 0: discard DeleteObject(hf)

proc paintTextStatus(memDc: HDC, rc: RECT, larg, alt: int) =
  let bg = toColorRef(currentItem.corFundo, COLORREF(DEFAULT_TEXT_BACKGROUND))
  let fg =
    if currentItem.corTexto != 0: toColorRef(currentItem.corTexto, contrastColor(bg))
    else: contrastColor(bg)
  fillArea(memDc, rc, bg)

  drawHeader(memDc, larg, bg, fg, 34)

  let txt = textoSeguroExibicao(currentItem.texto)
  let tam = if txt.len > 180: 20 elif txt.len > 80: 24 else: 28
  let curtido = not currentItem.fromMe and isHeart(currentItem.reacaoMinha)
  let altRodReac = if curtido: 30 else: 0
  var rMsg = RECT(left: 28, top: 44, right: max(60, larg - 28).int32, bottom: max(90, alt - 24 - altRodReac).int32)
  drawCenteredText(memDc, (if txt.len > 0: txt else: t("(Status sem texto)", "(Status with no text)", "(Estado sin texto)")), rMsg, fg, tam,
    DT_CENTER or DT_WORDBREAK or DT_NOPREFIX)
  if altRodReac > 0:
    drawTextBar(memDc, t("❤️ Curtido", "❤️ Liked", "❤️ Te gustó"),
      RECT(left: 0, top: (alt - altRodReac).int32, right: larg.int32, bottom: alt.int32),
      bg, heartColor(bg), 14, true)

proc paintPicture(memDc: HDC, rc: RECT, larg, alt: int) =
  let bgEscuro = COLORREF(0x00121212)
  fillArea(memDc, rc, bgEscuro)

  let legenda = textoSeguroExibicao(currentItem.texto)
  let curtidoImg = not currentItem.fromMe and isHeart(currentItem.reacaoMinha)
  let rodReac = if curtidoImg: t("❤️ Curtido", "❤️ Liked", "❤️ Te gustó") else: ""
  let rodapeImg =
    if legenda.len > 0 and rodReac.len > 0: legenda & "  |  " & rodReac
    elif legenda.len > 0: legenda
    else: rodReac
  let altLeg = if rodapeImg.len > 0: 56 else: 0
  let altCab = 34
  if pictureBitmap != 0:
    var bm: BITMAP
    discard GetObjectW(pictureBitmap, sizeof(BITMAP).int32, bm.addr)
    let iw = max(1, bm.bmWidth.int)
    let ih = max(1, bm.bmHeight.int)
    let areaW = max(1, larg - 16)
    let areaH = max(1, alt - altCab - altLeg - 16)
    let esc = min(float(areaW) / float(iw), float(areaH) / float(ih))
    let dw = max(1, int(float(iw) * esc))
    let dh = max(1, int(float(ih) * esc))
    let dx = (larg - dw) div 2
    let dy = altCab + 8 + (areaH - dh) div 2
    let imgDc = CreateCompatibleDC(memDc)
    let antImg = SelectObject(imgDc, pictureBitmap)
    discard SetStretchBltMode(memDc, GDI_HALFTONE)
    discard SetBrushOrgEx(memDc, 0, 0, nil)
    discard StretchBlt(memDc, dx.int32, dy.int32, dw.int32, dh.int32, imgDc, 0, 0, bm.bmWidth, bm.bmHeight, SRCCOPY)
    discard SelectObject(imgDc, antImg)
    discard DeleteDC(imgDc)

  drawHeader(memDc, larg, COLORREF(0x001E2025), COLORREF(0x00FFFFFF), altCab)
  if rodapeImg.len > 0:
    let corRod = if curtidoImg and legenda.len == 0: COLORREF(0x005252FF) else: COLORREF(0x00F5F5F5)
    drawTextBar(memDc, rodapeImg, RECT(left: 0, top: (alt - altLeg).int32, right: larg.int32, bottom: alt.int32),
      COLORREF(0x001E2025), corRod, 15, curtidoImg and legenda.len == 0)

proc paintMessage(memDc: HDC, rc: RECT, larg, alt: int) =
  fillArea(memDc, rc, COLORREF(0x00181A1F))
  if currentMode in {mcsCarregando, mcsAudio, mcsVideo}:
    drawHeader(memDc, larg, COLORREF(0x001E2025), COLORREF(0x00FFFFFF), 34)
  let reacLin = if not currentItem.fromMe and isHeart(currentItem.reacaoMinha):
                  "\r\n\r\n" & t("❤️ Curtido", "❤️ Liked", "❤️ Te gustó") else: ""
  let corpo =
    case currentMode
    of mcsCarregando: currentItem.contato & "\r\n\r\n" & t("Carregando ", "Loading ", "Cargando ") & rotuloTipoStatus(currentItem.tipo) & "..."
    of mcsAudio:
      currentItem.contato & " (" & $currentItem.indice & "/" & $currentItem.total & ")\r\n" &
      rotuloTipoStatus(currentItem.tipo) &
      (let msg = textoSeguroExibicao(currentItem.texto); if msg.len > 0: "\r\n\r\n" & msg else: "") & reacLin
    of mcsErro: errorText
    else: t("Reproduzindo vídeo...", "Playing video...", "Reproduciendo video...") & reacLin
  var rBox = RECT(left: 24, top: 44, right: max(60, larg - 24).int32, bottom: max(70, alt - 24).int32)
  let corTxt = if currentMode == mcsErro: COLORREF(0x0080B0FF) else: COLORREF(0x00FFFFFF)
  drawCenteredText(memDc, corpo, rBox, corTxt, 18, DT_CENTER or DT_WORDBREAK or DT_NOPREFIX)

proc paintSummary(memDc: HDC, rc: RECT, larg, alt: int) =
  fillArea(memDc, rc, COLORREF(0x00FFFFFF))
  let rTxt = RECT(left: 14, top: 12, right: max(40, larg - 14).int32, bottom: max(40, alt - 12).int32)
  let hf = readableFont(15, false)
  let hfAnt = if hf != 0: SelectObject(memDc, hf) else: 0
  discard SetTextColor(memDc, COLORREF(0x00111111))
  discard SetBkMode(memDc, GDI_TRANSPARENT)
  var box = rTxt
  var w = utf8ToWchar(if summaryText.len > 0: summaryText else: t("Selecione um contato na lista.", "Select a contact in the list.", "Selecciona un contacto en la lista."))
  discard DrawTextW(memDc, cast[LPWSTR](w[0].addr), -1, box.addr, DT_LEFT or DT_WORDBREAK or DT_NOPREFIX)
  if hfAnt != 0: discard SelectObject(memDc, hfAnt)
  if hf != 0: discard DeleteObject(hf)

proc paintCanvas*(hwnd: HWND) =
  var ps: PAINTSTRUCT
  let dcTela = BeginPaint(hwnd, ps.addr)
  defer: discard EndPaint(hwnd, ps.addr)

  var rc: RECT
  discard GetClientRect(hwnd, rc.addr)
  let larg = max(1, rc.right.int)
  let alt = max(1, rc.bottom.int)

  # Drawn off screen first, so it does not flicker
  let memDc = CreateCompatibleDC(dcTela)
  let memBmp = CreateCompatibleBitmap(dcTela, larg.int32, alt.int32)
  let bmpAnt = SelectObject(memDc, memBmp)
  defer:
    discard BitBlt(dcTela, 0, 0, larg.int32, alt.int32, memDc, 0, 0, SRCCOPY)
    discard SelectObject(memDc, bmpAnt)
    discard DeleteObject(memBmp)
    discard DeleteDC(memDc)

  case currentMode
  of mcsTexto: paintTextStatus(memDc, rc, larg, alt)
  of mcsImagem: paintPicture(memDc, rc, larg, alt)
  of mcsCarregando, mcsAudio, mcsErro, mcsVideo: paintMessage(memDc, rc, larg, alt)
  of mcsResumo, mcsVazio: paintSummary(memDc, rc, larg, alt)
