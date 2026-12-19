## Parte de chatview.nim (incluída com `include`: mesmo módulo, mesmas variáveis e mesma ordem).
## Base da tela de conversas: contatos e permissões da conversa, controles, layout, visibilidade da
## barra de baixo e seletor de menções (`@`).

proc normalizarIdContato(id: string): string = normalizarJidContato(id)

proc ehConversaPropria*(id: string): bool =
  let norm = normalizarIdContato(id)
  if norm.len == 0 or ehGrupoId(norm): return false
  if norm in meusContatos: return true
  if not norm.endsWith("@lid"):
    let i = norm.find('@')
    let u = if i > 0: norm[0 ..< i] else: norm
    if u.len > 0 and u in meusContatos: return true
  let ix = chatIds.find(id)
  if ix >= 0 and ix < chatProprio.len and chatProprio[ix]: return true
  if norm != id:
    let ixNorm = chatIds.find(norm)
    if ixNorm >= 0 and ixNorm < chatProprio.len and chatProprio[ixNorm]: return true
  false

proc conversaArquivada*(id: string): bool =
  ## true quando a conversa (individual ou grupo) está marcada como arquivada na lista atual.
  if id.len == 0: return false
  let ix = chatIds.find(id)
  if ix >= 0 and ix < chatArq.len: return chatArq[ix]
  let norm = normalizarIdContato(id)
  if norm.len > 0 and norm != id:
    let ixNorm = chatIds.find(norm)
    if ixNorm >= 0 and ixNorm < chatArq.len: return chatArq[ixNorm]
  false

proc conversaTrancada*(id: string): bool =
  ## Mensagem nova de conversa trancada: o aviso não mostra quem nem o quê (como no WhatsApp).
  if id.len == 0: return false
  var ix = chatIds.find(id)
  if ix < 0: ix = chatIds.find(normalizarIdContato(id))
  ix >= 0 and ix < chatTrancada.len and chatTrancada[ix]

proc semOpcaoLigacao(): bool =
  ## Sem "Chamada de voz/vídeo" no cabeçalho: avisos de comunidade, conversa consigo mesmo e robôs (Meta IA).
  comAvisos or chatAbertoProprio or ehRoboWhatsApp(chatAbertoId) or chatAbertoId.endsWith("@newsletter")

proc somenteLeituraCom(): bool =
  ## Só administrador escreve: avisos de comunidade e qualquer grupo com "só admins enviam". Enquanto não sei
  ## (""), o campo fica oculto; "?" libera.
  chatSoAdmin and comAdmin != "1" and comAdmin != "?"

proc avisarSomenteLeitura() =
  ## Uma vez por conversa aberta: por que não há campo de escrever.
  if comAvisouLeitura or comAdmin != "0": return
  comAvisouLeitura = true
  falar(if comAvisos: t("Apenas administradores podem enviar mensagens neste grupo de avisos.", "Only admins can send messages in this announcement group.", "Solo los administradores pueden enviar mensajes en este grupo de avisos.")
        else: t("Apenas administradores podem enviar mensagens neste grupo.", "Only admins can send messages in this group.", "Solo los administradores pueden enviar mensajes en este grupo."))

proc bloqueadoSomenteLeitura(): bool =
  if not somenteLeituraCom(): return false
  if chatAbertoId.endsWith("@newsletter"):
    falar(t("Canal é só para ler.", "Channels are read-only.", "El canal es solo para leer."))
    return true
  falar(if comAdmin == "0": (if comAvisos: t("Apenas administradores podem enviar mensagens neste grupo de avisos.", "Only admins can send messages in this announcement group.", "Solo los administradores pueden enviar mensajes en este grupo de avisos.")
                             else: t("Apenas administradores podem enviar mensagens neste grupo.", "Only admins can send messages in this group.", "Solo los administradores pueden enviar mensajes en este grupo."))
        else: t("Carregando. Tente de novo em instantes.", "Loading. Try again in a moment.", "Cargando. Inténtalo de nuevo en un momento."))
  true

proc buscarEmMapaPorId(mapa: Table[string, string], id: string): string =
  let jNorm = normalizarJidContato(id)
  for c in [id, jNorm, parteUsuarioJid(jNorm)]:
    if c.len > 0 and mapa.hasKey(c):
      let t = mapa[c].strip()
      if t.len > 0: return t
  if not ehGrupoId(id):
    let dig = if jNorm.endsWith("@lid"): mapaLidFoneUi.getOrDefault(jNorm) else: extrairNumeroJid(jNorm)
    if dig.len >= 8:
      let alt = chaveBrAlternativa(dig)
      for c in [dig & "@c.us", dig, alt & "@c.us", alt]:
        if c.len > 0 and mapa.hasKey(c):
          let t = mapa[c].strip()
          if t.len > 0: return t
  ""

proc adicionarContatoNosMapas(jid, nome: string, salvo: bool = true) =
  if salvo:
    adicionarMapaNomes(mapaNomesSalvos, jid, nome)
  adicionarMapaNomes(mapaNomesContatosGlobal, jid, nome)
  if not ehGrupoId(jid) and not jid.endsWith("@lid"):
    let dig = extrairNumeroJid(jid)
    if dig.len >= 8:
      let alt = chaveBrAlternativa(dig)
      if alt.len > 0:
        if salvo:
          adicionarMapaNomes(mapaNomesSalvos, alt & "@c.us", nome)
        adicionarMapaNomes(mapaNomesContatosGlobal, alt & "@c.us", nome)

proc removerContatoDosMapas(jid: string) =
  let jNorm = normalizarJidContato(jid)
  for c in [jid, jNorm, parteUsuarioJid(jNorm)]:
    if c.len > 0:
      mapaNomesSalvos.del(c)
      mapaNomesContatosGlobal.del(c)   # senão o nome salvo antigo continuava nas mensagens e menções
  if not ehGrupoId(jid) and not jNorm.endsWith("@lid"):
    let dig = extrairNumeroJid(jNorm)
    if dig.len >= 8:
      let alt = chaveBrAlternativa(dig)
      for c in [dig & "@c.us", dig, alt & "@c.us", alt]:
        if c.len > 0: mapaNomesSalvos.del(c)

