## The message list: building it, older pages and moving to the oldest or the newest.

import winim/lean
import std/[strutils, tables]
import accessibility, winutil, wppapi, message_tools, message_kinds, sounds, transcription, i18n
import chat_windows, group_state, link_video_rows, media_state, message_rows, open_chat_state, unread_row,
  voice_playback

const
  MESSAGE_WINDOW = 150
  WHOLE_CHAT = 20000        ## a chat never keeps more than this (MAX_MSGS_CHAT in the connection)
  UNREAD_ROW_ID = "\x01unread"   ## stands for the row of unread messages where the id of the selected message is expected
  MESSAGES_PER_PAGE* = 30   ## carga inicial e cada página lida do SQLite ao rolar para cima

proc indexInLoaded*(id: string): int =
  for i in 0 ..< loadedMessages.len:
    if loadedMessages[i].id == id: return i
  -1

proc unreadIndex(): int =
  ## Loaded message that the row of unread messages goes above (-1 = no row).
  if unreadMarker.firstId.len == 0: return -1
  result = indexInLoaded(unreadMarker.firstId)
  if result < 0:                  # the same message may come back with its id written in another way
    let base = idBaseMsg(unreadMarker.firstId)
    for i in countdown(loadedMessages.high, 0):
      if loadedMessages[i].id.len > 0 and idBaseMsg(loadedMessages[i].id) == base: return i

proc selectionNow(): tuple[id: string, atEnd: bool] =
  ## Selected message, and whether the list follows the newest one.
  let row = SendMessageW(hwndMessageList, LB_GETCURSEL, 0, 0).int
  if isUnreadRow(row): return (UNREAD_ROW_ID, false)
  let i = selectedMessageIndex()
  result.id = if i >= 0 and i < shownMessages.len: shownMessages[i].id else: ""
  result.atEnd = i < 0 or i >= shownMessages.len - 1

proc startOfWindow(): int =
  ## First message on screen when the chat opens: the newest ones, and all the unread ones.
  result = max(0, loadedMessages.len - MESSAGE_WINDOW)
  let unread = unreadIndex()
  if unread >= 0: result = min(result, unread)

