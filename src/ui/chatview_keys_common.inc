## Part of chatview.nim (included: same module, same variables, same order).
## Chat screen keyboard: shared types and the filters that run on every message, before the key handlers.

type
  KeyOutcome = enum
    ## What a handler decided. The three outcomes are different: do not turn them into a bool.
    keyNotMine      ## not for this handler: the next one is tried
    keyHandled      ## done: tratarTeclaChat returns true and Windows does not see the message
    keyPassThrough  ## stop looking: tratarTeclaChat returns false and the main loop goes on with the message

  KeyPress = object
    ## A key press and the modifiers read once, when it arrived.
    wParam: WPARAM
    focus: HWND
    ctrl, alt, shift: bool
    repeated: bool   ## automatic repetition (key held down)

proc swallowHandledChars(msg: MSG, foco: HWND): KeyOutcome =
  ## Attachments pasted in the message field, and the characters of keys that the handlers below already take (the
  ## list must not receive them too).
  if foco == hwndEditMsg and msg.message == WM_PASTE:
    if processarAreaDeTransferenciaNoCampo():
      return keyHandled

  if (foco == hwndListMsg or foco == hwndListFix or foco == hwndListCom) and msg.message == WM_CHAR and (msg.wParam == VK_SPACE.WPARAM or msg.wParam == VK_RETURN.WPARAM):
    return keyHandled

  if foco == hwndListMsg and msg.message in [WM_CHAR.UINT, WM_SYSCHAR.UINT]:
    let altChar = (GetKeyState(VK_MENU) and 0x8000) != 0
    let ctrlChar = (GetKeyState(VK_CONTROL) and 0x8000) != 0
    if altChar and not ctrlChar and (msg.wParam == ord('r').WPARAM or msg.wParam == ord('R').WPARAM):
      return keyHandled
    if altChar and not ctrlChar and (msg.wParam == ord('q').WPARAM or msg.wParam == ord('Q').WPARAM):
      return keyHandled
    if altChar and not ctrlChar and (msg.wParam == ord('e').WPARAM or msg.wParam == ord('E').WPARAM):
      return keyHandled
    if not altChar and not ctrlChar and msg.wParam in ord('1').WPARAM .. ord('6').WPARAM:
      return keyHandled
    if not altChar and not ctrlChar and (msg.wParam == ord('r').WPARAM or msg.wParam == ord('R').WPARAM):
      return keyHandled

  if (foco == hwndEditMsg or foco == hwndListMencoes) and msg.message == WM_CHAR and mencoesAberto:
    if msg.wParam in [VK_RETURN.WPARAM, VK_TAB.WPARAM, VK_ESCAPE.WPARAM, 10.WPARAM, 13.WPARAM]:
      return keyHandled
  keyNotMine

proc closeMentionsWhenCaretLeaves(msg: MSG, foco: HWND): KeyOutcome =
  ## Mention selector: closes it when the click or the arrow took the caret out of the "@" term.
  if foco == hwndEditMsg and mencoesAberto and
     (msg.message == WM_LBUTTONUP or (msg.message == WM_KEYUP and
      msg.wParam in [VK_LEFT.WPARAM, VK_RIGHT.WPARAM, VK_HOME.WPARAM, VK_END.WPARAM])):
    let texto = getWinText(hwndEditMsg)
    var selIni, selFim: DWORD
    discard SendMessageW(hwndEditMsg, EM_GETSEL, cast[WPARAM](selIni.addr), cast[LPARAM](selFim.addr))
    let curByte = utf16ParaByteUtf8(texto, selFim.int)
    var iniArroba = -1
    var termo = ""
    if not capturarTermoMencao(texto, curByte, iniArroba, termo) and
       not (mencaoEncadeada and curByte == mencaoInicioByte):
      fecharSeletorMencoes(false)
    return keyPassThrough
  keyNotMine

proc swallowHeaderContextMenu(msg: MSG, foco: HWND): KeyOutcome =
  ## The conversation header (name and More options) has no context menu: the Applications key (or Shift+F10, which
  ## the main loop already translates to it) and the right button are ignored.
  if ehCabecalhoConversa(foco) or ehCabecalhoConversa(msg.hwnd):
    let tecla = msg.message in [WM_KEYDOWN.UINT, WM_KEYUP.UINT, WM_SYSKEYDOWN.UINT, WM_SYSKEYUP.UINT]
    if (tecla and msg.wParam == VK_APPS) or
       (msg.hwnd == hwndBtnDados and msg.message in [WM_RBUTTONDOWN.UINT, WM_RBUTTONUP.UINT, WM_CONTEXTMENU.UINT]):
      return keyHandled
  keyNotMine
