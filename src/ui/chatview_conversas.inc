## Part of chatview.nim (`include`: same module, same variables and same order).
## The list: which rows it shows, the selection, and the chats that arrive from the connection.

proc indiceGuia*(): int =
  if hwndTabs == 0: return TAB_CHATS
  let i = SendMessageW(hwndTabs, TABM_LER_SEL, 0, 0).int
  if i >= 0 and i < TAB_TOTAL: i else: TAB_CHATS

proc indiceFiltro*(): int =
  if hwndRadNaoLidas != 0 and SendMessageW(hwndRadNaoLidas, BM_GETCHECK, 0, 0).int == BST_CHECKED.int:
    FILTER_UNREAD
  elif hwndRadGrupos != 0 and SendMessageW(hwndRadGrupos, BM_GETCHECK, 0, 0).int == BST_CHECKED.int:
    FILTER_GROUPS
  else:
    FILTER_ALL

proc naGuiaConversas*(): bool =
  indiceGuia() == TAB_CHATS

proc abaStatusAtiva*(): bool =
  indiceGuia() == TAB_STATUS

proc abaLigacoesAtiva*(): bool =
  indiceGuia() == TAB_CALLS

proc rotuloBuscaAtual*(): string =
  case indiceGuia()
  of TAB_STATUS: t("Pesquisar nos status", "Search status", "Buscar en estados")
  of TAB_CALLS: t("Pesquisar ligações", "Search calls", "Buscar llamadas")
  of TAB_COMMUNITIES: t("Pesquisar comunidades", "Search communities", "Buscar comunidades")
  of TAB_ARCHIVED: t("Pesquisar conversas arquivadas", "Search archived chats", "Buscar chats archivados")
  of TAB_CHANNELS: t("Pesquisar canais", "Search channels", "Buscar canales")
  else: t("Pesquisar conversas", "Search chats", "Buscar chats")

proc nomeAbaAtual*(): string =
  let i = indiceGuia()
  if i >= 0 and i < TAB_TOTAL: nomesGuias()[i] else: nomesGuias()[0]

proc nomeFiltroAtual*(): string =
  let i = indiceFiltro()
  if i >= 0 and i < FILTER_TOTAL: nomesFiltros()[i] else: nomesFiltros()[0]

proc textoContagemStatus(): string =
  if statusGruposVisiveis.len == 0:
    if carregandoStatus: t("Carregando status...", "Loading status...", "Cargando estados...")
    elif ultimoErroStatusLista.len > 0: ultimoErroStatusLista
    else: t("Nenhum status disponível.", "No status available.", "Ningún estado disponible.")
  elif statusGruposVisiveis.len == 1: t("1 contato com status.", "1 contact with status.", "1 contacto con estado.")
  else: $statusGruposVisiveis.len & t(" contatos com status.", " contacts with status.", " contactos con estado.")

proc renderizarStatusNaListaConv(erroVazio: string = "") =
  ## Exibe os Status diretamente na lista principal (no lugar das conversas) quando a aba Status está ativa.
  discard podarStatusExpiradosMemoria()
  if hwndLblConv != 0: setWinText(hwndLblConv, nomesGuias()[TAB_STATUS])
  definirRotuloBusca(rotuloBuscaAtual())
  if hwndListConv == 0: return
  let q = normalizarBusca(getWinText(hwndEditBusca).strip())
  proc chaveGrupo(g: GrupoStatusUi): string =
    ## Pelo contato (chatId), não pelo nome: o nome muda quando a agenda chega e a seleção não pode pular.
    if g.fromMe: "__meu_status__"
    elif g.indices.len > 0 and g.indices[0] < itensStatus.len: itensStatus[g.indices[0]].chatId
    else: g.contato.toLowerAscii()
  let selAntes = SendMessageW(hwndListConv, LB_GETCURSEL, 0, 0).int
  let nomeSelAntes =
    if selAntes >= 0 and selAntes < statusGruposVisiveis.len and statusGruposVisiveis[selAntes] < gruposStatus.len:
      chaveGrupo(gruposStatus[statusGruposVisiveis[selAntes]])
    else: ""

  chatVisiveis.setLen(0)
  statusGruposVisiveis.setLen(0)
  listaConvIds.setLen(0)
  listaConvLinhas.setLen(0)

  var linhas: seq[string]
  var pos = 0
  for ix, g in gruposStatus:
    if q.len > 0 and q notin normalizarBusca(g.contato): continue
    statusGruposVisiveis.add ix
    linhas.add textoLinhaGrupoStatus(g, itensStatus)
    if nomeSelAntes.len > 0 and chaveGrupo(g) == nomeSelAntes:
      pos = linhas.len - 1

  let novas =
    if linhas.len == 0:
      @[if erroVazio.len > 0: erroVazio
        elif carregandoStatus: t("Carregando status...", "Loading status...", "Cargando estados...")
        else: t("Nenhum status disponível.", "No status available.", "Ningún estado disponible.")]
    else:
      linhas

  let totalAtual = SendMessageW(hwndListConv, LB_GETCOUNT, 0, 0).int
  if totalAtual == novas.len:
    var igual = true
    for i in 0 ..< totalAtual:
      if listaTexto(hwndListConv, i) != novas[i]:
        igual = false
        break
    if igual: return

  discard SendMessageW(hwndListConv, WM_SETREDRAW, 0, 0)
  try:
    replaceListRows(hwndListConv, novas, pos)
    discard SendMessageW(hwndListConv, LB_SETCARETINDEX, pos.WPARAM, 0)
    if nomeSelAntes.len == 0:
      discard SendMessageW(hwndListConv, LB_SETTOPINDEX, 0, 0)
  finally:
    discard SendMessageW(hwndListConv, WM_SETREDRAW, 1, 0)
    discard InvalidateRect(hwndListConv, nil, TRUE)
  if GetFocus() == hwndListConv and pos >= 0:
    notifyWinEvent(EVENT_OBJECT_NAMECHANGE, hwndListConv, OBJID_CLIENT, int32(pos + 1))

