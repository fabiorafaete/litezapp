## The chat screen: its texts in the current language, and what the Status screen asks from it.

import winim/lean
import std/strutils
import winutil, message_tools, mentions, status_host, chat_list, saved_contacts, create_call_link, i18n
import chat_access, chat_controls, chat_header, chat_layout, chat_list_state, chat_list_view, chat_tab_info,
  chat_tabs, chat_windows, link_video_player, media_state, message_rows, open_chat_state, voice_playback,
  voice_recording

proc applyChatTexts*() =
  ## Troca só o texto visível. Não recria janela, não mexe na ordem do Tab nem nos ids.
  if hwndTabs == 0: return
  let guias = tabNames()
  for i, nome in guias:
    var w = utf8ToWchar(nome)
    var item: TabItem
    item.mask = 0x0001
    item.pszText = cast[pointer](w[0].addr)
    discard SendMessageW(hwndTabs, 0x133F, i.WPARAM, cast[LPARAM](item.addr))
  let filtros = filterNames()
  # Teclas de acesso (Alt+letra): letras que não repetem entre os controles visíveis juntos, nem com a barra
  # de menus (M, C, J; em inglês M, S, H; em espanhol M, A, Y). Uma letra por controle em cada idioma.
  for (h, letras) in [
      (hwndBtnListOptions, t("O", "O", "O")), (hwndLblSearch, t("P", "C", "B")),
      (hwndRadAll, t("T", "A", "T")), (hwndRadUnread, t("N", "U", "N")), (hwndRadGroups, t("R", "G", "G")),
      (hwndRadCommunities, t("U", "E", "C")),
      (hwndBtnNewStatus, t("N", "W", "N")), (hwndBtnCreateLink, t("K", "K", "C")),
      (hwndChatHeader, t("S", "TA", "S")), (hwndBtnMoreOptions, t("A", "P", "P")), (hwndBtnCall, t("L", "L", "L")),
      (hwndLblPinned, t("F", "D", "F")), (hwndLblHistory, t("H", "Y", "H")), (hwndLblMessage, t("D", "I", "I")),
      (hwndBtnEmojis, t("I", "J", "J")), (hwndBtnAttach, t("X", "F", "D")), (hwndBtnSend, t("V", "N", "V")),
      (hwndBtnRecord, t("ZG", "VE", "ZD")), (hwndBtnPcAudio, t("G", "R", "U")),
      (hwndBtnPlay, t("Z", "B", "U")), (hwndBtnDiscard, t("E", "R", "E"))]:
    definirTecla(h, letras)
  if hwndFilterGroup != 0: setWinText(hwndFilterGroup, t("Filtros", "Filters", "Filtros"))
  if hwndRadAll != 0: setWinText(hwndRadAll, filtros[0])
  if hwndRadUnread != 0: setWinText(hwndRadUnread, filtros[1])
  if hwndRadGroups != 0: setWinText(hwndRadGroups, filtros[2])
  if hwndRadCommunities != 0: setWinText(hwndRadCommunities, filtros[3])
  if hwndBtnRemovePreview != 0: setWinText(hwndBtnRemovePreview, t("Remover prévia do link", "Remove link preview", "Quitar vista previa del enlace"))
  if hwndBtnNewStatus != 0: setWinText(hwndBtnNewStatus, t("Novo status", "New status", "Nuevo estado"))
  if hwndBtnCreateLink != 0: setWinText(hwndBtnCreateLink, ROTULO_CRIAR_LINK)
  if hwndChatHeader != 0: setWinText(hwndChatHeader, currentTabName())
  setSearchLabel(currentSearchLabel())
  if hwndBtnListOptions != 0: setWinText(hwndBtnListOptions, t("Mais opções", "More options", "Más opciones"))
  if openChatId.len > 0: refreshHeaderText()
  if hwndLblHistory != 0: setWinText(hwndLblHistory, historyLabel())
  if hwndAdminsOnlyNotice != 0: definirNomeAcessivel(hwndAdminsOnlyNotice, t("Aviso", "Notice", "Aviso"))
  if hwndLinkList != 0: definirNomeAcessivel(hwndLinkList, t("Links da mensagem", "Links in the message", "Enlaces del mensaje"))
  if hwndMentionList != 0: definirNomeAcessivel(hwndMentionList, t("Sugestões de menção", "Mention suggestions", "Sugerencias de mención"))
  if hwndLblPinned != 0: setWinText(hwndLblPinned, t("Mensagens fixadas", "Pinned messages", "Mensajes fijados"))
  if hwndLblCommunity != 0: setWinText(hwndLblCommunity, t("Grupos da comunidade", "Community groups", "Grupos de la comunidad"))
  if hwndBtnMoreOptions != 0: setWinText(hwndBtnMoreOptions, t("Mais opções", "More options", "Más opciones"))
  if hwndBtnCall != 0: setWinText(hwndBtnCall, t("Ligar", "Call", "Llamar"))
  if hwndLblMessage != 0:
    if modoEnvio == meEditar:
      setWinText(hwndLblMessage, t("Editando mensagem", "Editing message", "Editando mensaje"))
    elif modoEnvio == meResponder:
      let quem = if replyMeta.eu: t("você", "you", "tú") else: semNumeroOculto(replyMeta.autor)
      let trecho = replyMeta.texto.replace("\n", " ").strip()
      var n = min(40, trecho.len)
      while n > 0 and n < trecho.len and (ord(trecho[n]) and 0xC0) == 0x80: dec n
      let curto = if n >= trecho.len: trecho else: trecho[0 ..< n] & "..."
      setWinText(hwndLblMessage, t("Respondendo a ", "Replying to ", "Respondiendo a ") & escaparTecla(quem & ": " & curto))
    else:
      refreshMessageLabel()
  if hwndBtnEmojis != 0: setWinText(hwndBtnEmojis, t("Emojis", "Emojis", "Emojis"))
  if hwndBtnAttach != 0: setWinText(hwndBtnAttach, t("Anexar", "Attach file", "Adjuntar"))
  if hwndBtnSend != 0: setWinText(hwndBtnSend, t("Enviar", "Send", "Enviar"))
  if hwndBtnPcAudio != 0:
    setWinText(hwndBtnPcAudio, t("Gravar áudio do sistema", "Record system audio", "Grabar audio del sistema"))
    pcAudioButtonName(false)
  if hwndBtnDiscard != 0: setWinText(hwndBtnDiscard, t("Descartar", "Discard", "Descartar"))
  refreshVoiceBar()
  refreshPlayButton()
  refreshVideoButtons()

