## Keys of the open chat, outside the message list.

import winim/lean
import accessibility, wppapi, audio, message_tools, attachments, call_screen_window, i18n, shortcut_rules
import chat_access, chat_controls, chat_header, chat_layout, chat_list_open, chat_list_state, chat_list_view,
  chat_options, chat_tab_info, chat_windows, contact_info, key_press, media_state, mention_picker,
  mention_state, message_actions, message_composer, message_rows, open_chat_state, pc_audio_recording,
  locked_chats, message_typing, voice_playback, voice_recording

proc handleHeaderShortcuts*(key: KeyPress): KeyOutcome =
  ## Shortcuts of the open conversation header: contact or group details and, with the focus in the conversation panel,
  ## "More options". Outside the panel (chat list, search), the same key is of handleListOptionsKey.
  if openChatId.len > 0 and messagePanelOpen:
    if key.asks(saMoreOptions) and key.focus in messagePanelControls():
      if not key.repeated: openChatMoreOptions(key.focus)
      return keyHandled
    if key.asks(saChatDetails):
      if not key.repeated: openContactDetails(key.focus)
      return keyHandled
  keyNotMine

proc handleCallMenuAltDown*(key: KeyPress): KeyOutcome =
  ## Alt+Down on the "Call" button opens its menu. It arrives as WM_SYSKEYDOWN, so handleHeaderControls never sees it.
  if key.focus == hwndBtnCall and openChatId.len > 0 and key.alt and key.wParam == VK_DOWN and
     not key.ctrl and not key.shift:
    if not key.repeated: openCallMenu()
    return keyHandled
  keyNotMine

proc handleMentionSelector*(key: KeyPress): KeyOutcome =
  ## Incremental mention selector ("@"), with the focus kept in the message field.
  ## Shift+Tab or Ctrl+Tab only closes it: the key goes on to the next handlers.
  if mentionPickerOpen and (key.focus == hwndEditMessage or key.focus == hwndMentionList) and not key.alt:
    if key.wParam == VK_DOWN and not key.ctrl and not key.shift:
      moveInMentionPicker(1)
      return keyHandled
    if key.wParam == VK_UP and not key.ctrl and not key.shift:
      moveInMentionPicker(-1)
      return keyHandled
    if key.wParam == VK_ESCAPE and not key.ctrl:
      closeMentionPicker(true)
      discard SetFocus(hwndEditMessage)
      return keyHandled
    if key.wParam == VK_TAB:
      if not key.ctrl and not key.shift:
        if not key.repeated: confirmSelectedMention(false)
        discard SetFocus(hwndEditMessage)
        return keyHandled
      closeMentionPicker(false)
    if key.wParam == VK_RETURN and not key.shift:
      if not key.repeated: confirmSelectedMention(key.ctrl)
      discard SetFocus(hwndEditMessage)
      return keyHandled
  keyNotMine

proc handleVoiceRecording*(key: KeyPress): KeyOutcome =
  ## Voice message: one command starts / finishes and sends, Space pauses and resumes (Esc is in handleEscape).
  if key.focus == hwndBtnPcAudio and key.asks(saComputerAudio):
    if not key.repeated: openPcAudioMenu()
    return keyHandled
  if key.asks(saRecordVoice):
    if mentionPickerOpen: closeMentionPicker(false)
    if openChatId.len == 0:
      if not key.repeated: falar(t("Abra uma conversa primeiro.", "Open a chat first.", "Abre un chat primero."))
    elif not key.repeated:
      if not blockedByReadOnly(): recordingShortcut(key.focus)
    return keyHandled
  if openChatId.len > 0 and voiceState == 1 and not key.ctrl and not key.alt and key.wParam == VK_SPACE:
    if not key.repeated: discard alternarPausaGravacao()
    return keyHandled
  keyNotMine

