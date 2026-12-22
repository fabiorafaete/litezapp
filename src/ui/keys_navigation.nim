## Keys of the tabs, the search field and the chat list, and the Tab order.

import winim/lean
import std/strutils
import accessibility, winutil, wppapi, attachments, status_data, status_sync, chat_list, calls_tab,
  call_log, whatsapp_link_dialog, i18n, shortcut_rules
import channels_tab, chat_access, chat_controls, chat_layout, chat_list_menu, chat_list_state, chat_list_view, chat_selection,
  chat_search, chat_tab_info, chat_tabs, chat_windows, community_groups_list, group_state, key_press, message_buttons, message_history, message_rows,
  open_chat_state, pinned_messages, voice_playback

proc handleTabSwitch*(key: KeyPress): KeyOutcome =
  ## Ctrl+Tab / Ctrl+Shift+Tab only in the tabs, the filters or the list. In the message field they do not switch tabs.
  if key.wParam == VK_TAB and key.ctrl and not key.alt and
     (key.focus == hwndTabs or key.focus == hwndChatList or isFilterButton(key.focus)):
    if not key.repeated:
      let n = TAB_TOTAL
      let prox = if key.shift: (tabIndex() + n - 1) mod n else: (tabIndex() + 1) mod n
      selectTabByIndex(prox, key.focus)
    return keyHandled
  keyNotMine

proc handleTabsDownArrow*(key: KeyPress): KeyOutcome =
  ## Tabs: Down goes to the next block (filters, tab button or list).
  if key.focus == hwndTabs and not key.ctrl and not key.alt and not key.shift and key.wParam == VK_DOWN:
    if onChatsTab() and IsWindowEnabled(hwndRadAll) != 0:
      focusCheckedFilter()
      if not leitorDeTelaAtivo(): falar(currentFilterName() & ".")
    elif tabActionButton() != 0:
      discard SetFocus(tabActionButton())
      speakTabActionButton()
    else:
      discard SetFocus(hwndChatList)
    return keyHandled
  keyNotMine

proc handleSearchField*(key: KeyPress): KeyOutcome =
  ## Search field: arrows, Enter and Esc.
  if key.focus == hwndEditSearch and not key.alt and not key.ctrl:
    if key.wParam == VK_DOWN:          # go straight down to the results
      if tabActionButton() != 0:
        discard SetFocus(tabActionButton())
        speakTabActionButton()
        return keyHandled
      if chatRowIds.len > 0 or statusGruposVisiveis.len > 0 or channelsTabActive():
        discard SetFocus(hwndChatList)
        if SendMessageW(hwndChatList, LB_GETCURSEL, 0, 0).int < 0:
          discard SendMessageW(hwndChatList, LB_SETCURSEL, 0, 0)
      else:
        falar(chatCountText())
      return keyHandled
    if key.wParam == VK_UP:
      return keyHandled                      # it is the top: do not let Windows jump to another control
    if key.wParam == VK_RETURN:
      startContentSearch(true)
      return keyHandled
    if key.wParam == VK_ESCAPE:
      if getWinText(hwndEditSearch).len > 0:
        setWinText(hwndEditSearch, "")
        falar(t("Pesquisa limpa.", "Search cleared.", "Búsqueda limpia."))
      else:
        discard SetFocus(hwndChatList)
      return keyHandled
  keyNotMine

proc handleListOptionsKey*(key: KeyPress): KeyOutcome =
  ## "More options" of the home screen, from any point outside the open chat (handleHeaderShortcuts comes first). The
  ## "Menu" of the menu bar, which has the same letter, still opens with Alt and then M.
  if not key.asks(saMoreOptions): return keyNotMine
  if not key.repeated: openListMenu(key.focus)
  keyHandled

proc createLinkKey(): WPARAM =
  ## Shortcut of the "Criar link de chamada" button (Calls tab).
  WPARAM(ord(t("K", "K", "C")[0]))

proc handleCreateLinkKey*(key: KeyPress): KeyOutcome =
  ## Alt+K (Alt+C in Spanish) on the Calls tab: create a call link, same as the button.
  if callsTabActive() and key.alt and not key.ctrl and not key.shift and key.wParam == createLinkKey():
    if not key.repeated: openCreateLink()
    return keyHandled
  keyNotMine

proc handleClearCallsKey*(key: KeyPress): KeyOutcome =
  ## Ctrl+Shift+Delete while the Calls tab is open, wherever the focus is: clears the whole call history, after asking.
  if callsTabActive() and key.asks(saClearCalls):
    if not key.repeated: clearCalls(hwndChatParent)
    return keyHandled
  keyNotMine

