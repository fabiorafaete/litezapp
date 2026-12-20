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

proc saidaPronta(e: Estado): bool {.inline.} =
  ## Há mensagem minha na fila de envio esperando a vez (não um reenvio adiado).
  e.saidas.len > 0 and epochTime() >= e.saidaProx

proc processarEventosNeonize(e: var Estado) =
  ## Drena os eventos, mas cede a vez a um comando pendente (abrir conversa) ou a uma mensagem na fila de
  ## envio a cada 50 ms: uma rajada de histórico não atrasa envio nem recebimento, e nenhum evento é perdido.
  ## Mensagens e recibos acumulados são gravados em lotes de até 0,1 s, uma transação por lote.
  var ev: NeonizeEvent
  var loteEm = 0.0
  defer: gravarLoteAberto()
  let tIni = epochTime()
  while (epochTime() - tIni < 0.05 or not (haComandoPendente() or saidaPronta(e))) and popNeonizeEvent(ev):
    case ev.kind
    of nekQr:
      let qrTexto = ev.payload.strip()
      if e.modo == mReconectando:
        limparMarcadorSessao()
        pararServidor(e)
        let msg = if e.reconInicial: "" else: t("Sua sessão do WhatsApp foi desconectada. Conecte novamente.", "Your WhatsApp session was disconnected. Connect again.", "Tu sesión de WhatsApp se desconectó. Vuelve a conectarte.")
        desistirReconexao(e, msg, false)
        return
      elif e.modo == mLogin and not e.viaFone and qrTexto.len > 0 and qrTexto != e.ultimaUrl:
        try:
          let bmp = qrParaBmpBytes(qrTexto)
          if bmp.len > 0:
            e.ultimaUrl = qrTexto
            enviarEvento(EV_QR, bmp)
        except CatchableError:
          discard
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
      case ev.eventId
      of 2:  # PairStatusEv
        let ps = decodificarPairStatus(ev.payload)
        if ps.status == 2:
          salvarMarcadorSessao()
          if ps.id.user.len > 0:
            registrarMeuId(e, jidParaString(ps.id))
      of 3:  # ConnectedEv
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
      of 6:  # LoggedOutEv
        e.neonizeOnline = false
        limparMarcadorSessao()
        pararServidor(e)
        if e.modo == mReconectando:
          desistirReconexao(e, t("Sua sessão do WhatsApp foi desconectada. Conecte novamente.", "Your WhatsApp session was disconnected. Connect again.", "Tu sesión de WhatsApp se desconectó. Vuelve a conectarte."), false)
        elif e.modo in {mConectado, mLogin}:
          e.modo = mOciosa
          enviarEvento(EV_DESCONECTADO, t("Sua sessão do WhatsApp foi desconectada. Conecte novamente.", "Your WhatsApp session was disconnected. Connect again.", "Tu sesión de WhatsApp se desconectó. Vuelve a conectarte."))
      of 12: # DisconnectedEv
        e.neonizeOnline = false
        e.esperaConnectedEv = false
        if e.modo == mConectado and not neonizeConectado():
          iniciarReconexao(e)
      of 13: # HistorySyncEv
        let hs = decodificarHistorySyncEvent(ev.payload)
        concluiHistorySyncContato(e, hs)
      of 17: # MessageEv
        tratarMensagemNeonize(e, ev.payload)
      of 18: # ReceiptEv
        tratarReciboNeonize(e, ev.payload)
      of 19: # ChatPresenceEv
        tratarDigitandoNeonize(e, ev.payload)
      of 20: # PresenceEv
        tratarPresencaNeonize(e, ev.payload)
      of 25: # PrivacySettingsEv
        let pv = decodificarPrivacySettingsEv(ev.payload)
        if pv.readReceiptsChanged or pv.settings.readReceipts != 0:
          e.privacidadeCarregada = true
          e.confirmacaoLeitura = pv.settings.readReceipts != 7
      of 100: # mensagem agendada que o servidor publicou (litezapp_agendar.go)
        tratarAgendadaPublicada(e, ev.payload)
      of 101: # chave de uma mensagem agendada por outra pessoa (litezapp_agendar.go)
        tratarAgendadaRevelada(e, ev.payload)
      of 27: # OfflineSyncCompletedEv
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
      of 30: # BlocklistEv: bloqueou/desbloqueou no celular
        atualizarBloqueados(e)
      of 56, 58: # AppStateSyncCompleteEv, ContactSyncEv
        if e.modo == mConectado: agendarReleituraAgenda(e)
        # Uma vez por sessão, depois da primeira sincronização: busca de novo a regular_low com os eventos
        # ligados. Só assim chegam as conversas que já estavam trancadas e o código secreto criado antes.
        if ev.eventId == 56 and e.modo == mConectado and not e.trancRecarregada and
           neonizeRecarregarAppStateDisponivel():
          e.trancRecarregada = true
          let err = neonizeRecarregarAppState("regular_low")
          if err.len > 0: escreverLog("TRANCADAS: recarregar regular_low: " & err)
      of 59: # PushNameEv: a mensagem que o trouxe já leva o nome à tela (agendarPerfisNaTela); a agenda vem depois
        if e.modo == mConectado: agendarReleituraAgenda(e, 30.0)
      of 46, 47, 48, 49: # ChatArchiveEv, ChatPinEv, ChatMuteEv, ChatMarkAsReadEv
        let st = decodificarChatEstadoEv(ev.payload)
        # "Marcar como lida" de uma sincronização completa é antigo: zeraria não lidas que chegaram depois.
        if ev.eventId == 49 and st.doSyncCompleto: continue
        var chatCanon = normalizarJid(jidParaString(st.jid))
        if chatCanon.endsWith("@lid") and e.lidFone.hasKey(chatCanon):
          chatCanon = normalizarJid(e.lidFone[chatCanon])
        if chatCanon.len > 0:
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
            case ev.eventId
            of 46:
              c.archived = st.flag
              # Arquivada/desarquivada no celular: vale o WhatsApp, não a última escolha feita aqui.
              if e.convArq.hasKey(chatCanon):
                e.convArq.del(chatCanon)
                salvarEstadoConv(e)
            of 47:
              c.pinned = (if st.flag: 1'u32 else: 0'u32)
              # Fixada/desafixada (aqui ou no celular): vale o WhatsApp. Fica gravado, porque ao abrir o banco
              # da sessão pode ter a mesma conversa em duas linhas (número e @lid) com valores diferentes.
              garantirEstadoConv(e)
              if e.convFix.getOrDefault(chatCanon, not st.flag) != st.flag:
                e.convFix[chatCanon] = st.flag
                salvarEstadoConv(e)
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
      of 55: # AppStateEv: só a trava de conversa (as demais ações já chegam pelos eventos próprios)
        let tv = decodificarTravaAppState(ev.payload)
        if tv.ok:
          var chatCanon = normalizarJid(tv.jid)
          if chatCanon.endsWith("@lid") and e.lidFone.hasKey(chatCanon):
            chatCanon = normalizarJid(e.lidFone[chatCanon])
          if definirTrancada(e, chatCanon, tv.trancada) and e.modo == mConectado: marcarChatsDirty(e)
        else:
          let cs = decodificarCodigoTrancadasAppState(ev.payload)
          if cs.ok:
            garantirTrancadas(e)
            guardarCodigoTrancadas(e, cs.codigo)
      of 51: # ChatDeleteEv
        let j = decodificarJidCampo1(ev.payload)
        var chatCanon = normalizarJid(jidParaString(j))
        if chatCanon.endsWith("@lid") and e.lidFone.hasKey(chatCanon):
          chatCanon = normalizarJid(e.lidFone[chatCanon])
        if chatCanon.len > 0:
          removerConversaLocal(e, chatCanon)
      of 52: # MessageDeleteForMeEv
        let dm = decodificarMsgDeleteForMe(ev.payload)
        var chatCanon = normalizarJid(jidParaString(dm.chatJid))
        if chatCanon.endsWith("@lid") and e.lidFone.hasKey(chatCanon):
          chatCanon = normalizarJid(e.lidFone[chatCanon])
        if chatCanon.len > 0 and dm.msgId.len > 0:
          apagarMensagemPorId(chatCanon, dm.msgId)
          if chatCanon == chatEmMemoria:
            var novo: seq[MsgInfo]
            for m in msgsEmMemoria:
              if m.id != dm.msgId: novo.add m
            msgsEmMemoria = novo
            if chatCanon == e.chatId: emitirListaMsgsParaGui(chatCanon, novo)
      of 54: # ChatClearEv
        let j = decodificarJidCampo1(ev.payload)
        var chatCanon = normalizarJid(jidParaString(j))
        if chatCanon.endsWith("@lid") and e.lidFone.hasKey(chatCanon):
          chatCanon = normalizarJid(e.lidFone[chatCanon])
        if chatCanon.len > 0:
          esvaziarConversaLocal(chatCanon)
          e.ultimasHist.del(chatCanon)
          if chatCanon == e.chatId: emitirListaMsgsParaGui(chatCanon, @[])
          if e.modo == mConectado: marcarChatsDirty(e)
      else:
        discard
    of nekSaiu:
      e.neonizeOnline = false
      if e.modo == mLogin:
        e.modo = mOciosa
        let msg = if ev.payload.len > 0: t("Não foi possível conectar ao WhatsApp: ", "Couldn't connect to WhatsApp: ", "No se pudo conectar a WhatsApp: ") & ev.payload
                  else: t("Conexão encerrada antes de concluir o pareamento.", "The connection ended before pairing finished.", "La conexión se cerró antes de terminar la vinculación.")
        enviarEvento(EV_ERRO, msg)
        enviarEvento(EV_PRONTO)
      elif e.modo == mReconectando:
        e.reconForcar = false
