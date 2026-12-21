# Messages received while connected.
# Part of wppapi.nim: included by it, does not compile alone. The order of the includes matters.

proc registrarAltJid(e: var Estado, principal, alternativo: PbJid) =
  let j1 = normalizarJid(jidParaString(principal))
  let j2 = normalizarJid(jidParaString(alternativo))
  if j1.len == 0 or j2.len == 0: return
  if j1.endsWith("@lid") and not j2.endsWith("@lid") and not ehGrupo(j2):
    e.lidFone[j1] = j2
    lidFoneGlobal[j1] = j2
    try: migrarChatIdBanco(j1, j2)
    except Exception: discard
  elif j2.endsWith("@lid") and not j1.endsWith("@lid") and not ehGrupo(j1):
    e.lidFone[j2] = j1
    lidFoneGlobal[j2] = j1
    try: migrarChatIdBanco(j2, j1)
    except Exception: discard

proc tratarReciboStatus(rc: PbReceipt, meu: bool): bool {.gcsafe.}
proc tratarVistoMeuStatus(e: var Estado, rc: PbReceipt) {.gcsafe.}   # em wpp_status_receive.inc

proc aplicarEdicaoLocal(e: var Estado, chatCanon, alvoId, texto: string) =
  ## Troca o texto da mensagem editada (no celular, por outra pessoa ou aqui) no banco e na tela.
  let emCache = carregarCacheChat(chatCanon)
  var novo: seq[MsgInfo]
  var alterou = false
  for m in emCache:
    var mm = m
    if mm.id == alvoId:
      mm.texto = editedText(mm.tipo, mm.texto, texto)
      alterou = true
    novo.add mm
  if alterou:
    gravarEAvisar(e, chatCanon, emCache, novo)
    if novo.len > 0:
      let ult = novo[^1]
      let ultAutor = if (not ult.euMesmo) and ehGrupo(chatCanon): ult.remetente else: ""
      e.ultimasHist[chatCanon] = (limpar(limparMencoesNoTexto(ult.texto, nomesJidsGlobal, e.meusIds)),
                                  ult.euMesmo, ult.ack, ult.t, ultAutor, "", ult.duracao)
    if e.modo == mConectado: marcarChatsDirty(e)

proc guardarAgendadaTrancada(e: var Estado, rkid, payload: string) {.gcsafe.}

proc chatOfMessage(e: Estado, src: PbMessageSource): string =
  var chatCanon = normalizarJid(jidParaString(src.chat))
  if chatCanon.endsWith("@lid"):
    if e.lidFone.hasKey(chatCanon):
      chatCanon = normalizarJid(e.lidFone[chatCanon])
    else:
      let altRec = normalizarJid(jidParaString(src.recipientAlt))
      let altSnd = normalizarJid(jidParaString(src.senderAlt))
      if altRec.len > 0 and not altRec.endsWith("@lid"): chatCanon = altRec
      elif not src.isFromMe and altSnd.len > 0 and not altSnd.endsWith("@lid"): chatCanon = altSnd
  # Meta IA: a resposta pode vir pelo JID de robô; ela pertence à conversa aberta com a Meta IA.
  chatDaMetaIA(chatCanon)

proc learnSenderNames(e: var Estado, nm: PbNeonizeMessage, chatCanon, rawSenderCanon, senderCanon: string) =
  if nm.info.verifiedName.len > 0 and not nm.info.source.isFromMe:
    registrarNomeComercial(senderCanon, nm.info.verifiedName)
    if not ehGrupo(chatCanon) and chatCanon != senderCanon:
      registrarNomeComercial(chatCanon, nm.info.verifiedName)
  let pushLimpo = nm.info.pushname.strip()
  if pushLimpo.len > 0 and not nm.info.source.isFromMe:
    var perfilNovo = aprenderPerfil(e, senderCanon, pushLimpo)
    if rawSenderCanon != senderCanon and aprenderPerfil(e, rawSenderCanon, pushLimpo): perfilNovo = true
    if perfilNovo: agendarPerfisNaTela(e)     # perfil que chegou agora: participantes e conversa aberta

