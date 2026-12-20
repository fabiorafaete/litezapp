## The chat screen: its texts in the current language, and what the Status screen asks from it.

import winim/lean
import std/strutils
import winutil, message_tools, mentions, status_host, chat_list, saved_contacts, create_call_link, i18n
import chat_access, chat_controls, chat_header, chat_layout, chat_list_state, chat_list_view, chat_tab_info,
  chat_tabs, chat_windows, link_video_player, media_state, message_rows, open_chat_state, voice_playback,
  voice_recording

proc aplicarTextosChat*() =
  ## Troca só o texto visível. Não recria janela, não mexe na ordem do Tab nem nos ids.
  if hwndTabs == 0: return
  let guias = nomesGuias()
  for i, nome in guias:
    var w = utf8ToWchar(nome)
    var item: ItemAba
    item.mask = 0x0001
    item.pszText = cast[pointer](w[0].addr)
    discard SendMessageW(hwndTabs, 0x133F, i.WPARAM, cast[LPARAM](item.addr))
  let filtros = nomesFiltros()
  # Teclas de acesso (Alt+letra): letras que não repetem entre os controles visíveis juntos, nem com a barra
  # de menus (M, C, J; em inglês M, S, H; em espanhol M, A, Y). Uma letra por controle em cada idioma.
  for (h, letras) in [
      (hwndBtnOpcoesLista, t("O", "O", "O")), (hwndLblBusca, t("P", "C", "B")),
      (hwndRadTodas, t("T", "A", "T")), (hwndRadNaoLidas, t("N", "U", "N")), (hwndRadGrupos, t("U", "G", "G")),
      (hwndBtnNovoStatus, t("N", "W", "N")), (hwndBtnCriarLink, t("K", "K", "C")),
      (hwndLblConv, t("S", "TA", "S")), (hwndBtnMaisOpcoes, t("A", "P", "P")), (hwndBtnLigar, t("L", "L", "L")),
      (hwndLblFix, t("F", "D", "F")), (hwndLblHist, t("H", "Y", "H")), (hwndLblEdit, t("D", "I", "I")),
      (hwndBtnEmojis, t("I", "J", "J")), (hwndBtnAnexar, t("X", "F", "D")), (hwndBtnEnviar, t("V", "N", "V")),
      (hwndBtnGravar, t("ZG", "VE", "ZD")), (hwndBtnAudioPc, t("G", "R", "U")),
      (hwndBtnReprod, t("Z", "B", "U")), (hwndBtnDescartar, t("E", "R", "E"))]:
    definirTecla(h, letras)
  if hwndQuadroFiltros != 0: setWinText(hwndQuadroFiltros, t("Filtros", "Filters", "Filtros"))
  if hwndRadTodas != 0: setWinText(hwndRadTodas, filtros[0])
  if hwndRadNaoLidas != 0: setWinText(hwndRadNaoLidas, filtros[1])
  if hwndRadGrupos != 0: setWinText(hwndRadGrupos, filtros[2])
  if hwndBtnNovoStatus != 0: setWinText(hwndBtnNovoStatus, t("Novo status", "New status", "Nuevo estado"))
  if hwndBtnCriarLink != 0: setWinText(hwndBtnCriarLink, ROTULO_CRIAR_LINK)
  if hwndLblConv != 0: setWinText(hwndLblConv, nomeAbaAtual())
  definirRotuloBusca(rotuloBuscaAtual())
  if hwndBtnOpcoesLista != 0: setWinText(hwndBtnOpcoesLista, t("Mais opções", "More options", "Más opciones"))
  if chatAbertoId.len > 0: atualizarTextoCabecalho()
  if hwndLblHist != 0: setWinText(hwndLblHist, rotuloHistorico())
  if hwndAvisoSoAdmin != 0: definirNomeAcessivel(hwndAvisoSoAdmin, t("Aviso", "Notice", "Aviso"))
  if hwndListMencoes != 0: definirNomeAcessivel(hwndListMencoes, t("Sugestões de menção", "Mention suggestions", "Sugerencias de mención"))
  if hwndLblFix != 0: setWinText(hwndLblFix, t("Mensagens fixadas", "Pinned messages", "Mensajes fijados"))
  if hwndLblCom != 0: setWinText(hwndLblCom, t("Grupos da comunidade", "Community groups", "Grupos de la comunidad"))
  if hwndBtnMaisOpcoes != 0: setWinText(hwndBtnMaisOpcoes, t("Mais opções", "More options", "Más opciones"))
  if hwndBtnLigar != 0: setWinText(hwndBtnLigar, t("Ligar", "Call", "Llamar"))
  if hwndLblEdit != 0:
    if modoEnvio == meEditar:
      setWinText(hwndLblEdit, t("Editando mensagem", "Editing message", "Editando mensaje"))
    elif modoEnvio == meResponder:
      let quem = if alvoCitMeta.eu: t("você", "you", "tú") else: semNumeroOculto(alvoCitMeta.autor)
      let trecho = alvoCitMeta.texto.replace("\n", " ").strip()
      var n = min(40, trecho.len)
      while n > 0 and n < trecho.len and (ord(trecho[n]) and 0xC0) == 0x80: dec n
      let curto = if n >= trecho.len: trecho else: trecho[0 ..< n] & "..."
      setWinText(hwndLblEdit, t("Respondendo a ", "Replying to ", "Respondiendo a ") & escaparTecla(quem & ": " & curto))
    else:
      setWinText(hwndLblEdit, rotuloCampoMsg())
  if hwndBtnEmojis != 0: setWinText(hwndBtnEmojis, t("Emojis", "Emojis", "Emojis"))
  if hwndBtnAnexar != 0: setWinText(hwndBtnAnexar, t("Anexar", "Attach file", "Adjuntar"))
  if hwndBtnEnviar != 0: setWinText(hwndBtnEnviar, t("Enviar", "Send", "Enviar"))
  if hwndBtnAudioPc != 0:
    setWinText(hwndBtnAudioPc, t("Gravar áudio do sistema", "Record system audio", "Grabar audio del sistema"))
    nomeBotaoAudioPc(false)
  if hwndBtnDescartar != 0: setWinText(hwndBtnDescartar, t("Descartar", "Discard", "Descartar"))
  atualizarBarraVoz()
  atualizarBotaoReproduzir()
  atualizarBotoesVideo()

