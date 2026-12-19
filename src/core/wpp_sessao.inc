proc registrarPinRecebido(chat, alvoId: string, fixar: bool, quandoSeg, segundos: int64) {.gcsafe.}   # em wpp_fixadas.inc
proc atualizarBloqueados(e: var Estado) {.gcsafe.}   # em wpp_conversas_cmd.inc
proc tratarStatusNeonize(e: var Estado, nm: PbNeonizeMessage, autor: string) {.gcsafe.}   # em wpp_status.inc
proc tratarStatusHistorico(e: var Estado, wm: PbWebMessage): bool {.gcsafe.}   # em wpp_status.inc
proc tratarPresencaNeonize(e: var Estado, payload: string) {.gcsafe.}   # em wpp_presenca.inc
proc tratarDigitandoNeonize(e: var Estado, payload: string) {.gcsafe.}   # em wpp_presenca.inc
proc meuJidParaEnquete(): string {.gcsafe.}   # em wpp_enquetes.inc
proc registrarEnqueteRecebida(chatCanon, msgId: string, m: PbE2EMessage, info: string, substituir: bool) {.gcsafe.}   # em wpp_enquetes.inc
proc tratarVotoNeonize(e: var Estado, payload: string, nm: PbNeonizeMessage, chatCanon, senderCanon: string) {.gcsafe.}   # em wpp_enquetes.inc
proc votosQueEsperavam(e: var Estado, msgId: string) {.gcsafe.}   # em wpp_enquetes.inc
proc registrarVotosDoHistorico(e: Estado, chatCanon, msgId: string, opcoes: seq[string], votos: seq[PbVotoHistorico]) {.gcsafe.}   # em wpp_enquetes.inc

proc removerConversaLocal(e: var Estado, chatCanon: string, apagarMidias = false,
                          atualizarLista = true) {.gcsafe.}   # em wpp_conversas_cmd.inc
# LiteZapp — Sessão Neonize FFI: iniciar, reconectar, QR Code e pareamento por número.
# Parte do wppapi.nim: é incluído por ele (include) e não compila sozinho. A ordem dos includes importa.

var
  histPedidoEm {.threadvar.}: Table[string, float]    ## quando o histórico antigo da conversa foi pedido ao celular
  histRespostaEm {.threadvar.}: Table[string, float]  ## quando o celular respondeu (HistorySync ON_DEMAND) para a conversa
  histPushEm {.threadvar.}: float                     ## último bloco de histórico enviado pelo celular por conta própria

proc emRajadaOffline(e: Estado): bool {.gcsafe.}

proc marcarChatsDirty(e: var Estado, imediato: bool = false) =
  ## Agrupa várias mudanças numa única atualização da lista. O prazo não é adiado a cada nova
  ## mensagem: numa rajada (mensagens acumuladas ao reabrir o app), a lista sai no máximo em 0,2 s
  ## (2 s enquanto elas chegam).
  if imediato:
    e.chatsDirty = false
    atualizarChats(e)
  elif not e.chatsDirty:
    e.chatsDirty = true
    # Montar a lista custa caro: a cada 0,2 s, tomava mais tempo que gravar as mensagens acumuladas.
    e.chatsFlushEm = epochTime() + (if emRajadaOffline(e): 2.0 else: 0.2)

proc emRajadaOffline(e: Estado): bool =
  ## Mensagens acumuladas (app fechado, PC desligado, sem rede) chegando juntas logo após conectar,
  ## antes do OfflineSyncCompleted. Caso esse evento não chegue, termina 30 s depois da última
  ## mensagem acumulada, ou 90 s depois de conectar se não veio nenhuma.
  if e.offlineSyncConcluido or e.offlineDesde <= 0: return false
  if e.offlineUltima > 0: epochTime() - e.offlineUltima < 30.0
  else: epochTime() - e.offlineDesde < 90.0

