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