proc criarItemContato(jid, nomeCompleto: string): ItemContatoUi =
  let (nm, sb) = dividirNomeSobrenome(nomeCompleto)
  ItemContatoUi(jid: jid, digitos: digitosTelefone(jid), nomeCompleto: nomeCompleto,
                nome: nm, sobrenome: sb, salvo: true)

proc definirContatosSalvos*(payload: string) =
  ## Popula mapa e lista única de contatos salvos sincronizados com `/all-contacts`.
  if payload.len == 0:
    mapaNomesSalvos.clear()
    contatosSalvosLista.setLen(0)
    return
  var vistos, vistosNomes = initHashSet[string]()
  var novaLista: seq[ItemContatoUi]
  for reg in payload.split(SEP_REG):
    let f = reg.split(SEP_CAMPO, 2)
    if f.len < 2: continue
    let jid = f[0].strip()
    let nome = f[1].strip()
    let salvo = if f.len >= 3: f[2].strip() == "s" else: true
    if jid.len == 0 or nome.len == 0 or pareceTelefone(nome): continue
    adicionarContatoNosMapas(jid, nome, salvo)
    if not salvo: continue
    let jidLista = if '@' in jid: jid
                   elif extrairNumeroJid(jid).len >= 8: extrairNumeroJid(jid) & "@c.us"
                   else: ""
    if jidLista.len == 0 or ehGrupoId(jidLista) or jidLista == "status@broadcast" or
       jidLista.endsWith("@broadcast") or jidLista.endsWith("@newsletter"): continue
    let chave = chaveCanonicaContato(jidLista)
    let nmNorm = normalizarBusca(nome)
    if chave.len > 0 and chave notin vistos and nmNorm notin vistosNomes:
      vistos.incl chave
      vistosNomes.incl nmNorm
      novaLista.add criarItemContato(jidLista, nome)
  contatosSalvosLista = move(novaLista)
  atualizarContatosNovaConversa(contatosSalvosLista)
  atualizarContatosNovoStatus(contatosSalvosLista)
  atualizarNomeChamada()

proc salvarContatoLocalUi(idAnterior, jid, nomeCompleto: string) =
  if idAnterior.len > 0 and chaveCanonicaContato(idAnterior) != chaveCanonicaContato(jid):
    removerContatoDosMapas(idAnterior)
    let ixAnt = acharIndiceContato(contatosSalvosLista, idAnterior)
    if ixAnt >= 0: contatosSalvosLista.delete(ixAnt)
  adicionarContatoNosMapas(jid, nomeCompleto)
  let item = criarItemContato(jid, nomeCompleto)
  let ix = acharIndiceContato(contatosSalvosLista, jid)
  if ix >= 0: contatosSalvosLista[ix] = item
  else: contatosSalvosLista.add item
  atualizarNomeChamada()

proc removerContatoLocalUi(jid: string) =
  removerContatoDosMapas(jid)
  let ix = acharIndiceContato(contatosSalvosLista, jid)
  if ix >= 0: contatosSalvosLista.delete(ix)

proc aoResultadoContato*(payload: string) =
  let f = payload.split(SEP_CAMPO, 4)
  if f.len < 5: return
  let ok = f[0] == "1"
  let acao = f[1]
  let jid = f[2]
  let nome = f[3]
  let msgErro = f[4]
  if ok:
    if acao in ["a", "e"] and jid.len > 0 and nome.len > 0:
      salvarContatoLocalUi("", jid, nome)
    elif acao == "r" and jid.len > 0:
      removerContatoLocalUi(jid)
  elif acao == "r" and jid.len > 0 and nome.len > 0:   # o servidor não excluiu: o contato volta à lista
    salvarContatoLocalUi("", jid, nome)
    atualizarContatosNovaConversa(contatosSalvosLista)
  notificarResultadoContato(ok, acao, jid, nome, msgErro)

proc nomeDaConversaPorId(id: string): string =
  ## Nome mostrado na ligação (janelachamada.nim): prioriza contato salvo; vazio = desconhecido/não salvo.
  if id.len == 0: return ""
  let salvo = buscarEmMapaPorId(mapaNomesSalvos, id)
  if salvo.len > 0: return salvo
  var fallback = ""
  if id == chatAbertoId and chatAbertoNome.len > 0:
    if not pareceTelefone(chatAbertoNome): return chatAbertoNome
    fallback = chatAbertoNome
  for i in 0 ..< chatIds.len:
    if chatIds[i] == id and i < chatNomes.len and chatNomes[i].len > 0:
      if not pareceTelefone(chatNomes[i]): return chatNomes[i]
      if fallback.len == 0: fallback = chatNomes[i]
  if not ehGrupoId(id) and not id.endsWith("@lid"):
    let num = extrairNumeroJid(id)
    let alt = chaveBrAlternativa(num)
    for i in 0 ..< chatIds.len:
      if not ehGrupoId(chatIds[i]) and not chatIds[i].endsWith("@lid") and i < chatNomes.len:
        let u = extrairNumeroJid(chatIds[i])
        if u.len > 0 and (u == num or (alt.len > 0 and u == alt)) and chatNomes[i].len > 0:
          if not pareceTelefone(chatNomes[i]): return chatNomes[i]
          if fallback.len == 0: fallback = chatNomes[i]
  let noMapa = buscarEmMapaPorId(mapaNomesContatosGlobal, id)
  if noMapa.len > 0 and not pareceTelefone(noMapa): return noMapa
  fallback

const
  JANELA_MSGS = 150
  MSGS_POR_PAGINA = 30   ## carga inicial e cada página lida do SQLite ao rolar para cima
  LIMITE_BUSCA_FIXADA = 20000   ## teto de mensagens lidas do SQLite ao procurar uma fixada antiga