proc noteLastMessage(e: var Estado, chatCanon: string, m: MsgInfo, senderJid = "") =
  ## Last message of the chat, shown in the chat list.
  let autor = if (not m.euMesmo) and ehGrupo(chatCanon): m.remetente else: ""
  e.ultimasHist[chatCanon] = (limpar(limparMencoesNoTexto(m.texto, nomesJidsGlobal, e.meusIds)),
                              m.euMesmo, m.ack, m.t, autor, senderJid, m.duracao)

proc applyDeletedForAll(e: var Estado, chatCanon, targetId: string) =
  let emCache = carregarCacheChat(chatCanon)
  var novo: seq[MsgInfo]
  var alterou = false
  for m in emCache:
    var mm = m
    if mm.id == targetId:
      mm.texto = TXT_APAGADA
      mm.ehAudio = false
      mm.duracao = 0
      alterou = true
    novo.add mm
  if alterou:
    gravarEAvisar(e, chatCanon, emCache, novo)
    if novo.len > 0:
      noteLastMessage(e, chatCanon, novo[^1])
    if e.modo == mConectado: marcarChatsDirty(e)

proc setReaction(e: var Estado, chatCanon, msgId: string, one: Reaction) =
  ## Saves the reaction of one person (empty emoji = took it back) and shows it.
  var before = ""
  var found = false
  if chatCanon == chatEmMemoria:
    for m in msgsEmMemoria:
      if m.id == msgId: (before, found) = (m.reacoes, true)
  if not found:
    for stored in messagesWhere("id = ?", msgId, 1): (before, found) = (stored.msg.reacoes, true)
  if not found: return
  let summary = react(msgId, before, one)
  if summary == before: return
  atualizarReacaoMsgBanco(chatCanon, msgId, summary)
  if chatCanon == chatEmMemoria:
    for m in msgsEmMemoria.mitems:
      if m.id == msgId: m.reacoes = summary
  if chatCanon == e.chatId:
    enviarEvento(EV_REACAO_MSG, chatCanon & SEP_CAMPO & msgId & SEP_CAMPO & summary)

proc applyReaction(e: var Estado, chatCanon, senderCanon: string, nm: PbNeonizeMessage) =
  let mine = nm.info.source.isFromMe
  try:
    setReaction(e, chatCanon, nm.msg.targetId, Reaction(
      author: (if mine: "" else: senderCanon),
      name: (if mine: "" else: resolverNomeContatoMsg(e, senderCanon, nm.info.pushname)),
      emoji: nm.msg.text.strip()))
  except Exception: registrarExcecao("Could not save a reaction")

proc noteDisappearingTimer(e: var Estado, chatCanon: string, nm: PbNeonizeMessage) =
  let tsMsg = if nm.info.timestamp > 0: nm.info.timestamp else: getTime().toUnix()
  if nm.msg.ehTemporarias:
    registrarTemporarias(e, chatCanon, nm.msg.temporariasSeg,
                         (if nm.msg.temporariasTs > 0: nm.msg.temporariasTs else: tsMsg))
  elif nm.msg.ctx.expiracao > 0'u32:
    registrarTemporarias(e, chatCanon, int64(nm.msg.ctx.expiracao), tsMsg)

proc queueMedia(e: var Estado, chatId: string, msgs: seq[MsgInfo]) {.gcsafe.}

