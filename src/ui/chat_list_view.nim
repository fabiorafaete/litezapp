## Fills the main list of each tab and keeps the selected row.

import winim/lean
import std/[strutils, tables, sets, sequtils]
import accessibility, winutil, wppapi, message_kinds, call_screen_window, mentions, status_data, status_sync,
  chat_list, calls_tab, locked_chats, saved_contacts, list_marks, i18n
import channels_tab, chat_access, chat_controls, chat_header, chat_layout, chat_list_state, chat_tab_info,
  chat_windows, message_rows, open_chat_state
from std/times import epochTime

proc renderStatuses*(erroVazio: string = "") =
  ## Exibe os Status diretamente na lista principal (no lugar das conversas) quando a aba Status está ativa.
  discard podarStatusExpiradosMemoria()
  if hwndChatHeader != 0: setWinText(hwndChatHeader, tabNames()[TAB_STATUS])
  setSearchLabel(currentSearchLabel())
  if hwndChatList == 0: return
  let q = normalizarBusca(getWinText(hwndEditSearch).strip())
  proc chaveGrupo(g: GrupoStatusUi): string =
    ## Pelo contato (chatId), não pelo nome: o nome muda quando a agenda chega e a seleção não pode pular.
    if g.fromMe: "__meu_status__"
    elif g.indices.len > 0 and g.indices[0] < itensStatus.len: itensStatus[g.indices[0]].chatId
    else: g.contato.toLowerAscii()
  let selAntes = SendMessageW(hwndChatList, LB_GETCURSEL, 0, 0).int
  let nomeSelAntes =
    if selAntes >= 0 and selAntes < statusGruposVisiveis.len and statusGruposVisiveis[selAntes] < gruposStatus.len:
      chaveGrupo(gruposStatus[statusGruposVisiveis[selAntes]])
    else: ""

  visibleChats.setLen(0)
  statusGruposVisiveis.setLen(0)
  chatRowIds.setLen(0)
  chatRowTexts.setLen(0)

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

  let totalAtual = SendMessageW(hwndChatList, LB_GETCOUNT, 0, 0).int
  if totalAtual == novas.len:
    var igual = true
    for i in 0 ..< totalAtual:
      if listaTexto(hwndChatList, i) != novas[i]:
        igual = false
        break
    if igual: return

  discard SendMessageW(hwndChatList, WM_SETREDRAW, 0, 0)
  try:
    replaceListRows(hwndChatList, novas, pos)
    discard SendMessageW(hwndChatList, LB_SETCARETINDEX, pos.WPARAM, 0)
    if nomeSelAntes.len == 0:
      discard SendMessageW(hwndChatList, LB_SETTOPINDEX, 0, 0)
  finally:
    discard SendMessageW(hwndChatList, WM_SETREDRAW, 1, 0)
    discard InvalidateRect(hwndChatList, nil, TRUE)
  if GetFocus() == hwndChatList and pos >= 0:
    notifyWinEvent(EVENT_OBJECT_NAMECHANGE, hwndChatList, OBJID_CLIENT, int32(pos + 1))

proc selectedRowId(): string =
  ## Id of the selected row: a chat, a contact, a call or the row of the locked chats.
  let row = SendMessageW(hwndChatList, LB_GETCURSEL, 0, 0).int
  if row >= 0 and row < chatRowIds.len: chatRowIds[row] else: ""

proc insertListRow(lista: HWND, i: int, texto: string) =
  var w = utf8ToWchar(texto)
  discard SendMessageW(lista, LB_INSERTSTRING, i.WPARAM, cast[LPARAM](w[0].addr))

