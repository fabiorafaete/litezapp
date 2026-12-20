## Keys of the open chat, outside the message list.

import winim/lean
import std/tables
import accessibility, wppapi, audio, message_tools, attachments, call_screen_window, i18n
import chat_access, chat_controls, chat_header, chat_layout, chat_list_open, chat_list_state, chat_list_view,
  chat_options, chat_tab_info, chat_windows, contact_info, key_press, media_state, mention_picker,
  mention_state, message_actions, message_composer, message_rows, open_chat_state, pc_audio_recording,
  typing_state, voice_playback, voice_recording

proc handleHeaderShortcuts*(key: KeyPress): KeyOutcome =
  ## Shortcuts of the open conversation header: Ctrl+I opens the contact or group details and, with the focus in the
  ## conversation panel, Alt+M opens "More options". Outside the panel (chat list, search), Alt+M still opens the
  ## "Menu" of the menu bar.
  if chatAbertoId.len > 0 and painelMsgAberto and not key.shift:
    if key.alt and not key.ctrl and key.wParam == ord('M').WPARAM and key.focus in controlesPainelMsg():
      if not key.repeated: abrirMaisOpcoesConversa(key.focus)
      return keyHandled
    if key.ctrl and not key.alt and key.wParam == ord('I').WPARAM:
      if not key.repeated: abrirDadosContato(key.focus)
      return keyHandled
  keyNotMine

proc handleCallMenuAltDown*(key: KeyPress): KeyOutcome =
  ## Alt+Down on the "Call" button opens its menu. It arrives as WM_SYSKEYDOWN, so handleHeaderControls never sees it.
  if key.focus == hwndBtnLigar and chatAbertoId.len > 0 and key.alt and key.wParam == VK_DOWN and
     not key.ctrl and not key.shift:
    if not key.repeated: abrirMenuLigar()
    return keyHandled
  keyNotMine

proc handleMentionSelector*(key: KeyPress): KeyOutcome =
  ## Incremental mention selector ("@"), with the focus kept in the message field.
  ## Shift+Tab or Ctrl+Tab only closes it: the key goes on to the next handlers.
  if mencoesAberto and (key.focus == hwndEditMsg or key.focus == hwndListMencoes) and not key.alt:
    if key.wParam == VK_DOWN and not key.ctrl and not key.shift:
      navegarSeletorMencoes(1)
      return keyHandled
    if key.wParam == VK_UP and not key.ctrl and not key.shift:
      navegarSeletorMencoes(-1)
      return keyHandled
    if key.wParam == VK_ESCAPE and not key.ctrl:
      fecharSeletorMencoes(true)
      discard SetFocus(hwndEditMsg)
      return keyHandled
    if key.wParam == VK_TAB:
      if not key.ctrl and not key.shift:
        if not key.repeated: confirmarMencaoSelecionada(false)
        discard SetFocus(hwndEditMsg)
        return keyHandled
      fecharSeletorMencoes(false)
    if key.wParam == VK_RETURN and not key.shift:
      if not key.repeated: confirmarMencaoSelecionada(key.ctrl)
      discard SetFocus(hwndEditMsg)
      return keyHandled
  keyNotMine

proc handleVoiceRecording*(key: KeyPress): KeyOutcome =
  ## Voice message: Ctrl+R starts / finishes and sends, Space pauses and resumes (Esc is in handleEscape).
  if key.focus == hwndBtnAudioPc and key.ctrl and key.shift and not key.alt and key.wParam == ord('R').WPARAM:
    if not key.repeated: abrirMenuAudioComputador()
    return keyHandled
  if key.ctrl and not key.alt and not key.shift and key.wParam == ord('R').WPARAM:
    if mencoesAberto: fecharSeletorMencoes(false)
    if chatAbertoId.len == 0:
      if not key.repeated: falar(t("Abra uma conversa primeiro.", "Open a chat first.", "Abre un chat primero."))
    elif not key.repeated:
      if not bloqueadoSomenteLeitura(): atalhoGravacao(key.focus)
    return keyHandled
  if chatAbertoId.len > 0 and estadoVoz == 1 and not key.ctrl and not key.alt and key.wParam == VK_SPACE:
    if not key.repeated: discard alternarPausaGravacao()
    return keyHandled
  keyNotMine