proc anotarAcumulada(e: var Estado, tMsg: int64): bool =
  ## true se a mensagem foi enviada antes desta conexão e chegou na entrega das acumuladas.
  result = not e.offlineSyncConcluido and tMsg > 0 and normalizarTempoSeg(tMsg) < int64(e.offlineDesde)
  if result: e.offlineUltima = epochTime()

proc avisarResumoOffline(e: var Estado) =
  ## Fala um resumo único das mensagens acumuladas que entraram sem aviso individual.
  if e.msgsOfflineSuprimidas <= 0: return
  let n = e.msgsOfflineSuprimidas
  e.msgsOfflineSuprimidas = 0
  let qtd = if n == 1: t("Mais 1 mensagem nova recebida", "1 more new message received", "1 mensaje nuevo más recibido")
            else: t("Mais " & $n & " mensagens novas recebidas", $n & " more new messages received", $n & " mensajes nuevos más recibidos")
  enviarEvento(EV_PROGRESSO, qtd & t(" enquanto o LiteZapp estava desconectado.", " while LiteZapp was disconnected.", " mientras LiteZapp estaba desconectado."))

proc tipoReciboLeitura(e: Estado, played: bool = false): string =
  if played:
    if e.confirmacaoLeitura: "played" else: "played-self"
  else:
    if e.confirmacaoLeitura: "read" else: "read-self"

proc enviarReciboLeituraChat(e: var Estado, chatId: string, msgIds: seq[string],
                             played: bool = false) =
  if e.modo != mConectado or chatId.len == 0 or msgIds.len == 0: return
  let tipo = tipoReciboLeitura(e, played)
  let agora = getTime().toUnix()
  if not ehGrupo(chatId):
    let err = neonizeMarkRead(chatId, chatId, msgIds, agora, tipo)
    if err.len > 0:
      try: escreverLog("MarkRead (" & chatId & "): " & err)
      except Exception: discard
    return
  var porRem = initTable[string, seq[string]]()
  for id in msgIds:
    let rem = e.msgRemetentes.getOrDefault(id, "")
    if not porRem.hasKey(rem): porRem[rem] = @[]
    porRem[rem].add id
  for rem, idsRem in porRem:
    let err = neonizeMarkRead(chatId, rem, idsRem, agora, tipo)
    if err.len > 0:
      try: escreverLog("MarkRead grupo (" & chatId & "): " & err)
      except Exception: discard