proc listaInserirEm(lista: HWND, i: int, texto: string) =
  var w = utf8ToWchar(texto)
  discard SendMessageW(lista, LB_INSERTSTRING, i.WPARAM, cast[LPARAM](w[0].addr))

var
  ultimaAbaFiltro = -1
  ultimaChaveLista = TAB_CHATS * 10 + FILTER_ALL   # where the program starts: -1 kept the search on the first tab change

proc selectedRowId(): string =
  ## Id of the selected row: a chat, a contact, a call or the row of the locked chats.
  let row = SendMessageW(hwndListConv, LB_GETCURSEL, 0, 0).int
  if row >= 0 and row < listaConvIds.len: listaConvIds[row] else: ""

proc textoContagemConversas(): string =
  let tab = indiceGuia()
  if tab == TAB_STATUS: return textoContagemStatus()
  if tab == TAB_CHANNELS: return textoContagemCanais()
  countText(tab, chatVisiveis, buscaContatos.len, getWinText(hwndEditBusca).strip().len > 0)

proc showChatRows(ids, texts: seq[string], pos: int, emptyText: string, fromTop: bool) =
  ## Puts the rows in the list and selects `pos`, touching as little as possible: each change is spoken.
  # Same rows, same selection: leave the list alone. Selecting again (for example when another chat gets a message)
  # makes the screen reader repeat the focused row.
  let shown = if ids.len > 0: texts else: @[emptyText]
  if ids == listaConvIds and shown == listaConvLinhas and
     SendMessageW(hwndListConv, LB_GETCURSEL, 0, 0).int == pos:
    return
  # The list is NEVER empty during the update: the screen reader says "unknown" in an empty focused list. Same chats
  # in the same order: only the changed rows. Otherwise replaceListRows adds the new rows before removing the old.
  discard SendMessageW(hwndListConv, WM_SETREDRAW, 0, 0)
  try:
    let total = SendMessageW(hwndListConv, LB_GETCOUNT, 0, 0).int
    if ids.len == 0:
      replaceListRows(hwndListConv, shown, 0)
    elif total == listaConvIds.len and ids == listaConvIds:
      for i in 0 ..< ids.len:
        if texts[i] != listaConvLinhas[i]:
          discard SendMessageW(hwndListConv, LB_DELETESTRING, i.WPARAM, 0)
          listaInserirEm(hwndListConv, i, texts[i])
    else:
      replaceListRows(hwndListConv, texts, pos)
    listaConvIds = ids
    listaConvLinhas = shown
    if ids.len > 0:
      # Windows moves the selection, the focus caret and the scroll on its own when rows are deleted or inserted.
      # Checking only LB_GETCURSEL left the caret (what the screen reader speaks) at the end of the list. If both are
      # already right, do not repeat: the row would be read twice.
      if SendMessageW(hwndListConv, LB_GETCURSEL, 0, 0).int != pos or
         SendMessageW(hwndListConv, LB_GETCARETINDEX, 0, 0).int != pos:
        discard SendMessageW(hwndListConv, LB_SETCURSEL, pos.WPARAM, 0)
        discard SendMessageW(hwndListConv, LB_SETCARETINDEX, pos.WPARAM, 0)
      if fromTop and pos == 0: discard SendMessageW(hwndListConv, LB_SETTOPINDEX, 0, 0)
  finally:
    discard SendMessageW(hwndListConv, WM_SETREDRAW, 1, 0)
    discard InvalidateRect(hwndListConv, nil, TRUE)