proc handleCallShortcuts*(key: KeyPress): KeyOutcome =
  ## Calls: Ctrl+L = voice, Ctrl+Shift+L = video; during a call Ctrl+D = microphone and Ctrl+E = camera (it comes
  ## before the Ctrl+E that forwards).
  if key.ctrl and not key.alt and key.wParam == ord('L').WPARAM:
    if not key.repeated: ligarDaConversa(key.shift)
    return keyHandled
  if key.ctrl and not key.alt and not key.shift and key.wParam == ord('D').WPARAM and chamadaAtiva():
    if not key.repeated: alternarMicrofoneLigacao()
    return keyHandled
  if key.ctrl and not key.alt and not key.shift and key.wParam == ord('E').WPARAM and chamadaAtiva():
    if not key.repeated: alternarCameraLigacao()
    return keyHandled
  keyNotMine

proc handleHeaderControls*(key: KeyPress): KeyOutcome =
  ## Buttons of the conversation header and the notice shown in place of the message field.
  # Contact name button: Enter or Space open the contact or group details. The arrows do nothing (otherwise
  # Windows uses them to jump to another control).
  if key.focus == hwndBtnDados and chatAbertoId.len > 0 and not key.ctrl and not key.alt and not key.shift:
    case key.wParam.int
    of VK_RETURN, VK_SPACE:
      if not key.repeated: abrirDadosContato()
      return keyHandled
    of VK_UP, VK_DOWN, VK_LEFT, VK_RIGHT: return keyHandled
    else: discard
  # "Only admins can send..." notice (in place of the field): Up goes back to the messages, as it does from the
  # message field; the other arrows do nothing (they do not jump to another control).
  if key.focus == hwndAvisoSoAdmin and not key.ctrl and not key.alt and not key.shift:
    if key.wParam == VK_UP:
      focarUltimaMensagem()
      return keyHandled
    if key.wParam in [VK_DOWN.WPARAM, VK_LEFT.WPARAM, VK_RIGHT.WPARAM]: return keyHandled
  # "More options" button: only Enter or Space open the menu. The arrows do nothing (otherwise Windows uses them
  # to jump to another control); only Tab / Shift+Tab leave it.
  if key.focus == hwndBtnMaisOpcoes and chatAbertoId.len > 0 and not key.ctrl and not key.alt and not key.shift:
    case key.wParam.int
    of VK_RETURN, VK_SPACE:
      if not key.repeated: abrirMaisOpcoesConversa()
      return keyHandled
    of VK_UP, VK_DOWN, VK_LEFT, VK_RIGHT: return keyHandled
    else: discard
  # "Call" button: Enter, Space or Down open the voice and video menu (Alt+Down: handleCallMenuAltDown).
  if key.focus == hwndBtnLigar and chatAbertoId.len > 0 and not key.ctrl and not key.shift:
    case key.wParam.int
    of VK_RETURN, VK_SPACE, VK_DOWN:
      if not key.repeated: abrirMenuLigar()
      return keyHandled
    of VK_UP, VK_LEFT, VK_RIGHT: return keyHandled
    else: discard
  keyNotMine

proc handlePasteInMessageField*(key: KeyPress): KeyOutcome =
  ## Ctrl+V or Shift+Insert: files and images become attachments; text goes on to the default paste.
  if key.focus == hwndEditMsg and not key.alt and
     ((key.ctrl and key.wParam == ord('V').WPARAM) or (key.shift and not key.ctrl and key.wParam == VK_INSERT)):
    if processarAreaDeTransferenciaNoCampo():
      return keyHandled
  keyNotMine

proc closeOpenChat() =
  ## Closes the open conversation, keeping the draft, and goes back to the list it came from.
  sairModoEnvio(false)
  fecharSeletorMencoes(false)
  guardarRascunho()
  mencoesAtivas.setLen(0)
  msgIdAguardandoDownload = ""
  pararReproducao()
  pararMidiaChat()
  atualizarBotaoReproduzir()
  enviarComando(CMD_FECHAR_CHAT)
  let fechada = chatAbertoId
  chatAbertoId = ""
  chatAbertoProprio = false
  naoLidasAoEntrar = 0
  limparFila()
  resetarHistorico()
  ultimoPayloadMsgs = ""
  mostrarPainelMsg(false)
  fixadasChat.setLen(0)
  atualizarFixadasUI()
  if voltarDaNovaConversa(fechada): return   # opened with Ctrl+N: go back to where it was
  discard SetFocus(hwndListConv)
  falar(if abaStatusAtiva(): t("Status.", "Status.", "Estados.") else: t("Conversas.", "Chats.", "Chats."))

