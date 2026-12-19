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

proc cmdListarStatus(e: var Estado) =
  try: limparStatusExpiradosBanco()
  except Exception: discard
  let corpo = payloadStatusLocal(e)
  if e.modo != mConectado and corpo.endsWith("[]}"):
    enviarEvento(EV_STATUS_LISTA, "{\"status\":\"loading\",\"message\":\"" & t("Carregando status...", "Loading status...", "Cargando estados...") & "\"}")
    return
  ultimoPayloadStatus = corpo
  syncInicialStatusFeito = e.modo == mConectado
  enviarEvento(EV_STATUS_LISTA, corpo)

proc enviarErroStatus(evento: int, mensagem: string) =
  enviarEvento(evento, $(%* {"status": "error", "message": mensagem}))

proc cmdMarcarStatusVisto(e: var Estado, payload: string) =
  let camposStatus = payload.split(SEP_CAMPO, 1)
  if camposStatus.len < 2 or camposStatus[0].len == 0 or camposStatus[1].len == 0:
    enviarErroStatus(EV_STATUS_VISTO, t("Este Status não pode ser marcado como visto.", "This status can't be marked as viewed.", "Este estado no se puede marcar como visto."))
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
    erroOut = t("Este Status não tem uma mídia válida.", "This status has no valid media.", "Este estado no tiene un archivo válido.")
    return ""
  let prefixo = nomeArquivoSeguro(messageId)
  let emCache = buscarCacheMidiaStatus(pastaCache, prefixo)
  if emCache.len > 0: return emCache
  let proto = lerProtoStatus(messageId)
  if proto.len == 0:
    erroOut = t("A mídia deste Status não está mais disponível.", "The media of this status is no longer available.", "El archivo de este estado ya no está disponible.")
    return ""
  try: createDir(pastaCache)
  except CatchableError:
    erroOut = t("Não consegui criar a pasta de cache para a mídia.", "Couldn't create the cache folder for the media.", "No se pudo crear la carpeta de caché para el archivo.")
    return ""
  let tmp = pastaCache / (prefixo & ".part")
  var erro = ""
  {.cast(gcsafe).}:
    erro = neonizeBaixarParaArquivo(proto, tmp, "")
  if erro.len > 0:
    try: removeFile(tmp)
    except CatchableError: discard
    erroOut = t("Não foi possível baixar a mídia deste Status. Verifique a conexão.", "Couldn't download the media of this status. Check your connection.", "No se pudo descargar el archivo de este estado. Revisa tu conexión.")
    return ""
  let em = decodificarE2EMessage(proto)
  let destino = pastaCache / (prefixo & extensaoDeMime(inferirMimeMidia(cabecalhoArquivo(tmp), em.mimetype, em.kind)))
  try:
    if fileExists(destino): removeFile(destino)
    moveFile(tmp, destino)
  except CatchableError:
    erroOut = t("Não consegui guardar a mídia deste Status.", "Couldn't save the media of this status.", "No se pudo guardar el archivo de este estado.")
    return ""
  destino

proc strsJson(n: JsonNode): seq[string] =
  if not n.isNil and n.kind == JArray:
    for it in n:
      if it.kind == JString: result.add it.getStr()

proc montarStatusMidia(caminho: string, legenda: string, erro: var string): string =
  ## Foto ou vídeo: valida de novo pelo conteúdo (a tela já validou) e envia o arquivo ao servidor.
  let val = validarArquivoStatus(caminho)
  if not val.ok:
    erro = val.erro
    return ""
  let tipo = if val.tipo == tmsVideo: 1 else: 0
  let up = neonizeUploadArquivo(caminho, tipo, "")
  if up.erro.len > 0:
    escreverLog("STATUS: upload falhou: " & up.erro)
    erro = t("Não foi possível enviar o arquivo do Status.", "Couldn't send the status file.", "No se pudo enviar el archivo del estado.")
    return ""
  codificarMensagemMidia(up, tipo, val.mime, "", legenda, getTime().toUnix())

proc montarStatusVoz(caminho: string, erro: var string): string =
  ## Voz: o mesmo áudio .ogg Opus da mensagem de voz (duração e forma de onda), com a cor de fundo do Status.
  var dados = ""
  try: dados = readFile(caminho)
  except CatchableError:
    erro = t("Erro ao ler o áudio gravado.", "Couldn't read the recorded audio.", "No se pudo leer el audio grabado.")
    return ""
  if not ehOggOpus(dados):
    erro = t("O áudio gravado não está no formato ogg Opus.", "The recorded audio isn't in ogg Opus format.", "El audio grabado no está en formato ogg Opus.")
    return ""
  var segundos = 0
  var onda = ""
  metadadosVoz(dados, segundos, onda)
  let up = neonizeUpload(dados, NEONIZE_MIDIA_AUDIO)
  if up.erro.len > 0:
    escreverLog("STATUS: upload da voz falhou: " & up.erro)
    erro = t("Não foi possível enviar o áudio do Status.", "Couldn't send the status audio.", "No se pudo enviar el audio del estado.")
    return ""
  codificarMensagemVoz(up, segundos, onda, getTime().toUnix(), argbDeHex(COR_FUNDO_VOZ_STATUS))