type
  SaidaMeta = object
    rotuloMatch: string
    mencionados: seq[string]
    citAutor, citTexto, citTipo: string
    citEu: bool

  Saida = object
    chave, chat, rotulo: string
    ack: int
    pronta: bool   ## enviada: some quando a mensagem real chegar no servidor
    meta: SaidaMeta
    cmd: int       ## comando original (CMD_ENVIAR/CMD_ANEXO/...): para reenviar depois de uma falha
    payload: string  ## payload original do comando, para reenviar

var
  todasMsgs: seq[MsgUi]
  idPrimeiraVisivel = ""
  fimHistorico = false
  aguardandoMais = false
  aguardandoDesde = 0'i64
  modoCarga = 0
  aguardaPrimeiroPayload = false   ## o 1º EV_MSGS depois de abrir pode ser menor que o que já está em tela
  linhasTela: seq[string]          ## texto de cada linha de hwndListMsg (atualização incremental)
  saidas: seq[Saida]               ## envios ainda sem mensagem real no servidor
  proxSaidasMeta: seq[SaidaMeta]
  alvoCitMeta: tuple[autor, texto, tipo: string, eu: bool]
  progMidia = initTable[string, string]()   ## alvo (chave local ou id da mensagem) -> texto do envio/download em andamento

# Forward declarations corrigidas e sincronizadas
proc atualizarBarraVoz()
proc atualizarBotaoReproduzir*()
proc preencherMsgs*(payload: string)
proc redesenharMarcas(i: int = -1)
proc linhaDaMsg(i: int): int
proc atualizarConversasComMeusContatos()
proc fecharSeletorMencoes*(anunciar: bool = false)

proc rotuloHistorico(): string = t("Histórico de mensagens", "Message history", "Historial de mensajes")
proc rotuloCampoMsg*(): string = t("Digite uma mensagem", "Write a message", "Escribir mensaje")

proc listaAviso(texto: string) =
  ## Lista com um único item de texto (sem mensagem real por trás: linhaMsg fica vazio).
  discard SendMessageW(hwndListMsg, LB_RESETCONTENT, 0, 0)
  linhasTela.setLen(0)
  listaAdicionar(hwndListMsg, texto)
  discard SendMessageW(hwndListMsg, LB_SETCURSEL, 0, 0)

proc resetarHistorico() =
  limparSel()
  esquecerPedidosTitulo()
  todasMsgs.setLen(0)
  idPrimeiraVisivel = ""
  fimHistorico = false
  aguardandoMais = false
  modoCarga = 0

proc mover(h: HWND, x, y, w, hh: int) =
  discard MoveWindow(h, x.int32, y.int32, max(w, 1).int32, max(hh, 1).int32, TRUE)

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
    if indiceFiltro() == FILTRO_NAO_LIDAS: hwndRadNaoLidas
    elif indiceFiltro() == FILTRO_GRUPOS: hwndRadGrupos
    else: hwndRadTodas
  if alvo != 0: discard SetFocus(alvo)

proc marcarFiltro*(indice: int) =
  if hwndRadTodas == 0: return
  discard SendMessageW(hwndRadTodas, BM_SETCHECK, (if indice == FILTRO_TODAS: BST_CHECKED else: BST_UNCHECKED).WPARAM, 0)
  discard SendMessageW(hwndRadNaoLidas, BM_SETCHECK, (if indice == FILTRO_NAO_LIDAS: BST_CHECKED else: BST_UNCHECKED).WPARAM, 0)
  discard SendMessageW(hwndRadGrupos, BM_SETCHECK, (if indice == FILTRO_GRUPOS: BST_CHECKED else: BST_UNCHECKED).WPARAM, 0)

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
    if contatosSalvosLista.len == 0: enviarComando(CMD_LISTAR_CONTATOS)
    contatosSalvosLista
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

