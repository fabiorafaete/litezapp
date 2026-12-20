## Part of chatview.nim (used with `include`: same module and same variables).
## Controls of the chat screen: creation, names for the screen reader and the order of Tab.

proc controlesChat*(): seq[HWND] =
  result = @[hwndBtnOpcoesLista, hwndLblBusca, hwndEditBusca, hwndTabs, hwndQuadroFiltros, hwndRadTodas, hwndRadNaoLidas, hwndRadGrupos, hwndBtnNovoStatus, hwndBtnCriarLink, hwndLblConv, hwndListConv, hwndBtnDados, hwndLblFix, hwndListFix, hwndLblCom, hwndListCom, hwndLblHist, hwndListMsg,
             hwndListMencoes, hwndAvisoSoAdmin, hwndLblEdit, hwndEditMsg, hwndBtnReprod, hwndBtnEmojis, hwndBtnAnexar, hwndBtnEnviar, hwndBtnGravar, hwndBtnAudioPc, hwndBtnMaisOpcoes, hwndBtnDescartar]
  result.add ctlItens
  result.add ctlRemover

proc temOQueEnviar(): bool =
  ## Texto (sem espaços), anexo na fila ou gravação pronta para revisar.
  estadoVoz == 2 or fila.len > 0 or
    (hwndEditMsg != 0 and getWinText(hwndEditMsg).strip().len > 0)

proc botoesBarra(): seq[HWND] =
  ## Botões da barra inferior, na ordem de tela e de Tab, conforme o estado da mensagem de voz.
  ## Enviar só entra quando há texto, anexo ou gravação pronta — senão o Tab para num botão sem ação.
  case estadoVoz
  of 1: result = @[hwndBtnGravar, hwndBtnDescartar, hwndBtnEnviar]   # gravando: parar, descartar ou enviar o áudio
  of 2: result = @[hwndBtnReprod, hwndBtnDescartar, hwndBtnEnviar]   # pronta: ouvir, descartar ou enviar
  else:
    result = @[hwndBtnEmojis, hwndBtnAnexar]
    if temOQueEnviar(): result.add hwndBtnEnviar
    result.add hwndBtnGravar
    result.add hwndBtnAudioPc

proc fixadasVisiveis(): bool =
  ## A área só existe (e só entra no Tab/Shift+Tab) quando a conversa tem mensagens fixadas.
  podarFixadas()
  fixadasChat.len > 0

proc controlesPainelMsg(): seq[HWND] =
  result = @[hwndBtnMaisOpcoes, hwndBtnLigar, hwndBtnDados]   # ordem do Tab: Mais opções, Ligar e nome do contato
  if fixadasVisiveis():
    result.add hwndLblFix
    result.add hwndListFix
  if comAvisos:
    result.add hwndLblCom
    result.add hwndListCom
  result.add hwndLblHist
  result.add hwndListMsg
  if somenteLeituraCom():
    result.add hwndAvisoSoAdmin
  else:
    result.add hwndLblEdit
    result.add hwndEditMsg
    result.add botoesBarra()
  result.add ctlItens
  result.add ctlRemover

proc ehBotaoFiltro*(h: HWND): bool =
  h != 0 and h in [hwndRadTodas, hwndRadNaoLidas, hwndRadGrupos]

proc focarFiltroMarcado*() =
  let alvo =
    if indiceFiltro() == FILTER_UNREAD: hwndRadNaoLidas
    elif indiceFiltro() == FILTER_GROUPS: hwndRadGrupos
    else: hwndRadTodas
  if alvo != 0: discard SetFocus(alvo)

proc marcarFiltro*(indice: int) =
  if hwndRadTodas == 0: return
  discard SendMessageW(hwndRadTodas, BM_SETCHECK, (if indice == FILTER_ALL: BST_CHECKED else: BST_UNCHECKED).WPARAM, 0)
  discard SendMessageW(hwndRadNaoLidas, BM_SETCHECK, (if indice == FILTER_UNREAD: BST_CHECKED else: BST_UNCHECKED).WPARAM, 0)
  discard SendMessageW(hwndRadGrupos, BM_SETCHECK, (if indice == FILTER_GROUPS: BST_CHECKED else: BST_UNCHECKED).WPARAM, 0)

proc definirRotuloBusca*(texto: string) =
  ## Chamado a cada tecla da pesquisa: só mexe no nome do campo quando ele muda de verdade.
  if hwndLblBusca == 0 or getWinText(hwndLblBusca) == texto: return
  setWinText(hwndLblBusca, texto)
  definirNomeAcessivel(hwndEditBusca, texto)

