## Keys that are only stopped, so that Windows does not act on them.

import winim/lean
import winutil, mentions
import chat_layout, chat_windows, contact_info, key_press, mention_state, message_composer

proc swallowHandledChars*(msg: MSG, foco: HWND): KeyOutcome =
  ## Attachments pasted in the message field, and the characters of keys that the handlers below already take (the
  ## list must not receive them too).
  if foco == hwndEditMessage and msg.message == WM_PASTE:
    if pasteClipboardIntoField():
      return keyHandled

  if (foco == hwndMessageList or foco == hwndPinnedList or foco == hwndCommunityList or foco == hwndLinkList) and msg.message == WM_CHAR and (msg.wParam == VK_SPACE.WPARAM or msg.wParam == VK_RETURN.WPARAM):
    return keyHandled

  if foco == hwndMessageList and msg.message in [WM_CHAR.UINT, WM_SYSCHAR.UINT]:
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

  if (foco == hwndEditMessage or foco == hwndMentionList) and msg.message == WM_CHAR and mentionPickerOpen:
    if msg.wParam in [VK_RETURN.WPARAM, VK_TAB.WPARAM, VK_ESCAPE.WPARAM, 10.WPARAM, 13.WPARAM]:
      return keyHandled
  keyNotMine

proc closeMentionsWhenCaretLeaves*(msg: MSG, foco: HWND): KeyOutcome =
  ## Mention selector: closes it when the click or the arrow took the caret out of the "@" term.
  if foco == hwndEditMessage and mentionPickerOpen and
     (msg.message == WM_LBUTTONUP or (msg.message == WM_KEYUP and
      msg.wParam in [VK_LEFT.WPARAM, VK_RIGHT.WPARAM, VK_HOME.WPARAM, VK_END.WPARAM])):
    let texto = getWinText(hwndEditMessage)
    var selIni, selFim: DWORD
    discard SendMessageW(hwndEditMessage, EM_GETSEL, cast[WPARAM](selIni.addr), cast[LPARAM](selFim.addr))
    let curByte = utf16ParaByteUtf8(texto, selFim.int)
    var iniArroba = -1
    var termo = ""
    if not capturarTermoMencao(texto, curByte, iniArroba, termo) and
       not (chainedMention and curByte == mentionStartByte):
      closeMentionPicker(false)
    return keyPassThrough
  keyNotMine

proc swallowHeaderContextMenu*(msg: MSG, foco: HWND): KeyOutcome =
  ## The conversation header (name and More options) has no context menu: the Applications key (or Shift+F10, which
  ## the main loop already translates to it) and the right button are ignored.
  if isChatHeader(foco) or isChatHeader(msg.hwnd):
    let tecla = msg.message in [WM_KEYDOWN.UINT, WM_KEYUP.UINT, WM_SYSKEYDOWN.UINT, WM_SYSKEYUP.UINT]
    if (tecla and msg.wParam == VK_APPS) or
       (msg.hwnd == hwndBtnInfo and msg.message in [WM_RBUTTONDOWN.UINT, WM_RBUTTONUP.UINT, WM_CONTEXTMENU.UINT]):
      return keyHandled
  keyNotMine
