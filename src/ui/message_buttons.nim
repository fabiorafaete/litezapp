## What the focused message offers, between the messages and the message field: the list of its links, and buttons to
## open, save, transcribe and others.
## Which ones exist is decided in message_popup.messageButtons; what they do is in message_menu.

import winim/lean
import std/strutils
import accessibility, winutil, message_tools, message_popup
import chat_windows, message_rows, open_chat_state

const MESSAGE_BUTTONS_HEIGHT* = 30

var contactsAreSaved*: proc (m: MsgUi): bool {.nimcall.} = nil   ## filled by message_menu, which is above

var links: seq[string]   ## one for each row of hwndLinkList

proc visibleMessageButtons*(): seq[HWND] =
  ## In the order of Tab, with the list of links first.
  for h in @[hwndLinkList] & messageButtonWindows:
    if IsWindowEnabled(h) != 0: result.add h

proc placeMessageButtons*(x, y, width: int) =
  let shown = visibleMessageButtons()
  var left = x
  for i, h in shown:
    let room = (x + width - left) div (shown.len - i)
    let each = if h == hwndLinkList: max(room, width div 2) else: min(room, 220)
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

proc fillLinks(m: MsgUi): bool =
  let current = messageLinks(m)
  if current != links:                      # the same ones keep the selected row
    links = current
    discard SendMessageW(hwndLinkList, LB_RESETCONTENT, 0, 0)
    for url in links: listaAdicionar(hwndLinkList, url)
    if links.len > 0: discard SendMessageW(hwndLinkList, LB_SETCURSEL, 0, 0)
  showItem(hwndLinkList, links.len > 0)

proc selectedLink*(): string =
  let i = SendMessageW(hwndLinkList, LB_GETCURSEL, 0, 0).int
  if i in 0 ..< links.len: result = links[i]

proc openSelectedLink*(askAlways = false) =
  let url = selectedLink()
  if url.len == 0: return
  discard abrirLinkComAviso(hwndChatParent, url, askAlways)
  if IsWindowEnabled(hwndLinkList) != 0: discard SetFocus(hwndLinkList)

proc refreshMessageButtons*() =
  ## Shows what the focused message offers.
  if messageButtonWindows.len == 0: return
  let m = focusedMessage()
  var actions: seq[AcaoMsg]
  if m.id.len > 0 or m.chave.len > 0:
    actions = messageButtons(m, isGroupId(openChatId), openChatId.endsWith("@newsletter"),
                             contactSaved = contactsAreSaved != nil and msgEhContato(m) and contactsAreSaved(m))
  var changed = fillLinks(m)
  for i, h in messageButtonWindows:
    let wanted = BUTTON_ACTIONS[i] in actions
    if wanted:
      let label = buttonLabel(BUTTON_ACTIONS[i], m)
      if getWinText(h) != label: setWinText(h, label)
    if showItem(h, wanted): changed = true
  if changed: placeMessageButtons(area.x, area.y, area.width)