proc concluiHistorySyncContato(e: var Estado, hs: PbHistorySync) =
  var mudou = false
  for m in hs.pnToLidMappings:
    let pn = normalizarJid(m.pnJid)
    let lid = normalizarJid(m.lidJid)
    if pn.len > 0 and lid.len > 0 and lid.endsWith("@lid"):
      e.lidFone[lid] = pn
      lidFoneGlobal[lid] = pn
      try: migrarChatIdBanco(lid, pn)
      except Exception: discard
      mudou = true
  for p in hs.pushnames:
    let id = normalizarJid(p.id)
    let nome = p.pushname.strip()
    if id.len > 0 and nome.len > 0:
      e.histPushnames[id] = nome
      if ehNomePerfil(nome):
        adicionarMapaNomes(nomesJidsGlobal, id, nome)
      mudou = true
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
      mudou = true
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
  var perfisNovos = false   ## mensagens deste lote trouxeram nome de perfil que o app não conhecia
  var chatAbertaMudou = false
  for wm in hs.statusMsgs:
    if tratarStatusHistorico(e, wm): perfisNovos = true
  for c in hs.conversations:
    let rawId = c.id.strip()
    if rawId.len == 0: continue
    let rawNorm = normalizarJid(rawId)
    var idCanon = rawNorm
    let pn = normalizarJid(c.pnJid)
    let lid = normalizarJid(c.lidJid)
    if pn.len > 0 and lid.len > 0 and lid.endsWith("@lid"):
      e.lidFone[lid] = pn
      lidFoneGlobal[lid] = pn
    if idCanon.endsWith("@lid"):
      if pn.len > 0:
        e.lidFone[idCanon] = pn
        lidFoneGlobal[idCanon] = pn
        idCanon = pn
      elif e.lidFone.hasKey(idCanon):
        idCanon = normalizarJid(e.lidFone[idCanon])
    if rawNorm != idCanon and rawNorm.endsWith("@lid"):
      try: migrarChatIdBanco(rawNorm, idCanon)
      except Exception: discard
    if idCanon == "status@broadcast":
      for wm in c.messages:
        if tratarStatusHistorico(e, wm): perfisNovos = true
      continue
    if idCanon.len == 0 or idCanon.endsWith("@broadcast") or idCanon.endsWith("@newsletter"):
      continue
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
    if e.chatsHist.hasKey(idCanon):
      let prev = e.chatsHist[idCanon]
      if final.name.len == 0: final.name = prev.name
      if final.displayName.len == 0: final.displayName = prev.displayName
      if final.pnJid.len == 0: final.pnJid = prev.pnJid
      if final.lidJid.len == 0: final.lidJid = prev.lidJid
      if prev.isParentGroup: final.isParentGroup = true
      if prev.isDefaultSubgroup: final.isDefaultSubgroup = true
      if prev.markedAsUnread: final.markedAsUnread = true
      if hs.syncType == 6:
        if prev.unreadCount > final.unreadCount: final.unreadCount = prev.unreadCount
        if prev.archived: final.archived = true
        if prev.pinned > final.pinned: final.pinned = prev.pinned
        if prev.muteEndTime > final.muteEndTime: final.muteEndTime = prev.muteEndTime
      if final.parentGroupId.len == 0: final.parentGroupId = prev.parentGroupId
      if prev.locked: final.locked = true
      if prev.lastMsgTimestamp > final.lastMsgTimestamp:
        final.lastMsgTimestamp = prev.lastMsgTimestamp
      if prev.conversationTimestamp > final.conversationTimestamp:
        final.conversationTimestamp = prev.conversationTimestamp
    e.chatsHist[idCanon] = final

    # Extrai mensagens da conversa para gravação em lote numa única transação SQLite
    var msgsHist: seq[MsgInfo]
    var paresHist: seq[tuple[m: MsgInfo, remJid: string]]
    for wm in c.messages:
      let mid = wm.id.strip()
      if mid.len == 0: continue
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
        if aprenderPerfil(e, remJid, pushWm): perfisNovos = true
        if rawRem != remJid and aprenderPerfil(e, rawRem, pushWm): perfisNovos = true
      if wm.msg.kind == "pin":
        let quando = if wm.msg.pinTsMs > 0: wm.msg.pinTsMs div 1000 else: wm.timestamp
        registrarPinRecebido(idCanon, wm.msg.targetId, wm.msg.pinTipo == 1, quando, wm.msg.pinSegundos)
        continue
      let ack = if wm.fromMe: mapearStatusWebMsg(wm.status, wm.hasStatus) else: -1
      let mi = pbMsgParaMsgInfo(e, idCanon, mid, remJid, wm.fromMe, wm.timestamp, ack, wm.pushname, wm.msg)
      if mi.texto.len > 0:
        msgsHist.add mi
        paresHist.add (mi, (if wm.fromMe: "" else: remJid))
        if not wm.fromMe and remJid.len > 0:
          e.msgRemetentes[mi.id] = remJid
        if wm.rawE2E.len > 0:
          protosBatch.add RegMidiaProto(msgId: mi.id, chatId: idCanon, mime: wm.msg.mimetype, proto: wm.rawE2E)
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
    if msgsHist.len > 0:
      msgsHist.sort(proc (a, b: MsgInfo): int = cmp(a.t, b.t))
      paresHist.sort(proc (a, b: tuple[m: MsgInfo, remJid: string]): int = cmp(a.m.t, b.m.t))
      let ultPar = paresHist[^1]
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
      lotesBatch.add LoteChat(chatId: idCanon, msgs: msgsHist, ultimoT: ult.t)
      if idCanon == e.chatId:
        chatAbertaMudou = true
    mudou = true

  if lotesBatch.len > 0:
    try: gravarLoteUpsert(lotesBatch)
    except Exception: registrarExcecao("HistorySync: falha ao gravar lote")
  if protosBatch.len > 0:
    try: registrarMidiaProtos(protosBatch)
    except Exception: registrarExcecao("HistorySync: falha ao gravar protos de mídia")
  if perfisNovos: agendarPerfisNaTela(e)

  if chatAbertaMudou and e.chatId.len > 0:
    let todasOpen = carregarMsgs(e.chatId)
    if todasOpen.len > 0:
      if chatEmMemoria == e.chatId or chatEmMemoria.len == 0:
        chatEmMemoria = e.chatId
        msgsEmMemoria = todasOpen
      e.primeiroIdMsgs = todasOpen[0].id
      emitirListaMsgsParaGui(e.chatId, todasOpen)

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
proc tratarVistoMeuStatus(e: var Estado, rc: PbReceipt) {.gcsafe.}   # em wpp_status.inc