proc botaoDaAba*(): HWND =
  ## Botão entre as guias e a lista, quando a guia tem um: "Novo status" (Status) ou "Criar link de chamada"
  ## (Ligações). 0 = nenhum.
  if abaStatusAtiva() and hwndBtnNovoStatus != 0 and IsWindowEnabled(hwndBtnNovoStatus) != 0: hwndBtnNovoStatus
  elif abaLigacoesAtiva() and hwndBtnCriarLink != 0 and IsWindowEnabled(hwndBtnCriarLink) != 0: hwndBtnCriarLink
  else: 0

proc falarBotaoDaAba*() =
  ## Sem leitor de tela, o botão que recebeu o foco é falado aqui (com leitor, ele mesmo lê).
  let b = botaoDaAba()
  if b != 0 and not leitorDeTelaAtivo(): falar(getWinText(b) & t(", botão.", ", button.", ", botón."))

proc controlesChatAtivos*(): seq[HWND] =
  ## Tab: Mais opções -> pesquisa -> guias -> filtros (só em Conversas) -> lista -> painel da conversa.
  result = @[hwndBtnOpcoesLista, hwndLblBusca, hwndEditBusca, hwndTabs]
  if naGuiaConversas():
    result.add @[hwndRadTodas, hwndRadNaoLidas, hwndRadGrupos]
  let botaoAba = botaoDaAba()
  if botaoAba != 0: result.add botaoAba
  result.add hwndLblConv
  result.add hwndListConv
  if painelMsgAberto: result.add controlesPainelMsg()