proc aplicarFiltroConversas(manterId: string = "", irParaTopo = false) =
  ## Builds the visible list: chosen tab, filter and search (name or content of the messages).
  ## manterId: chat that stays selected. irParaTopo: selects the first chat (the most recent).
  let tab = indiceGuia()
  let tabChanged = tab != ultimaAbaFiltro
  ultimaAbaFiltro = tab
  if tab == TAB_STATUS:
    renderizarStatusNaListaConv(ultimoErroStatusLista)
    return
  if tab == TAB_CHANNELS:
    renderizarCanaisNaListaConv()
    return
  if hwndLblConv != 0: setWinText(hwndLblConv, nomesGuias()[tab])
  definirRotuloBusca(rotuloBuscaAtual())
  statusGruposVisiveis.setLen(0)

  let filter = if tab == TAB_CHATS: indiceFiltro() else: FILTER_ALL
  if tab != TAB_CHATS or filter != FILTER_ALL or lockedCount(chats) == 0: modoTrancadas = false
  let view = ChatListView(tab: tab, filter: filter, query: normalizarBusca(getWinText(hwndEditBusca).strip()),
                          lockedMode: modoTrancadas, contentHits: buscaIds)
  let visible = visibleRows(chats, addressBook, view)
  chatVisiveis = visible.rows
  buscaContatos = visible.contacts
  var ids, texts: seq[string]
  if tab == TAB_CALLS:
    (ids, texts) = callRows(view.query)
    chatVisiveis = newSeqWith(ids.len, ROW_NO_CHAT)
  else:
    for row in chatVisiveis:
      let entry = rowEntry(row, chats, buscaContatos)
      ids.add entry.id
      texts.add entry.text

  var selected = if manterId.len > 0: manterId elif irParaTopo: "" else: selectedRowId()
  # Coming from another tab, a chat that is not in this one does not decide the position.
  if tabChanged and selected notin ids: selected = ""
  let pos = rowToSelect(ids, selected, SendMessageW(hwndListConv, LB_GETCURSEL, 0, 0).int)
  showChatRows(ids, texts, pos, emptyListText(tab, chats.len > 0, view.query.len > 0), selected.len == 0)

proc refazerLinha(c: var Chat) =
  ## Text of the row, after something in the chat or in the names changed.
  let preview = limparMencoesNoTexto(displayPreview(c.lastText), knownNames, meusContatos)
  c.row = chatRowText(c, preview, (if c.lastTime > 0: horaLocalCurta(c.lastTime) else: ""), int64(epochTime()))

proc prepararLeituraNaoLidas*() =
  ## Atalho que traz a janela. Com uma conversa aberta que tem não lidas, fala quantas são e entra nela na mais
  ## antiga; sem não lidas, o foco continua onde estava. Sem conversa aberta, vai à primeira com não lidas.
  if chatAbertoId.len > 0:
    if naoLidasAoEntrar > 0:
      falar(textoNaoLidas(naoLidasAoEntrar), false)
      historicoVisitado = false
      focarMensagens()
    return
  if hwndListConv == 0: return
  var sel = -1
  for i in 0 ..< chatVisiveis.len:
    let ix = chatVisiveis[i]
    if ix >= 0 and ix < chats.len and chats[ix].unread > 0:
      sel = i
      break
  let total = SendMessageW(hwndListConv, LB_GETCOUNT, 0, 0).int
  if total <= 0: return
  if sel < 0 or sel >= total: sel = 0
  discard SendMessageW(hwndListConv, LB_SETCURSEL, sel.WPARAM, 0)
  discard SetFocus(hwndListConv)

proc atualizarConversasComMeusContatos() =
  if chats.len == 0: return
  for c in chats.mitems: refazerLinha(c)
  aplicarFiltroConversas()

proc listaConvProvisoria*(texto: string) =
  ## Lista de conversas com uma única linha informativa (ex.: "Carregando conversas."), para o leitor
  ## de tela não ler "desconhecido" numa lista vazia. Zera também o estado interno da lista, para
  ## nenhuma linha dela ser confundida com uma conversa real (Enter nela não abre nada).
  chatVisiveis.setLen(0)
  statusGruposVisiveis.setLen(0)
  listaConvIds.setLen(0)
  listaConvLinhas.setLen(0)
  ultimoPayloadChats = ""
  replaceListRows(hwndListConv, [texto], 0)

