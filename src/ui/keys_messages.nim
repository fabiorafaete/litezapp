## Keys of the message list.

import winim/lean
import std/strutils
import accessibility, winutil, audio, message_tools, message_popup, call_screen_window, poll_dialog, i18n
import chat_access, chat_windows, group_creation, key_press, link_video_player, media_playback,
  message_actions, message_history, message_menu, message_rows, open_chat_state, pinned_messages, unread_row,
  voice_playback, voice_transcripts
from config import nil

proc handleMessageShortcuts*(key: KeyPress): KeyOutcome =
  ## Shortcuts of the selected message. Alt+letter arrives as WM_SYSKEYDOWN.
  # Alt+R: reply to the selected message.
  if key.focus == hwndMessageList and key.alt and not key.ctrl and not key.shift and key.wParam == ord('R').WPARAM:
    if not key.repeated:
      let ix = selectedMessageIndex()
      if openChatId.endsWith("@newsletter"):
        falar(t("Canal é só para ler.", "Channels are read-only.", "El canal es solo para leer."))
      elif ix < 0 or ix >= shownMessages.len:
        falar(t("Selecione uma mensagem para responder.", "Select a message to reply to.", "Selecciona un mensaje para responder."))
      elif ehApagada(shownMessages[ix]) or shownMessages[ix].id.len == 0 or blockedByReadOnly():
        falar(t("Não dá para responder esta mensagem.", "This message can't be replied to.", "No se puede responder este mensaje."))
      else: startReply(shownMessages[ix])
    return keyHandled

  # Alt+Shift+Q: go to the message the selected one replies to.
  if key.focus == hwndMessageList and key.alt and key.shift and not key.ctrl and key.wParam == ord('Q').WPARAM:
    if not key.repeated:
      let ix = selectedMessageIndex()
      if ix < 0 or ix >= shownMessages.len:
        falar(t("Selecione uma mensagem primeiro.", "Select a message first.", "Selecciona un mensaje primero."))
      else: goToRepliedMessage(shownMessages[ix])
    return keyHandled

  # Ctrl+C: copy the text of the focused message (or of the marked ones, if any).
  if key.focus == hwndMessageList and key.ctrl and not key.alt and not key.shift and key.wParam == ord('C').WPARAM:
    if not key.repeated:
      let ms = targetMessages()
      if ms.len > 0: discard copiarMsgs(hwndChatParent, ms)
      else: falar(t("Selecione uma mensagem para copiar.", "Select a message to copy.", "Selecciona un mensaje para copiar."))
    return keyHandled

  # Ctrl+Shift+R: reactions menu of the selected message.
  if key.focus == hwndMessageList and key.ctrl and key.shift and not key.alt and key.wParam == ord('R').WPARAM:
    if not key.repeated:
      var emojiEsc = ""
      let escolheu = escolherReacaoRapida(hwndChatParent, false, emojiEsc)
      discard SetFocus(hwndMessageList)
      if escolheu:
        reactToSelectedWith(emojiEsc)
    return keyHandled

  # Alt+E: edit the selected message (only your own text messages, within the time limit).
  if key.focus == hwndMessageList and key.alt and not key.ctrl and not key.shift and key.wParam == ord('E').WPARAM:
    if not key.repeated:
      let ix = selectedMessageIndex()
      if openChatId.endsWith("@newsletter"):
        falar(t("Não disponível em canais.", "Not available in channels.", "No disponible en canales."))
      elif ix < 0 or ix >= shownMessages.len:
        falar(t("Selecione uma mensagem para editar.", "Select a message to edit.", "Selecciona un mensaje para editar."))
      elif podeEditar(shownMessages[ix]): startEdit(shownMessages[ix])
      else: falar(t("Não dá para editar esta mensagem.", "This message can't be edited.", "No se puede editar este mensaje."))
    return keyHandled
  keyNotMine

proc handleArrowToPlayingAudio*(key: KeyPress): KeyOutcome =
  ## The next audio started by itself: the first arrow goes to it (the selection had not moved).
  if key.focus == hwndMessageList and not key.ctrl and not key.alt and not key.shift and
     (key.wParam == VK_UP or key.wParam == VK_DOWN) and goToPlayingAudio():
    return keyHandled
  keyNotMine

