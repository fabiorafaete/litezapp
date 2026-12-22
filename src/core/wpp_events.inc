# Events of the DLL, and the end of a reconnection.
# Part of wppapi.nim: included by it, does not compile alone. The order of the includes matters.

proc desistirReconexao(e: var Estado, motivo: string, fechar: bool) =
  e.saidas.setLen(0)   # they stay saved: entrarConectado brings them back
  if fechar:
    fecharSessao(e)
    apagarEstadoSync()
  e.syncAtiva = false
  e.syncPendente = false
  e.modo = mOciosa
  let inicial = e.reconInicial
  e.reconInicial = false
  e.reconAvisou = false
  if inicial: enviarEvento(EV_PRONTO)
  else: enviarEvento(EV_DESCONECTADO, motivo)

proc concluirReconexao(e: var Estado) =
  let inicial = e.reconInicial
  let avisou = e.reconAvisou
  e.reconInicial = false
  e.reconAvisou = false
  if inicial: entrarConectado(e)
  else:
    retomarConectado(e)
    if avisou: enviarEvento(EV_STATUS, t("Conexão com o WhatsApp restabelecida.", "Connection to WhatsApp restored.", "Conexión con WhatsApp restablecida."))

proc nextOutgoing(e: Estado): int {.gcsafe.}   # wpp_outgoing.inc

proc saidaPronta(e: Estado): bool =
  ## Há mensagem minha na fila de envio esperando a vez (não um reenvio adiado).
  e.saidas.len > 0 and epochTime() >= e.saidaProx and nextOutgoing(e) >= 0

proc forgetCollections(e: var Estado) {.gcsafe.}

proc handleQrCode(e: var Estado, payload: string): bool =
  ## false: the session was lost, stop reading events.
  result = true
  let qrTexto = payload.strip()
  if e.modo == mReconectando:
    clearPaired()
    forgetCollections(e)
    pararServidor(e)
    let msg = if e.reconInicial: "" else: t("Sua sessão do WhatsApp foi desconectada. Conecte novamente.", "Your WhatsApp session was disconnected. Connect again.", "Tu sesión de WhatsApp se desconectó. Vuelve a conectarte.")
    desistirReconexao(e, msg, false)
    return false
  elif e.modo == mLogin and not e.viaFone and qrTexto.len > 0 and qrTexto != e.ultimaUrl:
    try:
      let bmp = qrParaBmpBytes(qrTexto)
      if bmp.len > 0:
        e.ultimaUrl = qrTexto
        enviarEvento(EV_QR, bmp)
    except CatchableError:
      discard

proc handleConnected(e: var Estado) =
  e.neonizeOnline = true
  inc e.conexaoSeq
  markPaired()
  if e.modo == mLogin:
    entrarConectado(e)
  elif e.modo == mReconectando:
    concluirReconexao(e)
  elif e.modo == mConectado and not e.esperaConnectedEv:   # senão, agenda e grupos acabaram de ser lidos
    garantirMeusIdsWpp(e)
    atualizarAgendaContatos(e, forcar = true)
    atualizarGruposNeonize(e, forcar = true)
    atualizarChats(e)
  e.esperaConnectedEv = false

proc handleLoggedOut(e: var Estado) =
  e.neonizeOnline = false
  clearPaired()
  forgetCollections(e)
  pararServidor(e)
  if e.modo == mReconectando:
    desistirReconexao(e, t("Sua sessão do WhatsApp foi desconectada. Conecte novamente.", "Your WhatsApp session was disconnected. Connect again.", "Tu sesión de WhatsApp se desconectó. Vuelve a conectarte."), false)
  elif e.modo in {mConectado, mLogin}:
    e.modo = mOciosa
    e.saidas.setLen(0)   # they stay saved: entrarConectado brings them back
    enviarEvento(EV_DESCONECTADO, t("Sua sessão do WhatsApp foi desconectada. Conecte novamente.", "Your WhatsApp session was disconnected. Connect again.", "Tu sesión de WhatsApp se desconectó. Vuelve a conectarte."))

