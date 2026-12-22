# History that the phone sends: names, chats and messages.
# Part of wppapi.nim: included by it, does not compile alone. The order of the includes matters.

proc learnSyncedNames(e: var Estado, hs: PbHistorySync): bool =
  ## Phone numbers behind each @lid, profile names and address book. true = something new.
  for m in hs.pnToLidMappings:
    let pn = normalizarJid(m.pnJid)
    let lid = normalizarJid(m.lidJid)
    if pn.len > 0 and lid.len > 0 and lid.endsWith("@lid"):
      e.lidFone[lid] = pn
      lidFoneGlobal[lid] = pn
      try: migrarChatIdBanco(lid, pn)
      except Exception: discard
      result = true
  for p in hs.pushnames:
    let id = normalizarJid(p.id)
    let nome = p.pushname.strip()
    if id.len > 0 and nome.len > 0:
      e.histPushnames[id] = nome
      if ehNomePerfil(nome):
        adicionarMapaNomes(nomesJidsGlobal, id, nome)
      result = true
  for ic in hs.inlineContacts:
    let pn = normalizarJid(ic.pnJid)
    let lid = normalizarJid(ic.lidJid)
    if pn.len > 0 and lid.len > 0 and lid.endsWith("@lid"):
      e.lidFone[lid] = pn
      lidFoneGlobal[lid] = pn
    let k = if pn.len > 0: pn else: lid
    if k.len > 0:
      e.histContatos[k] = ic
      let candSalvo = primeiroNaoNumerico([ic.fullName, ic.firstName])
      if candSalvo.len > 0 and not e.contatosAgenda.hasKey(k):
        e.contatosAgenda[k] = RegistroContato(
          nomeSalvo: candSalvo,
          numero: (if not k.endsWith("@lid"): extrairNumeroJid(k) else: "")
        )
        contatosAgendaGlobal[k] = e.contatosAgenda[k]
      result = true

proc syncedChatId(e: var Estado, c: PbConversation, rawNorm: string): string =
  ## Id of the chat here. Messages already saved under the @lid move to the number.
  result = rawNorm
  let pn = normalizarJid(c.pnJid)
  let lid = normalizarJid(c.lidJid)
  if pn.len > 0 and lid.len > 0 and lid.endsWith("@lid"):
    e.lidFone[lid] = pn
    lidFoneGlobal[lid] = pn
  if result.endsWith("@lid"):
    if pn.len > 0:
      e.lidFone[result] = pn
      lidFoneGlobal[result] = pn
      result = pn
    elif e.lidFone.hasKey(result):
      result = normalizarJid(e.lidFone[result])
  if rawNorm != result and rawNorm.endsWith("@lid"):
    try: migrarChatIdBanco(rawNorm, result)
    except Exception: discard

proc keepKnownData(final: var PbConversation, prev: PbConversation, onDemand: bool) =
  ## The phone does not repeat everything in each part: keeps what was already known.
  if final.name.len == 0: final.name = prev.name
  if final.displayName.len == 0: final.displayName = prev.displayName
  if final.pnJid.len == 0: final.pnJid = prev.pnJid
  if final.lidJid.len == 0: final.lidJid = prev.lidJid
  if prev.isParentGroup: final.isParentGroup = true
  if prev.isDefaultSubgroup: final.isDefaultSubgroup = true
  if prev.markedAsUnread: final.markedAsUnread = true
  # Unmuting arrives as an event (48): a part of the history without the mute does not mean that it is over.
  if prev.muteEndTime > final.muteEndTime: final.muteEndTime = prev.muteEndTime
  if onDemand:
    if prev.unreadCount > final.unreadCount: final.unreadCount = prev.unreadCount
    if prev.archived: final.archived = true
    if prev.pinned > final.pinned: final.pinned = prev.pinned
  if final.parentGroupId.len == 0: final.parentGroupId = prev.parentGroupId
  if prev.locked: final.locked = true
  if prev.lastMsgTimestamp > final.lastMsgTimestamp:
    final.lastMsgTimestamp = prev.lastMsgTimestamp
  if prev.conversationTimestamp > final.conversationTimestamp:
    final.conversationTimestamp = prev.conversationTimestamp