aoMudarIdioma(applyChatTexts)

# What the Status screen asks the chat screen for (status_host.nim).
chatScreen = ChatScreenHooks(
  mainWindow: proc (): HWND {.nimcall.} = hwndChatParent,
  font: proc (): HFONT {.nimcall.} = hChatFont,
  isOwnChat: isOwnChat,
  chatTitle: proc (chatId: string): string {.nimcall.} =
    let idx = chats.find(chatId)
    if idx >= 0: chats[idx].name else: "",
  savedName: proc (chatId: string): string {.nimcall.} = findName(savedNames, chatId),
  tabActive: statusTabActive,
  selectTab: proc () {.nimcall.} =
    if hwndTabs != 0: discard SendMessageW(hwndTabs, TABM_SET_SEL, TAB_STATUS.WPARAM, 0),
  refreshTab: renderStatuses,
  focusTabRow: proc (row: int) {.nimcall.} =
    if hwndChatList != 0:
      discard SendMessageW(hwndChatList, LB_SETCURSEL, row.WPARAM, 0)
      discard SendMessageW(hwndChatList, LB_SETCARETINDEX, row.WPARAM, 0)
      discard SetFocus(hwndChatList),
  countText: statusCountText,
  windowClosed: returnFromStatusTab,
  discardChatRecording: proc () {.nimcall.} =
    if voiceState != 0: discardVoice(false, false),
  stopChatMedia: stopChatMedia,
  stopChatLinkVideo: stopLinkVideo,
  forgetPendingAudio: proc () {.nimcall.} = awaitingDownloadId = "",
  saveVideoTitle: storeVideoTitle)
