## Dots over the search field while what is typed may be the PIN of the locked chats.
##
## Only the drawing changes. A real password field would make the screen reader say "star" instead of each digit, so the
## field stays a common one and a small window with the dots covers it. That window never takes the focus or the mouse.

import winim/lean
import std/[strutils, unicode]
import theme, winutil

var
  cover: HWND = 0
  originalProc: WNDPROC = nil

proc fitCover(field: HWND) =
  var rc: RECT
  discard GetClientRect(field, rc.addr)
  discard MoveWindow(cover, 0, 0, rc.right, rc.bottom, TRUE)

proc fieldProc(hwnd: HWND, msg: UINT, wParam: WPARAM, lParam: LPARAM): LRESULT {.stdcall.} =
  if msg == WM_CTLCOLORSTATIC:       # the cover asks for its colors: the ones of the field
    return cast[LRESULT](tratarCorControle(cast[HDC](wParam), true))
  result = CallWindowProcW(originalProc, hwnd, msg, wParam, lParam)
  if msg == WM_SIZE and cover != 0: fitCover(hwnd)

proc createCover(field: HWND) =
  # Without WS_CLIPCHILDREN the field would draw each new digit over the dots.
  discard SetWindowLongPtrW(field, GWL_STYLE, GetWindowLongPtrW(field, GWL_STYLE) or WS_CLIPCHILDREN.LONG_PTR)
  originalProc = cast[WNDPROC](SetWindowLongPtrW(field, GWLP_WNDPROC, cast[LONG_PTR](fieldProc)))
  cover = CreateWindowW("STATIC", "", WS_CHILD or SS_LEFT or SS_NOPREFIX or SS_CENTERIMAGE, 0, 0, 0, 0, field, 0,
                        GetModuleHandleW(nil), nil)

proc showSearchMask*(field: HWND, masked: bool) =
  ## Call at each change of the field.
  if field == 0 or (cover == 0 and not masked): return
  if cover == 0:
    createCover(field)
    if cover == 0: return
  if masked:
    setWinText(cover, "●".repeat(getWinText(field).runeLen))
    discard SendMessageW(cover, WM_SETFONT, SendMessageW(field, WM_GETFONT, 0, 0).WPARAM, 1)
    fitCover(field)
  discard ShowWindow(cover, if masked: SW_SHOWNA else: SW_HIDE)