proc connectionRefused(e: var Estado, reason: string) =
  ## WhatsApp closed the door and trying again would only repeat it. The session stays saved.
  escreverLog("WhatsApp refused the connection: " & reason)
  pararServidor(e)
  case e.modo
  of mReconectando:
    let first = e.reconInicial          # then desistirReconexao says nothing
    desistirReconexao(e, reason, false)
    if first: enviarEvento(EV_ERRO, reason)
  of mConectado:
    e.modo = mOciosa
    e.saidas.setLen(0)
    enviarEvento(EV_DESCONECTADO, reason)
  of mLogin:
    e.modo = mOciosa
    enviarEvento(EV_ERRO, reason)
    enviarEvento(EV_PRONTO)
  of mOciosa, mAtualizando: discard

proc handleLoginResult(e: var Estado, name: string) =
  ## How the pairing ended, in the words of the DLL.
  if e.modo != mLogin or name == "success": return
  logInfo("Pairing: " & name)
  connectionRefused(e, loginFailureText(name, e.viaFone))

const COLLECTIONS_TO_RELOAD = ["regular_low", "regular_high"]
  ## Their first fetch brings no events. regular_low has the pinned and locked chats; regular_high, the starred messages.

proc reloadCollection(e: var Estado, name: string) {.gcsafe.}

proc handleOfflineSyncDone(e: var Estado) =
  e.offlineSyncConcluido = true
  if e.offlineDesde > 0:
    try: logInfo("ABERTURA: mensagens acumuladas recebidas em " & formatFloat(epochTime() - e.offlineDesde, ffDecimal, 1) & " s.")
    except Exception: discard
  if e.modo == mConectado:
    # Concluir a sincronização inicial já relê a agenda: aqui ela só é lida nos outros casos.
    # Sem forçar: se contatos e grupos acabaram de ser lidos ao conectar, não lê tudo de novo.
    let concluiAgora = e.syncPrimeira and e.histInicialRecebido
    if not concluiAgora: atualizarAgendaContatos(e, forcar = e.syncPrimeira)
    atualizarBloqueados(e)
    atualizarGruposNeonize(e, forcar = e.syncPrimeira)
    if e.syncPrimeira:
      # Sem o histórico principal, a sincronização inicial continua aguardando (vigiarHistoricoInicial).
      if concluiAgora: concluirBootstrapNeonize(e, true)
    else:
      atualizarChats(e)
    # An account connected before this existed, or whose first fetch failed, never gets another full sync (event 56).
    for name in COLLECTIONS_TO_RELOAD: reloadCollection(e, name)

proc collectionLoaded(name: string): bool = metaLer(name & "_loaded") == "1"

proc markCollectionLoaded(name: string) =
  try: metaGravar(name & "_loaded", "1")
  except Exception: registrarExcecao("Could not save that " & name & " was loaded")

proc forgetCollections(e: var Estado) =
  ## The session ended: the next one starts without the changes made on the phone in between.
  e.collectionsReloaded.clear()
  try:
    for name in COLLECTIONS_TO_RELOAD: metaGravar(name & "_loaded", "")
  except Exception: registrarExcecao("Could not forget the loaded collections")

proc reloadCollection(e: var Estado, name: string) =
  ## Once per run, until it works: fetches a collection again with the events on. Only then the chats that were already
  ## pinned or locked, the secret code and the stars made before reach LiteZapp. Later changes arrive one by one.
  ## When the copy of the server does not pass the check ("mismatching LTHash"), asks the phone for its own. It comes
  ## later: one event per chat, and then event 56.
  if e.modo != mConectado or name in e.collectionsReloaded or not neonizeRecarregarAppStateDisponivel(): return
  if collectionLoaded(name): return
  e.collectionsReloaded.incl name   # before the call: its own result also arrives as event 56
  let err = neonizeRecarregarAppState(name)
  escreverLog("APP STATE " & name & ": " & (if err.len > 0: err else: "loaded"))
  if err.len == 0: markCollectionLoaded(name)
  else:
    let failure = neonizePedirRecuperacaoAppState(name, int64(epochTime()))
    escreverLog("APP STATE " & name & ": " & (if failure.len > 0: "could not ask the phone: " & failure else: "copy asked to the phone"))