proc cmdPublicarStatus(e: var Estado, payload: string) =
  ## Publica o Status para a lista de privacidade escolhida na tela e o guarda como "Meu status".
  var j: JsonNode
  try: j = parseJson(payload)
  except CatchableError: j = newJObject()
  let tipo = j{"tipo"}.getStr()
  template falha(msg: string) =
    enviarEvento(EV_STATUS_PUBLICADO, $(%* {"status": "error", "kind": tipo,
      "message": msg & t(" Seu conteúdo continua aqui.", " Your content is still here.", " Tu contenido sigue aquí.")}))
    return
  if e.modo != mConectado or not neonizeConectado(): falha(t("Sem conexão com o WhatsApp.", "No connection to WhatsApp.", "Sin conexión con WhatsApp."))
  var erro = ""
  let msgBytes =
    case tipo
    of "text":
      codificarStatusTexto(j{"text"}.getStr(), argbDeHex(j{"backgroundColor"}.getStr()), COR_TEXTO_STATUS_ARGB,
                           fonteWhatsApp(j{"font"}.getInt(0)))
    of "image", "video": montarStatusMidia(j{"path"}.getStr(), j{"caption"}.getStr(), erro)
    of "voice": montarStatusVoz(j{"path"}.getStr(), erro)
    else: ""
  if msgBytes.len == 0:
    falha(if erro.len > 0: erro else: t("Conteúdo do Status inválido.", "Invalid status content.", "Contenido del estado no válido."))
  let dest = destinatariosPrivacidade(j{"privacyMode"}.getStr(), strsJson(j{"contacts"}),
                                      strsJson(j{"selectedContacts"}))
  let ret = neonizeEnviarStatus(msgBytes, dest)
  if ret.erro.len > 0:
    escreverLog("STATUS: publicar falhou: " & ret.erro)
    falha(t("Não foi possível publicar o Status.", "Couldn't post the status.", "No se pudo publicar el estado."))
  # Entra na lista como "Meu status" na hora (com a mensagem original, para tocar a mídia depois).
  let ts = normalizarTempoSeg(if ret.timestamp > 0: ret.timestamp else: getTime().toUnix())
  let meu = if e.meuUser.len > 0: e.meuUser & "@c.us" else: "eu"
  let em = decodificarE2EMessage(msgBytes)
  discard registrarStatus(e, ret.id, meu, true, ts, "", em, (if tipo == "text": "" else: msgBytes), true, true)
  try: gravarDestinatariosStatusBanco(ret.id, dest)
  except Exception: discard
  statusSinalizar()
  enviarEvento(EV_STATUS_PUBLICADO, $(%* {"status": "success", "kind": tipo, "statusId": ret.id,
    "message": t("Status publicado.", "Status posted.", "Estado publicado.")}))

proc cmdRemoverStatus(e: var Estado, statusId: string) =
  let sid = statusId.strip()
  if sid.len == 0:
    enviarEvento(EV_STATUS_REMOVIDO, $(%* {"status": "error", "statusId": "", "message": t("Nenhum status selecionado.", "No status selected.", "Ningún estado seleccionado.")}))
    return
  if revogarMeuStatus(e, sid):
    removerStatusLocal(sid)
    ultimoPayloadStatus = ""
    statusSinalizar()
    enviarEvento(EV_STATUS_REMOVIDO, $(%* {"status": "success", "statusId": sid, "message": t("Status excluído.", "Status deleted.", "Estado eliminado.")}))
    return
  # Sem conexão ou falhou: sai da lista agora e a exclusão é refeita no tick até dar certo.
  try: enfileirarRemocaoStatusBanco(sid)
  except Exception: discard
  ultimoPayloadStatus = ""
  statusSinalizar()   # a lista sai do banco já filtrada (remoções pendentes): reenvia agora, não no próximo ciclo
  enviarEvento(EV_STATUS_REMOVIDO, $(%* {"status": "success", "statusId": sid, "queued": true,
    "message": t("Status removido da lista. Será excluído do WhatsApp assim que conectar.", "Status removed from the list. It will be deleted from WhatsApp as soon as you connect.", "Estado quitado de la lista. Se eliminará de WhatsApp en cuanto te conectes.")}))

