# Status: list, publish, delete, reply and react.
# Part of wppapi.nim: included by it, does not compile alone. The order of the includes matters.

proc cmdListarStatus(e: var Estado) =
  try: limparStatusExpiradosBanco()
  except Exception: discard
  removeStoredHdCopies()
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

proc statusFailed(kind, msg: string) =
  enviarEvento(EV_STATUS_PUBLICADO, $(%* {"status": "error", "kind": kind,
    "message": msg & t(" Seu conteúdo continua aqui.", " Your content is still here.", " Tu contenido sigue aquí.")}))

proc sendStatus(e: var Estado, kind, msgBytes: string, audience: seq[string], statusId: var string): string =
  ## Publishes the status that is ready and keeps it as "Meu status". Returns the reason of the failure ("" = posted).
  if e.modo != mConectado or not neonizeConectado():
    return t("Sem conexão com o WhatsApp.", "No connection to WhatsApp.", "Sin conexión con WhatsApp.")
  let ret = neonizeEnviarStatus(msgBytes, audience)
  if ret.erro.len > 0:
    escreverLog("STATUS: publicar falhou: " & ret.erro)
    return t("Não foi possível publicar o Status.", "Couldn't post the status.", "No se pudo publicar el estado.")
  # Entra na lista como "Meu status" na hora (com a mensagem original, para tocar a mídia depois).
  let ts = normalizarTempoSeg(if ret.timestamp > 0: ret.timestamp else: getTime().toUnix())
  let meu = if e.meuUser.len > 0: e.meuUser & "@c.us" else: "eu"
  let em = decodificarE2EMessage(msgBytes)
  discard registrarStatus(e, ret.id, meu, true, ts, "", em, (if kind == "text": "" else: msgBytes), true, true)
  try: gravarDestinatariosStatusBanco(ret.id, audience)
  except Exception: discard
  statusSinalizar()
  statusId = ret.id

proc publishStatus(e: var Estado, kind, msgBytes: string, audience: seq[string]) =
  ## Same, and answers the "New status" window.
  var statusId = ""
  let failure = sendStatus(e, kind, msgBytes, audience, statusId)
  if failure.len > 0:
    statusFailed(kind, failure)
    return
  enviarEvento(EV_STATUS_PUBLICADO, $(%* {"status": "success", "kind": kind, "statusId": statusId,
    "message": t("Status publicado.", "Status posted.", "Estado publicado.")}))

proc publishMediaStatus(e: var Estado, kind, path, caption: string, audience: seq[string]) =
  ## Foto ou vídeo: valida de novo pelo conteúdo (a tela já validou) e envia o arquivo ao servidor.
  let val = validarArquivoStatus(path)
  if not val.ok:
    statusFailed(kind, val.erro)
    return
  let mediaKind = if val.tipo == tmsVideo: 1 else: 0
  let mime = val.mime
  startTransfer(TransferJob(lane: tlFileUpload, path: path, mediaKind: mediaKind, look: true),
    proc (e: var Estado, r: TransferResult) {.closure, gcsafe.} =
      if r.error.len > 0:
        escreverLog("STATUS: upload falhou: " & r.error)
        statusFailed(kind, t("Não foi possível enviar o arquivo do Status.", "Couldn't send the status file.", "No se pudo enviar el archivo del estado."))
      else:
        publishStatus(e, kind, codificarMensagemMidia(r.upload, mediaKind, mime, "", caption, getTime().toUnix(),
                                                        look = r.look), audience))

proc publishVoiceStatus(e: var Estado, kind, path: string, audience: seq[string]) =
  ## Voz: o mesmo áudio .ogg Opus da mensagem de voz (duração e forma de onda), com a cor de fundo do Status.
  var dados = ""
  try: dados = readFile(path)
  except CatchableError:
    statusFailed(kind, t("Erro ao ler o áudio gravado.", "Couldn't read the recorded audio.", "No se pudo leer el audio grabado."))
    return
  if not ehOggOpus(dados):
    statusFailed(kind, t("O áudio gravado não está no formato ogg Opus.", "The recorded audio isn't in ogg Opus format.", "El audio grabado no está en formato ogg Opus."))
    return
  var segundos = 0
  var onda = ""
  metadadosVoz(dados, segundos, onda)
  let (seconds, wave) = (segundos, onda)
  startTransfer(TransferJob(lane: tlVoiceUpload, path: path, mediaKind: NEONIZE_MIDIA_AUDIO),
    proc (e: var Estado, r: TransferResult) {.closure, gcsafe.} =
      if r.error.len > 0:
        escreverLog("STATUS: upload da voz falhou: " & r.error)
        statusFailed(kind, t("Não foi possível enviar o áudio do Status.", "Couldn't send the status audio.", "No se pudo enviar el audio del estado."))
      else:
        publishStatus(e, kind, codificarMensagemVoz(r.upload, seconds, wave, getTime().toUnix(),
                                                    argbDeHex(COR_FUNDO_VOZ_STATUS)), audience))