proc aplicarEdicaoLocal(e: var Estado, chatCanon, alvoId, texto: string) =
  ## Troca o texto da mensagem editada (no celular, por outra pessoa ou aqui) no banco e na tela.
  let emCache = carregarCacheChat(chatCanon)
  var novo: seq[MsgInfo]
  var alterou = false
  for m in emCache:
    var mm = m
    if mm.id == alvoId:
      mm.texto = texto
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

proc tratarMensagemNeonize(e: var Estado, payload: string) =
  let nm = decodificarNeonizeMessage(payload)
  let src = nm.info.source
  let acumulada = anotarAcumulada(e, nm.info.timestamp)
  registrarAltJid(e, src.sender, src.senderAlt)
  registrarAltJid(e, src.chat, src.recipientAlt)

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
  chatCanon = chatDaMetaIA(chatCanon)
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

  let rawSenderCanon = normalizarJid(jidParaString(src.sender))
  let senderCanon = if rawSenderCanon.endsWith("@lid") and e.lidFone.hasKey(rawSenderCanon):
                      normalizarJid(e.lidFone[rawSenderCanon])
                    else: rawSenderCanon
  if nm.info.verifiedName.len > 0 and not src.isFromMe:
    registrarNomeComercial(senderCanon, nm.info.verifiedName)
    if not ehGrupo(chatCanon) and chatCanon != senderCanon:
      registrarNomeComercial(chatCanon, nm.info.verifiedName)
  let pushLimpo = nm.info.pushname.strip()
  if pushLimpo.len > 0 and not src.isFromMe:
    var perfilNovo = aprenderPerfil(e, senderCanon, pushLimpo)
    if rawSenderCanon != senderCanon and aprenderPerfil(e, rawSenderCanon, pushLimpo): perfilNovo = true
    if perfilNovo: agendarPerfisNaTela(e)     # perfil que chegou agora: participantes e conversa aberta

  if nm.msg.kind == "agendada":            # só aparece na hora marcada, quando a chave chega
    if not src.isFromMe: guardarAgendadaTrancada(e, nm.msg.targetId, payload)
    return

  # Protocolo: revogação / edição
  if nm.msg.kind == "protocol_revoke" and nm.msg.targetId.len > 0:
    let emCache = carregarCacheChat(chatCanon)
    var novo: seq[MsgInfo]
    var alterou = false
    for m in emCache:
      var mm = m
      if mm.id == nm.msg.targetId:
        mm.texto = TXT_APAGADA
        mm.ehAudio = false
        mm.duracao = 0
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
    return

  if nm.msg.kind == "protocol_edit" and nm.msg.targetId.len > 0 and nm.msg.text.len > 0:
    aplicarEdicaoLocal(e, chatCanon, nm.msg.targetId, nm.msg.text)
    return

  # Mensagens temporárias da conversa individual: o aviso de mudança e o prazo que vem em cada mensagem
  if not ehGrupo(chatCanon):
    let tsMsg = if nm.info.timestamp > 0: nm.info.timestamp else: getTime().toUnix()
    if nm.msg.ehTemporarias:
      registrarTemporarias(e, chatCanon, nm.msg.temporariasSeg,
                           (if nm.msg.temporariasTs > 0: nm.msg.temporariasTs else: tsMsg))
    elif nm.msg.ctx.expiracao > 0'u32:
      registrarTemporarias(e, chatCanon, int64(nm.msg.ctx.expiracao), tsMsg)

  # Fixação de mensagem feita no celular ou por outro participante
  if nm.msg.kind == "pin":
    let quando = if nm.msg.pinTsMs > 0: nm.msg.pinTsMs div 1000
                 elif nm.info.timestamp > 0: nm.info.timestamp else: getTime().toUnix()
    registrarPinRecebido(chatCanon, nm.msg.targetId, nm.msg.pinTipo == 1, quando, nm.msg.pinSegundos)
    return

  # Reação recebida ao vivo
  if nm.msg.kind == "reaction" and nm.msg.targetId.len > 0:
    let emCache = carregarCacheChat(chatCanon)
    var novo: seq[MsgInfo]
    var novaReac = ""
    var alterou = false
    for m in emCache:
      var mm = m
      if mm.id == nm.msg.targetId:
        var lista = parsearReacoesMsg(mm.reacoes)
        if src.isFromMe:
          novaReac = alternarReacaoMsg(mm.reacoes, nm.msg.text).nova
        else:
          let emj = nm.msg.text.strip()
          if emj.len > 0:
            var achou = false
            for r in lista.mitems:
              if r.emoji == emj:
                inc r.count
                achou = true
                break
            if not achou:
              lista.add ReacaoMsg(emoji: emj, count: 1, porMim: false)
          novaReac = serializarReacoesMsg(lista)
        mm.reacoes = novaReac
        alterou = true
      novo.add mm
    if alterou:
      try: atualizarReacaoMsgBanco(chatCanon, nm.msg.targetId, novaReac)
      except Exception: discard
      if chatCanon == chatEmMemoria: msgsEmMemoria = novo
      if chatCanon == e.chatId:
        enviarEvento(EV_REACAO_MSG, chatCanon & SEP_CAMPO & nm.msg.targetId & SEP_CAMPO & novaReac)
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
  if not rapido:
    emCache = carregarCacheChat(chatCanon)
    consolidadas = mesclarMensagens(emCache, @[mi])
    discard gravarMesclado(chatCanon, emCache, consolidadas)
  if not src.isFromMe and senderCanon.len > 0:
    e.msgRemetentes[mi.id] = senderCanon
  if nm.rawE2E.len > 0:
    try:
      registrarMidiaProtos(@[RegMidiaProto(msgId: mi.id, chatId: chatCanon,
                                           mime: nm.msg.mimetype, proto: nm.rawE2E)])
    except Exception: discard
  if chatCanon == e.chatId:
    e.emitirMsgsPendente = false
    var pos = -1
    if consolidadas.len == emCache.len + 1:          # só entrou esta: a tela recebe o trecho final
      for i in countdown(consolidadas.high, 0):
        if consolidadas[i].id == mi.id:
          pos = i
          break
    if pos > 0: emitirCaudaMsgsParaGui(chatCanon, consolidadas, pos - 1)
    else: emitirListaMsgsParaGui(chatCanon, consolidadas)
    if not mi.euMesmo and e.modo == mConectado:
      enviarReciboLeituraChat(e, chatCanon, @[mi.id], played = false)
  if e.modo == mConectado and chatCanon notin histAutoPedido and
     (if rapido: contarMsgsChat(chatCanon) <= 5 else: emCache.len < 5) and
     mi.id.len > 0 and not mi.id.startsWith("sint:") and mi.t > 0:
    histAutoPedido.incl chatCanon
    discard solicitarHistoricoChat(e, chatCanon, mi.id, mi.euMesmo, mi.t, 100)

  var conv = if e.chatsHist.hasKey(chatCanon): e.chatsHist[chatCanon] else: PbConversation(id: chatCanon)
  if uint64(mi.t) >= conv.lastMsgTimestamp:
    conv.lastMsgTimestamp = uint64(mi.t)
    conv.conversationTimestamp = max(conv.conversationTimestamp, uint64(mi.t))
  if mi.euMesmo:
    conv.unreadCount = 0'u32
    conv.markedAsUnread = false
  elif chatCanon != e.chatId:
    inc conv.unreadCount
  e.chatsHist[chatCanon] = conv
  let grp = ehGrupo(chatCanon)
  e.ultimasHist[chatCanon] = (limpar(limparMencoesNoTexto(mi.texto, nomesJidsGlobal, e.meusIds)),
                              mi.euMesmo, mi.ack, mi.t,
                              (if (not mi.euMesmo) and grp: mi.remetente else: ""),
                              (if mi.euMesmo: "" else: senderCanon), mi.duracao)

  if not mi.euMesmo and silencioEf(e, chatCanon) == 0 and not arquivadaEf(e, chatCanon):
    let nomeExib = if grp:
                     let gName = if e.gruposMeta.hasKey(chatCanon): e.gruposMeta[chatCanon].name else: ""
                     primeiroNaoVazio(gName, conv.displayName, conv.name, parteUsuario(chatCanon))
                   else:
                     nomeParaMostrar(resolverNomeContatoMsg(e, chatCanon, nm.info.pushname))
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
  # Transcrição automática (Configurações, aba Transcrições): a tela decide se transcreve. Só a que chegou agora;
  # as acumuladas enquanto o app estava fechado não, para não encher a fila de transcrição de uma vez.
  if not mi.euMesmo and not acumulada and mi.tipo == "ptt" and mi.id.len > 0 and not mi.id.startsWith("sint:"):
    enviarEvento(EV_VOZ_RECEBIDA, mi.id & SEP_CAMPO & limpar(chatCanon) & SEP_CAMPO & (if grp: "1" else: "0"))
  if e.modo == mConectado and not e.syncPrimeira:
    marcarChatsDirty(e)

