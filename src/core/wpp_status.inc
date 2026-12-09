# LiteZapp — Status (status@broadcast) pela Neonize: recebe em tempo real, guarda só os metadados (24 h)
# e a mensagem original (para baixar a mídia e citar na resposta), lista, marca visto, responde e reage.
# Parte do wppapi.nim: é incluído por ele (include) e não compila sozinho. A ordem dos includes importa.
# Publicar e "quem viu" ficam para uma próxima etapa.

const
  JID_STATUS = "status@broadcast"
  INTERVALO_LIMPEZA_STATUS_SEG = 60.0
  INTERVALO_REENVIO_STATUS_SEG = 10.0
  TIPOS_STATUS = ["chat", "image", "video", "ptt", "audio"]

var
  proxLimpezaStatus = 0.0
  proxReenvioStatus = 0.0
  proxRevisaoNomesStatus = 0.0
  syncInicialStatusFeito {.threadvar.}: bool
  ultimoPayloadStatus {.threadvar.}: string
  statusReacaoDmId {.threadvar.}: Table[string, string]   ## status -> id da curtida enviada no particular

proc resetarSyncStatus() {.gcsafe.} =
  ## Zera a marca de sincronização de Status ao conectar, reconectar ou sair.
  ultimoPayloadStatus = ""
  syncInicialStatusFeito = false

proc arquivoProtoStatus(statusId: string): string {.gcsafe.} =
  ## A mensagem original do Status (chaves da mídia e prévia da citação). Sai junto com o Status.
  pastaMidia() / "status_protos" / (nomeArquivoSeguro(statusId) & ".pb")

proc lerProtoStatus(statusId: string): string {.gcsafe.} =
  try: readFile(arquivoProtoStatus(statusId))
  except CatchableError: ""

proc limparCaptionStatus(s: string): string =
  let t = s.strip()
  if t.len <= 240: return t
  var corte = 240
  while corte > 0 and (ord(t[corte]) and 0xC0) == 0x80:
    dec corte
  t[0 ..< corte] & "…"

proc jsonStatus(it: StatusMetaInfo): JsonNode =
  ## O mesmo formato que a tela de Status já lê.
  var reacoes = newJArray()
  if it.reacoesJson.len > 0:
    try:
      let j = parseJson(it.reacoesJson)
      if j.kind == JArray: reacoes = j
    except CatchableError: discard
  %* {"messageId": it.statusId, "chatId": it.authorJid, "contact": it.contato, "t": it.timestamp,
      "type": it.mediaType, "text": it.caption, "time": horaLocalCurta(it.timestamp), "media": it.media,
      "visto": it.isViewed, "backgroundColor": it.corFundo, "textColor": it.corTexto, "fromMe": it.fromMe,
      "viewCount": it.viewCount, "myReaction": it.reacaoMinha, "reactions": reacoes}

proc payloadStatusLocal(e: Estado): string =
  ## Nome resolvido na hora (agenda/perfil chegam depois do histórico): o gravado fica só de reserva.
  var arr = newJArray()
  try:
    for it0 in listarStatusLocal():
      var it = it0
      if not it.fromMe: it.contato = resolverNomeContatoMsg(e, it.authorJid, it.contato)
      arr.add jsonStatus(it)
  except Exception: discard
  $(%* {"status": "success", "response": arr})

proc removerStatusLocal(statusId: string) =
  try: removerStatusBanco(statusId)
  except Exception: discard
  try: removeFile(arquivoProtoStatus(statusId))
  except CatchableError: discard

proc registrarStatus(e: var Estado, id, autor: string, fromMe: bool, tsBruto: int64, pushname: string,
                     msg: PbE2EMessage, raw: string, visto, aoVivo: bool): bool =
  ## Grava um Status (metadados + mensagem original). true = entrou na lista.
  if id.len == 0: return false
  if msg.kind == "protocol_revoke":
    if msg.targetId.len > 0:
      removerStatusLocal(msg.targetId)
      statusSinalizar()
    return false
  if msg.kind notin TIPOS_STATUS: return false
  let agora = getTime().toUnix()
  let ts = normalizarTempoSeg(if tsBruto > 0: tsBruto else: agora)
  if ts + DURACAO_STATUS_SEG <= agora: return false
  let media = msg.kind != "chat"
  let it = StatusMetaInfo(
    statusId: id, authorJid: autor,
    contato: (if fromMe: "Meu status" else: resolverNomeContatoMsg(e, autor, pushname)),
    timestamp: ts, expiration: ts + DURACAO_STATUS_SEG, mediaType: msg.kind,
    caption: limparCaptionStatus(if media: msg.caption else: msg.text),
    horario: horaLocalCurta(ts), media: media, isViewed: fromMe or visto, fromMe: fromMe)
  try: salvarStatusMetasBanco(@[it])
  except Exception:
    escreverLog("STATUS: falha ao gravar " & id)
    return false
  if raw.len > 0:
    try:
      createDir(parentDir(arquivoProtoStatus(id)))
      writeFile(arquivoProtoStatus(id), raw)
    except CatchableError: discard
  ultimoPayloadStatus = ""
  if aoVivo:
    # O banco guarda o visto com MAX: um Status reentregue que já estava visto não pode piscar como não visto.
    var itEv = it
    try:
      let salvo = lerStatusMetaPorIdBanco(id)
      if salvo.statusId.len > 0: itEv.isViewed = salvo.isViewed
    except Exception: discard
    enviarEvento(EV_STATUS_AO_VIVO, $(%* {"status": "success", "response": [jsonStatus(itEv)]}))
  true

