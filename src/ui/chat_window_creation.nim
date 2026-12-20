## Creates the controls of the chat screen.

import winim/lean
import winutil, wppapi, audio, message_popup, message_tools, call_screen_window, contact_rules, group_rules, saved_contacts, create_call_link,
  i18n
import chat_access, chat_controls, chat_tab_info, chat_tabs, chat_windows, message_rows, whatsapp_links_screen

proc createChatControls*(pai: HWND, hInst: HINSTANCE, hFont: HFONT) =
  # Pré-aquece o motor de áudio (a gravação agora é por atalhos: Ctrl+R, Espaço e Esc)
  preaquecerMotorAudio()

  hwndChatParent = pai
  hChatFont = hFont
  resolverNome = chatNameById
  ehProprio = isOwnChat
  contatosLigacao = proc(): seq[ItemContatoUi] {.nimcall.} =
    if addressBook.len == 0: enviarComando(CMD_LISTAR_CONTATOS)
    addressBook
  abrirConversaLigacao = openChatOfCall
  abrirLinkDoWhatsApp = openWhatsAppLinkScreen
  iniciarChamadas(pai, hInst)   # janela da ligação (oculta até haver ligação)
  template btn(texto: string, id: int): HWND =
    CreateWindowW("BUTTON", texto, WS_CHILD or WS_TABSTOP or BS_PUSHBUTTON,
      0, 0, 0, 0, pai, cast[HMENU](id), hInst, nil)
  template rotulo(texto: string): HWND =
    CreateWindowW("STATIC", texto, WS_CHILD or SS_LEFT, 0, 0, 0, 0, pai, 0, hInst, nil)
  template campo(id: int, estilo: DWORD): HWND =
    CreateWindowExW(WS_EX_CLIENTEDGE, "EDIT", "", WS_CHILD or WS_TABSTOP or estilo,
      0, 0, 0, 0, pai, cast[HMENU](id), hInst, nil)
  template lista(id: int): HWND =
    CreateWindowExW(WS_EX_CLIENTEDGE, "LISTBOX", "", WS_CHILD or WS_VSCROLL or LBS_NOTIFY or
      LBS_NOINTEGRALHEIGHT or WS_TABSTOP, 0, 0, 0, 0, pai, cast[HMENU](id), hInst, nil)

  # ordem de criação = ordem do Tab: Mais opções -> pesquisa -> guias -> filtros -> lista
  hwndBtnListOptions = btn(t("Mais opções", "More options", "Más opciones"), ID_BTN_LIST_OPTIONS)
  hwndLblSearch  = rotulo(t("Pesquisar conversas", "Search chats", "Buscar chats"))
  hwndEditSearch = campo(ID_EDIT_SEARCH, ES_AUTOHSCROLL.DWORD)
  definirNomeAcessivel(hwndEditSearch, t("Pesquisar conversas", "Search chats", "Buscar chats"))
  initCommonControls()
  hwndTabs = CreateWindowExW(0, "SysTabControl32", t("Guias", "Tabs", "Pestañas"), WS_CHILD or WS_TABSTOP,
    0, 0, 0, 0, pai, cast[HMENU](ID_TAB_MAIN), hInst, nil)
  for i, nomeAba in tabNames():
    var w = utf8ToWchar(nomeAba)
    var item: TabItem
    item.mask = 0x0001   # TCIF_TEXT
    item.pszText = cast[pointer](w[0].addr)
    discard SendMessageW(hwndTabs, TABM_INSERT, i.WPARAM, cast[LPARAM](item.addr))
  # Quadro sem Tab: o leitor anuncia "Filtros" ao entrar nos botões de opção.
  hwndFilterGroup = CreateWindowW("BUTTON", t("Filtros", "Filters", "Filtros"),
    WS_CHILD or BS_GROUPBOX, 0, 0, 0, 0, pai, 0, hInst, nil)
  # WS_GROUP no primeiro fecha o grupo nas setas. Só ele começa com Tab; o Windows move o Tab para o marcado.
  hwndRadAll = CreateWindowW("BUTTON", t("Todas", "All", "Todas"),
    WS_CHILD or WS_GROUP or WS_TABSTOP or BS_AUTORADIOBUTTON,
    0, 0, 0, 0, pai, cast[HMENU](ID_RAD_ALL), hInst, nil)
  hwndRadUnread = CreateWindowW("BUTTON", t("Não lidas", "Unread", "No leídas"),
    WS_CHILD or BS_AUTORADIOBUTTON,
    0, 0, 0, 0, pai, cast[HMENU](ID_RAD_UNREAD), hInst, nil)
  hwndRadGroups = CreateWindowW("BUTTON", t("Grupos", "Groups", "Grupos"),
    WS_CHILD or BS_AUTORADIOBUTTON,
    0, 0, 0, 0, pai, cast[HMENU](ID_RAD_GROUPS), hInst, nil)
  hwndRadCommunities = CreateWindowW("BUTTON", t("Comunidades", "Communities", "Comunidades"),
    WS_CHILD or BS_AUTORADIOBUTTON,
    0, 0, 0, 0, pai, cast[HMENU](ID_RAD_COMMUNITIES), hInst, nil)
  discard SendMessageW(hwndRadAll, BM_SETCHECK, BST_CHECKED.WPARAM, 0)
  hwndBtnNewStatus = CreateWindowW("BUTTON", t("Novo status", "New status", "Nuevo estado"),
    WS_CHILD or WS_TABSTOP or WS_GROUP or BS_PUSHBUTTON,
    0, 0, 0, 0, pai, cast[HMENU](ID_BTN_NEW_STATUS), hInst, nil)
  hwndBtnCreateLink = CreateWindowW("BUTTON", ROTULO_CRIAR_LINK,
    WS_CHILD or WS_TABSTOP or WS_GROUP or BS_PUSHBUTTON,
    0, 0, 0, 0, pai, cast[HMENU](ID_BTN_CREATE_LINK), hInst, nil)
  hwndChatHeader   = rotulo(t("Conversas", "Chats", "Chats"))
  hwndChatList  = lista(ID_LIST_CHATS)
  hwndBtnInfo = CreateWindowW("BUTTON", "", WS_CHILD or WS_TABSTOP or BS_PUSHBUTTON or BS_LEFT,
    0, 0, 0, 0, pai, cast[HMENU](ID_BTN_INFO), hInst, nil)   # texto e dica: refreshHeaderText
  hwndLblPinned    = rotulo(t("Mensagens fixadas", "Pinned messages", "Mensajes fijados"))
  hwndPinnedList   = lista(ID_LIST_PINNED)
  hwndLblCommunity    = rotulo(t("Grupos da comunidade", "Community groups", "Grupos de la comunidad"))
  hwndCommunityList   = lista(ID_LIST_COMMUNITY)
  hwndBtnMoreOptions = btn(t("Mais opções", "More options", "Más opciones"), ID_BTN_MORE_OPTIONS)
  hwndBtnCall = btn(t("Ligar", "Call", "Llamar"), ID_BTN_CALL)
  hwndLblHistory   = rotulo(historyLabel())   # logo antes da lista: é o nome dela no leitor de tela
  hwndMessageList   = lista(ID_LIST_MESSAGES)
  # Listas nascem com uma linha "Carregando..." (vazias, o leitor de tela anunciaria "desconhecido").
  for h in [hwndChatList, hwndMessageList]:
    listaAdicionar(h, t("Carregando...", "Loading...", "Cargando..."))
    discard SendMessageW(h, LB_SETCURSEL, 0, 0)
  # Saída do vídeo da conversa (libmpv `wid`): sem WS_TABSTOP e fora de chatScreenControls, não entra no Tab
  # nem recebe foco. Oculto; só aparece enquanto um vídeo toca. A lista não pinta por cima dele.
  hwndVideoPanel = CreateWindowExW(0, "STATIC", "",
    WS_CHILD or WS_CLIPSIBLINGS or WS_CLIPCHILDREN or SS_BLACKRECT, 0, 0, 0, 0, pai, 0, hInst, nil)
  discard SetWindowLongPtrW(hwndMessageList, GWL_STYLE,
    GetWindowLongPtrW(hwndMessageList, GWL_STYLE) or WS_CLIPSIBLINGS.LONG_PTR)
  hwndLinkList = lista(ID_LIST_LINKS)
  definirNomeAcessivel(hwndLinkList, t("Links da mensagem", "Links in the message", "Enlaces del mensaje"))
  discard EnableWindow(hwndLinkList, FALSE)
  for i, action in BUTTON_ACTIONS:     # hidden and disabled until a message has them
    let button = btn(buttonLabel(action, MsgUi()), ID_MESSAGE_BUTTON_BASE + i)
    discard EnableWindow(button, FALSE)
    messageButtonWindows.add button
  hwndMentionList = CreateWindowExW(WS_EX_CLIENTEDGE, "LISTBOX", "",
    WS_CHILD or WS_BORDER or WS_VSCROLL or LBS_NOINTEGRALHEIGHT or LBS_NOTIFY,
    0, 0, 0, 0, pai, cast[HMENU](ID_LIST_MENTIONS), GetModuleHandleW(nil), nil)
  hwndAdminsOnlyNotice = CreateWindowExW(0, "EDIT", TEXTO_SO_ADMINS_ENVIAM,
    WS_CHILD or WS_TABSTOP or ES_READONLY or ES_AUTOHSCROLL, 0, 0, 0, 0, pai, 0, hInst, nil)
  hwndLblMessage   = rotulo(messageFieldLabel())
  hwndEditMessage   = campo(ID_EDIT_MESSAGE, (ES_MULTILINE or ES_AUTOVSCROLL or ES_AUTOHSCROLL or ES_WANTRETURN).DWORD)
  
  hwndBtnPlay = btn(t("Reproduzir", "Play", "Reproducir"), ID_BTN_PLAY)
  hwndBtnRemovePreview = btn(t("Remover prévia do link", "Remove link preview", "Quitar vista previa del enlace"), ID_BTN_REMOVE_PREVIEW)
  hwndBtnEmojis = btn(t("Emojis", "Emojis", "Emojis"), ID_BTN_EMOJIS)
  hwndBtnAttach = btn(t("Anexar", "Attach file", "Adjuntar"), ID_BTN_ATTACH)
  hwndBtnSend = btn(t("Enviar", "Send", "Enviar"), ID_BTN_SEND)
  hwndBtnRecord = btn(t("Mensagem de voz", "Voice message", "Mensaje de voz"), ID_BTN_RECORD)
  hwndBtnPcAudio = btn(t("Gravar áudio do sistema", "Record system audio", "Grabar audio del sistema"), ID_BTN_PC_AUDIO)
  definirNomeAcessivel(hwndBtnPcAudio, rotuloAudioSistema(false))
  hwndBtnDiscard = btn(t("Descartar", "Discard", "Descartar"), ID_BTN_DISCARD)

  for h in chatScreenControls():
    if h != 0: setFont(h, hFont)
