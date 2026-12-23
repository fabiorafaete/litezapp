## The dots over the search field: the screen hides the digits, and the screen reader still reads them.
import std/unittest
import winim/lean
import search_mask, winutil

suite "dots over the search":
  let parent = CreateWindowW("STATIC", "", WS_POPUP, 0, 0, 300, 60, 0, 0, GetModuleHandleW(nil), nil)
  let field = CreateWindowW("EDIT", "", WS_CHILD or WS_VISIBLE or ES_AUTOHSCROLL, 0, 0, 200, 30, parent, 0,
                            GetModuleHandleW(nil), nil)

  proc cover(): HWND = GetWindow(field, GW_CHILD)
  proc shown(h: HWND): bool = (GetWindowLongPtrW(h, GWL_STYLE) and WS_VISIBLE.LONG_PTR) != 0

  test "a common search creates nothing":
    setWinText(field, "Ana")
    showSearchMask(field, false)
    check cover() == 0

  test "the dots cover the whole field, which keeps its text and is not a password field":
    setWinText(field, "4829")
    showSearchMask(field, true)
    check cover() != 0 and cover().shown
    check getWinText(cover()) == "●●●●"
    check getWinText(field) == "4829"
    check (GetWindowLongPtrW(field, GWL_STYLE) and ES_PASSWORD.LONG_PTR) == 0
    check SendMessageW(field, EM_GETPASSWORDCHAR, 0, 0) == 0

  test "they follow the size of the field, and leave when the text is not a PIN":
    discard MoveWindow(field, 0, 0, 280, 40, FALSE)
    var a, b: RECT
    discard GetClientRect(field, a.addr)
    discard GetClientRect(cover(), b.addr)
    check a.right == b.right and a.bottom == b.bottom
    showSearchMask(field, false)
    check not cover().shown
