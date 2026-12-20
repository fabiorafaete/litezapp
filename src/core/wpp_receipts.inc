# Receipts: sent, delivered, read and played.
# Part of wppapi.nim: included by it, does not compile alone. The order of the includes matters.

proc tratarAgendadaPublicada(e: var Estado, payload: string) {.gcsafe.}
proc tratarAgendadaRevelada(e: var Estado, payload: string) {.gcsafe.}

proc readElsewhere(e: var Estado, chatCanon: string, ids: seq[string]) =
  ## Read on the phone or on another device: here it stops being unread too.
  var left = -1
  try: left = unreadAfter(chatCanon, ids)
  except Exception: registrarExcecao("Could not count what is left to read")
  if left < 0: return
  var changed = false
  for rawId, c in e.chatsHist.mpairs:
    if normalizarJid(rawId) != chatCanon and idNaLista(e, rawId, c.pnJid) != chatCanon: continue
    if int(c.unreadCount) <= left and not c.markedAsUnread: continue
    c.unreadCount = min(c.unreadCount, uint32(left))
    c.markedAsUnread = false
    e.naoLidas[chatCanon] = int(c.unreadCount)
    changed = true
  if changed and e.modo == mConectado: marcarChatsDirty(e)

proc tratarReciboNeonize(e: var Estado, payload: string) =
  let rc = decodificarReceipt(payload)
  if rc.messageIds.len == 0: return
  registrarAltJid(e, rc.source.sender, rc.source.senderAlt)
  registrarAltJid(e, rc.source.chat, rc.source.recipientAlt)
  let ackNovo = case rc.receiptType
    of 1: ACK_ENTREGUE
    of 4, 5: ACK_LIDA
    of 6, 7: ACK_REPRODUZIDA
    else: -99
  if ackNovo < 0: return

  var chatCanon = normalizarJid(jidParaString(rc.source.chat))
  if chatCanon.endsWith("@lid"):
    if e.lidFone.hasKey(chatCanon):
      chatCanon = normalizarJid(e.lidFone[chatCanon])
    else:
      let altRec = normalizarJid(jidParaString(rc.source.recipientAlt))
      if altRec.len > 0 and not altRec.endsWith("@lid"): chatCanon = altRec
  chatCanon = chatDaMetaIA(chatCanon)   # recibos do que enviei à Meta IA chegam pelo JID de robô
  if chatCanon == "status@broadcast" or rc.receiptType in [5'i32, 7'i32]:
    let meu = rc.source.isFromMe or ehMeuContato(e, jidParaString(rc.source.sender))
    if tratarReciboStatus(rc, meu): return
    if chatCanon == "status@broadcast":
      if not meu: tratarVistoMeuStatus(e, rc)   # alguém viu um Status meu
      return
  if chatCanon.len == 0: return
  if rc.receiptType in [4'i32, 5'i32] and (rc.source.isFromMe or ehMeuContato(e, jidParaString(rc.source.sender))):
    readElsewhere(e, chatCanon, rc.messageIds)
    return
  let tAck = normalizarTempoSeg(if rc.timestamp > 0: rc.timestamp else: getTime().toUnix())
  try: anotarAckAgendada(rc.messageIds, ackNovo)   # agendada ainda fora da conversa: o recibo espera por ela
  except CatchableError: discard

  if chatCanon != chatEmMemoria and chatCanon != e.chatId:
    # Conversa fechada: UPDATE direto das mensagens citadas (grupos mandam um recibo por participante).
    try:
      atualizarAckMsgs(chatCanon, rc.messageIds, ackNovo, tAck)
      let ult = carregarMsgsRecentes(chatCanon, 1)
      if ult.len > 0 and ult[0].euMesmo and ult[0].id in rc.messageIds and
         e.ultimasHist.hasKey(chatCanon) and e.ultimasHist[chatCanon].ack < ackNovo:
        var u = e.ultimasHist[chatCanon]
        u.ack = ackNovo
        e.ultimasHist[chatCanon] = u
        if e.modo == mConectado: marcarChatsDirty(e)
    except Exception: registrarExcecao("Recibo: falha ao gravar")
    return

  # The open chat. A group sends one receipt per person: only the messages of the receipt are touched, without
  # copying or comparing the rest of the chat each time.
  if chatCanon != chatEmMemoria:
    msgsEmMemoria = carregarMsgs(chatCanon)
    chatEmMemoria = chatCanon
  if msgsEmMemoria.len == 0: return
  var changed: seq[MsgInfo]
  var primeiraAlterada = -1
  for i in countdown(msgsEmMemoria.high, 0):
    if not msgsEmMemoria[i].euMesmo or msgsEmMemoria[i].id notin rc.messageIds: continue
    if msgsEmMemoria[i].ack < ackNovo:
      msgsEmMemoria[i].ack = ackNovo
      msgsEmMemoria[i].tAck = tAck
      changed.add msgsEmMemoria[i]
      primeiraAlterada = i
  if primeiraAlterada >= 0:
    try: gravarMsgsAlteradas(chatCanon, changed)
    except Exception: salvarCacheChat(chatCanon, msgsEmMemoria)
    if chatCanon == e.chatId: emitirCaudaMsgsParaGui(chatCanon, msgsEmMemoria, primeiraAlterada - 1)
    if msgsEmMemoria.len > 0:
      let ult = msgsEmMemoria[^1]
      if ult.euMesmo and ult.id in rc.messageIds and e.ultimasHist.hasKey(chatCanon):
        var u = e.ultimasHist[chatCanon]
        u.ack = ackNovo
        e.ultimasHist[chatCanon] = u
        if e.modo == mConectado:
          marcarChatsDirty(e)