aoMudarIdioma(aplicarTextosChat)

# What the Status screen asks the chat screen for (status_host.nim).
chatScreen = ChatScreenHooks(
  mainWindow: proc (): HWND {.nimcall.} = hwndPai,
  font: proc (): HFONT {.nimcall.} = hFonteChat,
  isOwnChat: ehConversaPropria,
  chatTitle: proc (chatId: string): string {.nimcall.} =
    let idx = chats.find(chatId)
    if idx >= 0: chats[idx].name else: "",
  savedName: proc (chatId: string): string {.nimcall.} = findName(savedNames, chatId),
  tabActive: abaStatusAtiva,
  selectTab: proc () {.nimcall.} =
    if hwndTabs != 0: discard SendMessageW(hwndTabs, TABM_DEF_SEL, TAB_STATUS.WPARAM, 0),
  refreshTab: renderizarStatusNaListaConv,
  focusTabRow: proc (row: int) {.nimcall.} =
    if hwndListConv != 0:
      discard SendMessageW(hwndListConv, LB_SETCURSEL, row.WPARAM, 0)
      discard SendMessageW(hwndListConv, LB_SETCARETINDEX, row.WPARAM, 0)
      discard SetFocus(hwndListConv),
  countText: textoContagemStatus,
  windowClosed: voltarDaAbaStatus,
  discardChatRecording: proc () {.nimcall.} =
    if estadoVoz != 0: descartarVoz(false, false),
  stopChatMedia: pararMidiaChat,
  stopChatLinkVideo: pararVideoDeLink,
  forgetPendingAudio: proc () {.nimcall.} = msgIdAguardandoDownload = "",
  saveVideoTitle: guardarTituloVideo)