proc cmdVerVistosStatus(e: var Estado, statusId: string) =
  ## "Quem viu" de um Status meu: cada pessoa uma vez, com ❤️ quando também curtiu (mais recente primeiro).
  let sid = statusId.strip()
  let dados = try: vistosMeuStatusBanco(sid) except Exception: ("", "")
  var arr = newJArray()
  for v in mesclarVisualizadores(dados.vistos, dados.reacoes):
    arr.add(%* {"jid": v.jid, "name": v.nome, "reaction": v.reacao, "t": v.t,
                "time": (if v.t > 0: horaLocalCurta(v.t) else: "")})
  enviarEvento(EV_STATUS_VISTOS_LISTA, $(%* {"status": "success", "statusId": sid,
    "response": {"supported": true, "total": arr.len, "viewers": arr, "message": ""}}))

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
    enviarEvento(EV_STATUS_RESPOSTA, $(%* {"status": "error", "message": t("Mensagem inválida para responder ao status.", "Invalid message to reply to the status.", "Mensaje no válido para responder al estado.")}))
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
      falha(if r == reOffline: t("Sem conexão ativa com o WhatsApp.", "No active connection to WhatsApp.", "Sin conexión activa con WhatsApp.") else: t("Não foi possível enviar a mensagem de voz para este status.", "Couldn't send the voice message to this status.", "No se pudo enviar el mensaje de voz a este estado."))
      return
    enviarEvento(EV_STATUS_RESPOSTA, $(%* {"status": "success", "statusId": statusId, "chatId": chatId,
      "message": t("Mensagem de voz enviada.", "Voice message sent.", "Mensaje de voz enviado.")}))
    return
  if e.modo != mConectado:
    falha(t("Sem conexão ativa com o WhatsApp.", "No active connection to WhatsApp.", "Sin conexión activa con WhatsApp."))
    return
  if responderAoStatus(e, chatId, statusId, bruto.strip()).len == 0:
    falha(t("Não foi possível responder a este status.", "Couldn't reply to this status.", "No se pudo responder a este estado."))
    return
  enviarEvento(EV_STATUS_RESPOSTA, $(%* {"status": "success", "statusId": statusId, "chatId": chatId,
    "message": t("Resposta enviada.", "Reply sent.", "Respuesta enviada.")}))

proc cmdReagirStatus(e: var Estado, payload: string) =
  ## Como no app oficial: a curtida (❤️) é uma reação ao próprio Status, que só o autor vê (na lista de quem
  ## viu), sem nada na conversa particular; tirar a curtida manda a reação vazia. As reações rápidas (barra
  ## de emojis) continuam indo no particular do autor citando o Status, como no app oficial.
  let f = payload.split(SEP_CAMPO, 5)
  if f.len < 3 or f[1].len == 0:
    enviarEvento(EV_STATUS_REACAO, $(%* {"status": "error", "message": t("Status inválido para reagir.", "Invalid status to react to.", "Estado no válido para reaccionar.")}))
    return
  let chatId = f[0].strip()
  let statusId = f[1].strip()
  let emoji = f[2].strip()
  let kind = if f.len >= 6 and f[5].strip() == "like": "like" else: "quick"
  template falha(msg: string) =
    enviarEvento(EV_STATUS_REACAO, $(%* {"status": "error", "statusId": statusId, "chatId": chatId,
      "kind": kind, "fromMe": true, "message": msg}))
  if e.modo != mConectado:
    falha(t("Sem conexão ativa com o WhatsApp.", "No active connection to WhatsApp.", "Sin conexión activa con WhatsApp."))
    return
  if kind == "like":
    let erro = neonizeReagirStatus(normalizarJid(chatId), statusId, emoji)
    if erro.len > 0:
      escreverLog("STATUS: curtida falhou (" & statusId & "): " & erro)
      falha(if emoji.len == 0: t("Não foi possível tirar a curtida deste status.", "Couldn't remove the like from this status.", "No se pudo quitar el me gusta de este estado.") else: t("Não foi possível curtir este status.", "Couldn't like this status.", "No se pudo dar me gusta a este estado."))
      return
  elif emoji.len > 0 and responderAoStatus(e, chatId, statusId, emoji).len == 0:
    falha(t("Não foi possível reagir a este status.", "Couldn't react to this status.", "No se pudo reaccionar a este estado."))
    return
  if kind == "like":
    try: atualizarReacaoStatusBanco(statusId, emoji)
    except Exception: discard
  enviarEvento(EV_STATUS_REACAO, $(%* {"status": "success", "statusId": statusId, "chatId": chatId,
    "emoji": emoji, "kind": kind, "fromMe": true, "t": getTime().toUnix()}))