proc handleReadOnlyChannelKeys*(key: KeyPress): KeyOutcome =
  ## Channel open as a conversation: only read, copy, open links and react.
  if key.focus == hwndMessageList and openChatId.endsWith("@newsletter") and not key.alt and
     (key.wParam == VK_DELETE or (key.ctrl and key.wParam == ord('E').WPARAM and not chamadaAtiva()) or
      (key.ctrl and key.wParam == ord('T').WPARAM) or
      (not key.ctrl and key.wParam in [ord('R').WPARAM, ord('M').WPARAM, ord('E').WPARAM])):
    if not key.repeated:
      falar(t("Não disponível em canais.", "Not available in channels.", "No disponible en canales."))
    return keyHandled
  keyNotMine

proc handleDigitReactions*(key: KeyPress): KeyOutcome =
  ## 1 to 6 (also on the numeric keypad): quick reaction to the selected message.
  if key.focus == hwndMessageList and not key.ctrl and not key.alt and not key.shift:
    let k = key.wParam.int
    let dig =
      if k >= ord('1') and k <= ord('6'): k - ord('1')
      elif k >= VK_NUMPAD1 and k <= VK_NUMPAD6: k - VK_NUMPAD1
      else: -1
    if dig >= 0 and dig < REACOES_CHAT.len:
      if not key.repeated:
        reactToSelectedWith(REACOES_CHAT[dig])
      return keyHandled
  keyNotMine

proc handleMessageListActions*(key: KeyPress): KeyOutcome =
  ## Ctrl+E forwards, Ctrl+T transcribes, Ctrl+Space or M marks, R replies.
  if key.focus == hwndMessageList and not key.alt:
    if key.wParam == ord('E').WPARAM and key.ctrl and not key.shift:
      if not key.repeated: forwardTargets()
      return keyHandled
    if key.wParam == ord('T').WPARAM and key.ctrl and not key.shift:
      if not key.repeated: transcribeSelectedMessage()
      return keyHandled
    if key.wParam == VK_SPACE and key.ctrl:
      if not key.repeated: markFocusedMessage()
      return keyHandled
    if (key.wParam == ord('M').WPARAM and not key.ctrl) or (key.wParam == VK_SPACE and modoSel):
      if not key.repeated: markFocusedMessage()
      return keyHandled
    if key.wParam == ord('R').WPARAM and not key.ctrl and not key.shift:
      if not key.repeated and not blockedByReadOnly():
        let idxR = selectedMessageIndex()
        if idxR >= 0 and idxR < shownMessages.len and not ehApagada(shownMessages[idxR]) and
           shownMessages[idxR].id.len > 0 and not shownMessages[idxR].id.startsWith("lzstreact_"):
          startReply(shownMessages[idxR])
        else:
          falar(t("Não é possível responder a esta mensagem.", "You can't reply to this message.", "No puedes responder a este mensaje."))
      return keyHandled
  keyNotMine

proc handleHistoryNavigation*(key: KeyPress): KeyOutcome =
  ## Ctrl+Home and Ctrl+End go to the oldest and newest message; Up and Page Up may load older messages.
  if key.focus == hwndMessageList and key.ctrl and not key.alt:
    if key.wParam == VK_HOME:
      goToOldest()
      return keyHandled
    if key.wParam == VK_END:
      goToNewest()
      return keyHandled
  if key.focus == hwndMessageList and (key.wParam == VK_UP or key.wParam == VK_PRIOR) and not key.ctrl and not key.alt:
    if loadOlderMessages(): return keyHandled
  keyNotMine