proc storeIncoming(e: var Estado, chatCanon, senderCanon: string, nm: PbNeonizeMessage, mi: MsgInfo) =
  ## Saves the message, shows it when the chat is open and asks for old history when the chat has almost nothing.
  # Conversa fechada e mensagem inédita: grava só ela (UPSERT), sem ler/decifrar a conversa inteira.
  var rapido = false
  if chatCanon != chatEmMemoria and chatCanon != e.chatId and mi.id.len > 0 and
     mi.tipo != "call_log" and mi.id notin apagadasParaMim:
    try:
      if not msgIdExiste(mi.id):
        gravarMsgsAlteradas(chatCanon, @[mi])
        rapido = true
    except Exception: rapido = false
  var emCache, consolidadas: seq[MsgInfo]
  var change: ChatChange
  if not rapido:
    emCache = carregarCacheChat(chatCanon)
    consolidadas = mesclarMensagens(emCache, @[mi])
    change = compareMessages(emCache, consolidadas)
    discard saveChange(chatCanon, change, consolidadas)
  if not nm.info.source.isFromMe and senderCanon.len > 0:
    e.msgRemetentes[mi.id] = senderCanon
  if nm.rawE2E.len > 0:
    try:
      registrarMidiaProtos(@[RegMidiaProto(msgId: mi.id, chatId: chatCanon,
                                           mime: nm.msg.mimetype, proto: nm.rawE2E)])
      queueMedia(e, chatCanon, @[mi])
    except Exception: discard
  if chatCanon == e.chatId:
    e.emitirMsgsPendente = false
    sendChangeToWindow(chatCanon, change, consolidadas)
    if not mi.euMesmo and e.modo == mConectado and not isPlaceholder(mi.tipo):   # nobody read it yet
      enviarReciboLeituraChat(e, chatCanon, @[mi.id], played = false)
  if e.modo == mConectado and chatCanon notin histAutoPedido and
     (if rapido: contarMsgsChat(chatCanon) <= 5 else: emCache.len < 5) and
     mi.id.len > 0 and not mi.id.startsWith("sint:") and mi.t > 0:
    histAutoPedido.incl chatCanon
    discard solicitarHistoricoChat(e, chatCanon, mi.id, mi.euMesmo, mi.t, 100)

proc updateChatEntry(e: var Estado, chatCanon, senderCanon: string, mi: MsgInfo, countUnread = true) =
  var conv = if e.chatsHist.hasKey(chatCanon): e.chatsHist[chatCanon] else: PbConversation(id: chatCanon)
  if uint64(mi.t) >= conv.lastMsgTimestamp:
    conv.lastMsgTimestamp = uint64(mi.t)
    conv.conversationTimestamp = max(conv.conversationTimestamp, uint64(mi.t))
  if mi.euMesmo:
    conv.unreadCount = 0'u32
    conv.markedAsUnread = false
  elif countUnread and chatCanon != e.chatId:
    inc conv.unreadCount
  e.chatsHist[chatCanon] = conv
  noteLastMessage(e, chatCanon, mi, (if mi.euMesmo: "" else: senderCanon))

proc notifyIncoming(e: var Estado, chatCanon, pushname: string, mi: MsgInfo, acumulada: bool) =
  if mi.euMesmo or silencioEf(e, chatCanon) != 0 or arquivadaEf(e, chatCanon): return
  let grp = ehGrupo(chatCanon)
  let conv = e.chatsHist[chatCanon]
  let nomeExib = if grp:
                   let gName = if e.gruposMeta.hasKey(chatCanon): e.gruposMeta[chatCanon].name else: ""
                   primeiroNaoVazio(gName, conv.displayName, conv.name, parteUsuario(chatCanon))
                 else:
                   nomeParaMostrar(resolverNomeContatoMsg(e, chatCanon, pushname))
  let previa = formatarNotificacaoMsg(chatCanon, mi, e.meusIds)
  var avisar = true
  if acumulada:   # a que foi enviada agora avisa normalmente, mesmo com a fila ainda chegando
    if e.avisosOffline >= 3:
      avisar = false
      inc e.msgsOfflineSuprimidas
    else:
      inc e.avisosOffline
  if avisar:
    enviarEvento(EV_NOVA, limpar(chatCanon) & SEP_CAMPO & (if grp: "1" else: "0") & SEP_CAMPO &
                          limpar(nomeExib) & SEP_CAMPO & limpar(if previa.len > 0: previa else: mi.texto))
  if chatCanon != e.chatId:
    e.chatsNotifSuprimidas[chatCanon] = int(conv.unreadCount)

type Arrival = enum arNew, arReplacesPlaceholder, arRepeated

proc arrivalOf(msgId: string): Arrival =
  ## The sender and the phone may both send again a message that could not be opened: two copies with the same id.
  try:
    for stored in messagesWhere("id = ?", msgId, 1):
      return if isPlaceholder(stored.msg.tipo): arReplacesPlaceholder else: arRepeated
  except Exception: registrarExcecao("Could not look for a message")

proc senderOfMessage(e: Estado, src: PbMessageSource): tuple[raw, canon: string] =
  result.raw = normalizarJid(jidParaString(src.sender))
  result.canon = knownChatId(e, result.raw)