proc layoutChat*(w, h: int) =
  ultimoLayoutW = w
  ultimoLayoutH = h
  let lw = if painelMsgAberto: 340 else: w
  let rw = w - lw
  let larBtnOp = min(190, lw div 2)
  let altGuia = 34
  let altFiltro = 52
  let altBusca = 58
  mover(hwndLblBusca, 0, 0, lw - larBtnOp, 24)
  mover(hwndBtnOpcoesLista, lw - larBtnOp, 0, larBtnOp, 24)
  mover(hwndEditBusca, 0, 24, lw, 32)
  mover(hwndTabs, 0, altBusca, lw, altGuia)
  let naGuiaConv = naGuiaConversas()
  let naAbaStatus = abaStatusAtiva()
  let largFiltro = max(lw div 3, 1)
  if hwndQuadroFiltros != 0:
    discard ShowWindow(hwndQuadroFiltros, if naGuiaConv: SW_SHOW else: SW_HIDE)
    if naGuiaConv: mover(hwndQuadroFiltros, 0, altBusca + altGuia, lw, altFiltro)
  for i, hb in [hwndRadTodas, hwndRadNaoLidas, hwndRadGrupos]:
    if hb == 0: continue
    discard ShowWindow(hb, if naGuiaConv: SW_SHOW else: SW_HIDE)
    discard EnableWindow(hb, if naGuiaConv: TRUE else: FALSE)
    if naGuiaConv:
      let larg = if i == 2: lw - largFiltro * 2 else: largFiltro
      mover(hb, largFiltro * i, altBusca + altGuia + 18, larg, altFiltro - 22)
  # HWND_TOP punha os filtros na frente das guias na ordem do Tab. Ficam logo depois da guia.
  if naGuiaConv and hwndTabs != 0:
    for hb in [hwndRadGrupos, hwndRadNaoLidas, hwndRadTodas]:
      if hb != 0: discard SetWindowPos(hb, hwndTabs, 0, 0, 0, 0, SWP_NOMOVE or SWP_NOSIZE)
  let naAbaLigacoes = abaLigacoesAtiva()
  if hwndBtnNovoStatus != 0:
    discard ShowWindow(hwndBtnNovoStatus, if naAbaStatus: SW_SHOW else: SW_HIDE)
    discard EnableWindow(hwndBtnNovoStatus, if naAbaStatus: TRUE else: FALSE)
  if hwndBtnCriarLink != 0:
    discard ShowWindow(hwndBtnCriarLink, if naAbaLigacoes: SW_SHOW else: SW_HIDE)
    discard EnableWindow(hwndBtnCriarLink, if naAbaLigacoes: TRUE else: FALSE)
  var y = altBusca + altGuia
  if naGuiaConv: y += altFiltro
  elif naAbaStatus:
    mover(hwndBtnNovoStatus, 0, y, lw, 30)
    y += 32
  elif naAbaLigacoes:
    mover(hwndBtnCriarLink, 0, y, lw, 30)
    y += 32
  mover(hwndLblConv, 0, y, lw, 22)
  y += 22
  mover(hwndListConv, 0, y, lw, max(h - y, 40))

  mover(hwndBtnDados, lw, 0, rw - 220, 24)
  mover(hwndBtnLigar, lw + rw - 220, 0, 100, 24)
  mover(hwndBtnMaisOpcoes, lw + rw - 120, 0, 120, 24)
  
  let hFila = alturaFila()
  let base = h - hFila
  var topo = 24
  if painelMsgAberto and fixadasVisiveis():
    let nFix = min(fixadasChat.len, LIMITE_FIXADAS)
    var altItem = SendMessageW(hwndListFix, LB_GETITEMHEIGHT, 0, 0).int
    if altItem <= 0 or altItem > 100: altItem = 20
    let altFix = nFix * altItem + 8
    mover(hwndLblFix, lw, topo, rw, 22)
    topo += 22
    mover(hwndListFix, lw, topo, rw, altFix)
    topo += altFix
  if painelMsgAberto and comAvisos:
    var altItem = SendMessageW(hwndListCom, LB_GETITEMHEIGHT, 0, 0).int
    if altItem <= 0 or altItem > 100: altItem = 20
    let altCom = min(max(comMapa.len, 2), 8) * altItem + 8
    mover(hwndLblCom, lw, topo, rw, 22)
    topo += 22
    mover(hwndListCom, lw, topo, rw, altCom)
    topo += altCom
  if painelMsgAberto:
    mover(hwndLblHist, lw, topo, rw, 22)
    topo += 22
  let altAviso = 36
  mover(hwndListMsg, lw, topo, rw, max(base - topo - (if somenteLeituraCom(): altAviso else: 140), 50))
  mover(hwndAvisoSoAdmin, lw, base - altAviso, rw, altAviso)
  if mencoesAberto and candidatosMencao.len > 0 and painelMsgAberto and not somenteLeituraCom():
    var altItem = SendMessageW(hwndListMencoes, LB_GETITEMHEIGHT, 0, 0).int
    if altItem <= 0 or altItem > 100: altItem = 20
    let altMenc = min(candidatosMencao.len, 6) * altItem + 8
    mover(hwndListMencoes, lw, max(topo, base - 140 - altMenc), min(rw, 420), altMenc)
    discard EnableWindow(hwndListMencoes, TRUE)
    discard ShowWindow(hwndListMencoes, SW_SHOWNA)
    discard BringWindowToTop(hwndListMencoes)
  elif hwndListMencoes != 0:
    discard ShowWindow(hwndListMencoes, SW_HIDE)
    discard EnableWindow(hwndListMencoes, FALSE)
  mover(hwndLblEdit, lw, base - 140, rw, 24)
  mover(hwndEditMsg, lw, base - 116, rw, 56)

  let bs = botoesBarra()
  let bw = rw div bs.len
  for i, hb in bs:
    let larg = if i == bs.len - 1: rw - bw * i else: bw
    mover(hb, lw + bw * i, base - 60, larg, 60)
  posicionarFila(lw, base, rw)
  if hwndPainelVideo != 0 and IsWindowVisible(hwndPainelVideo) != 0: posicionarPainelVideo()

proc alternarCtrl(h: HWND, visivel: bool) =
  if h == 0: return
  discard ShowWindow(h, if visivel: SW_SHOW else: SW_HIDE)
  discard EnableWindow(h, if visivel: TRUE else: FALSE)

proc atualizarBarraVoz() =
  let rotulo = if estadoVoz == 1: t("Parar gravação", "Stop recording", "Detener grabación")
               else: t("Mensagem de voz", "Voice message", "Mensaje de voz")
  if getWinText(hwndBtnGravar) != rotulo: setWinText(hwndBtnGravar, rotulo)
  if painelMsgAberto:
    let ativos = if somenteLeituraCom(): newSeq[HWND]() else: botoesBarra()
    let f = GetFocus()
    for hb in [hwndBtnReprod, hwndBtnDescartar, hwndBtnEmojis, hwndBtnAnexar, hwndBtnEnviar, hwndBtnGravar, hwndBtnAudioPc]:
      alternarCtrl(hb, hb in ativos)
    if f != 0 and f notin ativos and
       f in [hwndBtnReprod, hwndBtnDescartar, hwndBtnEmojis, hwndBtnAnexar, hwndBtnEnviar, hwndBtnGravar, hwndBtnAudioPc]:
      discard SetFocus(if somenteLeituraCom(): hwndListMsg else: hwndEditMsg)
  if ultimoLayoutW > 0: layoutChat(ultimoLayoutW, ultimoLayoutH)

proc sincronizarBotaoEnviar() =
  ## Mostra ou esconde Enviar quando o campo, a fila ou a gravação mudam. Não refaz a barra à toa.
  let quer = temOQueEnviar()
  let mostra = hwndBtnEnviar != 0 and IsWindowVisible(hwndBtnEnviar) != 0 and IsWindowEnabled(hwndBtnEnviar) != 0
  if quer == mostra: return
  atualizarBarraVoz()