proc handleAppStateSynced(e: var Estado, eventId: int, payload: string) =
  if e.modo == mConectado: agendarReleituraAgenda(e)
  if eventId != 56: return
  let (name, fromPhone) = syncedCollection(payload)
  if name notin COLLECTIONS_TO_RELOAD: return
  if fromPhone:
    if not collectionLoaded(name):
      markCollectionLoaded(name)
      logInfo("APP STATE " & name & ": copy of the phone received")
  else: reloadCollection(e, name)

proc handleChatState(e: var Estado, eventId: int, payload: string) =
  ## Archived, pinned, muted or marked as read on another device.
  let st = decodificarChatEstadoEv(payload)
  # "Marcar como lida" de uma sincronização completa é antigo: zeraria não lidas que chegaram depois.
  if eventId == 49 and st.doSyncCompleto: return
  let chatCanon = knownChatId(e, jidParaString(st.jid))
  if chatCanon.len > 0:
    if eventId == 47:
      # Fixada/desafixada (aqui ou no celular): vale o WhatsApp. Fica gravado, porque ao abrir o banco
      # da sessão pode ter a mesma conversa em duas linhas (número e @lid) com valores diferentes.
      # Also for a chat that is not in chatsHist, such as a group with no history yet: it is still in the list.
      garantirEstadoConv(e)
      if e.convFix.getOrDefault(chatCanon, not st.flag) != st.flag:
        e.convFix[chatCanon] = st.flag
        salvarEstadoConv(e)
        if e.modo == mConectado: marcarChatsDirty(e)
    # A mesma conversa pode estar em mais de uma linha em e.chatsHist (número e @lid). Se o evento só
    # atualizasse a linha que bate com e.lidFone, a outra linha ficaria com o valor antigo e, ao montar
    # a lista (listarChats), o merge de aliases pegaria o maior unreadCount das duas — ressuscitando
    # uma conversa já lida no celular. Por isso aplica em todas as linhas que resolvem para o mesmo id.
    var chaves: seq[string]
    for rawId in e.chatsHist.keys:
      if normalizarJid(rawId) == chatCanon or idNaLista(e, rawId, e.chatsHist[rawId].pnJid) == chatCanon:
        chaves.add rawId
    let muteUntil = silencioDeMuteAction(st.flag, st.muteEndTimestamp)
    if eventId == 48:
      # Counts for the next message, without waiting for the list. A chat that is not in chatsHist yet, such as a group
      # with no history, used to lose it and notify as if it were not muted.
      garantirEstadoConv(e)
      if noteServerMute(e.convSil, e.srvSilencio, e.lidFone, chatCanon, muteUntil, loaded = chaves.len > 0):
        salvarEstadoConv(e)
      if chaves.len == 0 and e.modo == mConectado: marcarChatsDirty(e)
    for chave in chaves:
      var c = e.chatsHist[chave]
      case eventId
      of 46:
        c.archived = st.flag
        # Arquivada/desarquivada no celular: vale o WhatsApp, não a última escolha feita aqui.
        if e.convArq.hasKey(chatCanon):
          e.convArq.del(chatCanon)
          salvarEstadoConv(e)
      of 47:
        c.pinned = (if st.flag: 1'u32 else: 0'u32)
      of 48:
        c.muteEndTime = silencioParaPb(muteUntil)
      of 49:
        c.markedAsUnread = not st.flag and c.unreadCount == 0'u32
        if st.flag: c.unreadCount = 0'u32
        e.naoLidas[chatCanon] = max(int(c.unreadCount), c.markedAsUnread.ord)   # not a new message: no notification
      else: discard
      e.chatsHist[chave] = c
    if chaves.len > 0 and e.modo == mConectado: marcarChatsDirty(e)

proc handleChatLock(e: var Estado, payload: string) =
  let tv = decodificarTravaAppState(payload)
  if tv.ok:
    let chatCanon = knownChatId(e, tv.jid)
    if definirTrancada(e, chatCanon, tv.trancada) and e.modo == mConectado: marcarChatsDirty(e)
  else:
    let cs = decodificarCodigoTrancadasAppState(payload)
    if cs.ok:
      garantirTrancadas(e)
      guardarCodigoTrancadas(e, cs.codigo)

proc handleStarred(e: var Estado, payload: string) =
  ## Starred or not, here or on another device. The window gets the list once, after the events that came together.
  let star = decodeStarEvent(payload)
  if star.msgId.len == 0: return
  try: saveStarred(star.msgId, knownChatId(e, jidParaString(star.chatJid)), star.starred)
  except Exception: registrarExcecao("Could not save a starred message")
  e.starredChanged = true