proc tratarStatusNeonize(e: var Estado, nm: PbNeonizeMessage, autor: string) {.gcsafe.} =
  ## Mensagem de status@broadcast em tempo real: Status novo, ou Status apagado pelo autor.
  discard registrarStatus(e, nm.info.id.strip(), autor, nm.info.source.isFromMe, nm.info.timestamp,
                          nm.info.pushname, nm.msg, nm.rawE2E, false, true)

proc tratarStatusHistorico(e: var Estado, wm: PbWebMessage) {.gcsafe.} =
  ## Status vindo do histórico do celular: lote INITIAL_STATUS_V3 do pareamento (única fonte dos Status antigos;
  ## o pedido sob demanda de status@broadcast volta sempre vazio). O visto vem no campo 16 (ver protobuf_mini).
  var autor = normalizarJid(wm.participant)
  if autor.endsWith("@lid") and e.lidFone.hasKey(autor): autor = normalizarJid(e.lidFone[autor])
  if registrarStatus(e, wm.id.strip(), autor, wm.fromMe, wm.timestamp, wm.pushname, wm.msg, wm.rawE2E,
                     wm.statusVisto, false):
    statusSinalizar()

proc tratarReciboStatus(rc: PbReceipt, meu: bool): bool {.gcsafe.} =
  ## Visto num Status pelo meu celular (READ_SELF/PLAYED_SELF): o LiteZapp marca igual, sem mandar recibo
  ## de novo, e avisa a tela item a item (a lista não é recarregada nem reordenada).
  ## O recibo vem endereçado ao autor do Status (não a status@broadcast): reconhece pelos ids guardados.
  ## true = era recibo de Status.
  ## Visto no celular chega como READ/PLAYED (4/6) em status@broadcast com sender = meu próprio JID/LID
  ## (o autor vem em "recipient"); em outros formatos, como READ_SELF/PLAYED_SELF (5/7).
  let ehChatStatus = jidParaString(rc.source.chat) == JID_STATUS
  if not (rc.receiptType in [5'i32, 7'i32] or (ehChatStatus and meu and rc.receiptType in [4'i32, 6'i32])):
    return false
  var ids: seq[string]
  for sid in rc.messageIds:
    try:
      if lerStatusMetaPorIdBanco(sid).statusId.len > 0: ids.add sid
    except Exception: discard
  if ids.len == 0: return false
  result = true
  for sid in ids:
    try:
      marcarStatusVistoBanco(sid, "", enfileirarRecibo = false)
      confirmarReciboStatusBanco(sid)
    except Exception: discard
    enviarEvento(EV_STATUS_VISTO_EXT, sid)

proc enviarReciboStatusServidor(e: var Estado, chatId, statusId: string, erroOut: var string): bool =
  erroOut = ""
  if chatId.len == 0 or statusId.len == 0:
    erroOut = "Este Status não pode ser marcado como visto."
    return false
  if e.modo != mConectado:
    erroOut = "Sem conexão com o WhatsApp."
    return false
  let erro = neonizeMarkRead(JID_STATUS, chatId, @[statusId], getTime().toUnix())
  if erro.len > 0:
    escreverLog("STATUS: recibo de visto falhou (" & statusId & "): " & erro)
    erroOut = "O WhatsApp não confirmou a visualização."
    return false
  true

proc revogarMeuStatus(e: var Estado, statusId: string): bool =
  e.modo == mConectado and neonizeRevokeMessage(JID_STATUS, "", statusId).erro.len == 0