proc mostrarPainelMsg*(visivel: bool) =
  painelMsgAberto = visivel
  for h in controlesPainelMsg():
    alternarCtrl(h, visivel)
  if not visivel:
    for hb in [hwndBtnReprod, hwndBtnDescartar, hwndBtnEmojis, hwndBtnAnexar, hwndBtnEnviar, hwndBtnGravar, hwndBtnAudioPc,
               hwndLblEdit, hwndEditMsg, hwndAvisoSoAdmin, hwndLblCom, hwndListCom]:
      alternarCtrl(hb, false)
  atualizarBarraVoz()

proc atualizarFixadasUI*() =
  ## Reflete fixadasChat na área "Mensagens fixadas": o rótulo traz a contagem ("2 mensagens fixadas") e
  ## cada linha é "remetente: prévia", da mais recente para a mais antiga. Sem fixadas, some por completo.
  if hwndListFix == 0 or hwndLblFix == 0: return
  podarFixadas()
  let n = fixadasChat.len
  let mostrar = painelMsgAberto and n > 0
  let linhaAntes = SendMessageW(hwndListFix, LB_GETCURSEL, 0, 0).int
  let idAntes = if linhaAntes >= 0 and linhaAntes < fixLinhaIds.len: fixLinhaIds[linhaAntes] else: ""
  fixLinhaIds.setLen(0)
  discard SendMessageW(hwndListFix, WM_SETREDRAW, 0, 0)
  try:
    discard SendMessageW(hwndListFix, LB_RESETCONTENT, 0, 0)
    var sel = -1
    for i, f in fixadasChat:
      listaAdicionar(hwndListFix, linhaFixada(f))
      fixLinhaIds.add f.id
      if f.id == idAntes: sel = i
    if n > 0:
      if sel < 0: sel = min(max(linhaAntes, 0), n - 1)
      discard SendMessageW(hwndListFix, LB_SETCURSEL, sel.WPARAM, 0)
  finally:
    discard SendMessageW(hwndListFix, WM_SETREDRAW, 1, 0)
    discard InvalidateRect(hwndListFix, nil, TRUE)
  if n > 0:
    let t = textoQtdFixadas(n)
    if getWinText(hwndLblFix) != t: setWinText(hwndLblFix, t)
  if not mostrar and GetFocus() == hwndListFix:   # o foco não pode ficar num controle que some
    discard SetFocus(if painelMsgAberto: hwndListMsg else: hwndListConv)
  alternarCtrl(hwndLblFix, mostrar)
  alternarCtrl(hwndListFix, mostrar)
  if ultimoLayoutW > 0: layoutChat(ultimoLayoutW, ultimoLayoutH)

proc descricaoFixadas*(): string =
  ## Fala do foco quando não há leitor de tela: contagem + linha atual.
  result = textoQtdFixadas(fixadasChat.len)
  let idx = SendMessageW(hwndListFix, LB_GETCURSEL, 0, 0).int
  if idx >= 0 and idx < fixLinhaIds.len: result &= ". " & listaTexto(hwndListFix, idx)

proc irParaUltimaMensagem() =
  ## Foco na última mensagem da conversa (onde se lê quando não dá para escrever).
  discard SetFocus(hwndListMsg)
  let total = SendMessageW(hwndListMsg, LB_GETCOUNT, 0, 0).int
  if total > 0: discard SendMessageW(hwndListMsg, LB_SETCURSEL, (total - 1).WPARAM, 0)

proc atualizarVisibilidadeComposicao() =
  ## Contrato único da barra de baixo: quem pode enviar vê o campo e os botões; quando só admins enviam,
  ## no mesmo lugar fica o aviso "Somente admins podem enviar mensagens neste grupo." (focável, só leitura).
  ## O que some também sai do Tab (alternarCtrl desabilita), e o foco nunca fica num controle escondido.
  # Canal não é grupo: sem campo de escrever e sem o aviso de "só admins".
  let canal = chatAbertoId.endsWith("@newsletter")
  let soAdmins = painelMsgAberto and somenteLeituraCom() and not canal
  let compor = painelMsgAberto and not soAdmins and not canal
  # Canal não tem ligação: o botão Ligar some (e sai do Tab).
  if canal and GetFocus() == hwndBtnLigar: discard SetFocus(hwndBtnMaisOpcoes)
  alternarCtrl(hwndBtnLigar, painelMsgAberto and not canal)
  let aviso = if comAdmin.len == 0: TEXTO_CARREGANDO_PERMISSAO else: TEXTO_SO_ADMINS_ENVIAM
  if getWinText(hwndAvisoSoAdmin) != aviso: setWinText(hwndAvisoSoAdmin, aviso)
  let f = GetFocus()
  alternarCtrl(hwndLblEdit, compor)
  alternarCtrl(hwndEditMsg, compor)
  alternarCtrl(hwndAvisoSoAdmin, soAdmins)
  if soAdmins:
    fecharSeletorMencoes(false)
    # Estava no campo de escrever quando se soube que só admins enviam: vai para a última mensagem.
    if f == hwndEditMsg or f == hwndBtnEmojis or f == hwndBtnAnexar or f == hwndBtnEnviar or f == hwndBtnGravar or f == hwndBtnAudioPc:
      irParaUltimaMensagem()
  elif canal and (f == hwndEditMsg or f == hwndAvisoSoAdmin or f == hwndBtnEmojis or f == hwndBtnAnexar or
                  f == hwndBtnEnviar or f == hwndBtnGravar or f == hwndBtnAudioPc):
    irParaUltimaMensagem()
  elif compor and f == hwndAvisoSoAdmin:
    discard SetFocus(hwndEditMsg)
  atualizarBarraVoz()

proc focarComposicao() =
  ## Área de baixo da conversa: o campo de escrever ou, quando só admins enviam, o aviso.
  if chatAbertoId.endsWith("@newsletter"): irParaUltimaMensagem()
  else: discard SetFocus(if somenteLeituraCom(): hwndAvisoSoAdmin else: hwndEditMsg)