proc handleDeletedForMe(e: var Estado, payload: string) =
  if isFromFullSync(payload, 7): return
  let dm = decodificarMsgDeleteForMe(payload)
  let chatCanon = knownChatId(e, jidParaString(dm.chatJid))
  if chatCanon.len > 0 and dm.msgId.len > 0:
    apagarMensagemPorId(chatCanon, dm.msgId)
    e.starredChanged = true
    if chatCanon == chatEmMemoria:
      var novo: seq[MsgInfo]
      for m in msgsEmMemoria:
        if m.id != dm.msgId: novo.add m
      msgsEmMemoria = novo
      if chatCanon == e.chatId: emitirListaMsgsParaGui(chatCanon, novo)

proc handleChatCleared(e: var Estado, payload: string) =
  if isFromFullSync(payload, 4): return
  let j = decodificarJidCampo1(payload)
  let chatCanon = knownChatId(e, jidParaString(j))
  if chatCanon.len > 0:
    esvaziarConversaLocal(chatCanon)
    e.starredChanged = true
    e.ultimasHist.del(chatCanon)
    if chatCanon == e.chatId: emitirListaMsgsParaGui(chatCanon, @[])
    if e.modo == mConectado: marcarChatsDirty(e)

proc handleWhatsAppEvent(e: var Estado, eventId: int, payload: string) =
  case eventId
  of 2:  # PairStatusEv
    let ps = decodificarPairStatus(payload)
    if ps.status == 2:
      markPaired()
      if ps.id.user.len > 0:
        registrarMeuId(e, jidParaString(ps.id))
  of 3:  # ConnectedEv
    handleConnected(e)
  of 6:  # LoggedOutEv
    handleLoggedOut(e)
  of 7: # StreamReplacedEv
    connectionRefused(e, replacedText())
  of 8: # TemporaryBanEv: Code 1, Expire 2 (seconds)
    connectionRefused(e, banText(int(readNumber(payload, 1)), readNumber(payload, 2)))
  of 9: # ConnectFailureEv: Reason 1. The server in trouble: the reconnection goes on
    let reason = int(readNumber(payload, 1))
    escreverLog("WhatsApp connection failure: reason " & $reason & " " & campoBytes(payload, 2))
    let text = connectFailureText(reason)
    if text.len > 0: connectionRefused(e, text)
  of 10: # ClientOutdatedEv
    connectionRefused(e, outdatedText())
  of 12: # DisconnectedEv
    e.neonizeOnline = false
    e.esperaConnectedEv = false
    if e.modo == mConectado and not neonizeConectado():
      iniciarReconexao(e)
  of 13: # HistorySyncEv
    let hs = decodificarHistorySyncEvent(payload)
    concluiHistorySyncContato(e, hs)
  of 17: # MessageEv
    tratarMensagemNeonize(e, payload)
  of 18: # ReceiptEv
    tratarReciboNeonize(e, payload)
  of 19: # ChatPresenceEv
    tratarDigitandoNeonize(e, payload)
  of 20: # PresenceEv
    tratarPresencaNeonize(e, payload)
  of 21: # JoinedGroupEv: GroupInfo 4, whose JID is 1
    let group = normalizarJid(jidParaString(decodificarJid(campoBytes(campoBytes(payload, 4), 1))))
    loadRemovedChats(e)
    if e.removedChats.hasKey(group):   # joined or added again: a group deleted here comes back
      discard e.removedChats.joinedAgain(group, getTime().toUnix(), confirmed = true)
      saveRemovedChats(e)
    reloadGroupLater(e, group)
  of 22: # GroupInfoEv: JID 1
    let group = normalizarJid(jidParaString(decodificarJid(campoBytes(payload, 1))))
    if not chatHidden(e, group, getTime().toUnix()):   # the notice that you left a group you deleted
      reloadGroupLater(e, group)
  of 44: # UndecryptableMessageEv
    handleUndecryptable(e, payload)
  of 25: # PrivacySettingsEv
    let pv = decodificarPrivacySettingsEv(payload)
    if pv.readReceiptsChanged or pv.settings.readReceipts != 0:
      e.privacidadeCarregada = true
      e.confirmacaoLeitura = pv.settings.readReceipts != 7
  of 100: # mensagem agendada que o servidor publicou (litezapp_agendar.go)
    tratarAgendadaPublicada(e, payload)
  of 101: # chave de uma mensagem agendada por outra pessoa (litezapp_agendar.go)
    tratarAgendadaRevelada(e, payload)
  of 27: # OfflineSyncCompletedEv
    handleOfflineSyncDone(e)
  of 30: # BlocklistEv: bloqueou/desbloqueou no celular
    atualizarBloqueados(e)
  of 56, 58: # AppStateSyncCompleteEv, ContactSyncEv
    handleAppStateSynced(e, eventId, payload)
  of 59: # PushNameEv: a mensagem que o trouxe já leva o nome à tela (agendarPerfisNaTela); a agenda vem depois
    if e.modo == mConectado: agendarReleituraAgenda(e, 30.0)
  of 46, 47, 48, 49: # ChatArchiveEv, ChatPinEv, ChatMuteEv, ChatMarkAsReadEv
    handleChatState(e, eventId, payload)
  of 55: # AppStateEv: só a trava de conversa (as demais ações já chegam pelos eventos próprios)
    handleChatLock(e, payload)
  of 51: # ChatDeleteEv
    if isFromFullSync(payload, 4): return
    let j = decodificarJidCampo1(payload)
    let chatCanon = knownChatId(e, jidParaString(j))
    if chatCanon.len > 0:
      removerConversaLocal(e, chatCanon)
  of 52: # MessageDeleteForMeEv
    handleDeletedForMe(e, payload)
  of 53: # MessageStarEv
    handleStarred(e, payload)
  of 54: # ChatClearEv
    handleChatCleared(e, payload)
  else:
    discard