proc showChatRows(ids, texts: seq[string], pos: int, emptyText: string, fromTop: bool) =
  ## Puts the rows in the list and selects `pos`, touching as little as possible: each change is spoken.
  # Same rows, same selection: leave the list alone. Selecting again (for example when another chat gets a message)
  # makes the screen reader repeat the focused row.
  let shown = if ids.len > 0: texts else: @[emptyText]
  if ids == chatRowIds and shown == chatRowTexts and
     SendMessageW(hwndChatList, LB_GETCURSEL, 0, 0).int == pos:
    return
  # The list is NEVER empty during the update: the screen reader says "unknown" in an empty focused list. Same chats
  # in the same order: only the changed rows. Otherwise replaceListRows adds the new rows before removing the old.
  discard SendMessageW(hwndChatList, WM_SETREDRAW, 0, 0)
  try:
    let total = SendMessageW(hwndChatList, LB_GETCOUNT, 0, 0).int
    if ids.len == 0:
      replaceListRows(hwndChatList, shown, 0)
    elif total == chatRowIds.len and ids == chatRowIds:
      for i in 0 ..< ids.len:
        if texts[i] != chatRowTexts[i]:
          discard SendMessageW(hwndChatList, LB_DELETESTRING, i.WPARAM, 0)
          insertListRow(hwndChatList, i, texts[i])
    else:
      replaceListRows(hwndChatList, texts, pos)
    chatRowIds = ids
    chatRowTexts = shown
    if ids.len > 0:
      # Windows moves the selection, the focus caret and the scroll on its own when rows are deleted or inserted.
      # Checking only LB_GETCURSEL left the caret (what the screen reader speaks) at the end of the list. If both are
      # already right, do not repeat: the row would be read twice.
      if SendMessageW(hwndChatList, LB_GETCURSEL, 0, 0).int != pos or
         SendMessageW(hwndChatList, LB_GETCARETINDEX, 0, 0).int != pos:
        discard SendMessageW(hwndChatList, LB_SETCURSEL, pos.WPARAM, 0)
        discard SendMessageW(hwndChatList, LB_SETCARETINDEX, pos.WPARAM, 0)
      if fromTop and pos == 0: discard SendMessageW(hwndChatList, LB_SETTOPINDEX, 0, 0)
  finally:
    discard SendMessageW(hwndChatList, WM_SETREDRAW, 1, 0)
    discard InvalidateRect(hwndChatList, nil, TRUE)

proc forgetMarksOfOtherList(tab, filter: int) =
  ## The marks belong to the tab and the filter where they were made.
  let key = tab * 100 + filter * 10 + lockedMode.ord
  if key == marksListKey: return
  marksListKey = key
  chatMarks.setLen(0)
  chatRange = MarkRange()

proc applyChatFilter*(manterId: string = "", irParaTopo = false) =
  ## Builds the visible list: chosen tab, filter and search (name or content of the messages).
  ## manterId: chat that stays selected. irParaTopo: selects the first chat (the most recent).
  let tab = tabIndex()
  let tabChanged = tab != lastFilterTab
  lastFilterTab = tab
  if tab in [TAB_STATUS, TAB_CHANNELS]: forgetMarksOfOtherList(tab, 0)
  if tab == TAB_STATUS:
    renderStatuses(ultimoErroStatusLista)
    return
  if tab == TAB_CHANNELS:
    renderChannels()
    return
  if hwndChatHeader != 0: setWinText(hwndChatHeader, tabNames()[tab])
  setSearchLabel(currentSearchLabel())
  statusGruposVisiveis.setLen(0)

  let filter = if tab == TAB_CHATS: filterIndex() else: FILTER_ALL
  if tab != TAB_CHATS or filter != FILTER_ALL or lockedCount(chats) == 0: lockedMode = false
  forgetMarksOfOtherList(tab, filter)
  let view = ChatListView(tab: tab, filter: filter, query: normalizarBusca(getWinText(hwndEditSearch).strip()),
                          lockedMode: lockedMode, contentHits: searchIds)
  let visible = visibleRows(chats, searchableContacts(), view)
  visibleChats = visible.rows
  searchContacts = visible.contacts
  var ids, texts: seq[string]
  if tab == TAB_CALLS:
    (ids, texts) = callRows(view.query)
    visibleChats = newSeqWith(ids.len, ROW_NO_CHAT)
  else:
    for row in visibleChats:
      let entry = rowEntry(row, chats, searchContacts)
      ids.add entry.id
      texts.add(if entry.id in chatMarks: t("Selecionada, ", "Selected, ", "Seleccionado, ") & entry.text else: entry.text)
  # Only what is on the list stays marked, also in a search: no action reaches a chat that the person does not find.
  if chatMarks.len > 0: chatMarks.keepMarks(ids)

  var selected = if manterId.len > 0: manterId elif irParaTopo: "" else: selectedRowId()
  # Coming from another tab, a chat that is not in this one does not decide the position.
  if tabChanged and selected notin ids: selected = ""
  let pos = rowToSelect(ids, selected, SendMessageW(hwndChatList, LB_GETCURSEL, 0, 0).int)
  showChatRows(ids, texts, pos, emptyListText(tab, filter, chats.len > 0, view.query.len > 0), selected.len == 0)