type
  SyncedMessages = object
    msgs: seq[MsgInfo]
    pairs: seq[tuple[m: MsgInfo, remJid: string]]
    protos: seq[RegMidiaProto]
    reactions: seq[tuple[msgId: string, all: seq[Reaction]]]
    starred: seq[string]
    newProfiles: bool      ## brought profile names that were not known

proc deletedBefore(e: var Estado, forms: seq[string], wm: PbWebMessage): bool =
  for id in forms:
    if chatHidden(e, id, normalizarTempoSeg(wm.timestamp)): return true

proc newerThanDeletion(e: var Estado, c: PbConversation, forms: seq[string]): bool =
  for wm in c.messages:
    if not deletedBefore(e, forms, wm): return true

proc readSyncedMessages(e: var Estado, c: PbConversation, idCanon: string, deletedForms: seq[string]): SyncedMessages =
  ## deletedForms: the chat was deleted, and what came before that is left out.
  for wm in c.messages:
    let mid = wm.id.strip()
    if mid.len == 0: continue
    if deletedForms.len > 0 and deletedBefore(e, deletedForms, wm): continue
    let rawRem = if wm.participant.len > 0: normalizarJid(wm.participant)
                 elif not ehGrupo(idCanon): idCanon
                 else: ""
    let remJid = if rawRem.endsWith("@lid") and e.lidFone.hasKey(rawRem):
                   normalizarJid(e.lidFone[rawRem])
                 else: rawRem
    if wm.verifiedBizName.strip().len > 0 and not wm.fromMe:
      registrarNomeComercial((if remJid.len > 0: remJid else: idCanon), wm.verifiedBizName)
      if not ehGrupo(idCanon) and idCanon != remJid:
        registrarNomeComercial(idCanon, wm.verifiedBizName)
    let pushWm = wm.pushname.strip()
    if not wm.fromMe and pushWm.len > 0:
      if aprenderPerfil(e, remJid, pushWm): result.newProfiles = true
      if rawRem != remJid and aprenderPerfil(e, rawRem, pushWm): result.newProfiles = true
    if wm.msg.kind == "pin":
      let quando = if wm.msg.pinTsMs > 0: wm.msg.pinTsMs div 1000 else: wm.timestamp
      registrarPinRecebido(idCanon, wm.msg.targetId, wm.msg.pinTipo == 1, quando, wm.msg.pinSegundos)
      continue
    let ack = if wm.fromMe: mapearStatusWebMsg(wm.status, wm.hasStatus) else: -1
    var mi = pbMsgParaMsgInfo(e, idCanon, mid, remJid, wm.fromMe, wm.timestamp, ack, wm.pushname, wm.msg)
    if mi.texto.len > 0:
      if wm.reactions.len > 0:
        var all: seq[Reaction]
        for r in wm.reactions:
          let author = if r.fromMe: "" elif r.author.len > 0: knownChatId(e, r.author) else: idCanon
          all = withReaction(all, Reaction(author: author, emoji: r.emoji,
                                           name: (if r.fromMe: "" else: resolverNomeContatoMsg(e, author, ""))))
        mi.reacoes = reactionSummary(all)
        result.reactions.add (mid, all)
      if wm.starred: result.starred.add mid
      result.msgs.add mi
      result.pairs.add (mi, (if wm.fromMe: "" else: remJid))
      if not wm.fromMe and remJid.len > 0:
        e.msgRemetentes[mi.id] = remJid
      if wm.rawE2E.len > 0:
        result.protos.add RegMidiaProto(msgId: mi.id, chatId: idCanon, mime: wm.msg.mimetype, proto: wm.rawE2E)
      if wm.msg.kind == "poll":
        # Do histórico não vem o MessageInfo: monta um com chat, autor e id (o que o voto precisa).
        let chatRaw = if wm.remoteJid.len > 0: wm.remoteJid else: idCanon
        let autorRaw = if wm.fromMe: meuJidParaEnquete()
                       elif wm.participant.len > 0: wm.participant
                       else: chatRaw
        registrarEnqueteRecebida(idCanon, mi.id, wm.msg,
          codificarMessageInfoMinima(chatRaw, autorRaw, wm.fromMe, ehGrupo(idCanon), mi.id), false)
        registrarVotosDoHistorico(e, idCanon, mi.id, wm.msg.pollOpcoes, wm.pollVotos)
        votosQueEsperavam(e, mi.id)