proc criarControlesChat*(pai: HWND, hInst: HINSTANCE, hFont: HFONT) =
  # Pré-aquece o motor de áudio (a gravação agora é por atalhos: Ctrl+R, Espaço e Esc)
  preaquecerMotorAudio()

  hwndPai = pai
  hFonteChat = hFont
  resolverNome = nomeDaConversaPorId
  ehProprio = ehConversaPropria
  contatosLigacao = proc(): seq[ItemContatoUi] {.nimcall.} =
    if addressBook.len == 0: enviarComando(CMD_LISTAR_CONTATOS)
    addressBook
  abrirConversaLigacao = abrirConversaDaLigacao
  abrirLinkDoWhatsApp = abrirLinkWhatsAppNaTela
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
  hwndBtnOpcoesLista = btn(t("Mais opções", "More options", "Más opciones"), ID_BTN_OPCOES_LISTA)
  hwndLblBusca  = rotulo(t("Pesquisar conversas", "Search chats", "Buscar chats"))
  hwndEditBusca = campo(ID_EDIT_BUSCA, ES_AUTOHSCROLL.DWORD)
  definirNomeAcessivel(hwndEditBusca, t("Pesquisar conversas", "Search chats", "Buscar chats"))
  initCommonControls()
  hwndTabs = CreateWindowExW(0, "SysTabControl32", t("Guias", "Tabs", "Pestañas"), WS_CHILD or WS_TABSTOP,
    0, 0, 0, 0, pai, cast[HMENU](ID_TAB_CONV), hInst, nil)
  for i, nomeAba in nomesGuias():
    var w = utf8ToWchar(nomeAba)
    var item: ItemAba
    item.mask = 0x0001   # TCIF_TEXT
    item.pszText = cast[pointer](w[0].addr)
    discard SendMessageW(hwndTabs, TABM_INSERIR, i.WPARAM, cast[LPARAM](item.addr))
  # Quadro sem Tab: o leitor anuncia "Filtros" ao entrar nos botões de opção.
  hwndQuadroFiltros = CreateWindowW("BUTTON", t("Filtros", "Filters", "Filtros"),
    WS_CHILD or BS_GROUPBOX, 0, 0, 0, 0, pai, 0, hInst, nil)
  # WS_GROUP no primeiro fecha o grupo nas setas. Só ele começa com Tab; o Windows move o Tab para o marcado.
  hwndRadTodas = CreateWindowW("BUTTON", t("Todas", "All", "Todas"),
    WS_CHILD or WS_GROUP or WS_TABSTOP or BS_AUTORADIOBUTTON,
    0, 0, 0, 0, pai, cast[HMENU](ID_RAD_TODAS), hInst, nil)
  hwndRadNaoLidas = CreateWindowW("BUTTON", t("Não lidas", "Unread", "No leídas"),
    WS_CHILD or BS_AUTORADIOBUTTON,
    0, 0, 0, 0, pai, cast[HMENU](ID_RAD_NAO_LIDAS), hInst, nil)
  hwndRadGrupos = CreateWindowW("BUTTON", t("Grupos", "Groups", "Grupos"),
    WS_CHILD or BS_AUTORADIOBUTTON,
    0, 0, 0, 0, pai, cast[HMENU](ID_RAD_GRUPOS), hInst, nil)
  discard SendMessageW(hwndRadTodas, BM_SETCHECK, BST_CHECKED.WPARAM, 0)
  hwndBtnNovoStatus = CreateWindowW("BUTTON", t("Novo status", "New status", "Nuevo estado"),
    WS_CHILD or WS_TABSTOP or WS_GROUP or BS_PUSHBUTTON,
    0, 0, 0, 0, pai, cast[HMENU](ID_BTN_NOVO_STATUS), hInst, nil)
  hwndBtnCriarLink = CreateWindowW("BUTTON", ROTULO_CRIAR_LINK,
    WS_CHILD or WS_TABSTOP or WS_GROUP or BS_PUSHBUTTON,
    0, 0, 0, 0, pai, cast[HMENU](ID_BTN_CRIAR_LINK), hInst, nil)
  hwndLblConv   = rotulo(t("Conversas", "Chats", "Chats"))
  hwndListConv  = lista(ID_LIST_CONV)
  hwndBtnDados = CreateWindowW("BUTTON", "", WS_CHILD or WS_TABSTOP or BS_PUSHBUTTON or BS_LEFT,
    0, 0, 0, 0, pai, cast[HMENU](ID_BTN_DADOS), hInst, nil)   # texto e dica: atualizarTextoCabecalho
  hwndLblFix    = rotulo(t("Mensagens fixadas", "Pinned messages", "Mensajes fijados"))
  hwndListFix   = lista(ID_LIST_FIX)
  hwndLblCom    = rotulo(t("Grupos da comunidade", "Community groups", "Grupos de la comunidad"))
  hwndListCom   = lista(ID_LIST_COM)
  hwndBtnMaisOpcoes = btn(t("Mais opções", "More options", "Más opciones"), ID_BTN_MAIS_OPCOES)
  hwndBtnLigar = btn(t("Ligar", "Call", "Llamar"), ID_BTN_LIGAR)
  hwndLblHist   = rotulo(rotuloHistorico())   # logo antes da lista: é o nome dela no leitor de tela
  hwndListMsg   = lista(ID_LIST_MSG)
  # Listas nascem com uma linha "Carregando..." (vazias, o leitor de tela anunciaria "desconhecido").
  for h in [hwndListConv, hwndListMsg]:
    listaAdicionar(h, t("Carregando...", "Loading...", "Cargando..."))
    discard SendMessageW(h, LB_SETCURSEL, 0, 0)
  # Saída do vídeo da conversa (libmpv `wid`): sem WS_TABSTOP e fora de controlesChat, não entra no Tab
  # nem recebe foco. Oculto; só aparece enquanto um vídeo toca. A lista não pinta por cima dele.
  hwndPainelVideo = CreateWindowExW(0, "STATIC", "",
    WS_CHILD or WS_CLIPSIBLINGS or WS_CLIPCHILDREN or SS_BLACKRECT, 0, 0, 0, 0, pai, 0, hInst, nil)
  discard SetWindowLongPtrW(hwndListMsg, GWL_STYLE,
    GetWindowLongPtrW(hwndListMsg, GWL_STYLE) or WS_CLIPSIBLINGS.LONG_PTR)
  hwndListMencoes = CreateWindowExW(WS_EX_CLIENTEDGE, "LISTBOX", "",
    WS_CHILD or WS_BORDER or WS_VSCROLL or LBS_NOINTEGRALHEIGHT or LBS_NOTIFY,
    0, 0, 0, 0, pai, cast[HMENU](ID_LIST_MENCOES), GetModuleHandleW(nil), nil)
  hwndAvisoSoAdmin = CreateWindowExW(0, "EDIT", TEXTO_SO_ADMINS_ENVIAM,
    WS_CHILD or WS_TABSTOP or ES_READONLY or ES_AUTOHSCROLL, 0, 0, 0, 0, pai, 0, hInst, nil)
  hwndLblEdit   = rotulo(rotuloCampoMsg())
  hwndEditMsg   = campo(ID_EDIT_MSG, (ES_MULTILINE or ES_AUTOVSCROLL or ES_WANTRETURN).DWORD)
  
  hwndBtnReprod = btn(t("Reproduzir", "Play", "Reproducir"), ID_BTN_REPROD)
  hwndBtnEmojis = btn(t("Emojis", "Emojis", "Emojis"), ID_BTN_EMOJIS)
  hwndBtnAnexar = btn(t("Anexar", "Attach file", "Adjuntar"), ID_BTN_ANEXAR)
  hwndBtnEnviar = btn(t("Enviar", "Send", "Enviar"), ID_BTN_ENVIAR)
  hwndBtnGravar = btn(t("Mensagem de voz", "Voice message", "Mensaje de voz"), ID_BTN_GRAVAR)
  hwndBtnAudioPc = btn(t("Gravar áudio do sistema", "Record system audio", "Grabar audio del sistema"), ID_BTN_AUDIO_PC)
  definirNomeAcessivel(hwndBtnAudioPc, rotuloAudioSistema(false))
  hwndBtnDescartar = btn(t("Descartar", "Discard", "Descartar"), ID_BTN_DESCARTAR)

  for h in controlesChat():
    if h != 0: setFont(h, hFont)