proc tratarAgendadaPublicada(e: var Estado, payload: string) {.gcsafe.}
proc tratarAgendadaRevelada(e: var Estado, payload: string) {.gcsafe.}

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

  let emCache = carregarCacheChat(chatCanon)
  if emCache.len == 0: return
  var novo: seq[MsgInfo]
  var primeiraAlterada = -1
  for i, m in emCache:
    var mm = m
    if mm.euMesmo and mm.id in rc.messageIds and mm.ack < ackNovo:
      mm.ack = ackNovo
      mm.tAck = tAck
      if primeiraAlterada < 0: primeiraAlterada = i
    novo.add mm
  if primeiraAlterada >= 0:
    if gravarMesclado(chatCanon, emCache, novo) and chatCanon == e.chatId:
      emitirCaudaMsgsParaGui(chatCanon, novo, primeiraAlterada - 1)
    if novo.len > 0:
      let ult = novo[^1]
      if ult.euMesmo and ult.id in rc.messageIds and e.ultimasHist.hasKey(chatCanon):
        var u = e.ultimasHist[chatCanon]
        u.ack = ackNovo
        e.ultimasHist[chatCanon] = u
        if e.modo == mConectado:
          marcarChatsDirty(e)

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

proc cmdIniciar(e: var Estado) =
  restaurarChatsSalvos(e)
  if e.listaSalva.len > 0:
    enviarEvento(EV_CHATS_CACHE, e.listaSalva)
  if not temSessaoSalva(e.cfg):
    e.modo = mOciosa
    enviarEvento(EV_PRONTO)
    return
  iniciarReconexao(e, true, t("Iniciando a conexão com o WhatsApp. Aguarde.", "Starting the connection to WhatsApp. Please wait.", "Iniciando la conexión con WhatsApp. Espera un momento."))

