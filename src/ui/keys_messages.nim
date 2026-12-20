## Keys of the message list.

import winim/lean
import std/strutils
import accessibility, winutil, audio, message_tools, message_popup, call_screen_window, poll_dialog, i18n, shortcut_rules
import chat_access, chat_windows, group_creation, key_press, link_video_player, media_playback,
  message_actions, message_history, message_menu, message_rows, open_chat_state, pinned_messages, unread_row,
  voice_playback, voice_transcripts
from config import nil

proc handleMessageShortcuts*(key: KeyPress): KeyOutcome =
  ## Shortcuts of the selected message. Alt+letter arrives as WM_SYSKEYDOWN.
  if key.focus != hwndMessageList: return keyNotMine
  if key.asks(saMessageInfo):
    if not key.repeated:
      let ix = selectedMessageIndex()
      if ix in 0 ..< shownMessages.len and amDados in acoesDisponiveis(@[shownMessages[ix]], false):
        showMessage(shownMessages[ix])
      else: falar(t("Esta mensagem não tem dados para mostrar.", "This message has no info to show.",
                    "Este mensaje no tiene datos para mostrar."))
    return keyHandled
  if key.asks(saReply):
    if not key.repeated:
      let ix = selectedMessageIndex()
      if openChatId.endsWith("@newsletter"):
        falar(t("Canal é só para ler.", "Channels are read-only.", "El canal es solo para leer."))
      elif ix < 0 or ix >= shownMessages.len:
        falar(t("Selecione uma mensagem para responder.", "Select a message to reply to.", "Selecciona un mensaje para responder."))
      elif blockedByReadOnly(): discard
      elif ehApagada(shownMessages[ix]) or shownMessages[ix].id.len == 0 or shownMessages[ix].id.startsWith("lzstreact_"):
        falar(t("Não dá para responder esta mensagem.", "This message can't be replied to.", "No se puede responder este mensaje."))
      else: startReply(shownMessages[ix])
    return keyHandled

  if key.asks(saGoToReplied):
    if not key.repeated:
      let ix = selectedMessageIndex()
      if ix < 0 or ix >= shownMessages.len:
        falar(t("Selecione uma mensagem primeiro.", "Select a message first.", "Selecciona un mensaje primero."))
      else: goToRepliedMessage(shownMessages[ix])
    return keyHandled

  # Copies the text of the focused message (or of the marked ones, if any).
  if key.asks(saCopyMessage):
    if not key.repeated:
      let ms = targetMessages()
      if ms.len > 0: discard copiarMsgs(hwndChatParent, ms)
      else: falar(t("Selecione uma mensagem para copiar.", "Select a message to copy.", "Selecciona un mensaje para copiar."))
    return keyHandled

  if key.asks(saReactionMenu):
    if not key.repeated:
      var emojiEsc = ""
      let escolheu = escolherReacaoRapida(hwndChatParent, false, emojiEsc)
      discard SetFocus(hwndMessageList)
      if escolheu:
        reactToSelectedWith(emojiEsc)
    return keyHandled

  # Only your own text messages, within the time limit.
  if key.asks(saEditMessage):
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
  if key.focus == hwndMessageList and openChatId.endsWith("@newsletter") and
     not (chamadaAtiva() and key.asksAny({saMicrophone, saCamera})) and       # during a call they come first
     key.asksAny({saDeleteMessage, saForward, saTranscribe, saSaveMedia, saFocusField}):
    if not key.repeated:
      falar(t("Não disponível em canais.", "Not available in channels.", "No disponible en canales."))
    return keyHandled
  keyNotMine

proc handleQuickReactions*(key: KeyPress): KeyOutcome =
  ## A quick reaction to the selected message (1 to 6, if the person did not change them).
  if key.focus == hwndMessageList:
    for i in 0 .. REACOES_CHAT.high:
      if key.asks(REACTIONS[i]):
        if not key.repeated: reactToSelectedWith(REACOES_CHAT[i])
        return keyHandled
  keyNotMine

proc handleMessageListActions*(key: KeyPress): KeyOutcome =
  ## Forwards, transcribes, saves and marks.
  if key.focus == hwndMessageList:
    if key.asks(saForward):
      if not key.repeated: forwardTargets()
      return keyHandled
    if key.asks(saTranscribe):
      if not key.repeated: transcribeSelectedMessage()
      return keyHandled
    if key.asks(saSaveMedia):
      if not key.repeated: saveTargetMedia()
      return keyHandled
    if key.asks(saMark) or (key.wParam == VK_SPACE and key.activates and modoSel):
      if not key.repeated: markFocusedMessage()
      return keyHandled
    if key.asks(saMarkAll):
      if not key.repeated: markAllMessages()
      return keyHandled
    let target = key.rangeTarget(hwndMessageList)
    if target >= 0 and target != SendMessageW(hwndMessageList, LB_GETCURSEL, 0, 0).int:    # at the top, Up loads older ones
      extendMessageMarks(target)
      return keyHandled
  keyNotMine

