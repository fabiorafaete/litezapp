## Clicks and notifications (WM_COMMAND) of the controls of the chat screen.

import winim/lean
import accessibility, winutil, wppapi, message_tools, attachments, i18n
import message_buttons, composer_preview, chat_header, chat_layout, chat_list_menu, chat_list_open, chat_options, chat_search, chat_tabs,
  chat_windows, contact_info, group_creation, link_video_player, media_playback, mention_picker, mention_state,
  message_actions, message_composer, message_menu, message_popup, message_rows, open_chat_state, pc_audio_recording, pinned_messages,
  message_typing, question_dialog, voice_playback, voice_recording

proc askToDisconnect*() =
  ## Main menu item: asks and, if confirmed, disconnects this device.
  if askQuestion(hwndChatParent,
      t("Desconectar deste dispositivo", "Disconnect this device", "Desconectar este dispositivo"),
      t("Deseja desconectar este dispositivo do WhatsApp?",
        "Do you want to disconnect this device from WhatsApp?",
        "¿Quieres desconectar este dispositivo de WhatsApp?"),
      t("Atenção: as conversas e as mídias baixadas pelo LiteZapp serão apagadas deste computador. " &
        "No celular, nada é apagado.\n\n" &
        "Para usar o LiteZapp de novo, será preciso conectar outra vez, por número de telefone ou QR Code.",
        "Warning: the chats and the media downloaded by LiteZapp will be deleted from this computer. " &
        "Nothing is deleted from your phone.\n\n" &
        "To use LiteZapp again, you will need to connect once more, with a phone number or QR code.",
        "Atención: los chats y los archivos descargados por LiteZapp se eliminarán de este equipo. " &
        "En el teléfono no se elimina nada.\n\n" &
        "Para volver a usar LiteZapp, tendrás que conectarte otra vez, con número de teléfono o código QR."),
      t("Desconectar", "Disconnect", "Desconectar"), t("Cancelar", "Cancel", "Cancelar")):
    enviarComando(CMD_SAIR)