proc rebuildMessageList*(inicio: int, selId: string, irParaFim: bool) =
  let ini = max(0, min(inicio, max(loadedMessages.len - 1, 0)))
  # Mesma janela com mensagens novas no fim e/ou linhas alteradas: troca só essas linhas e acrescenta
  # as novas. Sem LB_RESETCONTENT o leitor de tela não perde a posição e a lista não pisca.
  let nAnt = shownMessages.len
  let linhaSel = SendMessageW(hwndMessageList, LB_GETCURSEL, 0, 0).int
  loadVideoTitles(loadedMessages.toOpenArray(ini, loadedMessages.high))
  var linhas: seq[string]           # one row per message, and the row of unread messages
  var rowMessages: seq[int]
  let unreadAt = unreadIndex()
  for i in ini ..< loadedMessages.len:
    if i == unreadAt:
      linhas.add unreadText(unreadMarker.count)
      rowMessages.add UNREAD_ROW
    linhas.add fullRowText(loadedMessages[i])
    rowMessages.add i - ini
  var incremental = nAnt > 0 and loadedMessages.len - ini >= nAnt and messageOfRow.len >= nAnt and
                    screenRows.len == messageOfRow.len and
                    SendMessageW(hwndMessageList, LB_GETCOUNT, 0, 0).int == messageOfRow.len
  if incremental:
    # The row of unread messages left its place: only that row goes away.
    let oldUnread = messageOfRow.find(UNREAD_ROW)
    if oldUnread >= 0 and rowMessages.find(UNREAD_ROW) != oldUnread:
      discard SendMessageW(hwndMessageList, LB_DELETESTRING, oldUnread.WPARAM, 0)
      messageOfRow.delete(oldUnread)
      screenRows.delete(oldUnread)
    incremental = rowMessages.len >= messageOfRow.len and rowMessages[0 ..< messageOfRow.len] == messageOfRow
  if incremental:
    for i in 0 ..< nAnt:
      if not sameMessage(shownMessages[i], loadedMessages[ini + i]):
        incremental = false
        break
  # Lista visível: cada LB_ADDSTRING acorda o NVDA na hora. Num grupo isso segura a interface
  # por vários segundos. Esconde, enche e mostra de novo sem ativar; o leitor vê só o item focado.
  let esconder = not incremental and IsWindowVisible(hwndMessageList) != 0
  let tinhaFoco = esconder and GetFocus() == hwndMessageList
  if esconder: discard ShowWindow(hwndMessageList, SW_HIDE)
  discard SendMessageW(hwndMessageList, WM_SETREDRAW, 0, 0)
  try:
    if incremental:
      shownMessages = loadedMessages[ini .. ^1]
      let rowsBefore = messageOfRow.len
      for i in 0 ..< rowsBefore:
        if linhas[i] != screenRows[i] and not holdRow(i): replaceMessageRow(hwndMessageList, i, linhas[i])
      for i in rowsBefore ..< linhas.len:
        listaAdicionar(hwndMessageList, linhas[i])
        screenRows.add linhas[i]
        messageOfRow.add rowMessages[i]
    else:
      discard SendMessageW(hwndMessageList, LB_RESETCONTENT, 0, 0)
      shownMessages.setLen(0)
      if loadedMessages.len > 0: shownMessages = loadedMessages[ini .. ^1]
      messageOfRow.setLen(0)
      screenRows.setLen(0)
      for i in 0 ..< linhas.len:
        listaAdicionar(hwndMessageList, linhas[i])
        screenRows.add linhas[i]
        messageOfRow.add rowMessages[i]
      if shownMessages.len == 0: showListNotice(t("Carregando...", "Loading...", "Cargando..."))
    firstVisibleId = if shownMessages.len > 0: shownMessages[0].id else: ""
    var sel = -1
    if selId == UNREAD_ROW_ID:
      sel = messageOfRow.find(UNREAD_ROW)
      # The row is gone: the message that was below it took its place.
      if sel < 0 and linhaSel >= 0 and messageOfRow.len > 0: sel = min(linhaSel, messageOfRow.len - 1)
    elif selId.len > 0:
      # Uma seleção explícita (ex.: respondendo a uma mensagem) vale mais que "ir para o fim":
      # só cai para a última linha se a mensagem com esse id realmente não existir mais na janela.
      for i, m in shownMessages:
        if m.id == selId:
          sel = rowOfMessage(i)
          break
      if sel < 0:
        # A mesma mensagem pode voltar com o id escrito de outro jeito (com ou sem _out, @lid ou @c.us).
        let base = idBaseMsg(selId)
        for i, m in shownMessages:
          if m.id.len > 0 and idBaseMsg(m.id) == base:
            sel = rowOfMessage(i)
            break
      # Ela saiu da lista (apagada): fica na vizinha do mesmo lugar, em vez de pular para o fim.
      if sel < 0 and not irParaFim and linhaSel >= 0 and messageOfRow.len > 0: sel = min(linhaSel, messageOfRow.len - 1)
    if sel < 0 and messageOfRow.len > 0: sel = messageOfRow.len - 1
    # Só mexe na seleção se ela realmente mudou: reafirmar o mesmo índice sem necessidade faz o leitor
    # de tela reler a linha em foco toda vez que a lista se refaz (ex.: recibo chegando em segundo plano).
    if sel >= 0 and SendMessageW(hwndMessageList, LB_GETCURSEL, 0, 0).int != sel:
      discard SendMessageW(hwndMessageList, LB_SETCURSEL, sel.WPARAM, 0)
  finally:
    discard SendMessageW(hwndMessageList, WM_SETREDRAW, 1, 0)
    if esconder: discard ShowWindow(hwndMessageList, SW_SHOWNA)
    if tinhaFoco: discard SetFocus(hwndMessageList)
    discard InvalidateRect(hwndMessageList, nil, TRUE)
  releaseHeldRows()               # the selection may have moved to another row
  refreshPlayButton()
  requestMissingTitles()