proc handleHistoryNavigation*(key: KeyPress): KeyOutcome =
  ## Goes to the oldest and newest message; Up and Page Up may load older messages.
  if key.focus == hwndMessageList:
    if key.asks(saOldest):
      goToOldest()
      return keyHandled
    if key.asks(saNewest):
      goToNewest()
      return keyHandled
  if key.focus == hwndMessageList and (key.wParam == VK_UP or key.wParam == VK_PRIOR) and not key.ctrl and not key.alt:
    if loadOlderMessages(): return keyHandled
  keyNotMine

proc handlePinnedAndCommunityLists*(key: KeyPress): KeyOutcome =
  ## "Pinned messages" and "Community groups" lists.
  # "Pinned messages": Enter or Space goes to the message, Delete unpins it.
  if key.focus == hwndPinnedList and openChatId.len > 0 and not key.alt and not key.ctrl and not key.shift:
    if key.activates:
      if not key.repeated: goToSelectedPinned()
      return keyHandled
    if key.wParam == VK_DELETE:
      if not key.repeated: unpinSelectedPinned()
      return keyHandled

  # "Community groups": Enter or Space opens the group or asks to join.
  if key.focus == hwndCommunityList and openChatId.len > 0 and not key.alt and not key.ctrl and not key.shift:
    if key.activates:
      if not key.repeated: openCommunityGroup()
      return keyHandled
  keyNotMine

proc handleMessageMenuAndDelete*(key: KeyPress): KeyOutcome =
  ## Applications key opens the message menu; another command deletes the selected or marked messages.
  if key.focus == hwndMessageList and key.wParam == VK_APPS:
    if not key.repeated: openMessageMenu()
    return keyHandled

  if key.focus == hwndMessageList and key.asks(saDeleteMessage):
    if not key.repeated: deleteTargets()
    return keyHandled
  keyNotMine

proc handleAudioPlaybackKeys*(key: KeyPress): KeyOutcome =
  ## Voice message playback: speed, position and moving in it.
  if key.focus == hwndMessageList and (key.asks(saFaster) or key.asks(saSlower)):
    # Saved for the next audios (except in the recording preview).
    let previa = tocando and msgIdTocandoAtual == "previa"
    if not tocando: velocidadeAtual = config.velocidadeAudio().float32
    falar(mudarVelocidade(if key.asks(saSlower): -1 else: 1))
    if not previa: config.definirVelocidadeAudio(velocidadeAtual.float)
    return keyHandled

  if tocando and key.focus != hwndEditMessage and key.focus != hwndEditSearch:
    let seconds = secondsAsked(key)
    if seconds != 0:
      seekCurrentAudio(seconds)
      return keyHandled

  if tocando and key.focus == hwndMessageList and key.asks(saSayPosition):
    let t = textoPosicaoAudio()
    if t.len > 0: falar(t)
    return keyHandled
  keyNotMine

proc activateMessage*(key: KeyPress): KeyOutcome =
  ## Enter or Space on the message list: plays, opens or reads the selected message, by its type. While messages are
  ## being marked, Space marks (handleMessageListActions).
  if key.focus == hwndMessageList and key.activates:
    if not key.repeated:
      let idx = selectedMessageIndex()
      if not key.shift and activateVideo(): discard   # message with a link video; Shift+Enter still opens the link
      elif idx >= 0 and idx < shownMessages.len:
        if msgEhEnquete(shownMessages[idx]):
          abrirEnquete(shownMessages[idx].id, openChatId)
        elif isMpvMedia(shownMessages[idx]):
          playMediaMessage(shownMessages[idx])   # video and audio message; the preview stays in "View media"
        elif isPicture(shownMessages[idx]):
          viewMedia(shownMessages[idx])
        elif isPlayable(shownMessages[idx]):
          playSelectedMessage()
        elif linkCount(shownMessages[idx]) > 0:
          openMessageLink(shownMessages[idx], key.shift)   # Shift+Enter shows the warning even with "don't ask again"
        elif podeCopiar(shownMessages[idx]):
          showMessage(shownMessages[idx])
        else:
          falar(listaTexto(hwndMessageList, SendMessageW(hwndMessageList, LB_GETCURSEL, 0, 0).int))
      elif idx == UNREAD_ROW and messageOfRow.len > 0:
        falar(unreadText(unreadMarker.count))
    return keyHandled
  keyNotMine