proc tickStatus(e: var Estado) =
  let agora = epochTime()
  if agora >= proxLimpezaStatus:
    proxLimpezaStatus = agora + INTERVALO_LIMPEZA_STATUS_SEG
    try: limparStatusExpiradosBanco()
    except Exception: discard

  if agora >= proxReenvioStatus and e.modo == mConectado:
    proxReenvioStatus = agora + INTERVALO_REENVIO_STATUS_SEG
    var remPend: seq[string]
    try: remPend = listarRemocoesStatusPendentesBanco(3, int64(agora))
    except Exception: remPend = @[]
    for sid in remPend:
      if revogarMeuStatus(e, sid):
        try: confirmarRemocaoStatusBanco(sid)
        except Exception: discard
        removerStatusLocal(sid)
      else:
        try: adiarRemocaoStatusBanco(sid, int64(agora) + 30)
        except Exception: discard
      if haComandoPendente(): return

    var pend: seq[tuple[statusId, authorJid: string]]
    try: pend = listarRecibosStatusPendentesBanco(3, int64(agora))
    except Exception: pend = @[]
    for it in pend:
      var erro = ""
      if enviarReciboStatusServidor(e, it.authorJid, it.statusId, erro):
        try: confirmarReciboStatusBanco(it.statusId)
        except Exception: discard
      else:
        try: adiarReciboStatusBanco(it.statusId, int64(agora) + 45)
        except Exception: discard
      if haComandoPendente(): return

  # A lista vem do banco local, que os eventos da Neonize mantêm em dia: só reenvia à tela quando muda.
  # (Não se pede histórico de status@broadcast ao celular: a resposta volta sempre vazia. Os Status antigos
  # chegam só no lote INITIAL_STATUS_V3 do pareamento.)
  var dirtyStatus = statusConsumirDirty()
  if agora >= proxRevisaoNomesStatus:
    # Nomes da agenda chegam aos poucos depois de conectar: revisa a cada 5 s nos 3 primeiros minutos,
    # depois a cada 60 s (evita refazer a consulta e o JSON da lista o tempo todo).
    proxRevisaoNomesStatus = agora + (if agora - e.bootConectadoEm < 180.0: 5.0 else: 60.0)
    dirtyStatus = true
  if e.modo != mConectado:
    syncInicialStatusFeito = false
    ultimoPayloadStatus = ""
  elif not syncInicialStatusFeito or dirtyStatus:
    syncInicialStatusFeito = true
    let corpo = payloadStatusLocal(e)
    if corpo != ultimoPayloadStatus:
      ultimoPayloadStatus = corpo
      enviarEvento(EV_STATUS_LISTA, corpo)

proc cmdListarStatus(e: var Estado) =
  try: limparStatusExpiradosBanco()
  except Exception: discard
  let corpo = payloadStatusLocal(e)
  if e.modo != mConectado and corpo.endsWith("[]}"):
    enviarEvento(EV_STATUS_LISTA, "{\"status\":\"loading\",\"message\":\"Carregando status...\"}")
    return
  ultimoPayloadStatus = corpo
  syncInicialStatusFeito = e.modo == mConectado
  enviarEvento(EV_STATUS_LISTA, corpo)

proc enviarErroStatus(evento: int, mensagem: string) =
  enviarEvento(evento, $(%* {"status": "error", "message": mensagem}))

proc cmdMarcarStatusVisto(e: var Estado, payload: string) =
  let camposStatus = payload.split(SEP_CAMPO, 1)
  if camposStatus.len < 2 or camposStatus[0].len == 0 or camposStatus[1].len == 0:
    enviarErroStatus(EV_STATUS_VISTO, "Este Status não pode ser marcado como visto.")
    return
  let chatId = camposStatus[0]
  let statusId = camposStatus[1]
  # Atualização otimista imediata no SQLite; recibo pendente é confirmado ou reenviado no tick.
  try: marcarStatusVistoBanco(statusId, chatId, enfileirarRecibo = true)
  except Exception: discard

  var erro = ""
  if enviarReciboStatusServidor(e, chatId, statusId, erro):
    try: confirmarReciboStatusBanco(statusId)
    except Exception: discard
    enviarEvento(EV_STATUS_VISTO, $(%* {"status": "success", "response": {"statusId": statusId, "chatId": chatId}}))
  else:
    try: adiarReciboStatusBanco(statusId, int64(epochTime()) + 30)
    except Exception: discard
    enviarErroStatus(EV_STATUS_VISTO, erro)

