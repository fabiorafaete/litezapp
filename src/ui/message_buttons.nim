## What the focused message offers, between the messages and the message field: buttons to open, save and others.
## Which ones exist is decided in message_popup.messageButtons; what they do is in message_menu.

import winim/lean
import std/strutils
import accessibility, winutil, message_tools, message_popup, meta_ai_rules
import chat_windows, message_rows, open_chat_state

const MESSAGE_BUTTONS_HEIGHT* = 30

var contactsAreSaved*: proc (m: MsgUi): bool {.nimcall.} = nil   ## filled by message_menu, which is above

proc visibleMessageButtons*(): seq[HWND] =
  ## In the order of Tab.
  for h in messageButtonWindows:
    if IsWindowEnabled(h) != 0: result.add h

proc placeMessageButtons*(x, y, width: int) =
  let shown = visibleMessageButtons()
  var left = x
  for i, h in shown:
    let room = (x + width - left) div (shown.len - i)
    let each = min(room, 220)
    mover(h, left, y, each, MESSAGE_BUTTONS_HEIGHT)
    left += each

proc focusedMessage*(): MsgUi =
  ## With an empty id when the row is not a message.
  let i = selectedMessageIndex()
  if messagePanelOpen and i in 0 ..< shownMessages.len: result = shownMessages[i]

var area: tuple[x, y, width: int]

proc reserveMessageButtons*(x, y, width: int) =
  area = (x, y, width)
  placeMessageButtons(x, y, width)

proc showItem(h: HWND, wanted: bool): bool =
  ## Returns whether it changed. The focus never stays in an item that is gone.
  if wanted == (IsWindowEnabled(h) != 0): return false
  if not wanted and h == GetFocus(): discard SetFocus(if messagePanelOpen: hwndMessageList else: hwndChatList)
  discard EnableWindow(h, if wanted: TRUE else: FALSE)
  discard ShowWindow(h, if wanted: SW_SHOWNA else: SW_HIDE)
  true

proc refreshMessageButtons*() =
  ## Shows what the focused message offers.
  if messageButtonWindows.len == 0: return
  let m = focusedMessage()
  var actions: seq[AcaoMsg]
  if m.id.len > 0 or m.chave.len > 0:
    actions = messageButtons(m, isGroupId(openChatId), openChatId.endsWith("@newsletter"),
                             contactSaved = contactsAreSaved != nil and msgEhContato(m) and contactsAreSaved(m),
                             openMuse = shouldShowMuseButton(openChatId, m.texto, museAvailable))
  var changed = false
  for i, h in messageButtonWindows:
    let wanted = BUTTON_ACTIONS[i] in actions
    if wanted:
      let label = buttonLabel(BUTTON_ACTIONS[i], m)
      if getWinText(h) != label: setWinText(h, label)
    if showItem(h, wanted): changed = true
  if changed: placeMessageButtons(area.x, area.y, area.width)

proc setMuseAvailable*(available: bool) =
  if museAvailable == available: return
  museAvailable = available
  refreshMessageButtons()