proc handleCallShortcuts*(key: KeyPress): KeyOutcome =
  ## Calls: voice and video; during a call, microphone and camera, which come before the shortcuts of the messages.
  if key.asks(saVoiceCall) or key.asks(saVideoCall):
    if not key.repeated: callFromChat(key.asks(saVideoCall))
    return keyHandled
  if key.asks(saMicrophone) and chamadaAtiva():
    if not key.repeated: alternarMicrofoneLigacao()
    return keyHandled
  if key.asks(saCamera) and chamadaAtiva():
    if not key.repeated: alternarCameraLigacao()
    return keyHandled
  keyNotMine

proc handleHeaderControls*(key: KeyPress): KeyOutcome =
  ## Buttons of the conversation header and the notice shown in place of the message field.
  # Contact name button: Enter or Space open the contact or group details. The arrows do nothing (otherwise
  # Windows uses them to jump to another control).
  if key.focus == hwndBtnInfo and openChatId.len > 0 and not key.ctrl and not key.alt and not key.shift:
    case key.wParam.int
    of VK_RETURN, VK_SPACE:
      if not key.repeated: openContactDetails()
      return keyHandled
    of VK_UP, VK_DOWN, VK_LEFT, VK_RIGHT: return keyHandled
    else: discard
  # "Only admins can send..." notice (in place of the field): Up goes back to the messages, as it does from the
  # message field; the other arrows do nothing (they do not jump to another control).
  if key.focus == hwndAdminsOnlyNotice and not key.ctrl and not key.alt and not key.shift:
    if key.wParam == VK_UP:
      focusLastMessage()
      return keyHandled
    if key.wParam in [VK_DOWN.WPARAM, VK_LEFT.WPARAM, VK_RIGHT.WPARAM]: return keyHandled
  # "More options" button: only Enter or Space open the menu. The arrows do nothing (otherwise Windows uses them
  # to jump to another control); only Tab / Shift+Tab leave it.
  if key.focus == hwndBtnMoreOptions and openChatId.len > 0 and not key.ctrl and not key.alt and not key.shift:
    case key.wParam.int
    of VK_RETURN, VK_SPACE:
      if not key.repeated: openChatMoreOptions()
      return keyHandled
    of VK_UP, VK_DOWN, VK_LEFT, VK_RIGHT: return keyHandled
    else: discard
  # "Call" button: Enter, Space or Down open the voice and video menu (Alt+Down: handleCallMenuAltDown).
  if key.focus == hwndBtnCall and openChatId.len > 0 and not key.ctrl and not key.shift:
    case key.wParam.int
    of VK_RETURN, VK_SPACE, VK_DOWN:
      if not key.repeated: openCallMenu()
      return keyHandled
    of VK_UP, VK_LEFT, VK_RIGHT: return keyHandled
    else: discard
  keyNotMine

proc handlePasteInMessageField*(key: KeyPress): KeyOutcome =
  ## Ctrl+V or Shift+Insert: files and images become attachments; text goes on to the default paste.
  if key.focus == hwndEditMessage and not key.alt and
     ((key.ctrl and key.wParam == ord('V').WPARAM) or (key.shift and not key.ctrl and key.wParam == VK_INSERT)):
    if pasteClipboardIntoField():
      return keyHandled
  keyNotMine

proc leaveOpenChat*(): string =
  ## Closes the open conversation, keeping the draft. Returns its id; the focus is up to the caller.
  leaveSendMode(false)
  closeMentionPicker(false)
  saveDraft()
  activeMentions.setLen(0)
  awaitingDownloadId = ""
  pararReproducao()
  stopChatMedia()
  refreshPlayButton()
  enviarComando(CMD_FECHAR_CHAT)
  result = openChatId
  openChatId = ""
  openChatIsOwn = false
  unreadOnEntry = 0
  limparFila()
  resetHistory()
  lastMessagesPayload = ""
  showMessagePanel(false)
  fixadasChat.setLen(0)
  refreshPinnedUi()

proc closeOpenChat() =
  ## Closes the open conversation and goes back to the list it came from.
  let fechada = leaveOpenChat()
  if not lockedMode: closeVault(focusList = false)   # a locked chat opened from somewhere else: nothing more to see
  if returnFromNewChat(fechada): return   # opened with Ctrl+N: go back to where it was
  discard SetFocus(hwndChatList)
  falar(currentTabName() & ".")

