## Ctrl+Backspace: what is the last word, and what happens in a real text field of Windows.
import std/unittest
import winim/lean
import winutil, word_delete

proc left(text: string, caret = -1): string =
  ## What stays before the caret.
  let wide = utf8ToWchar(text)
  let size = wide.len - 1
  var units = newSeq[uint16](size)
  for i in 0 ..< size: units[i] = wide[i].uint16
  let start = wordStart(units, if caret < 0: size else: caret)
  if start == 0: "" else: wcharToUtf8(wide[0].unsafeAddr, start)

suite "the last word":
  test "goes with the spaces after it":
    check left("bom dia") == "bom "
    check left("bom dia  ") == "bom "
    check left("bom") == ""
    check left("") == ""
  test "accents, punctuation, links and emojis are part of it":
    check left("tudo ótimo!") == "tudo "
    check left("veja https://a.com/b?c=1") == "veja "
    check left("oi 👍🏽") == "oi "
    check left("oi 👨‍👩‍👧") == "oi "
  test "only what is before the caret counts":
    check left("bom dia", 5) == "bom "
    check left("bom dia", 0) == ""
  test "a line break goes alone":
    check left("um\r\ndois") == "um\r\n"
    check left("um\r\n") == "um"
    check left("um\r\n  ") == "um\r\n"

suite "text field":
  proc field(style: int, text: string): HWND =
    result = CreateWindowExW(0, "EDIT", "", (WS_POPUP or ES_AUTOHSCROLL or style).DWORD, 0, 0, 200, 60, 0, 0, 0, nil)
    setWinText(result, text)
    discard SendMessageW(result, EM_SETSEL, 30000, 30000)
  proc content(h: HWND): string =
    var b: array[200, WCHAR]
    wcharToUtf8(b[0].addr, GetWindowTextW(h, b[0].addr, 200))

  test "deletes word by word, and undo brings the text back":
    for style in [0, ES_MULTILINE]:
      let h = field(style, "olá meu amigo")
      check deleteWordBefore(h)
      check content(h) == "olá meu "
      discard SendMessageW(h, EM_UNDO, 0, 0)
      check content(h) == "olá meu amigo"
      for i in 1 .. 5: check deleteWordBefore(h)
      check content(h) == ""
      discard DestroyWindow(h)
  test "selected text goes instead of the word":
    let h = field(0, "olá meu amigo")
    discard SendMessageW(h, EM_SETSEL, 0, 4)
    check deleteWordBefore(h)
    check content(h) == "meu amigo"
    discard DestroyWindow(h)
  test "a password goes whole":
    let h = field(ES_PASSWORD, "um dois")
    check deleteWordBefore(h)
    check content(h) == ""
    discard DestroyWindow(h)
  test "read-only fields and other controls stay as they are":
    let h = field(ES_READONLY, "olá meu")
    check not deleteWordBefore(h)
    check content(h) == "olá meu"
    discard DestroyWindow(h)
    let b = CreateWindowExW(0, "BUTTON", "olá meu", WS_POPUP, 0, 0, 9, 9, 0, 0, 0, nil)
    check not deleteWordBefore(b)
    discard DestroyWindow(b)