proc localMessages(): seq[MsgUi] =
  for s in outgoingRows:
    if s.chat == openChatId:
      result.add MsgUi(chave: s.chave, remetente: t("Você", "You", "Tú"), texto: s.rotulo, euMesmo: true,
                       ehAudio: kindFromLabel(s.rotulo) == "ptt", ack: s.ack,
                       mencionados: s.meta.mencionados, citAutor: s.meta.citAutor,
                       citTexto: s.meta.citTexto, citTipo: s.meta.citTipo, citEu: s.meta.citEu)

proc refreshLocalMessages*() =
  if openChatId.len == 0: return
  let (selId, estavaNoFim) = selectionNow()
  var reais: seq[MsgUi]
  for m in loadedMessages:
    if m.chave.len == 0: reais.add m
  let sending = localMessages()
  if sending.len > 0:              # the person is writing here: nothing above is unread any more
    unreadMarker = UnreadMarker()
    unreadToPlace = 0
  loadedMessages = reais & sending
  var inicio = if firstVisibleId.len > 0: indexInLoaded(firstVisibleId) else: -1
  if inicio < 0: inicio = max(0, loadedMessages.len - MESSAGE_WINDOW)
  rebuildMessageList(inicio, selId, estavaNoFim)

proc dropDeliveredOutgoing*(chat: string) =
  var restantes: seq[OutgoingRow]
  for s in outgoingRows:
    if not (s.pronta and s.chat == chat): restantes.add s
  outgoingRows = restantes

proc loadFromDatabase(limit: int): string =
  ## Puts up to `limit` older messages, read from SQLite, before the loaded ones. Returns the id of the one right
  ## above the old first message ("" = there was nothing older).
  if openChatId.len == 0 or loadedMessages.len == 0 or loadedMessages[0].id.len == 0: return ""
  let corpo = payloadMsgsLocal(openChatId, limit, loadedMessages[0].id)
  let p = corpo.split(SEP_GRUPO, 1)
  if p.len < 2: return ""
  var velhas: seq[MsgUi]
  let comparar = min(loadedMessages.len, 100)   # repetidas só existem na borda (mesmo horário)
  for m in parseMessages(p[1], openChatNames):
    var repetida = false
    for i in 0 ..< comparar:
      if sameMessage(loadedMessages[i], m):
        repetida = true
        break
    if not repetida: velhas.add m
  if velhas.len == 0 or velhas[^1].id.len == 0: return ""
  result = velhas[^1].id
  loadedMessages = velhas & loadedMessages

proc refreshOlderNames(msgs: var seq[MsgUi], tailStart: int) =
  ## The part that arrived has the names of now (a contact saved or found later): the older messages follow it.
  if tailStart <= 0: return
  var names = initTable[string, string]()
  for i in tailStart ..< msgs.len:
    if msgs[i].remJid.len > 0: names[msgs[i].remJid] = msgs[i].remetente
  for i in 0 ..< tailStart:
    if names.hasKey(msgs[i].remJid): msgs[i].remetente = names[msgs[i].remJid]

proc placeUnreadRow(lastBefore: string, wholePart: bool) =
  ## Puts the row of unread messages above the first one when the chat opens, and follows what arrives with it open.
  ## `lastBefore` = newest message that was already here ("" = the chat has just opened).
  if unreadToPlace > 0:
    let (marker, complete) = markerOnOpen(loadedMessages, unreadToPlace)
    unreadMarker = marker
    # The first part is the local history; the second brings everything that this computer has.
    if complete or (wholePart and lastBefore.len > 0): unreadToPlace = 0
    return
  if lastBefore.len == 0: return
  let last = indexInLoaded(lastBefore)
  if last < 0 or last == loadedMessages.high: return
  let row = SendMessageW(hwndMessageList, LB_GETCURSEL, 0, 0).int
  let before = unreadMarker
  unreadMarker = markerOnArrival(before, loadedMessages.toOpenArray(last + 1, loadedMessages.high),
    passed = historyVisited and row > messageOfRow.find(UNREAD_ROW), away = GetForegroundWindow() != hwndChatParent)
  if unreadMarker.count > 0 and unreadMarker != before: unreadOnEntry = unreadMarker.count