proc sessaoViva(e: var Estado): bool =
  goRodando and neonizeConectado() and neonizeLogado()

proc pararServidorGuardando(e: var Estado) =
  ## Reinício forçado da conexão: fecha só o socket, grava o que a DLL ainda entrega (já confirmado
  ## ao WhatsApp) e só então para o cliente. Stop direto descartaria esses eventos.
  if goRodando:
    neonizeDesconectarSocket()
    let limite = epochTime() + 1.5
    var quietoDesde = epochTime()
    while epochTime() < limite:
      if neonizeTemEventos():
        processarEventosNeonize(e)
        quietoDesde = epochTime()
      elif epochTime() - quietoDesde > 0.4:
        break
      sleep(50)
    if e.modo == mConectado: e.modo = mReconectando   # o socket foi fechado: segue reconectando
  pararServidor(e)

proc tickReconectando(e: var Estado) =
  let agora = epochTime()
  if agora < e.reconProx: return
  inc e.reconTent
  e.reconProx = agora + atrasoReconexao(e.reconTent)
  if e.reconFaseDesde == 0: e.reconFaseDesde = agora
  if not temInternet():
    # Sem internet: mantém a sessão salva e aguarda a rede voltar sem derrubar para o login.
    e.reconInicio = agora
    e.reconFaseDesde = agora
    e.reconProx = agora + 3.0
    return
  let limite = 45.0
  if e.reconInicial and agora - e.reconInicio > limite and not e.neonizeOnline and e.reconTent > 6 and
     not garantirServidor(e, CMD_INICIAR, ""):
    pararServidor(e)
    enviarEvento(EV_ERRO, t("O WhatsApp demorou demais para responder. Escolha como conectar para tentar de novo.", "WhatsApp took too long to respond. Choose how to connect to try again.", "WhatsApp tardó demasiado en responder. Elige cómo conectarte para intentarlo de nuevo."))
    desistirReconexao(e, "", false)
    return
  if not e.reconAvisou and agora - e.reconInicio > 8.0:
    e.reconAvisou = true
    if not e.reconInicial: enviarEvento(EV_STATUS, e.reconMsg)

  if e.reconForcar:
    e.reconForcar = false
    pararServidorGuardando(e)
    e.reconProx = agora + 1.0
    return

  if not garantirServidor(e, CMD_INICIAR, ""):
    if e.falhaServidor == fsFatal: desistirReconexao(e, t("Não foi possível iniciar o motor Neonize.", "Couldn't start the Neonize engine.", "No se pudo iniciar el motor Neonize."), false)
    elif e.falhaServidor == fsTransitoria: e.reconProx = agora + 3.0
    return

  if e.reconInicial and not temSessaoSalva(e.cfg):
    desistirReconexao(e, "", false)
    return

  if sessaoViva(e):
    concluirReconexao(e)
    return

  if agora - e.reconFaseDesde > 25.0:
    e.reconFaseDesde = agora
    e.reconForcar = true

  e.reconProx = agora + 0.5

