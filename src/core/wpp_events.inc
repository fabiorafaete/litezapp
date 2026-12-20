# Events of the DLL, and the end of a reconnection.
# Part of wppapi.nim: included by it, does not compile alone. The order of the includes matters.

proc desistirReconexao(e: var Estado, motivo: string, fechar: bool) =
  e.saidas.setLen(0)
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

proc handleQrCode(e: var Estado, payload: string): bool =
  ## false: the session was lost, stop reading events.
  result = true
  let qrTexto = payload.strip()
  if e.modo == mReconectando:
    limparMarcadorSessao()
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
  salvarMarcadorSessao()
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
  limparMarcadorSessao()
  pararServidor(e)
  if e.modo == mReconectando:
    desistirReconexao(e, t("Sua sessão do WhatsApp foi desconectada. Conecte novamente.", "Your WhatsApp session was disconnected. Connect again.", "Tu sesión de WhatsApp se desconectó. Vuelve a conectarte."), false)
  elif e.modo in {mConectado, mLogin}:
    e.modo = mOciosa
    enviarEvento(EV_DESCONECTADO, t("Sua sessão do WhatsApp foi desconectada. Conecte novamente.", "Your WhatsApp session was disconnected. Connect again.", "Tu sesión de WhatsApp se desconectó. Vuelve a conectarte."))

const META_REGULAR_LOW = "regular_low_loaded"   ## this account already received its pinned and locked chats

proc reloadRegularLow(e: var Estado) {.gcsafe.}

proc handleOfflineSyncDone(e: var Estado) =
  e.offlineSyncConcluido = true
  if e.offlineDesde > 0:
    try: escreverLog("ABERTURA: mensagens acumuladas recebidas em " & formatFloat(epochTime() - e.offlineDesde, ffDecimal, 1) & " s.")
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
    reloadRegularLow(e)

proc markRegularLowLoaded() =
  try: metaGravar(META_REGULAR_LOW, "1")
  except Exception: registrarExcecao("Could not save that regular_low was loaded")

proc reloadRegularLow(e: var Estado) =
  ## Once per run: fetches the regular_low collection again with the events on. Only then the chats that were already
  ## pinned or locked, and the secret code created before, reach LiteZapp. Later changes arrive one by one.
  ## When the copy of the server does not pass the check ("mismatching LTHash"), asks the phone for its own. It comes
  ## later: one event per chat, and then event 56.
  if e.modo != mConectado or e.trancRecarregada or not neonizeRecarregarAppStateDisponivel(): return
  if metaLer(META_REGULAR_LOW) == "1": return
  e.trancRecarregada = true       # before the call: its own result also arrives as event 56
  let err = neonizeRecarregarAppState("regular_low")
  escreverLog("REGULAR_LOW (pinned and locked chats): " & (if err.len > 0: err else: "loaded"))
  if err.len == 0: markRegularLowLoaded()
  else:
    let failure = neonizePedirRecuperacaoAppState("regular_low", int64(epochTime()))
    escreverLog("REGULAR_LOW: " & (if failure.len > 0: "could not ask the phone: " & failure else: "copy asked to the phone"))

proc handleAppStateSynced(e: var Estado, eventId: int, payload: string) =
  if e.modo == mConectado: agendarReleituraAgenda(e)
  if eventId != 56: return
  let fromPhone = syncedCollection(payload) == "regular_low" and e.trancRecarregada and
                  metaLer(META_REGULAR_LOW) != "1"
  if fromPhone:
    markRegularLowLoaded()
    escreverLog("REGULAR_LOW: copy of the phone received")
  else: reloadRegularLow(e)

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
        c.muteEndTime = silencioParaPb(silencioDeMuteAction(st.flag, st.muteEndTimestamp))
      of 49:
        if st.flag:
          c.unreadCount = 0'u32
          c.markedAsUnread = false
        elif c.unreadCount == 0'u32: c.unreadCount = 1'u32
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

proc handleDeletedForMe(e: var Estado, payload: string) =
  let dm = decodificarMsgDeleteForMe(payload)
  let chatCanon = knownChatId(e, jidParaString(dm.chatJid))
  if chatCanon.len > 0 and dm.msgId.len > 0:
    apagarMensagemPorId(chatCanon, dm.msgId)
    if chatCanon == chatEmMemoria:
      var novo: seq[MsgInfo]
      for m in msgsEmMemoria:
        if m.id != dm.msgId: novo.add m
      msgsEmMemoria = novo
      if chatCanon == e.chatId: emitirListaMsgsParaGui(chatCanon, novo)

proc handleChatCleared(e: var Estado, payload: string) =
  let j = decodificarJidCampo1(payload)
  let chatCanon = knownChatId(e, jidParaString(j))
  if chatCanon.len > 0:
    esvaziarConversaLocal(chatCanon)
    e.ultimasHist.del(chatCanon)
    if chatCanon == e.chatId: emitirListaMsgsParaGui(chatCanon, @[])
    if e.modo == mConectado: marcarChatsDirty(e)

proc handleWhatsAppEvent(e: var Estado, eventId: int, payload: string) =
  case eventId
  of 2:  # PairStatusEv
    let ps = decodificarPairStatus(payload)
    if ps.status == 2:
      salvarMarcadorSessao()
      if ps.id.user.len > 0:
        registrarMeuId(e, jidParaString(ps.id))
  of 3:  # ConnectedEv
    handleConnected(e)
  of 6:  # LoggedOutEv
    handleLoggedOut(e)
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
    let j = decodificarJidCampo1(payload)
    let chatCanon = knownChatId(e, jidParaString(j))
    if chatCanon.len > 0:
      removerConversaLocal(e, chatCanon)
  of 52: # MessageDeleteForMeEv
    handleDeletedForMe(e, payload)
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

proc processarEventosNeonize(e: var Estado) =
  ## Drena os eventos, mas cede a vez a um comando pendente (abrir conversa) ou a uma mensagem na fila de
  ## envio a cada 50 ms: uma rajada de histórico não atrasa envio nem recebimento, e nenhum evento é perdido.
  ## Mensagens e recibos acumulados são gravados em lotes de até 0,1 s, uma transação por lote.
  var ev: NeonizeEvent
  var loteEm = 0.0
  defer: gravarLoteAberto()
  let tIni = epochTime()
  while (epochTime() - tIni < 0.05 or not (haComandoPendente() or saidaPronta(e) or hasFinished())) and popNeonizeEvent(ev):
    case ev.kind
    of nekQr:
      if not handleQrCode(e, ev.payload): return
    of nekLogin:
      discard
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