proc handleChatCommand*(id, code: int): bool =
  if id == ID_EDIT_SEARCH:
    if code == EDIT_CHANGED: onSearchTyped()
    return true
  if id == ID_EDIT_MESSAGE:
    if code == EDIT_CHANGED: onMessageTyped()
    return true
  if id == ID_LIST_MENTIONS:
    if code == LBN_DBLCLK:
      let idx = SendMessageW(hwndMentionList, LB_GETCURSEL, 0, 0).int
      if idx >= 0 and idx < mentionCandidates.len:
        mentionIndex = idx
        confirmSelectedMention(false)
      discard SetFocus(hwndEditMessage)
      return true
    if code == LBN_SELCHANGE:
      let idx = SendMessageW(hwndMentionList, LB_GETCURSEL, 0, 0).int
      if idx >= 0 and idx < mentionCandidates.len:
        mentionIndex = idx
        falar(mentionCandidates[idx].nomeExibicao & ", " & $(idx + 1) & t(" de ", " of ", " de ") & $mentionCandidates.len)
      discard SetFocus(hwndEditMessage)
      return true
    return false
  if id >= ID_REMOVER_BASE and id < ID_REMOVER_BASE + MAX_FILA:
    let index = id - ID_REMOVER_BASE
    if index >= 0 and index < fila.len:
      let nomeRemovido = fila[index].nome
      removerAnexo(index)
      reconstruirControles(hwndChatParent, hChatFont, messagePanelOpen)
      syncSendButton()
      if fila.len > 0 and ctlRemover.len > 0:
        discard SetFocus(ctlRemover[min(index, min(fila.len, ctlRemover.len) - 1)])
      else: discard SetFocus(hwndEditMessage)
      falar(t("Removido ", "Removed ", "Quitado ") & nomeRemovido & ". " &
        (if fila.len == 0: t("Fila vazia.", "Queue empty.", "Cola vacía.") else: $fila.len & t(" na fila.", " in the queue.", " en la cola.")))
    return true

  if id == ID_LIST_LINKS:
    if code == LBN_DBLCLK: openSelectedLink()
    elif code == LBN_SELCHANGE and not leitorDeTelaAtivo(): falar(selectedLink())
    return true
  if code == LBN_DBLCLK and id == ID_LIST_PINNED:
    goToSelectedPinned()
    return true
  if code == LBN_SELCHANGE and id == ID_LIST_PINNED:
    if not leitorDeTelaAtivo():
      let idx = SendMessageW(hwndPinnedList, LB_GETCURSEL, 0, 0).int
      if idx >= 0: falar(listaTexto(hwndPinnedList, idx))
    return true
  if code == LBN_DBLCLK and id == ID_LIST_COMMUNITY:
    openCommunityGroup()
    return true
  if code == LBN_SELCHANGE and id == ID_LIST_COMMUNITY:
    if not leitorDeTelaAtivo():
      let idx = SendMessageW(hwndCommunityList, LB_GETCURSEL, 0, 0).int
      if idx >= 0: falar(listaTexto(hwndCommunityList, idx))
    return true
  if code == LBN_DBLCLK and id == ID_LIST_CHATS:
    openSelectedChat()
    return true
  if code == LBN_DBLCLK and id == ID_LIST_MESSAGES:
    if activateVideo(): return true
    let idx = selectedMessageIndex()
    if idx >= 0 and idx < shownMessages.len and isMpvMedia(shownMessages[idx]):
      playMediaMessage(shownMessages[idx])
    elif idx >= 0 and idx < shownMessages.len and isPicture(shownMessages[idx]):
      viewMedia(shownMessages[idx])
    elif idx >= 0 and idx < shownMessages.len and not isPlayable(shownMessages[idx]) and
         linkCount(shownMessages[idx]) > 0:
      openMessageLink(shownMessages[idx])
    else:
      playSelectedMessage()
    return true
  if code == LBN_SELCHANGE and id == ID_LIST_CHATS:
    if not leitorDeTelaAtivo():
      let idx = SendMessageW(hwndChatList, LB_GETCURSEL, 0, 0).int
      if idx >= 0: falar(listaTexto(hwndChatList, idx))
    return true
  if code == LBN_KILLFOCUS and id == ID_LIST_MESSAGES:
    releaseHeldRows()
    return true
  if code == LBN_SELCHANGE and id == ID_LIST_MESSAGES:
    releaseHeldRows()
    refreshPlayButton()
    if not leitorDeTelaAtivo():
      let idx = SendMessageW(hwndMessageList, LB_GETCURSEL, 0, 0).int
      if idx >= 0: falar(listaTexto(hwndMessageList, idx))
    return true

  if id in ID_MESSAGE_BUTTON_BASE ..< ID_MESSAGE_BUTTON_BASE + BUTTON_ACTIONS.len:
    if code == BN_CLICKED: pressMessageButton(BUTTON_ACTIONS[id - ID_MESSAGE_BUTTON_BASE])
    return true

  case id
  of ID_BTN_LIST_OPTIONS:
    openListMenu()
    return true
  of ID_BTN_INFO:         # clique no nome, no alto da conversa
    openContactDetails()
    return true
  of ID_BTN_MORE_OPTIONS:   # clique no ⋮ do cabeçalho (o teclado é tratado em handleChatKey)
    openChatMoreOptions()
    return true
  of ID_BTN_CALL:         # clique no Ligar do cabeçalho
    openCallMenu()
    return true
  of ID_BTN_NEW_STATUS:
    openNewStatus()
    return true
  of ID_BTN_CREATE_LINK:
    openCreateLink()
    return true
  of ID_RAD_ALL, ID_RAD_UNREAD, ID_RAD_GROUPS, ID_RAD_COMMUNITIES:
    if code == BN_CLICKED: applyFilterSelection(anunciarSempre = false)
    return true
  of ID_BTN_PLAY:
    if voiceState == 2: playVoicePreview()
    else: playSelectedMessage()
    return true
  of ID_BTN_DISCARD:
    discardVoice()
    return true
  of ID_BTN_REMOVE_PREVIEW:
    removeLinkPreview()
    return true
  of ID_BTN_EMOJIS:
    openChatEmojiPicker()
    return true
  of ID_BTN_ATTACH:
    chooseAttachmentFromMenu()
    return true
  of ID_BTN_SEND:
    sendText()
    return true
  of ID_BTN_RECORD:
    toggleRecording()
    return true
  of ID_BTN_PC_AUDIO:
    openPcAudioMenu()
    return true
  else:
    return false
