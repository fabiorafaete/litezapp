## Ctrl+Backspace in the text fields: deletes the word before the caret. The keyboard hook of list_arrows.nim calls
## it, so it works in every field of every window, dialogs with their own loop included.
import winim/lean
import std/strutils

const
  SPACES = {0x20'u16, 0x09, 0xA0}
  BREAKS = {0x0D'u16, 0x0A}

func wordStart*(text: openArray[uint16], caret: int): int =
  ## Where the word before `caret` starts, in UTF-16 units. A word is everything up to a space, so a link, an emoji
  ## or a word with its punctuation goes at once, together with the spaces after it. At the start of a line, only the
  ## line break goes.
  result = clamp(caret, 0, text.len)
  if result > 0 and text[result - 1] in BREAKS:
    let lineFeed = text[result - 1] == 0x0A
    dec result
    if lineFeed and result > 0 and text[result - 1] == 0x0D: dec result
    return
  while result > 0 and text[result - 1] in SPACES: dec result
  while result > 0 and text[result - 1] notin SPACES + BREAKS: dec result

proc isEditableField(h: HWND): bool =
  var buf: array[32, WCHAR]
  if GetClassNameW(h, buf[0].addr, buf.len.int32) <= 0: return false
  if cmpIgnoreCase($cast[WideCString](buf[0].addr), "edit") != 0: return false
  IsWindowEnabled(h) != 0 and (GetWindowLongW(h, GWL_STYLE) and ES_READONLY) == 0

proc deleteWordBefore*(field: HWND): bool =
  ## False when `field` is not a text field that can be edited. Selected text is deleted instead of the word. In a
  ## password field everything before the caret goes: stopping at a space would tell where it is.
  if not isEditableField(field): return false
  var first, last: DWORD
  discard SendMessageW(field, EM_GETSEL, cast[WPARAM](first.addr), cast[LPARAM](last.addr))
  if first == last:
    if first == 0: return true
    let size = GetWindowTextLengthW(field)
    var text = newSeq[uint16](size + 1)
    let got = GetWindowTextW(field, cast[LPWSTR](text[0].addr), size + 1)
    let password = SendMessageW(field, EM_GETPASSWORDCHAR, 0, 0) != 0
    first = if password: 0.DWORD else: wordStart(text.toOpenArray(0, got - 1), last.int).DWORD
    discard SendMessageW(field, EM_SETSEL, first.WPARAM, last.LPARAM)
  var nothing = [0'u16]
  discard SendMessageW(field, EM_REPLACESEL, TRUE, cast[LPARAM](nothing[0].addr))   # TRUE: Ctrl+Z brings it back
  true

proc asksToDeleteWord*(m: MSG): bool =
  m.message == WM_KEYDOWN and m.wParam == VK_BACK and GetKeyState(VK_CONTROL) < 0 and
    GetKeyState(VK_SHIFT) >= 0 and GetKeyState(VK_MENU) >= 0