proc buscarCacheMidiaStatus(pastaCache, prefixo: string): string =
  if pastaCache.len == 0 or prefixo.len == 0 or not dirExists(pastaCache): return ""
  try:
    for f in walkFiles(pastaCache / (prefixo & ".*")):
      let baixo = f.toLowerAscii()
      if baixo.endsWith(".part") or baixo.endsWith(".tmp"): continue
      if getFileSize(f) > 64: return f
  except CatchableError: discard
  ""

proc buscarCacheStatusWpp*(messageId, pastaCache: string): string {.gcsafe.} =
  ## Verifica em disco se a mídia de um Status já está em cache sem bloquear ou chamar a rede.
  if messageId.len == 0: return ""
  buscarCacheMidiaStatus(pastaCache, nomeArquivoSeguro(messageId))

proc baixarMidiaStatusWpp*(chatId, messageId, pastaCache: string, erroOut: var string): string {.gcsafe.} =
  ## Mídia do Status para o player interno: do cache ou baixada pela Neonize direto no disco.
  ## Roda no thread de download do player (não usa o banco: a mensagem original está em arquivo).
  erroOut = ""
  if messageId.len == 0:
    erroOut = "Este Status não tem uma mídia válida."
    return ""
  let prefixo = nomeArquivoSeguro(messageId)
  let emCache = buscarCacheMidiaStatus(pastaCache, prefixo)
  if emCache.len > 0: return emCache
  let proto = lerProtoStatus(messageId)
  if proto.len == 0:
    erroOut = "A mídia deste Status não está mais disponível."
    return ""
  try: createDir(pastaCache)
  except CatchableError:
    erroOut = "Não consegui criar a pasta de cache para a mídia."
    return ""
  let tmp = pastaCache / (prefixo & ".part")
  var erro = ""
  {.cast(gcsafe).}:
    erro = neonizeBaixarParaArquivo(proto, tmp, "")
  if erro.len > 0:
    try: removeFile(tmp)
    except CatchableError: discard
    erroOut = "Não foi possível baixar a mídia deste Status. Verifique a conexão."
    return ""
  let em = decodificarE2EMessage(proto)
  let destino = pastaCache / (prefixo & extensaoDeMime(inferirMimeMidia(cabecalhoArquivo(tmp), em.mimetype, em.kind)))
  try:
    if fileExists(destino): removeFile(destino)
    moveFile(tmp, destino)
  except CatchableError:
    erroOut = "Não consegui guardar a mídia deste Status."
    return ""
  destino

proc emitirVistosIndisponivel(statusId, msg: string) =
  enviarEvento(EV_STATUS_VISTOS_LISTA, $(%* {"status": "success", "statusId": statusId,
    "response": {"supported": false, "total": 0, "viewers": [], "message": msg}}))

proc cmdPublicarStatus(e: var Estado, payload: string) =
  var tipo = ""
  try: tipo = parseJson(payload){"tipo"}.getStr()
  except CatchableError: discard
  enviarEvento(EV_STATUS_PUBLICADO, $(%* {"status": "error", "kind": tipo,
    "message": "Publicar status ainda não está disponível nesta versão. Seu conteúdo continua aqui."}))

proc cmdRemoverStatus(e: var Estado, statusId: string) =
  let sid = statusId.strip()
  if sid.len == 0:
    enviarEvento(EV_STATUS_REMOVIDO, $(%* {"status": "error", "statusId": "", "message": "Nenhum status selecionado."}))
    return
  if revogarMeuStatus(e, sid):
    removerStatusLocal(sid)
    ultimoPayloadStatus = ""
    statusSinalizar()
    enviarEvento(EV_STATUS_REMOVIDO, $(%* {"status": "success", "statusId": sid, "message": "Status excluído."}))
    return
  # Sem conexão ou falhou: sai da lista agora e a exclusão é refeita no tick até dar certo.
  try: enfileirarRemocaoStatusBanco(sid)
  except Exception: discard
  ultimoPayloadStatus = ""
  statusSinalizar()   # a lista sai do banco já filtrada (remoções pendentes): reenvia agora, não no próximo ciclo
  enviarEvento(EV_STATUS_REMOVIDO, $(%* {"status": "success", "statusId": sid, "queued": true,
    "message": "Status removido da lista. Será excluído do WhatsApp assim que conectar."}))

proc cmdVerVistosStatus(e: var Estado, statusId: string) =
  emitirVistosIndisponivel(statusId.strip(), "A lista de quem viu ainda não está disponível nesta versão.")

