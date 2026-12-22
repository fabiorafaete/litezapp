# Status updates received, who saw mine, and pending receipts.
# Part of wppapi.nim: included by it, does not compile alone. The order of the includes matters.

# LiteZapp — Status (status@broadcast) pela Neonize: recebe em tempo real, guarda só os metadados (24 h)
# e a mensagem original (para baixar a mídia e citar na resposta), lista, marca visto, responde e reage.
# Meus Status: publica (texto, foto, vídeo, voz) para a lista de privacidade escolhida, apaga para as mesmas
# pessoas e registra quem viu e quem curtiu.
# Parte do wppapi.nim: é incluído por ele (include) e não compila sozinho. A ordem dos includes importa.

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

proc tipoMidiaStatus(msg: PbE2EMessage): string =
  ## Vídeo com gifPlayback (GIF / figurinha animada) vira "gif": a tela repete e não avança sozinha.
  if msg.kind == "video" and msg.gif: "gif" else: msg.kind

proc limparCaptionStatus(s: string): string =
  ## Texto inteiro: o player e o leitor de tela precisam do Status completo, mesmo longo.
  s.strip()

proc textoCortadoAntigo(s: string): bool =
  ## Versões antigas gravavam só 240 bytes + "…"; o texto inteiro continua na mensagem original.
  s.len >= 240 and s.endsWith("…")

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
      "visto": it.isViewed, "backgroundColor": it.corFundo, "textColor": it.corTexto, "fromMe": it.fromMe,   # i18n-ok: JSON key read by the UI
      "viewCount": it.viewCount, "myReaction": it.reacaoMinha, "reactions": reacoes}

proc payloadStatusLocal(e: Estado): string =
  ## Nome resolvido na hora (agenda/perfil chegam depois do histórico): o gravado fica só de reserva.
  var arr = newJArray()
  try:
    for it0 in listarStatusLocal():
      var it = it0
      if not it.fromMe: it.contato = resolverNomeContatoMsg(e, it.authorJid, it.contato)
      if textoCortadoAntigo(it.caption):
        let raw = lerProtoStatus(it.statusId)
        if raw.len > 0:
          let m = decodificarE2EMessage(raw)
          let inteiro = limparCaptionStatus(if it.media: m.caption else: m.text)
          if inteiro.len > it.caption.len: it.caption = inteiro
      if it.mediaType == "video":
        # Gravados antes de existir o tipo "gif": refaz o tipo pela mensagem original.
        let raw = lerProtoStatus(it.statusId)
        if raw.len > 0: it.mediaType = tipoMidiaStatus(decodificarE2EMessage(raw))
      arr.add jsonStatus(it)
  except Exception: discard
  $(%* {"status": "success", "response": arr})

proc removerStatusLocal(statusId: string) =
  try: removerStatusBanco(statusId)
  except Exception: discard
  try: removeFile(arquivoProtoStatus(statusId))
  except CatchableError: discard

var hdCopiesRemoved {.threadvar.}: bool