proc cmdQr(e: var Estado, forcar: bool) =
  pararServidor(e)
  zerarFilaOffline(e)
  e.ultimaUrl = ""
  e.ultimoStatus = ""
  e.viaFone = false
  if not garantirServidor(e, CMD_QR, if forcar: "1" else: ""):
    enviarEvento(EV_PRONTO)
    return
  e.modo = mLogin
  e.viaFone = false
  e.iniciouEm = epochTime()
  e.ultimoRestartQr = epochTime()
  e.ultimoPoll = 0
  e.ultimaUrl = ""
  e.ultimoStatus = "QRCODE"

proc cmdFone(e: var Estado, fone: string) =
  enviarEvento(EV_STATUS, t("Solicitando código de pareamento...", "Requesting the pairing code...", "Solicitando el código de vinculación..."))
  pararServidor(e)
  zerarFilaOffline(e)
  e.ultimaUrl = ""
  e.viaFone = true
  e.modo = mLogin
  e.iniciouEm = epochTime()
  e.ultimoPoll = 0
  e.ultimoStatus = "PHONECODE"

  if not garantirServidor(e, CMD_FONE, fone):
    e.modo = mOciosa
    enviarEvento(EV_PRONTO)
    return

  # Aguarda o handshake inicial (sinalizado pelo primeiro callback de QR/canal aberto) antes de chamar PairPhone.
  var prontoParaPair = false
  var t0 = epochTime()
  while epochTime() - t0 < 12.0:
    if encerrandoApp or not goRodando: break
    var ev: NeonizeEvent
    while popNeonizeEvent(ev):
      case ev.kind
      of nekQr:
        prontoParaPair = true
      of nekEvent:
        if ev.eventId == 3:
          e.neonizeOnline = true
          entrarConectado(e)
          return
      of nekSaiu:
        e.modo = mOciosa
        enviarEvento(EV_ERRO, t("Conexão interrompida antes do pareamento.", "The connection was interrupted before pairing.", "La conexión se interrumpió antes de la vinculación."))
        enviarEvento(EV_PRONTO)
        return
      else: discard
    if prontoParaPair: break
    sleep(80)

  let ret = neonizeParearTelefone(fone, true)
  if ret.erro.len == 0 and ret.code.len > 0:
    enviarEvento(EV_CODIGO, ret.code)
  else:
    pararServidor(e)
    e.modo = mOciosa
    let msg = if ret.erro.len > 0: t("Não foi possível gerar o código: ", "Couldn't generate the code: ", "No se pudo generar el código: ") & ret.erro
              else: t("Não foi possível gerar o código de pareamento.", "Couldn't generate the pairing code.", "No se pudo generar el código de vinculación.")
    enviarEvento(EV_ERRO, msg)
    enviarEvento(EV_PRONTO)