proc handleClientStopped(e: var Estado, payload: string) =
  e.neonizeOnline = false
  if e.modo == mLogin:
    e.modo = mOciosa
    let msg = if payload.len > 0: t("Não foi possível conectar ao WhatsApp: ", "Couldn't connect to WhatsApp: ", "No se pudo conectar a WhatsApp: ") & payload
              else: t("Conexão encerrada antes de concluir o pareamento.", "The connection ended before pairing finished.", "La conexión se cerró antes de terminar la vinculación.")
    enviarEvento(EV_ERRO, msg)
    enviarEvento(EV_PRONTO)
  elif e.modo == mReconectando:
    e.reconForcar = false
  elif e.modo == mConectado:
    iniciarReconexao(e)

proc processarEventosNeonize(e: var Estado) =
  ## Drena os eventos, mas cede a vez a um comando pendente (abrir conversa) ou a uma mensagem na fila de
  ## envio a cada 50 ms: uma rajada de histórico não atrasa envio nem recebimento, e nenhum evento é perdido.
  ## Mensagens e recibos acumulados são gravados em lotes de até 0,1 s, uma transação por lote.
  var ev: NeonizeEvent
  var loteEm = 0.0
  defer:
    if e.starredChanged and not neonizeTemEventos(): sendStarred(e)
    gravarLoteAberto()
  let tIni = epochTime()
  while (epochTime() - tIni < 0.05 or not (haComandoPendente() or saidaPronta(e) or hasFinished())) and popNeonizeEvent(ev):
    case ev.kind
    of nekQr:
      if not handleQrCode(e, ev.payload): return
    of nekLogin:
      handleLoginResult(e, ev.payload)
      if e.modo == mOciosa: return
    of nekEvent:
      registrarEvento("WhatsApp evento " & $ev.eventId & " (" & $ev.payload.len & " bytes)")
      if ev.eventId notin [17, 18] or epochTime() - loteEm > 0.1: gravarLoteAberto()
      if ev.eventId in [17, 18] and e.modo == mConectado and emRajadaOffline(e) and not loteBancoAberto():
        try:
          abrirLoteBanco()
          loteEm = epochTime()
        except Exception: discard   # sem lote, cada mensagem é gravada sozinha, como sempre
      handleWhatsAppEvent(e, ev.eventId, ev.payload)
    of nekSaiu:
      handleClientStopped(e, ev.payload)