proc preencherChats*(payload: string, doCache: bool = false) =
  let limpandoProvisoria = payload.len == 0 and ultimoPayloadChats.len == 0 and
                           listaConvIds.len == 0 and SendMessageW(hwndListConv, LB_GETCOUNT, 0, 0).int > 0
  if payload == ultimoPayloadChats and not limpandoProvisoria:
    if not doCache: cacheMostrado = false     # a lista real é igual à salva: nada a refazer
    return
  ultimoPayloadChats = payload

  var novas = parseChats(payload)
  for c in novas:
    if c.id.endsWith("@lid") and c.phone.len >= 8:
      let jLid = normalizarJidContato(c.id)
      if jLid.len > 0: lidPhones[jLid] = c.phone
    if not c.isGroup and c.name.len > 0 and not pareceTelefone(c.name):
      adicionarMapaNomes(knownNames, c.id, c.name)
  for c in novas.mitems: refazerLinha(c)

  # Lista salva (cache) é só uma prévia: quando a lista real chega pela primeira vez, a seleção volta
  # ao topo (conversa mais recente) em vez de ficar presa na que estava no topo do cache antigo.
  let soltarSelecao = (not doCache) and cacheMostrado
  if doCache: cacheMostrado = true
  elif soltarSelecao: cacheMostrado = false
  # The sync brought new chats and the selection was on the last one of the list: back to the first (the most recent).
  # Anywhere else the selected row stays the same. Calls and search results keep their place.
  let naUltima = chatVisiveis.len > 1 and SendMessageW(hwndListConv, LB_GETCURSEL, 0, 0).int == chatVisiveis.high and
                 chatVisiveis[^1] in 0 ..< chats.len and getWinText(hwndEditBusca).strip().len == 0
  let irParaTopo = soltarSelecao or (naUltima and novas.len > chats.len)   # deleting a chat does not go to the top

  chats = novas
  reaplicarNomesStatusPelaLista()   # Status que ficaram só com o número ganham o nome que a conversa agora tem
  block nomeDoAberto:   # nome salvo ou PushName podem chegar depois de abrir a conversa: o cabeçalho acompanha
    let ix = chats.find(chatAbertoId)
    if chatAbertoId.len == 0 or ehGrupoId(chatAbertoId) or ix < 0 or chats[ix].name.len == 0: break nomeDoAberto
    # O nome com que abriu (ex.: de um grupo) vale mais que uma lista que ainda só tem o número.
    if chats[ix].name != chatAbertoNome and not (soNumero(chats[ix].name) and chatAbertoNome.startsWith("~")):
      chatAbertoNome = chats[ix].name
      atualizarTextoCabecalho()
  atualizarEstadoProprioAberto()
  aplicarFiltroConversas(irParaTopo = irParaTopo)
  atualizarNomeChamada()

  if chatsPrimeiraCarga:
    chatsPrimeiraCarga = false
    if chatVisiveis.len > 0 and IsWindowVisible(hwndListConv) != 0:
      discard SetFocus(hwndListConv)

proc entrarTrancadas() =
  if not mayOpenLockedChats(hwndPai, hwndListConv): return
  modoTrancadas = true
  aplicarFiltroConversas(irParaTopo = true)
  let n = lockedCount(chats)
  falar(t("Conversas trancadas, ", "Locked chats, ", "Chats bloqueados, ") & $n &
        (if n == 1: t(" conversa. Esc volta.", " chat. Escape goes back.", " chat. Esc vuelve.")
         else: t(" conversas. Esc volta.", " chats. Escape goes back.", " chats. Esc vuelve.")) &
        (if not hasSecretCode():
           t(" Sem código secreto: para proteger, crie um no celular, em Conversas trancadas, Configurações, " &
             "com o LiteZapp aberto.",
             " No secret code: to protect them, create one on your phone, in Locked chats, Settings, " &
             "with LiteZapp open.",
             " Sin código secreto: para protegerlos, crea uno en el teléfono, en Chats bloqueados, Ajustes, " &
             "con LiteZapp abierto.")
         else: ""), false)

proc sairTrancadas() =
  modoTrancadas = false
  aplicarFiltroConversas(irParaTopo = true)
  falar(t("Conversas.", "Chats.", "Chats."), false)