proc handleUndecryptable(e: var Estado, payload: string) =
  ## A message that arrived and could not be opened. It keeps its place in the chat: the sender or the phone usually
  ## sends it again, and the real one replaces this one, because the id is the same.
  let (info, hidden, viewOnce) = decodeUndecryptable(payload)
  let msgId = info.id.strip()
  if hidden or msgId.len == 0: return
  registrarAltJid(e, info.source.sender, info.source.senderAlt)
  registrarAltJid(e, info.source.chat, info.source.recipientAlt)
  let chatCanon = chatOfMessage(e, info.source)
  if chatCanon.len == 0 or chatCanon.endsWith("@broadcast") or chatCanon.endsWith("@newsletter"): return
  if chatHidden(e, chatCanon, normalizarTempoSeg(if info.timestamp > 0: info.timestamp else: getTime().toUnix())): return
  try:
    if msgIdExiste(msgId): return
  except Exception: return
  let acumulada = anotarAcumulada(e, info.timestamp)
  let sender = senderOfMessage(e, info.source).canon
  let nm = PbNeonizeMessage(info: info, msg: PbE2EMessage(kind: (if viewOnce: "view_once" else: "unavailable")))
  let mi = pbMsgParaMsgInfo(e, chatCanon, msgId, sender, info.source.isFromMe,
                            (if info.timestamp > 0: info.timestamp else: getTime().toUnix()),
                            (if info.source.isFromMe: ACK_ENVIADA else: -1), info.pushname, nm.msg)
  storeIncoming(e, chatCanon, sender, nm, mi)
  updateChatEntry(e, chatCanon, sender, mi)
  if viewOnce: notifyIncoming(e, chatCanon, info.pushname, mi, acumulada)   # this one never arrives later
  elif chatCanon != e.chatId:     # silent: the real one announces itself when it arrives
    e.chatsNotifSuprimidas[chatCanon] = int(e.chatsHist[chatCanon].unreadCount)
  if e.modo == mConectado: marcarChatsDirty(e)