proc rowTextNow(c: Chat, withCommunity = true): string =
  let preview = limparMencoesNoTexto(displayPreview(c.lastText), knownNames, myContacts)
  chatRowText(c, preview, (if c.lastTime > 0: horaLocalCurta(c.lastTime) else: ""), int64(epochTime()), withCommunity)

proc rebuildChatRow*(c: var Chat) =
  ## Text of the row, after something in the chat or in the names changed.
  c.row = rowTextNow(c)

proc communityGroupRow*(id, name: string): string =
  ## A group the person is in, in the lists of its community: the same as in the chat list, with the last message and
  ## the unread count. Only the name when there is no chat yet, or when it is locked.
  let i = chats.find(id)
  if i < 0 or chats[i].locked: name else: rowTextNow(chats[i], withCommunity = false)

proc mergeMyContactsIntoChats*() =
  if chats.len == 0: return
  for c in chats.mitems: rebuildChatRow(c)
  applyChatFilter()

proc setMyContacts*(payload: string) =
  myContacts.clear()
  for parte in payload.split(SEP_CAMPO):
    let n = normalizeContactId(parte)
    if n.len > 0: myContacts.incl n
  refreshOpenChatIsOwn()
  if shownMessages.len > 0: redrawMarks(-1)
  if chats.len > 0: mergeMyContactsIntoChats()

proc statusCountText*(): string =
  if statusGruposVisiveis.len == 0:
    if carregandoStatus: t("Carregando status...", "Loading status...", "Cargando estados...")
    elif ultimoErroStatusLista.len > 0: ultimoErroStatusLista
    else: t("Nenhum status disponível.", "No status available.", "Ningún estado disponible.")
  elif statusGruposVisiveis.len == 1: t("1 contato com status.", "1 contact with status.", "1 contacto con estado.")
  else: $statusGruposVisiveis.len & t(" contatos com status.", " contacts with status.", " contactos con estado.")

proc chatCountText*(): string =
  let tab = tabIndex()
  if tab == TAB_STATUS: return statusCountText()
  if tab == TAB_CHANNELS: return channelCountText()
  countText(tab, (if tab == TAB_CHATS: filterIndex() else: FILTER_ALL), visibleChats, searchContacts.len, getWinText(hwndEditSearch).strip().len > 0)

proc prepareUnreadReading*() =
  ## Atalho que traz a janela. Com uma conversa aberta que tem não lidas, entra nela na linha que diz quantas
  ## são, acima da mais antiga; sem não lidas, o foco continua onde estava. Sem conversa aberta, vai à primeira com não lidas.
  if openChatId.len > 0:
    if unreadOnEntry > 0:
      historyVisited = false
      focusMessages()
    return
  if hwndChatList == 0: return
  var sel = -1
  for i in 0 ..< visibleChats.len:
    let ix = visibleChats[i]
    if ix >= 0 and ix < chats.len and chats[ix].unread > 0:
      sel = i
      break
  let total = SendMessageW(hwndChatList, LB_GETCOUNT, 0, 0).int
  if total <= 0: return
  if sel < 0 or sel >= total: sel = 0
  discard SendMessageW(hwndChatList, LB_SETCURSEL, sel.WPARAM, 0)
  discard SetFocus(hwndChatList)