proc textoNaoLidas*(n: int): string =
  if n == 1: t("1 mensagem não lida", "1 unread message", "1 mensaje no leído")
  else: $n & t(" mensagens não lidas", " unread messages", " mensajes no leídos")

proc focarMensagens() =
  ## Entra na lista de mensagens (Shift+Tab do campo, Tab do cabeçalho). Na primeira vez em cada conversa, na
  ## mais antiga não lida ou, sem nenhuma, na mais recente. Depois disso o foco volta sempre para a mensagem em
  ## que o usuário estava (ex.: respondeu com Alt+R e voltou); Ctrl+End leva à mais recente.
  ## A seleção muda antes do foco, para a fala do foco ser a mensagem certa.
  let total = SendMessageW(hwndListMsg, LB_GETCOUNT, 0, 0).int
  if total > 0:
    var sel = SendMessageW(hwndListMsg, LB_GETCURSEL, 0, 0).int
    if not historicoVisitado or sel < 0:
      # Conta em mensagens, não em linhas: o botão de vídeo também é uma linha.
      sel = if naoLidasAoEntrar > 0 and linhaMsg.len > 0: linhaDaMsg(max(0, msgsAtuais.len - naoLidasAoEntrar))
            else: total - 1
      discard SendMessageW(hwndListMsg, LB_SETCURSEL, sel.WPARAM, 0)
    if linhaMsg.len > 0:       # com a lista ainda em "Carregando...", a entrada de verdade é a próxima
      historicoVisitado = true
      naoLidasAoEntrar = 0
  discard SetFocus(hwndListMsg)

proc focarUltimaMensagem() =
  ## Volta da área de baixo para a lista de mensagens, na mensagem selecionada (ou na última).
  discard SetFocus(hwndListMsg)
  let total = SendMessageW(hwndListMsg, LB_GETCOUNT, 0, 0).int
  if total > 0:
    var sel = SendMessageW(hwndListMsg, LB_GETCURSEL, 0, 0).int
    if sel < 0 or sel >= total: sel = total - 1
    discard SendMessageW(hwndListMsg, LB_SETCURSEL, sel.WPARAM, 0)

proc atualizarComunidadeUI*() =
  ## Lista "Grupos da comunidade" (1ª linha = avisos, onde você está) e campo de escrever só para administrador.
  if hwndListCom == 0 or hwndLblCom == 0: return
  let mostrar = painelMsgAberto and comAvisos
  if mostrar:
    let linhaAntes = SendMessageW(hwndListCom, LB_GETCURSEL, 0, 0).int
    discard SendMessageW(hwndListCom, WM_SETREDRAW, 0, 0)
    try:
      discard SendMessageW(hwndListCom, LB_RESETCONTENT, 0, 0)
      comMapa.setLen(0)
      listaAdicionar(hwndListCom, t("Avisos da comunidade — você está aqui", "Community announcements — you are here", "Avisos de la comunidad — estás aquí"))
      comMapa.add(-1)
      var nPart = 0
      for i in 0 ..< comIds.len:
        if comPart[i]: inc nPart
      let nDisp = comIds.len - nPart
      if nPart > 0:
        listaAdicionar(hwndListCom, t("Grupos que você participa (", "Groups you are in (", "Grupos en los que participas (") & $nPart & ")")
        comMapa.add(-2)
        for i in 0 ..< comIds.len:
          if comPart[i]:
            listaAdicionar(hwndListCom, comNomes[i])
            comMapa.add i
      if nDisp > 0:
        listaAdicionar(hwndListCom, t("Outros grupos para participar (", "Other groups you can join (", "Otros grupos para unirte (") & $nDisp & ")")
        comMapa.add(-2)
        for i in 0 ..< comIds.len:
          if not comPart[i]:
            listaAdicionar(hwndListCom, comNomes[i] & (if i < comPedido.len and comPedido[i]: t(" — pedido enviado", " — request sent", " — solicitud enviada")
                                                       else: t(" — disponível para entrar", " — open to join", " — puedes unirte")))
            comMapa.add i
      discard SendMessageW(hwndListCom, LB_SETCURSEL, min(max(linhaAntes, 0), comMapa.len - 1).WPARAM, 0)
    finally:
      discard SendMessageW(hwndListCom, WM_SETREDRAW, 1, 0)
      discard InvalidateRect(hwndListCom, nil, TRUE)
    let rotCom = if comIds.len == 0: t("Grupos da comunidade: nenhum além dos avisos", "Community groups: none besides announcements", "Grupos de la comunidad: ninguno aparte de los avisos")
            elif comIds.len == 1: t("Grupos da comunidade: 1 grupo", "Community groups: 1 group", "Grupos de la comunidad: 1 grupo")
            else: t("Grupos da comunidade: ", "Community groups: ", "Grupos de la comunidad: ") & $comIds.len & t(" grupos", " groups", " grupos")
    if getWinText(hwndLblCom) != rotCom: setWinText(hwndLblCom, rotCom)
  alternarCtrl(hwndLblCom, mostrar)
  alternarCtrl(hwndListCom, mostrar)
  if not mostrar and GetFocus() == hwndListCom:
    discard SetFocus(hwndListMsg)
  atualizarVisibilidadeComposicao()

proc definirTextoEditSilencioso(texto: string, cursorByte: int = -1) =
  ## Atualiza o texto e o cursor de `hwndEditMsg` sem disparar reabertura acidental do seletor de `@`.
  ignorarMudancaEdit = true
  try:
    setWinText(hwndEditMsg, texto)
    let posU16 = if cursorByte >= 0: byteUtf8ParaUtf16(texto, cursorByte) else: byteUtf8ParaUtf16(texto, texto.len)
    discard SendMessageW(hwndEditMsg, EM_SETSEL, posU16.WPARAM, posU16.LPARAM)
  finally:
    ignorarMudancaEdit = false
  sincronizarBotaoEnviar()