proc fillMessages*(payload: string) =
  if payload == lastMessagesPayload: return
  # "+chat": só o trecho final da conversa (a 1ª mensagem já está em tela); o resto é mantido.
  let cauda = payload.len > 0 and payload[0] == '+'
  let p = (if cauda: payload[1 .. ^1] else: payload).split(SEP_GRUPO, 1)
  if p.len < 2 or p[0] != openChatId: return
  lastMessagesPayload = payload

  var novas = parseMessages(p[1], openChatNames)

  dropDeliveredOutgoing(p[0])
  if cauda and novas.len == 0: return
  if novas.len == 0:
    var haReais = false
    for m in loadedMessages:
      if m.chave.len == 0:
        haReais = true
        break
    if haReais:
      # A conversa foi apagada/esvaziada no WhatsApp: a tela acompanha.
      resetHistory()
      shownMessages.setLen(0)
      messageOfRow.setLen(0)
      if localMessages().len > 0: refreshLocalMessages()
      else: showListNotice(t("Nenhuma mensagem nesta conversa.", "No messages in this chat.", "Ningún mensaje en este chat."))
    elif localMessages().len > 0: refreshLocalMessages()
    elif messageOfRow.len == 0 and loadedMessages.len == 0:
      showListNotice(t("Nenhuma mensagem nesta conversa.", "No messages in this chat.", "Ningún mensaje en este chat."))   # troca o "Carregando..."
    return

  # O 1º payload do thread depois de abrir traz só as 300 mais novas. Se o usuário já rolou além
  # disso lendo páginas locais, não deixa o histórico encolher (nem a lista pular).
  var tailStart = 0                # where the part that just arrived begins
  if awaitingFirstPayload or cauda:
    if not cauda: awaitingFirstPayload = false
    if loadedMessages.len > 0:
      for i in countdown(loadedMessages.high, 0):   # no trecho final a âncora está perto do fim
        if sameMessage(loadedMessages[i], novas[0]):
          if i > 0: novas = loadedMessages[0 ..< i] & novas
          tailStart = i
          break

  let (selId, estavaNoFim) = selectionNow()
  let primeiroAntes = firstVisibleId
  var idUltimaAntes = ""
  for i in countdown(loadedMessages.high, 0):
    if loadedMessages[i].chave.len == 0:
      idUltimaAntes = loadedMessages[i].id
      break
  var transAntigas = initTable[string, tuple[txt: string, emCurso: bool]]()
  for m in loadedMessages:
    if m.id.len > 0 and (m.transcricao.len > 0 or m.transcrevendo):
      transAntigas[m.id] = (m.transcricao, m.transcrevendo)
  for m in novas.mitems:
    if m.id.len == 0: continue
    if awaitingTranscriptAudio.hasKey(m.id) or transcricaoEmAndamento(m.id):
      m.transcrevendo = true
    elif transAntigas.hasKey(m.id):
      if m.transcricao.len == 0 and transAntigas[m.id].txt.len > 0:
        m.transcricao = transAntigas[m.id].txt
      if transAntigas[m.id].emCurso and m.transcricao.len == 0:
        m.transcrevendo = true
  if cauda: refreshOlderNames(novas, tailStart)
  # A chat at the limit: the oldest ones already left the database, so they leave here too.
  let excess = novas.len - WHOLE_CHAT
  var lostFirst = false
  if excess > 0:
    for i in 0 ..< excess: lostFirst = lostFirst or novas[i].id == firstVisibleId
    novas = novas[excess .. ^1]
  loadedMessages = novas
  let placing = unreadToPlace > 0
  placeUnreadRow(idUltimaAntes, wholePart = not cauda)
  # Mensagem nova de outra pessoa na conversa aberta, com a janela em uso: new-message-1.
  # (idUltimaAntes vazio = conversa recém-aberta ou histórico carregando: não toca.)
  if idUltimaAntes.len > 0 and novas[^1].id.len > 0 and novas[^1].id != idUltimaAntes and
     not novas[^1].euMesmo and GetForegroundWindow() == hwndChatParent:
    tocarSom(sNovaNaConversa)

  loadedMessages.add localMessages()
  var inicio = if primeiroAntes.len > 0: indexInLoaded(primeiroAntes) else: -1
  if lostFirst: inicio = 0
  if inicio < 0: inicio = startOfWindow()
  elif placing and unreadIndex() >= 0: inicio = min(inicio, unreadIndex())
  var alvo = selId
  var irFim = estavaNoFim and not waitingOlder

  if waitingOlder and inicio > 0:
    waitingOlder = false
    irFim = false
    if loadMode == 2:
      inicio = 0
      alvo = loadedMessages[0].id
    else:
      alvo = loadedMessages[inicio - 1].id
      inicio = max(0, inicio - MESSAGE_WINDOW)
    loadMode = 0
  elif waitingOlder and cauda:
    # The older messages that were asked for may have just been saved: this payload only brings the newest part.
    let above = loadFromDatabase(if loadMode == 2: WHOLE_CHAT else: MESSAGES_PER_PAGE)
    if above.len > 0:
      waitingOlder = false
      irFim = false
      inicio = 0
      alvo = if loadMode == 2: loadedMessages[0].id else: above
      loadMode = 0

  rebuildMessageList(inicio, alvo, irFim)
  firstMessageLoad = false