proc responderAoStatus(e: var Estado, autor, statusId, texto: string): string =
  ## Manda `texto` no particular do autor, citando o Status (como o app oficial). Devolve o id ("" = falhou).
  let meta = lerStatusMetaPorIdBanco(statusId)
  let chatNorm = normalizarJid(autor)
  let msg = codificarMensagemTexto(texto, statusId, meta.caption, autor, JID_STATUS,
                                   quotedMsgRaw = lerProtoStatus(statusId))
  let ret = neonizeSendRawMessage(resolverDestinoEnvio(e, chatNorm), msg)
  if ret.erro.len > 0 or ret.id.len == 0:
    escreverLog("STATUS: resposta falhou: " & ret.erro)
    return ""
  let ts = normalizarTempoSeg(if ret.timestamp > 0: ret.timestamp else: getTime().toUnix())
  discard registrarEnviada(e, chatNorm, pbMsgParaMsgInfo(e, chatNorm, ret.id, "", true, ts, ACK_ENVIADA, "",
                                                          decodificarE2EMessage(msg)), "")
  ret.id

proc cmdResponderStatus(e: var Estado, payload: string) =
  let f = payload.split(SEP_CAMPO, 2)
  if f.len < 3 or f[1].len == 0 or f[2].strip().len == 0:
    enviarEvento(EV_STATUS_RESPOSTA, $(%* {"status": "error", "message": "Mensagem inválida para responder ao status."}))
    return
  let chatId = f[0].strip()
  let statusId = f[1].strip()
  let bruto = f[2]
  template falha(msg: string) =
    enviarEvento(EV_STATUS_RESPOSTA, $(%* {"status": "error", "statusId": statusId, "chatId": chatId, "message": msg}))
  if bruto.startsWith("\x02VOZ\x02"):
    let arq = bruto[5 .. ^1].strip()
    let r = if e.modo == mConectado: enviarVozNeonize(e, chatId, arq) else: reOffline
    try: removeFile(arq)
    except Exception: discard
    if r != reEnviada:
      falha(if r == reOffline: "Sem conexão ativa com o WhatsApp." else: "Não foi possível enviar a mensagem de voz para este status.")
      return
    enviarEvento(EV_STATUS_RESPOSTA, $(%* {"status": "success", "statusId": statusId, "chatId": chatId,
      "message": "Mensagem de voz enviada."}))
    return
  if e.modo != mConectado:
    falha("Sem conexão ativa com o WhatsApp.")
    return
  if responderAoStatus(e, chatId, statusId, bruto.strip()).len == 0:
    falha("Não foi possível responder a este status.")
    return
  enviarEvento(EV_STATUS_RESPOSTA, $(%* {"status": "success", "statusId": statusId, "chatId": chatId,
    "message": "Resposta enviada."}))

proc cmdReagirStatus(e: var Estado, payload: string) =
  ## Reação a Status = emoji no particular do autor citando o Status (curtida e reações rápidas, como no
  ## app oficial). Tirar a curtida apaga essa mensagem.
  let f = payload.split(SEP_CAMPO, 5)
  if f.len < 3 or f[1].len == 0:
    enviarEvento(EV_STATUS_REACAO, $(%* {"status": "error", "message": "Status inválido para reagir."}))
    return
  let chatId = f[0].strip()
  let statusId = f[1].strip()
  let emoji = f[2].strip()
  let kind = if f.len >= 6 and f[5].strip() == "like": "like" else: "quick"
  template falha(msg: string) =
    enviarEvento(EV_STATUS_REACAO, $(%* {"status": "error", "statusId": statusId, "chatId": chatId,
      "kind": kind, "fromMe": true, "message": msg}))
  if e.modo != mConectado:
    falha("Sem conexão ativa com o WhatsApp.")
    return
  let anterior = statusReacaoDmId.getOrDefault(statusId, "")
  if emoji.len == 0:
    if anterior.len > 0 and neonizeRevokeMessage(normalizarJid(chatId), "", anterior).erro.len > 0:
      falha("Não foi possível tirar a curtida deste status.")
      return
    statusReacaoDmId.del(statusId)
  else:
    let idDm = responderAoStatus(e, chatId, statusId, emoji)
    if idDm.len == 0:
      falha("Não foi possível reagir a este status.")
      return
    if kind == "like": statusReacaoDmId[statusId] = idDm
  if kind == "like":
    try: atualizarReacaoStatusBanco(statusId, emoji)
    except Exception: discard
  enviarEvento(EV_STATUS_REACAO, $(%* {"status": "success", "statusId": statusId, "chatId": chatId,
    "emoji": emoji, "kind": kind, "fromMe": true, "t": getTime().toUnix()}))