proc tratarMensagemNeonize(e: var Estado, payload: string) =
  let nm = decodificarNeonizeMessage(payload)
  let src = nm.info.source
  let acumulada = anotarAcumulada(e, nm.info.timestamp)
  registrarAltJid(e, src.sender, src.senderAlt)
  registrarAltJid(e, src.chat, src.recipientAlt)

  let chatCanon = chatOfMessage(e, src)
  let doRobo = not src.isFromMe and ehRoboWhatsApp(jidParaString(src.sender))

  if chatCanon == "status@broadcast":
    let s0 = normalizarJid(jidParaString(src.sender))
    let alt = normalizarJid(jidParaString(src.senderAlt))
    let autor = if not s0.endsWith("@lid"): s0
                elif e.lidFone.hasKey(s0): normalizarJid(e.lidFone[s0])
                elif alt.len > 0 and not alt.endsWith("@lid"): alt
                else: s0
    tratarStatusNeonize(e, nm, autor)
    return
  if chatCanon.len == 0 or chatCanon.endsWith("@broadcast") or chatCanon.endsWith("@newsletter"):
    return
  # Deleted chat: what was sent before the deletion (or the notice of leaving the group) does not bring it back.
  if chatHidden(e, chatCanon, normalizarTempoSeg(if nm.info.timestamp > 0: nm.info.timestamp else: getTime().toUnix())):
    return

  let (rawSenderCanon, senderCanon) = senderOfMessage(e, src)
  learnSenderNames(e, nm, chatCanon, rawSenderCanon, senderCanon)

  if nm.msg.kind == "agendada":            # só aparece na hora marcada, quando a chave chega
    if not src.isFromMe: guardarAgendadaTrancada(e, nm.msg.targetId, payload)
    return

  # Protocolo: revogação / edição
  if nm.msg.kind == "protocol_revoke" and nm.msg.targetId.len > 0:
    applyDeletedForAll(e, chatCanon, nm.msg.targetId)
    return

  if nm.msg.kind == "protocol_edit" and nm.msg.targetId.len > 0 and nm.msg.text.len > 0:
    aplicarEdicaoLocal(e, chatCanon, nm.msg.targetId, nm.msg.text)
    return

  # Mensagens temporárias da conversa individual: o aviso de mudança e o prazo que vem em cada mensagem
  if not ehGrupo(chatCanon):
    noteDisappearingTimer(e, chatCanon, nm)

  # Fixação de mensagem feita no celular ou por outro participante
  if nm.msg.kind == "pin":
    let quando = if nm.msg.pinTsMs > 0: nm.msg.pinTsMs div 1000
                 elif nm.info.timestamp > 0: nm.info.timestamp else: getTime().toUnix()
    registrarPinRecebido(chatCanon, nm.msg.targetId, nm.msg.pinTipo == 1, quando, nm.msg.pinSegundos)
    return

  # Reação recebida ao vivo
  if nm.msg.kind == "reaction" and nm.msg.targetId.len > 0:
    applyReaction(e, chatCanon, senderCanon, nm)
    return

  if nm.msg.kind == "poll_vote":
    tratarVotoNeonize(e, payload, nm, chatCanon, senderCanon)
    return

  let msgId = nm.info.id.strip()
  if msgId.len == 0: return
  let rawTs = if nm.info.timestamp > 0: nm.info.timestamp else: getTime().toUnix()
  let ackIni = if src.isFromMe: ACK_ENVIADA else: -1
  let mi = pbMsgParaMsgInfo(e, chatCanon, msgId, senderCanon, src.isFromMe, rawTs, ackIni, nm.info.pushname, nm.msg)
  if mi.texto.len == 0: return
  if nm.msg.kind == "poll":
    registrarEnqueteRecebida(chatCanon, mi.id, nm.msg, campoBytes(payload, 1), true)
    votosQueEsperavam(e, mi.id)
  # Meta IA responde aos pedaços (streaming), cada um com o texto acumulado: o pedaço novo substitui a
  # resposta anterior em vez de virar outra mensagem.
  if doRobo:
    let emCacheIA = carregarCacheChat(chatCanon)
    if emCacheIA.len > 0:
      let ult = emCacheIA[^1]
      if not ult.euMesmo and ult.id != mi.id and continuaRespostaIA(ult.texto, mi.texto, mi.t - ult.t):
        aplicarEdicaoLocal(e, chatCanon, ult.id, mi.texto)
        return

  let arrival = if src.isFromMe: arNew else: arrivalOf(msgId)
  # The placeholder was already counted as unread, unless the chat was opened since then.
  let countUnread = case arrival
    of arNew: true
    of arReplacesPlaceholder: not e.chatsHist.hasKey(chatCanon) or e.chatsHist[chatCanon].unreadCount == 0'u32
    of arRepeated: false
  storeIncoming(e, chatCanon, senderCanon, nm, mi)
  if isWhatsAppSupportChat(chatCanon) and messageMentionsMuse(mi.texto):
    var hasMuse = false
    for b in e.enabledBots:
      if isMuseBot(b.jid):
        hasMuse = true
        break
    if not hasMuse:
      e.enabledBots.add (jid: MUSE_BOT_JID, name: "Muse")
      registrarNomeComercial(MUSE_BOT_JID, "Muse")
      adicionarMapaNomes(nomesJidsGlobal, MUSE_BOT_JID, "Muse")
      enviarEvento(EV_MUSE_AVAILABLE, "1")
      e.botsLoaded = true
      atualizarAgendaContatos(e, forcar = true)
  updateChatEntry(e, chatCanon, senderCanon, mi, countUnread)
  if arrival != arRepeated: notifyIncoming(e, chatCanon, nm.info.pushname, mi, acumulada)
  # Transcrição automática (Configurações, aba Transcrições): a tela decide se transcreve. Só a que chegou agora;
  # as acumuladas enquanto o app estava fechado não, para não encher a fila de transcrição de uma vez.
  if arrival != arRepeated and not mi.euMesmo and not acumulada and mi.tipo == "ptt" and mi.id.len > 0 and not mi.id.startsWith("sint:"):
    enviarEvento(EV_VOZ_RECEBIDA, mi.id & SEP_CAMPO & limpar(chatCanon) & SEP_CAMPO & (if ehGrupo(chatCanon): "1" else: "0"))
  if e.modo == mConectado and not e.syncPrimeira:
    marcarChatsDirty(e)