proc handleTabActionButton*(key: KeyPress): KeyOutcome =
  ## Tab button: New status (Status) or Create call link (Calls).
  if key.focus != 0 and key.focus == tabActionButton() and not key.ctrl and not key.alt and not key.shift:
    if key.wParam == VK_UP:
      discard SetFocus(hwndEditSearch)
      falar(currentSearchLabel() & ".")
      return keyHandled
    if key.wParam == VK_DOWN:
      discard SetFocus(hwndChatList)
      if SendMessageW(hwndChatList, LB_GETCOUNT, 0, 0).int > 0 and
         SendMessageW(hwndChatList, LB_GETCURSEL, 0, 0).int < 0:
        discard SendMessageW(hwndChatList, LB_SETCURSEL, 0, 0)
      return keyHandled
    if key.wParam == VK_RETURN or key.wParam == VK_SPACE:
      if not key.repeated:
        if key.focus == hwndBtnCreateLink: openCreateLink() else: openNewStatus()
      return keyHandled
  keyNotMine

proc handleChatMarks*(key: KeyPress): KeyOutcome =
  ## Marks chats in the list. While any is marked, Space marks too; Enter still opens the chat.
  if key.focus != hwndChatList: return keyNotMine
  if key.asks(saMarkChat) or (key.wParam == VK_SPACE and key.activates and chatMarks.len > 0):
    if not key.repeated: markFocusedChat()
    return keyHandled
  if key.asks(saMarkAll):
    if not key.repeated: markAllChats()
    return keyHandled
  let target = key.rangeTarget(hwndChatList)
  if target >= 0 and tabIndex() in [TAB_CHATS, TAB_ARCHIVED]:    # in the other tabs they only move
    extendChatMarks(target)
    return keyHandled
  if key.wParam == VK_ESCAPE and chatMarks.len > 0 and not key.ctrl and not key.alt and not key.shift:
    cancelChatMarks()
    return keyHandled
  keyNotMine

proc handleChatList*(key: KeyPress): KeyOutcome =
  ## Chat list and its options button (Enter, Space or Down); the Applications key opens the chat menu.
  if key.focus == hwndBtnListOptions and not key.ctrl and not key.alt and not key.shift and
     (key.wParam == VK_RETURN or key.wParam == VK_SPACE or key.wParam == VK_DOWN):
    if not key.repeated: openListMenu()
    return keyHandled
  if key.focus == hwndChatList and key.wParam == VK_APPS and not key.ctrl and not key.alt:
    if not key.repeated: openChatMenu()
    return keyHandled
  # Delete in the Calls tab: removes the call from the history (here, the phone and the linked devices).
  if key.focus == hwndChatList and key.asks(saDeleteCall) and callsTabActive():
    let linha = SendMessageW(hwndChatList, LB_GETCURSEL, 0, 0).int
    if not key.repeated and linha >= 0 and linha < chatRowIds.len: removeCall(hwndChatParent, chatRowIds[linha])
    return keyHandled
  # Copying on a call link in the Calls tab: copy the link (same as "Copy link" in the menu).
  if key.focus == hwndChatList and key.asks(saCopyMessage) and callsTabActive():
    let linha = SendMessageW(hwndChatList, LB_GETCURSEL, 0, 0).int
    var r: RegistroLigacao
    if linha >= 0 and linha < chatRowIds.len and findCall(chatRowIds[linha], r) and ehLink(r):
      if not key.repeated: copiarLink(hwndChatParent, r.link)
      return keyHandled
  # Up on the first row -> search (or the tab button). Holding the key stops at the top.
  if key.focus == hwndChatList and key.wParam == VK_UP and not key.ctrl and not key.alt and not key.shift and
     SendMessageW(hwndChatList, LB_GETCURSEL, 0, 0).int <= 0:
    if key.repeated: return keyHandled
    if tabActionButton() != 0:
      discard SetFocus(tabActionButton())
      speakTabActionButton()
    else:
      discard SetFocus(hwndEditSearch)
      falar(currentSearchLabel() & ".")
    return keyHandled
  keyNotMine

proc handleSearchAndTabNumbers*(key: KeyPress): KeyOutcome =
  ## Goes to the search field, or to the list of a tab.
  if key.asks(saSearch) and key.focus != hwndEditMessage:
    discard SetFocus(hwndEditSearch)
    falar(currentSearchLabel() & ".")
    return keyHandled

  for i, tab in TABS:
    if i < TAB_TOTAL and key.asks(tab):
      if not key.repeated: selectTabByIndex(i, key.focus, irParaLista = true)
      return keyHandled
  keyNotMine