proc fecharSeletorMencoes*(anunciar: bool = false) =
  let estavaAberto = mencoesAberto
  mencoesAberto = false
  mencaoEncadeada = false
  mencaoInicioByte = -1
  mencaoCursorByte = -1
  indiceMencao = 0
  ultimoAnunciadoMencao = ""
  candidatosMencao.setLen(0)
  if hwndListMencoes != 0:
    discard SendMessageW(hwndListMencoes, LB_RESETCONTENT, 0, 0)
    discard ShowWindow(hwndListMencoes, SW_HIDE)
    discard EnableWindow(hwndListMencoes, FALSE)
  if anunciar and estavaAberto:
    falar(t("Menção cancelada.", "Mention canceled.", "Mención cancelada."))

proc atualizarListaMencoesUI(abrirVisivel: bool) =
  if hwndListMencoes == 0: return
  discard SendMessageW(hwndListMencoes, WM_SETREDRAW, 0, 0)
  try:
    discard SendMessageW(hwndListMencoes, LB_RESETCONTENT, 0, 0)
    for c in candidatosMencao:
      let rot = if c.jid == JID_MENTION_ALL: "@" & c.nomeExibicao & t(" (todos do grupo)", " (everyone in the group)", " (todos del grupo)")
                else: c.nomeExibicao
      listaAdicionar(hwndListMencoes, rot)
    if candidatosMencao.len > 0:
      if indiceMencao < 0 or indiceMencao >= candidatosMencao.len: indiceMencao = 0
      discard SendMessageW(hwndListMencoes, LB_SETCURSEL, indiceMencao.WPARAM, 0)
  finally:
    discard SendMessageW(hwndListMencoes, WM_SETREDRAW, 1, 0)
    discard InvalidateRect(hwndListMencoes, nil, TRUE)
  mencoesAberto = abrirVisivel and candidatosMencao.len > 0
  if ultimoLayoutW > 0: layoutChat(ultimoLayoutW, ultimoLayoutH)

proc digitosDoParticipante(p: ParticipanteGrupo): string =
  ## Telefone real (só dígitos) do participante: do jid, do número que veio do servidor ou do mapa @lid -> fone.
  ## "" quando não se sabe: os dígitos de um @lid nunca são tratados como telefone.
  let ehLid = p.jid.endsWith("@lid")
  result = if ehLid: "" else: extrairNumeroJid(p.jid)
  if result.len < 8 and not ehLid and p.numero.allCharsInSet(Digits): result = p.numero
  if result.len < 8: result = mapaLidFoneUi.getOrDefault(normalizarJidContato(p.jid))
  if result.len < 8: result = ""

proc reconstruirMapaNomesChatAberto() =
  mapaNomesChatAberto = mapaNomesContatosGlobal
  for p in grupoParticipantesAberto:
    # Menção de quem não está salvo, como o remetente no grupo: "~Perfil número" (nomecontato.nim).
    var pp = p
    let push = if ehNumeroOculto(p.pushname): "" else: p.pushname
    let nm = nomeParaMostrar(identidade(p.nome, push, digitosDoParticipante(p)))
    pp.nomeExibicao = if nm.len > 0: nm else: nomeParaMostrar(p.nomeExibicao)
    registrarParticipanteNoMapa(mapaNomesChatAberto, pp)
  for m in todasMsgs:
    preencherMapaNomesSerializado(mapaNomesChatAberto, m.mencoesNomes, atual = true)
  # @lid com telefone conhecido: menção "@<lid>" (também em mensagens antigas) mostra o nome salvo ou, como no
  # WhatsApp, o telefone real formatado; nunca os dígitos do @lid, o nome público ou o número mascarado gravados.
  for lid, fone in mapaLidFoneUi:
    if fone.len < 8: continue
    var nome = buscarEmMapaPorId(mapaNomesSalvos, fone & "@c.us")
    if nome.len == 0: nome = buscarEmMapaPorId(mapaNomesSalvos, lid)
    let foneFmt = formatarFoneLimpo(fone)
    # "~perfil telefone" já conhecido vale (o WhatsApp mostra os dois), pelo @lid ou pelo telefone: o
    # participante fica no mapa pelo telefone, e gravar só o número no @lid apagava o perfil da menção.
    if nome.len == 0:
      for chave in [lid, fone & "@c.us"]:
        let atual = buscarEmMapaPorId(mapaNomesChatAberto, chave)
        let id = lerNome(atual)
        if id.salvo.len == 0 and id.perfil.len > 0 and id.fone == foneFmt:
          nome = atual
          break
    if nome.len == 0 and lerNome(buscarEmMapaPorId(mapaNomesChatAberto, lid)).fone == foneFmt: continue
    adicionarMapaNomes(mapaNomesChatAberto, lid, if nome.len > 0: nome else: foneFmt)

proc confirmarMencaoSelecionada(encadear: bool) =
  if not mencoesAberto or indiceMencao < 0 or indiceMencao >= candidatosMencao.len: return
  let escolhido = candidatosMencao[indiceMencao]
  let textoAtual = getWinText(hwndEditMsg)
  var iniByte = mencaoInicioByte
  var fimByte = mencaoCursorByte
  if iniByte < 0 or fimByte < iniByte or fimByte > textoAtual.len:
    var selIni, selFim: DWORD
    discard SendMessageW(hwndEditMsg, EM_GETSEL, cast[WPARAM](selIni.addr), cast[LPARAM](selFim.addr))
    let cur = utf16ParaByteUtf8(textoAtual, selFim.int)
    iniByte = cur
    fimByte = cur
  let rotComEspaco = registrarMencao(mencoesAtivas, escolhido)
  let resSub = substituirTrechoMencao(textoAtual, iniByte, fimByte, rotComEspaco)
  definirTextoEditSilencioso(resSub.novoTexto, resSub.novoCursor)

  if encadear and escolhido.jid != JID_MENTION_ALL:
    let restantes = filtrarCandidatos(
      grupoParticipantesAberto, "", mencoesAtivas, meusContatos, grupoSouAdminAberto
    )
    if restantes.len > 0:
      candidatosMencao = restantes
      indiceMencao = 0
      mencaoEncadeada = true
      mencaoInicioByte = resSub.novoCursor
      mencaoCursorByte = resSub.novoCursor
      atualizarListaMencoesUI(true)
      ultimoAnunciadoMencao = candidatosMencao[0].nomeExibicao
      falar(ultimoAnunciadoMencao)
      return
  fecharSeletorMencoes(false)
  if encadear and escolhido.jid != JID_MENTION_ALL:
    falar(t("Todos mencionados.", "Everyone mentioned.", "Todos mencionados."))
  else:
    falar(escolhido.nomeExibicao)