proc removeStoredHdCopies() =
  ## Before this version the HD copy of a photo or video entered the list as a status of its own, repeating the one
  ## before it. Once per session, the ones still stored go away.
  if hdCopiesRemoved: return
  hdCopiesRemoved = true
  let folder = parentDir(arquivoProtoStatus("x"))
  if not dirExists(folder): return
  var copies: seq[string]
  for f in walkFiles(folder / "*.pb"):
    try:
      if isDualUploadCopy(readFile(f)): copies.add splitFile(f).name
    except CatchableError: discard
  for id in copies: removerStatusLocal(id)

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
  if isDualUploadCopy(raw): return false   # the HD copy of a status already in the list: it would play twice
  let agora = getTime().toUnix()
  let ts = normalizarTempoSeg(if tsBruto > 0: tsBruto else: agora)
  if ts + DURACAO_STATUS_SEG <= agora: return false
  let media = msg.kind != "chat"
  let it = StatusMetaInfo(
    statusId: id, authorJid: autor,
    contato: (if fromMe: "Meu status" else: resolverNomeContatoMsg(e, autor, pushname)),   # i18n-ok: "Meu status" is stored in status_meta; the UI shows its own translation
    timestamp: ts, expiration: ts + DURACAO_STATUS_SEG,
    mediaType: tipoMidiaStatus(msg),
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

proc tratarCurtidaStatusRecebida(e: var Estado, nm: PbNeonizeMessage, autor: string) =
  ## Reação vinda por status@broadcast = curtida de Status (as reações rápidas vão pelo particular).
  ## Minha (feita/tirada no celular ou em outro aparelho): atualiza a minha curtida, como se fosse daqui.
  ## De outra pessoa no MEU Status: entra (ou sai, se vazia) na lista de curtidas do Status.
  let sid = nm.msg.targetId.strip()
  if sid.len == 0: return
  let emoji = nm.msg.text.strip()
  let ts = normalizarTempoSeg(if nm.info.timestamp > 0: nm.info.timestamp else: getTime().toUnix())
  if nm.info.source.isFromMe:
    try: atualizarReacaoStatusBanco(sid, emoji)
    except Exception: discard
    ultimoPayloadStatus = ""
    enviarEvento(EV_STATUS_REACAO, $(%* {"status": "success", "statusId": sid, "emoji": emoji,
      "kind": "like", "fromMe": true, "t": ts}))
    return
  let meu = try: lerStatusMetaPorIdBanco(sid) except Exception: StatusMetaInfo()
  if meu.statusId.len == 0 or not meu.fromMe: return   # só interessam curtidas nos meus Status
  let nome = resolverNomeContatoMsg(e, autor, nm.info.pushname)
  var total = -1
  try:
    registrarReacaoMeuStatusBanco(sid, autor, nome, emoji, ts)
    if emoji.len > 0: discard registrarVistoMeuStatusBanco(sid, autor, nome, ts)   # curtiu = viu
    let j = parseJson(lerStatusMetaPorIdBanco(sid).reacoesJson)
    if j.kind == JArray: total = j.len
  except Exception: discard
  ultimoPayloadStatus = ""
  enviarEvento(EV_STATUS_REACAO, $(%* {"status": "success", "statusId": sid, "emoji": emoji, "kind": "like",
    "fromMe": false, "senderJid": autor, "senderName": nome, "t": ts, "curtidasCount": total}))

proc tratarStatusNeonize(e: var Estado, nm: PbNeonizeMessage, autor: string) {.gcsafe.} =
  ## Mensagem de status@broadcast em tempo real: Status novo, Status apagado pelo autor, ou curtida.
  if nm.msg.kind == "reaction":
    tratarCurtidaStatusRecebida(e, nm, autor)
    return
  if not nm.info.source.isFromMe and aprenderPerfil(e, autor, nm.info.pushname): agendarPerfisNaTela(e)
  discard registrarStatus(e, nm.info.id.strip(), autor, nm.info.source.isFromMe, nm.info.timestamp,
                          nm.info.pushname, nm.msg, nm.rawE2E, false, true)

proc tratarStatusHistorico(e: var Estado, wm: PbWebMessage): bool {.gcsafe.} =
  ## Status vindo do histórico do celular: lote INITIAL_STATUS_V3 do pareamento (única fonte dos Status antigos;
  ## o pedido sob demanda de status@broadcast volta sempre vazio). O visto vem no campo 16 (ver protobuf_mini).
  ## true quando trouxe um nome de perfil que o app não conhecia (quem chama atualiza a tela no fim do lote).
  var autor = normalizarJid(wm.participant)
  if autor.endsWith("@lid") and e.lidFone.hasKey(autor): autor = normalizarJid(e.lidFone[autor])
  result = not wm.fromMe and aprenderPerfil(e, autor, wm.pushname)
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

proc tratarVistoMeuStatus(e: var Estado, rc: PbReceipt) {.gcsafe.} =
  ## Recibo de leitura de outra pessoa em status@broadcast: ela viu um Status MEU. Entra em "Quem viu" e no
  ## contador; a lista da tela é reenviada (o contador vem nela).
  if rc.receiptType notin [4'i32, 6'i32]: return   # lido / reproduzido
  var quem = normalizarJid(jidParaString(rc.source.sender))
  if quem.endsWith("@lid"):
    if e.lidFone.hasKey(quem): quem = normalizarJid(e.lidFone[quem])
    else:
      let alt = normalizarJid(jidParaString(rc.source.senderAlt))
      if alt.len > 0 and not alt.endsWith("@lid"): quem = alt
  if quem.len == 0: return
  let ts = normalizarTempoSeg(if rc.timestamp > 0: rc.timestamp else: getTime().toUnix())
  let nome = resolverNomeContatoMsg(e, quem, "")
  var mudou = false
  for sid in rc.messageIds:
    try:
      if registrarVistoMeuStatusBanco(sid, quem, nome, ts) >= 0: mudou = true
    except Exception: discard
  if mudou:
    ultimoPayloadStatus = ""
    statusSinalizar()

proc enviarReciboStatusServidor(e: var Estado, chatId, statusId: string, erroOut: var string): bool =
  erroOut = ""
  if chatId.len == 0 or statusId.len == 0:
    erroOut = t("Este Status não pode ser marcado como visto.", "This status can't be marked as viewed.", "Este estado no se puede marcar como visto.")
    return false
  if e.modo != mConectado:
    erroOut = t("Sem conexão com o WhatsApp.", "No connection to WhatsApp.", "Sin conexión con WhatsApp.")
    return false
  let erro = neonizeMarkRead(JID_STATUS, chatId, @[statusId], getTime().toUnix())
  if erro.len > 0:
    escreverLog("STATUS: recibo de visto falhou (" & statusId & "): " & erro)
    erroOut = t("O WhatsApp não confirmou a visualização.", "WhatsApp didn't confirm the view.", "WhatsApp no confirmó la visualización.")
    return false
  true

proc revogarMeuStatus(e: var Estado, statusId: string): bool =
  ## Apaga o Status para as mesmas pessoas que o receberam (a lista guardada ao publicar; vazia = a
  ## privacidade do servidor, como nos Status publicados no celular).
  if e.modo != mConectado: return false
  let rev = neonizeMontarRevoke(JID_STATUS, "", statusId)
  if rev.erro.len > 0:
    escreverLog("STATUS: apagar falhou (" & statusId & "): " & rev.erro)
    return false
  let dest = try: destinatariosStatusBanco(statusId) except Exception: @[]
  let ret = neonizeEnviarStatus(rev.msgBytes, dest)
  if ret.erro.len > 0:
    escreverLog("STATUS: apagar falhou (" & statusId & "): " & ret.erro)
    return false
  true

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