proc guardarEventosAoEncerrar(e: var Estado) =
  ## Fechamento do app (botão Fechar, bandeja, desligar o PC). O WhatsApp considera entregue o que a
  ## DLL já recebeu (mensagens, blocos de histórico): se o processo sai antes de gravar, isso nunca
  ## mais volta e a sincronização "para" ao reabrir. Por isso: fecha só o socket (nada novo chega),
  ## grava tudo o que ainda está na fila, para o cliente e salva a lista de conversas para a próxima abertura.
  let estavaConectado = e.modo in {mConectado, mReconectando}
  e.modo = mOciosa                     # sem rede daqui em diante: nada de recibos, histórico ou reconexão
  var processou = false
  try:
    if neonizeTemEventos():
      processarEventosNeonize(e)
      processou = true
    if goRodando:
      neonizeDesconectarSocket()
      let limite = epochTime() + 3.0
      var quietoDesde = epochTime()
      while epochTime() < limite:
        if neonizeTemEventos():
          processarEventosNeonize(e)
          processou = true
          quietoDesde = epochTime()
        elif epochTime() - quietoDesde > 0.6:
          break
        sleep(50)
    neonizeParar()
    e.neonizeOnline = false
    if neonizeTemEventos():
      processarEventosNeonize(e)
      processou = true
  except Exception:
    registrarExcecao("Encerramento: falha ao gravar eventos pendentes do Neonize")
  if processou and estavaConectado and e.chatsAplicadas:
    try:
      var ok = false
      let chats = listarChats(e, ok, exigirRodando = false)
      if ok and chats.len > 0:
        let payload = montarPayloadChats(e, chats)
        if payload.len > 0 and payload != e.listaSalva:
          e.listaSalva = payload
          salvarListaChats(payload)
        salvarTemposChats(e)
    except Exception:
      registrarExcecao("Encerramento: falha ao salvar a lista de conversas")