proc handleEscape*(key: KeyPress): KeyOutcome =
  ## Esc undoes one thing at a time: recording, message selection, locked chats, transfer, reply or edit, open conversation.
  if key.wParam == VK_ESCAPE:
    if estadoVoz != 0:
      let estavaGravando = estadoVoz == 1
      descartarVoz(true, false)
      ajustarFocoVoz(key.focus)
      falar(if estavaGravando: t("Cancelado.", "Canceled.", "Cancelado.") else: t("Gravação descartada.", "Recording discarded.", "Grabación descartada."))
      return keyHandled
    if modoSel:
      alternarModoSel()
      return keyHandled
    if key.focus == hwndListConv and modoTrancadas:
      sairTrancadas()
      return keyHandled
    if key.focus == hwndListMsg and progMidia.len > 0:
      # Esc on the message being sent or downloaded cancels the transfer (the partial file is deleted).
      let idx = indiceMsgSelecionada()
      if idx >= 0 and idx < msgsAtuais.len and textoProgressoMsg(msgsAtuais[idx]).len > 0 and
         cancelarTransferenciaAtual():
        falar(t("Cancelando.", "Canceling.", "Cancelando."))
        return keyHandled
    if modoEnvio != meNormal:
      sairModoEnvio(true)
      discard SetFocus(hwndEditMsg)
      return keyHandled
    if chatAbertoId.len > 0 or key.focus != hwndListConv:
      closeOpenChat()
      return keyHandled
  keyNotMine

proc handleEmojiPickerShortcut*(key: KeyPress): KeyOutcome =
  ## Ctrl+Shift+E: emojis (does not conflict with the Ctrl+E that forwards).
  if key.ctrl and key.shift and not key.alt and key.wParam == ord('E').WPARAM:
    if not key.repeated: abrirSeletorEmojisConversa()
    return keyHandled
  keyNotMine

proc handleFocusComposer*(key: KeyPress): KeyOutcome =
  ## E, outside the text fields: goes to the message field.
  if chatAbertoId.len > 0 and key.wParam == ord('E').WPARAM and
     (key.focus == hwndListMsg or key.focus == hwndBtnDados or key.focus == hwndBtnMaisOpcoes or key.focus == hwndBtnLigar or key.focus == hwndBtnReprod or
      key.focus == hwndBtnEmojis or key.focus == hwndBtnAnexar or key.focus == hwndBtnEnviar or key.focus == hwndBtnGravar):
    if not key.ctrl and not key.alt:
      focarComposicao()
      return keyHandled
  keyNotMine

proc handleAttachmentDelete*(key: KeyPress): KeyOutcome =
  ## Delete on an attachment or on its Remove button: removes it from the queue.
  if key.wParam == VK_DELETE and not key.ctrl and not key.alt:
    for i in 0 ..< ctlItens.len:
      if key.focus == ctlItens[i] or key.focus == ctlRemover[i]:
        discard SendMessageW(hwndPai, WM_COMMAND, (ID_REMOVER_BASE + i).WPARAM, 0)
        return keyHandled
  keyNotMine

proc handleActivate*(key: KeyPress): KeyOutcome =
  ## Enter or Space outside the message list: opens the chat, sends the text or presses the focused button.
  ## Shift+Enter in the message field is left to Windows (new line).
  if key.wParam == VK_RETURN or key.wParam == VK_SPACE:
    if key.focus == hwndListConv:
      if key.wParam == VK_RETURN:
        abrirConversaSelecionada()
        return keyHandled
    if key.focus == hwndEditMsg:
      if key.wParam == VK_RETURN:
        if (GetKeyState(VK_SHIFT) and 0x8000) != 0: return keyPassThrough
        enviarTexto()
        return keyHandled
    # Bar buttons and attachments work with both Enter and Space.
    for b in @[hwndBtnReprod, hwndBtnEmojis, hwndBtnAnexar, hwndBtnEnviar, hwndBtnGravar, hwndBtnAudioPc, hwndBtnDescartar] & ctlRemover:
      if key.focus == b:
        if not key.repeated:
          discard SendMessageW(key.focus, BM_CLICK, 0, 0)
        return keyHandled
  keyNotMine