proc goToList(list, focus: HWND, whenEmpty: string) =
  ## Puts the focus on `list`. If it is already there, nothing would be read: says the current row again.
  closeMentionPicker(false)
  let count = SendMessageW(list, LB_GETCOUNT, 0, 0).int
  if count > 0 and SendMessageW(list, LB_GETCURSEL, 0, 0).int < 0:
    discard SendMessageW(list, LB_SETCURSEL, 0, 0)
  discard SetFocus(list)
  if count <= 0: falar(whenEmpty)
  elif focus == list: falar(listaTexto(list, SendMessageW(list, LB_GETCURSEL, 0, 0).int))

proc goToNewestMessage(focus: HWND) =
  ## The selection moves before the focus, so that the screen reader reads the right message when it arrives.
  let last = SendMessageW(hwndMessageList, LB_GETCOUNT, 0, 0).int - 1
  if messageOfRow.len > 0:         # still loading: the first real entry is the next one
    historyVisited = true
    unreadOnEntry = 0
    if focus == hwndMessageList and SendMessageW(hwndMessageList, LB_GETCURSEL, 0, 0).int != last:
      goToNewest()                 # the list reads the row it moves to
      return
    selectRow(last)
    refreshPlayButton()
  goToList(hwndMessageList, focus, t("Nenhuma mensagem.", "No messages.", "Ningún mensaje."))

proc handleListShortcuts*(key: KeyPress): KeyOutcome =
  ## Goes to the list of the current tab, or to the newest message of the open chat.
  if key.asks(saGoToList):
    if not key.repeated: goToList(hwndChatList, key.focus, chatCountText())
    return keyHandled
  if key.asks(saGoToMessages):
    if key.repeated: return keyHandled
    if openChatId.len == 0 or not messagePanelOpen:
      falar(t("Abra uma conversa primeiro.", "Open a chat first.", "Abre un chat primero."))
    else:
      goToNewestMessage(key.focus)
    return keyHandled
  keyNotMine

proc conversationTabOrder*(): seq[HWND] =
  ## Every Tab stop of the open conversation, from the top to the attachments.
  result = @[hwndBtnMoreOptions, hwndBtnCall, hwndBtnInfo]
  if pinnedVisible(): result.add hwndPinnedList
  if communityNotices: result.add hwndCommunityList
  result.add hwndMessageList
  refreshMessageButtons()
  result.add visibleMessageButtons()
  if openChatId.endsWith("@newsletter"): return   # channels are read-only: nothing below the messages
  if isReadOnlyChat():
    result.add hwndAdminsOnlyNotice
    return
  result.add hwndEditMessage
  result.add barButtons()
  for i in 0 ..< min(ctlItens.len, ctlRemover.len):
    result.add ctlItens[i]
    result.add ctlRemover[i]

proc focusConversationControl(h: HWND) =
  ## The lists choose their row before they get the focus.
  if h == hwndPinnedList: focusPinnedList()
  elif h == hwndCommunityList: focusCommunityList()
  elif h == hwndMessageList: focusMessages()
  else: discard SetFocus(h)

proc handleTabOrder*(key: KeyPress): KeyOutcome =
  ## Tab and Shift+Tab inside the open conversation. They go around: after the last control comes the first.
  if key.wParam != VK_TAB or key.ctrl or key.alt: return keyNotMine
  let order = conversationTabOrder()
  if key.focus notin order: return keyNotMine
  # Shift+Tab from the message field goes straight to the history: the buttons of the message (Save, Transcribe...)
  # are reached with Tab from the history.
  let target = if key.shift and key.focus == hwndEditMessage and hwndMessageList in order: hwndMessageList
               else: nextTabStop(order, key.focus, backwards = key.shift)
  if target != key.focus:
    if key.shift: noteShiftFocusMove(target)
    focusConversationControl(target)
  keyHandled

proc handleRefresh*(key: KeyPress): KeyOutcome =
  ## Refreshes the list of the current tab.
  if key.asks(saRefresh):
    if hwndTabs != 0 and SendMessageW(hwndTabs, TABM_GET_SEL, 0, 0).int == TAB_STATUS:
      requestStatusList()
      falar(t("Atualizando status.", "Updating status.", "Actualizando estados."))
      return keyHandled
    if channelsTabActive():
      requestChannels(forcar = true)
      falar(t("Atualizando canais.", "Updating channels.", "Actualizando canales."))
      return keyHandled
    enviarComando(CMD_ATUALIZAR)
    falar(t("Atualizando conversas.", "Updating chats.", "Actualizando chats."))
    return keyHandled
  keyNotMine