proc noteLastSynced(e: var Estado, idCanon: string, ultPar: tuple[m: MsgInfo, remJid: string]) =
  let ult = ultPar.m
  let ultAutor = if (not ult.euMesmo) and ehGrupo(idCanon): ult.remetente else: ""
  if (not e.ultimasHist.hasKey(idCanon)) or ult.t >= e.ultimasHist[idCanon].t:
    e.ultimasHist[idCanon] = (limpar(limparMencoesNoTexto(ult.texto, nomesJidsGlobal, e.meusIds)),
                              ult.euMesmo, ult.ack, ult.t, ultAutor, ultPar.remJid, ult.duracao)
  var convAtual = e.chatsHist[idCanon]
  if uint64(ult.t) > convAtual.lastMsgTimestamp:
    convAtual.lastMsgTimestamp = uint64(ult.t)
    convAtual.conversationTimestamp = max(convAtual.conversationTimestamp, uint64(ult.t))
    e.chatsHist[idCanon] = convAtual

proc showSyncedOpenChat(e: var Estado) =
  let todasOpen = carregarMsgs(e.chatId)
  if todasOpen.len > 0:
    if chatEmMemoria == e.chatId or chatEmMemoria.len == 0:
      chatEmMemoria = e.chatId
      msgsEmMemoria = todasOpen
    e.primeiroIdMsgs = todasOpen[0].id
    sendNewestToWindow(e.chatId, todasOpen)