proc navegarSeletorMencoes(delta: int) =
  if not mencoesAberto or candidatosMencao.len == 0: return
  let n = candidatosMencao.len
  indiceMencao = (indiceMencao + delta + n) mod n
  discard SendMessageW(hwndListMencoes, LB_SETCURSEL, indiceMencao.WPARAM, 0)
  falar(candidatosMencao[indiceMencao].nomeExibicao & ", " & $(indiceMencao + 1) & t(" de ", " of ", " de ") & $n)

var
  minhaPresencaChat = ""      ## conversa que recebeu o último aviso de digitando/gravando
  minhaPresencaEstado = 0     ## 0 nada, 1 digitando, 2 gravando áudio
  minhaPresencaEnvio = 0.0
  ultimaDigitacao = 0.0

proc atualizarMinhaPresenca() =
  ## Igual ao celular: enquanto digito ou gravo, a outra pessoa vê; parou, o aviso some.
  var novo = 0
  if chatAbertoId.len > 0 and not chatAbertoId.endsWith("@newsletter"):
    if estadoVoz == 1: novo = 2
    elif epochTime() - ultimaDigitacao < 5.0 and getWinText(hwndEditMsg).strip().len > 0: novo = 1
  if minhaPresencaChat.len > 0 and minhaPresencaChat != chatAbertoId:
    if minhaPresencaEstado != 0: enviarComando(CMD_MINHA_PRESENCA, minhaPresencaChat & SEP_CAMPO & "0")
    minhaPresencaChat = ""
    minhaPresencaEstado = 0
  if novo != minhaPresencaEstado or (novo != 0 and epochTime() - minhaPresencaEnvio >= 10.0):
    if novo != 0 or minhaPresencaEstado != 0:
      enviarComando(CMD_MINHA_PRESENCA, chatAbertoId & SEP_CAMPO & $novo)
    minhaPresencaChat = if novo != 0: chatAbertoId else: ""
    minhaPresencaEstado = novo
    minhaPresencaEnvio = epochTime()
  if novo != 0: discard SetTimer(hwndPai, TIMER_MINHA_PRESENCA_ID, 2000, nil)
  else: discard KillTimer(hwndPai, TIMER_MINHA_PRESENCA_ID)

proc aoDigitarMsg() =
  if ignorarMudancaEdit: return
  if modoEnvio != meEditar:
    ultimaDigitacao = epochTime()
    atualizarMinhaPresenca()
  sincronizarBotaoEnviar()
  if modoEnvio == meEditar or chatAbertoId.len == 0 or not ehGrupoId(chatAbertoId):
    if modoEnvio != meEditar:
      sincronizarMencoesNoTexto(mencoesAtivas, getWinText(hwndEditMsg))
    if mencoesAberto: fecharSeletorMencoes(false)
    return
  let texto = getWinText(hwndEditMsg)
  sincronizarMencoesNoTexto(mencoesAtivas, texto)
  var selIni, selFim: DWORD
  discard SendMessageW(hwndEditMsg, EM_GETSEL, cast[WPARAM](selIni.addr), cast[LPARAM](selFim.addr))
  let curByte = utf16ParaByteUtf8(texto, selFim.int)
  var iniArroba = -1
  var termo = ""
  if capturarTermoMencao(texto, curByte, iniArroba, termo):
    let jaAberto = mencoesAberto
    mencaoEncadeada = false
    mencaoInicioByte = iniArroba
    mencaoCursorByte = curByte
    let cands = filtrarCandidatos(
      grupoParticipantesAberto, termo, mencoesAtivas, meusContatos, grupoSouAdminAberto
    )
    if cands.len > 0:
      candidatosMencao = cands
      if not jaAberto or indiceMencao >= candidatosMencao.len: indiceMencao = 0
      atualizarListaMencoesUI(true)
      let topoNome = candidatosMencao[0].nomeExibicao
      if not jaAberto or topoNome != ultimoAnunciadoMencao:
        ultimoAnunciadoMencao = topoNome
        falar(topoNome)
    elif jaAberto:
      fecharSeletorMencoes(false)
  elif mencoesAberto:
    if not (mencaoEncadeada and curByte == mencaoInicioByte):
      fecharSeletorMencoes(false)

proc focarListaCom() =
  if SendMessageW(hwndListCom, LB_GETCURSEL, 0, 0).int < 0:
    discard SendMessageW(hwndListCom, LB_SETCURSEL, 0, 0)
  discard SetFocus(hwndListCom)

proc sairModoEnvio(avisar: bool = true) =
  ## Cancela "responder" ou "editar": devolve o rótulo e o texto que estava no campo.
  if modoEnvio == meNormal: return
  let eraEdicao = modoEnvio == meEditar
  cancelarModoEnvio()
  if not eraEdicao:
    alvoCitMeta = ("", "", "", false)
    alvoOrigemChat = ""
  setWinText(hwndLblEdit, rotuloCampoMsg())
  if eraEdicao:
    mencoesAtivas = rascunhoMencoesPreEdicao
    rascunhoMencoesPreEdicao.setLen(0)
    definirTextoEditSilencioso(rascunhoPreEdicao)
    sincronizarMencoesNoTexto(mencoesAtivas, rascunhoPreEdicao)
  if avisar: falar(if eraEdicao: t("Edição cancelada.", "Edit canceled.", "Edición cancelada.") else: t("Resposta cancelada.", "Reply canceled.", "Respuesta cancelada."))