proc chatListIsProvisional*(texto: string) =
  ## Lista de conversas com uma única linha informativa (ex.: "Carregando conversas."), para o leitor
  ## de tela não ler "desconhecido" numa lista vazia. Zera também o estado interno da lista, para
  ## nenhuma linha dela ser confundida com uma conversa real (Enter nela não abre nada).
  visibleChats.setLen(0)
  statusGruposVisiveis.setLen(0)
  chatRowIds.setLen(0)
  chatRowTexts.setLen(0)
  lastChatsPayload = ""
  replaceListRows(hwndChatList, [texto], 0)

proc fillChats*(payload: string, doCache: bool = false) =
  let limpandoProvisoria = payload.len == 0 and lastChatsPayload.len == 0 and
                           chatRowIds.len == 0 and SendMessageW(hwndChatList, LB_GETCOUNT, 0, 0).int > 0
  if payload == lastChatsPayload and not limpandoProvisoria:
    if not doCache: cacheShown = false     # a lista real é igual à salva: nada a refazer
    return
  lastChatsPayload = payload

  var novas = parseChats(payload)
  for c in novas:
    if c.id.endsWith("@lid") and c.phone.len >= 8:
      let jLid = normalizarJidContato(c.id)
      if jLid.len > 0: lidPhones[jLid] = c.phone
    if not c.isGroup and c.name.len > 0 and not pareceTelefone(c.name):
      adicionarMapaNomes(knownNames, c.id, c.name)
  for c in novas.mitems: rebuildChatRow(c)

  # Lista salva (cache) é só uma prévia: quando a lista real chega pela primeira vez, a seleção volta
  # ao topo (conversa mais recente) em vez de ficar presa na que estava no topo do cache antigo.
  let soltarSelecao = (not doCache) and cacheShown
  if doCache: cacheShown = true
  elif soltarSelecao: cacheShown = false
  # The sync brought new chats and the selection was on the last one of the list: back to the first (the most recent).
  # Anywhere else the selected row stays the same. Calls and search results keep their place.
  let naUltima = visibleChats.len > 1 and SendMessageW(hwndChatList, LB_GETCURSEL, 0, 0).int == visibleChats.high and
                 visibleChats[^1] in 0 ..< chats.len and getWinText(hwndEditSearch).strip().len == 0
  let irParaTopo = soltarSelecao or (naUltima and novas.len > chats.len)   # deleting a chat does not go to the top

  chats = novas
  reaplicarNomesStatusPelaLista()   # Status que ficaram só com o número ganham o nome que a conversa agora tem
  block nomeDoAberto:   # nome salvo ou PushName podem chegar depois de abrir a conversa: o cabeçalho acompanha
    let ix = chats.find(openChatId)
    if openChatId.len == 0 or isGroupId(openChatId) or ix < 0 or chats[ix].name.len == 0: break nomeDoAberto
    # O nome com que abriu (ex.: de um grupo) vale mais que uma lista que ainda só tem o número.
    if chats[ix].name != openChatName and not (soNumero(chats[ix].name) and openChatName.startsWith("~")):
      openChatName = chats[ix].name
      refreshHeaderText()
  refreshOpenChatIsOwn()
  applyChatFilter(irParaTopo = irParaTopo)
  atualizarNomeChamada()

  if firstChatsLoad:
    firstChatsLoad = false
    if visibleChats.len > 0 and IsWindowVisible(hwndChatList) != 0:
      discard SetFocus(hwndChatList)

proc enterLockedChats*() =
  if not mayOpenLockedChats(hwndChatParent, hwndChatList): return
  lockedMode = true
  applyChatFilter(irParaTopo = true)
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

proc leaveLockedChats*() =
  lockedMode = false
  applyChatFilter(irParaTopo = true)
  falar(t("Conversas.", "Chats.", "Chats."), false)