proc concluiHistorySyncContato(e: var Estado, hs: PbHistorySync) =
  var mudou = learnSyncedNames(e, hs)
  # Os nomes de perfil do celular (PUSH_NAME) costumam chegar segundos depois de os participantes dos grupos e
  # as mensagens do histórico já terem ido para a tela só com o número. Relê a agenda: ela refaz os
  # participantes sem nome, reenvia a conversa aberta e a lista com os nomes de agora.
  if hs.pushnames.len > 0 and e.modo == mConectado:
    atualizarAgendaContatos(e, forcar = true)

  if hs.syncType in [0'i32, 2'i32, 3'i32]:
    e.histInicialRecebido = true   # INITIAL_BOOTSTRAP, FULL ou RECENT: o histórico principal chegou
  if hs.syncType in [0'i32, 2'i32, 3'i32, 5'i32]:
    histPushEm = epochTime()   # o celular ainda está mandando histórico: pedidos por conversa esperam
  var lotesBatch: seq[LoteChat]
  var protosBatch: seq[RegMidiaProto]
  var reactionsBatch: seq[tuple[msgId: string, all: seq[Reaction]]]
  var starredBatch: seq[tuple[msgId, chatId: string]]
  var perfisNovos = false   ## mensagens deste lote trouxeram nome de perfil que o app não conhecia
  var chatAbertaMudou = false
  for wm in hs.statusMsgs:
    if tratarStatusHistorico(e, wm): perfisNovos = true
  for c in hs.conversations:
    let rawId = c.id.strip()
    if rawId.len == 0: continue
    let rawNorm = normalizarJid(rawId)
    let idCanon = syncedChatId(e, c, rawNorm)
    if idCanon == "status@broadcast":
      for wm in c.messages:
        if tratarStatusHistorico(e, wm): perfisNovos = true
      continue
    if idCanon.len == 0 or idCanon.endsWith("@broadcast") or idCanon.endsWith("@newsletter"):
      continue
    # Deleted chat: the phone may still send its old history. Only what is newer than the deletion brings it back.
    let deletedForms = if chatHidden(e, idCanon, 0) or chatHidden(e, rawNorm, 0): @[idCanon, rawNorm] else: @[]
    if deletedForms.len > 0 and not newerThanDeletion(e, c, deletedForms): continue
    if not ehGrupo(idCanon) and (c.ephemeralExpiration > 0'u32 or c.ephemeralSettingTimestamp > 0):
      registrarTemporarias(e, idCanon, int64(c.ephemeralExpiration), c.ephemeralSettingTimestamp, avisar = false)
    if hs.syncType == 6:   # ON_DEMAND: resposta a RequestHistorySync (mesmo que sem mensagens mais antigas)
      let agoraResp = epochTime()
      histRespostaEm[idCanon] = agoraResp
      if rawNorm != idCanon: histRespostaEm[rawNorm] = agoraResp
    # A conversa comigo mesmo também é guardada (aparece como "Meu nome (você)", como no WhatsApp).

    # Trava do WhatsApp (Conversation.locked, vinda do celular): só aqui o campo ainda não se mistura com a
    # restrição de grupo "só admins editam", que reaproveita o mesmo campo mais adiante.
    if c.locked: discard definirTrancada(e, idCanon, true)
    var final = c
    final.id = idCanon
    if e.chatsHist.hasKey(idCanon): keepKnownData(final, e.chatsHist[idCanon], onDemand = hs.syncType == 6)
    final.messages.setLen(0)     # saved below, from `c`: here they would stay in memory until the program closes
    e.chatsHist[idCanon] = final

    # Extrai mensagens da conversa para gravação em lote numa única transação SQLite
    var synced = readSyncedMessages(e, c, idCanon, deletedForms)
    if synced.newProfiles: perfisNovos = true
    protosBatch.add synced.protos
    reactionsBatch.add synced.reactions
    for id in synced.starred: starredBatch.add (id, idCanon)
    if synced.msgs.len > 0:
      synced.msgs.sort(proc (a, b: MsgInfo): int = cmp(a.t, b.t))
      synced.pairs.sort(proc (a, b: tuple[m: MsgInfo, remJid: string]): int = cmp(a.m.t, b.m.t))
      noteLastSynced(e, idCanon, synced.pairs[^1])
      lotesBatch.add LoteChat(chatId: idCanon, msgs: synced.msgs, ultimoT: synced.pairs[^1].m.t)
      if idCanon == e.chatId:
        chatAbertaMudou = true
    mudou = true

  if lotesBatch.len > 0:
    try: gravarLoteUpsert(lotesBatch)
    except Exception: registrarExcecao("HistorySync: falha ao gravar lote")
  if protosBatch.len > 0:
    try: registrarMidiaProtos(protosBatch)
    except Exception: registrarExcecao("HistorySync: falha ao gravar protos de mídia")
  if reactionsBatch.len > 0 or starredBatch.len > 0:
    try:
      saveReactions(reactionsBatch)
      for (msgId, chatId) in starredBatch: saveStarred(msgId, chatId, true)
      if starredBatch.len > 0: e.starredChanged = true
    except Exception: registrarExcecao("HistorySync: could not save reactions and stars")
  if perfisNovos: agendarPerfisNaTela(e)

  if chatAbertaMudou and e.chatId.len > 0: showSyncedOpenChat(e)

  if e.syncPrimeira and e.modo == mConectado and hs.syncType in [0'i32, 2'i32, 3'i32, 5'i32]:
    let alvo = if hs.hasProgress and hs.progress > 0'u32: min(99, max(e.bootPctAtual + 1, int(hs.progress)))
               else: min(95, max(e.bootPctAtual + 8, 5))
    bootProgresso(e.bootPctAtual, alvo, t("Sincronizando conversas", "Syncing chats", "Sincronizando chats"))
    if hs.hasProgress and hs.progress >= 100'u32 and hs.syncType in [2'i32, 3'i32] and e.chatsHist.len > 0:
      concluirBootstrapNeonize(e, true)
      return

  if mudou and e.modo == mConectado:
    # Mesmo durante a sincronização inicial (syncPrimeira) a lista já é mostrada com o que chegou até
    # agora, em vez de esperar o histórico inteiro: a 1ª leva sai na hora (a tela ainda está em "Carregando").
    marcarChatsDirty(e, imediato = (e.chatsSync.len == 0))