proc requestOlderMessages(modo: int) =
  if openChatId.len == 0: return
  if historyEnded:
    falar(t("Início da conversa.", "Start of the chat.", "Inicio del chat."), false)
    return
  let agora = int64(GetTickCount64())
  if waitingOlder and agora - waitingOlderSince < 20000: return
  waitingOlder = true
  waitingOlderSince = agora
  loadMode = modo
  enviarComando(CMD_MAIS_ANTIGAS, openChatId)
  falar(t("Carregando mensagens mais antigas.", "Loading older messages.", "Cargando mensajes más antiguos."), false)

proc onHistoryEnd*(idChat: string) =
  if idChat != openChatId: return
  historyEnded = true
  if waitingOlder:
    waitingOlder = false
    loadMode = 0
    falar(t("Início da conversa.", "Start of the chat.", "Inicio del chat."), false)

proc announceSelectedMessage() =
  ## Depois de refazer a lista para mostrar mensagens anteriores: anuncia a mensagem selecionada.
  ## Sem leitor de tela, fala o texto. Com leitor, avisa o foco na linha: a lista foi refeita sem a tecla mover
  ## a seleção, e o leitor ficava calado (era preciso descer e subir de novo para ouvir a mensagem de cima).
  let r = SendMessageW(hwndMessageList, LB_GETCURSEL, 0, 0).int
  if r < 0: return
  if not leitorDeTelaAtivo(): falar(listaTexto(hwndMessageList, r))
  elif GetFocus() == hwndMessageList:
    notifyWinEvent(EVENT_OBJECT_FOCUS, hwndMessageList, OBJID_CLIENT, int32(r + 1))

proc pageLocally(): bool =
  ## Topo da lista em memória: lê do SQLite a página anterior (30) e injeta no topo, sem rede e
  ## sem falar nada. A seleção fica na mensagem logo acima da que era a primeira, então a leitura
  ## continua de onde parou, sem salto.
  let ancora = loadFromDatabase(MESSAGES_PER_PAGE)
  if ancora.len == 0: return false
  rebuildMessageList(0, ancora, false)
  announceSelectedMessage()
  true

proc loadOlderMessages*(): bool =
  let row = SendMessageW(hwndMessageList, LB_GETCURSEL, 0, 0).int
  if row > 0 or loadedMessages.len == 0: return false
  let ini = indexInLoaded(firstVisibleId)
  if ini > 0:
    rebuildMessageList(max(0, ini - MESSAGE_WINDOW), loadedMessages[ini - 1].id, false)
    announceSelectedMessage()
    return true
  if pageLocally(): return true      # 1º: SQLite local (instantâneo)
  requestOlderMessages(1)                 # 2º: só se o banco local acabou, busca no servidor
  true

proc goToOldest*() =
  if loadedMessages.len == 0: return
  discard loadFromDatabase(WHOLE_CHAT)
  rebuildMessageList(0, loadedMessages[0].id, false)
  announceSelectedMessage()
  if not historyEnded: requestOlderMessages(2)

proc goToNewest*() =
  if messageOfRow.len == 0: return
  let r = messageOfRow.len - 1
  selectRow(r)
  refreshPlayButton()
  if not leitorDeTelaAtivo(): falar(listaTexto(hwndMessageList, r))