proc cmdPublicarStatus(e: var Estado, payload: string) =
  ## Publica o Status para a lista de privacidade escolhida na tela.
  var j: JsonNode
  try: j = parseJson(payload)
  except CatchableError: j = newJObject()
  let kind = j{"tipo"}.getStr()
  if e.modo != mConectado or not neonizeConectado():
    statusFailed(kind, t("Sem conexão com o WhatsApp.", "No connection to WhatsApp.", "Sin conexión con WhatsApp."))
    return
  let audience = destinatariosPrivacidade(j{"privacyMode"}.getStr(), strsJson(j{"contacts"}),
                                          strsJson(j{"selectedContacts"}))
  case kind
  of "text":
    publishStatus(e, kind, codificarStatusTexto(j{"text"}.getStr(), argbDeHex(j{"backgroundColor"}.getStr()),
                                                COR_TEXTO_STATUS_ARGB, fonteWhatsApp(j{"font"}.getInt(0))), audience)
  of "image", "video": publishMediaStatus(e, kind, j{"path"}.getStr(), j{"caption"}.getStr(), audience)
  of "voice": publishVoiceStatus(e, kind, j{"path"}.getStr(), audience)
  else: statusFailed(kind, t("Conteúdo do Status inválido.", "Invalid status content.", "Contenido del estado no válido."))

proc statusContent(e: var Estado, chatId, msgId: string, kind, failure: var string): string =
  ## The message ready to be a status. "" = it cannot be one, for the reason in failure.
  let me = e.meusIds
  let clean = proc (s: string): string {.gcsafe.} =
    {.cast(gcsafe).}: limparMencoesNoTexto(s, nomesJidsGlobal, me, hidePhones = true)
  let stored = carregarMidiaProto(msgId)
  let em = if stored.achou: decodificarE2EMessage(stored.proto) else: PbE2EMessage()
  if em.kind in ["image", "video", "ptt"]:
    kind = if em.kind == "ptt": "voice" else: em.kind
    if em.kind == "video" and em.seconds > MAX_DURACAO_VIDEO_STATUS_SEG:
      failure = mensagemVideoLongoStatus(em.seconds)
      return
    result = statusFromMedia(stored.proto, argbDeHex(COR_FUNDO_VOZ_STATUS), clean)
    if result.len == 0:
      failure = t("Mídia de visualização única não pode ir para o Status.", "View once media can't be posted to your status.",
                  "Los archivos de visualización única no se pueden publicar en el estado.")
    return
  kind = "text"
  for m in carregarCacheChat(chatId):
    if m.id != msgId: continue
    if messageKind(m.tipo, m.texto).isPlainText and not m.ehAudio and not isDeletedText(m.texto):
      let text = clean(m.texto).strip()
      if text.len == 0: break
      if not textoCabeNoLimite(text, MAX_TEXTO_STATUS):
        failure = t("O texto excede 700 caracteres.", "The text is over 700 characters.", "El texto pasa de 700 caracteres.")
        return
      return codificarStatusTexto(text, argbDeHex(CORES_FUNDO_STATUS[0].hex), COR_TEXTO_STATUS_ARGB, fonteWhatsApp(0))
    break
  failure = t("Esta mensagem não pode ir para o Status ou não está guardada neste computador.",
              "This message can't be posted to your status or isn't stored on this computer.",
              "Este mensaje no se puede publicar en el estado o no está guardado en este equipo.")

proc cmdForwardToStatus(e: var Estado, payload: string) =
  ## "My status" in the Forward window. Goes to whom the status privacy of the account allows, and never says who
  ## wrote the message in the chat.
  let f = campos(payload, 2)
  if f.len < 2 or offlineAgora(e): return
  let chatId = normalizarJid(f[0])
  var posted, failed = 0
  var firstFailure = ""
  for msgId in f[1].split(SEP_REG):
    if msgId.len == 0: continue
    var kind, failure, statusId = ""
    let content = statusContent(e, chatId, msgId, kind, failure)
    if content.len > 0: failure = sendStatus(e, kind, content, @[], statusId)
    if failure.len == 0: inc posted
    else:
      inc failed
      if firstFailure.len == 0: firstFailure = failure
  if failed > 0:
    let count = if failed + posted == 1: ""
                else: $failed & t(" de ", " of ", " de ") & $(failed + posted) &
                      t(" mensagens não foram para o Status. ", " messages were not posted to your status. ",
                        " mensajes no se publicaron en el estado. ")
    enviarEvento(EV_ERRO, count & firstFailure)
  elif posted > 0:
    enviarEvento(EV_ENVIADO, if posted == 1: t("Status publicado.", "Status posted.", "Estado publicado.")
                             else: $posted & t(" Status publicados.", " statuses posted.", " estados publicados."))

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

proc statusReplyContext(author, statusId: string): string =
  quoteContext(statusId, lerStatusMetaPorIdBanco(statusId).caption, author, JID_STATUS, lerProtoStatus(statusId))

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
    let finish = proc (e: var Estado, r: ResEnvio) {.closure, gcsafe.} =
      try: removeFile(arq)
      except Exception: discard
      if r == reEnviada:
        enviarEvento(EV_STATUS_RESPOSTA, $(%* {"status": "success", "statusId": statusId, "chatId": chatId,
          "message": t("Mensagem de voz enviada.", "Voice message sent.", "Mensaje de voz enviado.")}))
      else:
        falha(if r in {reOffline, reUnsent}: t("Sem conexão ativa com o WhatsApp.", "No active connection to WhatsApp.", "Sin conexión activa con WhatsApp.") else: t("Não foi possível enviar a mensagem de voz para este status.", "Couldn't send the voice message to this status.", "No se pudo enviar el mensaje de voz a este estado."))
    let wanted = proc (e: var Estado): bool {.closure, gcsafe.} = e.modo != mOciosa
    let r = if e.modo == mConectado: sendVoice(e, chatId, arq, "", newMessageId(),
      statusReplyContext(chatId, statusId), wanted, finish) else: reUnsent
    if r != reUploading: finish(e, r)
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