proc handleEscape*(key: KeyPress): KeyOutcome =
  ## Esc undoes one thing at a time: recording, message selection, locked chats, transfer, reply or edit, open conversation.
  if key.wParam == VK_ESCAPE:
    if voiceState != 0:
      let estavaGravando = voiceState == 1
      discardVoice(true, false)
      adjustVoiceFocus(key.focus)
      falar(if estavaGravando: t("Cancelado.", "Canceled.", "Cancelado.") else: t("Gravação descartada.", "Recording discarded.", "Grabación descartada."))
      return keyHandled
    if modoSel:
      toggleSelectionMode()
      return keyHandled
    if key.focus == hwndChatList and lockedMode:
      leaveLockedChats()
      return keyHandled
    if key.focus == hwndMessageList:
      # Esc on the message being sent or downloaded cancels the transfer (the partial file is deleted).
      let idx = selectedMessageIndex()
      if idx >= 0 and idx < shownMessages.len and cancelTransferOfMessage(shownMessages[idx]):
        falar(t("Cancelando.", "Canceling.", "Cancelando."))
        return keyHandled
    if modoEnvio != meNormal:
      leaveSendMode(true)
      discard SetFocus(hwndEditMessage)
      return keyHandled
    if openChatId.len > 0 or key.focus != hwndChatList:
      closeOpenChat()
      return keyHandled
  keyNotMine

proc handleEmojiPickerShortcut*(key: KeyPress): KeyOutcome =
  if key.asks(saEmojis):
    if not key.repeated: openChatEmojiPicker()
    return keyHandled
  keyNotMine

proc handleFocusComposer*(key: KeyPress): KeyOutcome =
  ## Outside the text fields: goes to the message field.
  if openChatId.len > 0 and key.asks(saFocusField) and
     (key.focus == hwndMessageList or key.focus == hwndBtnInfo or key.focus == hwndBtnMoreOptions or key.focus == hwndBtnCall or key.focus == hwndBtnPlay or key.focus == hwndBtnRemovePreview or
      key.focus == hwndBtnEmojis or key.focus == hwndBtnAttach or key.focus == hwndBtnSend or key.focus == hwndBtnRecord or
      key.focus in messageButtonWindows):
    focusComposer()
    return keyHandled
  keyNotMine

proc handleAttachmentDelete*(key: KeyPress): KeyOutcome =
  ## Delete on an attachment or on its Remove button: removes it from the queue.
  if key.wParam == VK_DELETE and not key.ctrl and not key.alt:
    for i in 0 ..< ctlItens.len:
      if key.focus == ctlItens[i] or key.focus == ctlRemover[i]:
        discard SendMessageW(hwndChatParent, WM_COMMAND, (ID_REMOVER_BASE + i).WPARAM, 0)
        return keyHandled
  keyNotMine

proc handleActivate*(key: KeyPress): KeyOutcome =
  ## Enter or Space outside the message list: opens the chat, sends the text or presses the focused button.
  ## Shift+Enter in the message field is left to Windows (new line).
  if key.wParam == VK_RETURN or key.wParam == VK_SPACE:
    if key.focus == hwndChatList and key.activates:
      if not key.repeated: openSelectedChat()
      return keyHandled
    if key.focus == hwndEditMessage:
      if key.wParam == VK_RETURN:
        if (GetKeyState(VK_SHIFT) and 0x8000) != 0: return keyPassThrough
        sendText()
        return keyHandled
    # Bar buttons and attachments work with both Enter and Space.
    for b in @[hwndBtnPlay, hwndBtnRemovePreview, hwndBtnEmojis, hwndBtnAttach, hwndBtnSend, hwndBtnRecord, hwndBtnPcAudio, hwndBtnDiscard] & ctlRemover & messageButtonWindows:
      if key.focus == b:
        if not key.repeated:
          discard SendMessageW(key.focus, BM_CLICK, 0, 0)
        return keyHandled
  keyNotMine
