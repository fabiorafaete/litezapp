## Keys that act on a whole chat: leave, delete and clear. All of them ask before doing anything.

import winim/lean
from std/strutils import endsWith
import accessibility, attachments, chat_batches, chat_list, i18n, shortcut_rules, winutil
import chat_contact, chat_controls, chat_leaving, chat_list_menu, chat_list_state, chat_selection, chat_tab_info,
  chat_windows, contact_info, key_press, open_chat_state

proc handleLeaveKey*(key: KeyPress): KeyOutcome =
  ## Only where the person can leave. Anywhere else (a contact, a group already left) it says nothing and Alt+S goes on
  ## to the control or menu with that letter.
  if not key.asks(saLeave): return keyNotMine
  let info = chatInFocus(key.focus)
  if not canLeave(info): return keyNotMine
  if not key.repeated: leave(info)
  keyHandled

proc clearsOpenChat(focus: HWND): bool =
  ## Any point of the open chat, except where Shift+Delete has another use: the attachments and a field with text, where
  ## it cuts.
  openChatId.len > 0 and focus in messagePanelControls() and focus notin ctlItens and focus notin ctlRemover and
    (focus != hwndEditMessage or getWinText(hwndEditMessage).len == 0)

proc handleClearAndDeleteChat*(key: KeyPress): KeyOutcome =
  ## In the chat list: the marked chats or, without any, the selected one. In the open chat: clears it.
  let deleting = key.asks(saDeleteChat)
  let clearing = key.asks(saClearChat)
  if key.focus == hwndChatList and tabIndex() in [TAB_CHATS, TAB_ARCHIVED] and (deleting or clearing):
    if key.repeated: return keyHandled
    let i = selectedChatIndex()
    if chatMarks.len > 0: runMarkedAction(if deleting: caDelete else: caClear)
    elif i >= 0: askAndClear(chatInfoOf(i), deleting)
    else:
      falar(t("Selecione uma conversa primeiro.", "Select a chat first.", "Selecciona un chat primero."))
      return keyHandled
    discard SetFocus(hwndChatList)
    return keyHandled
  if clearing and clearsOpenChat(key.focus):
    if key.repeated: return keyHandled
    if openChatId.endsWith("@newsletter"):
      falar(t("Não disponível em canais.", "Not available in channels.", "No disponible en canales."))
      return keyHandled
    askAndClear(openChatSnapshot().info, deleting = false)
    discard SetFocus(focusToReturnTo(key.focus, hwndMessageList))
    return keyHandled
  keyNotMine