proc handlePinnedAndCommunityLists*(key: KeyPress): KeyOutcome =
  ## "Pinned messages" and "Community groups" lists.
  # "Pinned messages": Enter goes to the message, Delete unpins it.
  if key.focus == hwndPinnedList and openChatId.len > 0 and not key.alt and not key.ctrl and not key.shift:
    if key.wParam == VK_RETURN:
      if not key.repeated: goToSelectedPinned()
      return keyHandled
    if key.wParam == VK_DELETE:
      if not key.repeated: unpinSelectedPinned()
      return keyHandled

  # "Community groups": Enter opens the group or asks to join.
  if key.focus == hwndCommunityList and openChatId.len > 0 and not key.alt and not key.ctrl and not key.shift:
    if key.wParam == VK_RETURN:
      if not key.repeated: openCommunityGroup()
      return keyHandled
  keyNotMine

proc handleMessageMenuAndDelete*(key: KeyPress): KeyOutcome =
  ## Applications key opens the message menu; Delete deletes the selected or marked messages.
  if key.focus == hwndMessageList and key.wParam == VK_APPS:
    if not key.repeated: openMessageMenu()
    return keyHandled

  if key.focus == hwndMessageList and key.wParam == VK_DELETE and not key.ctrl and not key.shift and not key.alt:
    if not key.repeated: deleteTargets()
    return keyHandled
  keyNotMine

proc handleAudioPlaybackKeys*(key: KeyPress): KeyOutcome =
  ## Voice message playback: V changes the speed, Shift+arrows seek, T tells the position.
  if key.focus == hwndMessageList and key.wParam == ord('V').WPARAM and not key.ctrl and not key.alt:
    # V goes up and Shift+V goes down; saved for the next audios (except in the recording preview).
    let previa = tocando and msgIdTocandoAtual == "previa"
    if not tocando: velocidadeAtual = config.velocidadeAudio().float32
    falar(mudarVelocidade(if key.shift: -1 else: 1))
    if not previa: config.definirVelocidadeAudio(velocidadeAtual.float)
    return keyHandled

  if tocando and key.focus != hwndEditMessage and key.focus != hwndEditSearch and (key.wParam == VK_RIGHT or key.wParam == VK_LEFT) and
     (GetKeyState(VK_SHIFT) and 0x8000) != 0:
    let passo = if (GetKeyState(VK_CONTROL) and 0x8000) != 0: 30.0 else: 5.0
    seekCurrentAudio(if key.wParam == VK_RIGHT: passo else: -passo)
    return keyHandled

  if tocando and key.focus == hwndMessageList and key.wParam == ord('T').WPARAM:
    let t = textoPosicaoAudio()
    if t.len > 0: falar(t)
    return keyHandled
  keyNotMine

proc activateMessage*(key: KeyPress): KeyOutcome =
  ## Enter or Space on the message list: plays, opens or reads the selected message, by its type.
  if key.focus == hwndMessageList and (key.wParam == VK_RETURN or key.wParam == VK_SPACE):
    if not key.repeated:
      let idx = selectedMessageIndex()
      if not key.shift and activateVideo(): discard   # message with a link video; Shift+Enter still opens the link
      elif idx >= 0 and idx < shownMessages.len:
        if key.wParam == VK_RETURN and msgEhEnquete(shownMessages[idx]):
          abrirEnquete(shownMessages[idx].id, openChatId)
        elif isMpvMedia(shownMessages[idx]):
          playMediaMessage(shownMessages[idx])   # video and audio message; the preview stays in "View media"
        elif key.wParam == VK_RETURN and isPicture(shownMessages[idx]):
          viewMedia(shownMessages[idx])
        elif isPlayable(shownMessages[idx]):
          playSelectedMessage()
        elif key.wParam == VK_RETURN and linkCount(shownMessages[idx]) > 0:
          openMessageLink(shownMessages[idx], key.shift)   # Shift+Enter shows the warning even with "don't ask again"
        elif key.wParam == VK_RETURN and podeCopiar(shownMessages[idx]):
          readFullText(shownMessages[idx])
        else:
          falar(listaTexto(hwndMessageList, SendMessageW(hwndMessageList, LB_GETCURSEL, 0, 0).int))
      elif idx == UNREAD_ROW and messageOfRow.len > 0:
        falar(unreadText(unreadMarker.count))
    return keyHandled
  keyNotMine
