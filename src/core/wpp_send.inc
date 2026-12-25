# Sends text, files, contacts and voice messages.
# Part of wppapi.nim: included by it, does not compile alone. The order of the includes matters.

proc campos(s: string, n: int): seq[string] = s.split(SEP_CAMPO, n - 1)

proc parsearJidsCsv(csv: string): seq[string] =
  if csv.len == 0: return
  for j in csv.split(','):
    let norm = normalizarJidContato(j)
    if norm.len > 0 and norm notin result:
      result.add norm

proc resolverDestinoEnvio(e: var Estado, chatId: string): string =
  let norm = destinoEnvioMetaIA(normalizarJid(chatId))
  if norm.endsWith("@lid"):
    let res = resolverFoneDeLid(e, norm)
    if res.len > 0: return normalizarJid(res)
  norm

proc sendToChat(e: var Estado, chatNorm, msgBytes: string, messageId = ""): PbSendMessageRet =
  ## Sends to a chat, with its disappearing time.
  let expiration = if ehGrupo(chatNorm): (if e.gruposMeta.hasKey(chatNorm): int64(e.gruposMeta[chatNorm].ephemeralTimer) else: 0)
                   else: temporariasDaConversa(e, chatNorm)
  neonizeSendRawMessage(resolverDestinoEnvio(e, chatNorm), msgBytes, messageId, expiration)

proc registrarEnviada(e: var Estado, chatNorm: string, novaMsg: MsgInfo, msgOk: string): ResEnvio {.gcsafe.}

type Quoted = object
  ## The message that a reply quotes: what goes to WhatsApp and what the chat shows.
  text, participant, raw, author, kind: string
  mine: bool

proc findQuoted(e: var Estado, chatNorm, quotedId, originChat: string): Quoted =
  ## originChat: replying privately, the group where the quoted message is.
  if quotedId.len == 0: return
  result.kind = "chat"
  let quotedChat = if originChat.len > 0: normalizarJid(originChat) else: chatNorm
  for m in carregarCacheChat(quotedChat):
    if m.id != quotedId: continue
    result.text = m.texto
    result.mine = m.euMesmo
    result.author = if m.euMesmo: "Você" else: m.remetente   # i18n-ok: stored in MsgInfo
    if m.tipo.len > 0: result.kind = m.tipo
    result.participant =
      if m.euMesmo: (if e.meuUser.len > 0: e.meuUser & "@c.us" else: "")
      elif ehGrupo(quotedChat):
        (let r = e.msgRemetentes.getOrDefault(quotedId, ""); if r.len > 0: r else: m.remJid)
      else: chatNorm
    if not result.mine:
      # Nome pelo jid de quem foi citado (salvo > telefone real), não pelo nome gravado, que em mensagem
      # antiga pode ser o número mascarado ("+55∙∙∙∙∙∙∙∙92") ou só o nome público.
      let byJid = if result.participant.len > 0: resolverNomeContatoMsg(e, result.participant, "") else: ""
      result.author = if byJid.len > 0 and byJid != NOME_LID_DESCONHECIDO and "número oculto" notin byJid: byJid   # i18n-ok: compared with stored name
                      else: nomeDoOculto(quotedChat, m.remetente)
    break
  # Mídia citada vai como a original (prévia, legenda, duração), como no celular.
  try:
    let mp = carregarMidiaProto(quotedId)
    if mp.achou and mp.proto.len > 0: result.raw = mensagemParaCitacao(mp.proto)
  except CatchableError: discard

proc replyContext(e: var Estado, chatNorm, quotedId, originChat: string): string =
  ## ContextInfo of a voice message or file that replies to a message; "" when it is not a reply.
  if quotedId.len == 0: return
  let q = findQuoted(e, chatNorm, quotedId, originChat)
  quoteContext(quotedId, q.text, q.participant, (if originChat.len > 0: normalizarJid(originChat) else: ""), q.raw)

proc enviarMensagemNeonize(e: var Estado, chatId: string, grupo: bool, msg: string,
                           quotedId: string, mencoes: seq[string],
                           msgFalha, msgOk: string, origemChat: string = "", messageId = "", preview = ""): ResEnvio =
  ## preview: what link_previews.packPreview made, "" = none.
  if not goRodando or not neonizeConectado():
    return reOffline
  let chatNorm = normalizarJid(chatId)
  let quoted = findQuoted(e, chatNorm, quotedId, origemChat)

  let sendStart = epochTime()
  if isMuseBot(chatNorm): discard neonizePrepareMuse()
  let ret = sendToChat(e, chatNorm, codificarMensagemTexto(msg, quotedId, quoted.text, quoted.participant,
    (if origemChat.len > 0: normalizarJid(origemChat) else: ""), mencoes, quoted.raw, unpackPreview(preview)), messageId)
  registrarEvento("envio: o WhatsApp respondeu em " & $int((epochTime() - sendStart) * 1000) & " ms")
  if ret.erro.len > 0 or ret.id.len == 0:
    if not goRodando or not neonizeConectado():
      return reOffline
    escreverLog("Envio para " & chatNorm & " falhou: " & ret.erro)   # sem o texto da mensagem
    e.sendError =
      if isMuseBot(chatNorm) and "wasa root secret" in ret.erro.toLowerAscii():
        t("Abra o Muse uma vez no celular para ativar a chave da conversa e tente novamente.",
          "Open Muse once on your phone to activate the chat key, then try again.",
          "Abre Muse una vez en el teléfono para activar la clave del chat e inténtalo de nuevo.")
      else:
        msgFalha
    return reFalhou

  let ts = normalizarTempoSeg(if ret.timestamp > 0: ret.timestamp else: getTime().toUnix())
  let novaMsg = MsgInfo(
    id: ret.id,
    remetente: "Eu",
    texto: msg,
    hora: horaLocalCurta(ts),
    euMesmo: true,
    t: ts,
    ack: ACK_ENVIADA,
    tAck: ts,
    tipo: "chat",
    mencionados: mencoes,
    citAutor: quoted.author,
    citTexto: quoted.text,
    citTipo: quoted.kind,
    citEu: quoted.mine,
    citJid: (if quoted.mine: "" else: normalizarJid(quoted.participant)),
    citId: quotedId
  )
  return registrarEnviada(e, chatNorm, novaMsg, msgOk)

proc showSentMessage(e: var Estado, chatNorm: string, novaMsg: MsgInfo, msgOk: string) =
  let ts = novaMsg.t
  let emCache = carregarCacheChat(chatNorm)
  let consolidadas = mesclarMensagens(emCache, @[novaMsg])
  gravarEAvisar(e, chatNorm, emCache, consolidadas)
  if chatNorm == e.chatId: e.emitirMsgsPendente = false
  if emCache.len < 5 and e.modo == mConectado and chatNorm notin histAutoPedido and
     novaMsg.id.len > 0 and novaMsg.t > 0:
    histAutoPedido.incl chatNorm
    discard solicitarHistoricoChat(e, chatNorm, novaMsg.id, true, novaMsg.t, 100)

  var conv = if e.chatsHist.hasKey(chatNorm): e.chatsHist[chatNorm] else: PbConversation(id: chatNorm)
  conv.lastMsgTimestamp = uint64(ts)
  conv.conversationTimestamp = max(conv.conversationTimestamp, uint64(ts))
  conv.unreadCount = 0'u32
  conv.markedAsUnread = false
  e.chatsHist[chatNorm] = conv
  e.ultimasHist[chatNorm] = (limpar(novaMsg.texto), true, ACK_ENVIADA, ts, "", "", novaMsg.duracao)
  # "Enviada" sai já; a lista de conversas é refeita logo depois (até 0,2 s), junto com outras mudanças,
  # em vez de segurar o aviso e o próximo envio da fila enquanto ela é montada.
  if msgOk.len > 0: enviarEvento(EV_ENVIADO, msgOk)
  if e.modo == mConectado: marcarChatsDirty(e)
  e.ultimoMsgs = 0

proc registrarEnviada(e: var Estado, chatNorm: string, novaMsg: MsgInfo, msgOk: string): ResEnvio =
  ## Mensagem que EU acabei de enviar: entra na conversa, na lista de conversas e avisa a tela.
  ## It left already: a failure to save it here must not send it again.
  try: showSentMessage(e, chatNorm, novaMsg, msgOk)
  except Exception: registrarExcecao("Sent message: failure to save it on this computer")
  reEnviada

proc cmdEnviar(e: var Estado, payload: string, messageId = ""): ResEnvio =
  let f = payload.split(SEP_CAMPO)
  if f.len < 3: return reFalhou
  let chatId = f[0]
  let grupo = f[1] == "1"
  let msg = f[2]
  let mencoes = if f.len >= 4: parsearJidsCsv(f[3]) else: @[]
  enviarMensagemNeonize(e, chatId, grupo, msg, "", mencoes,
                          t("Falha ao enviar mensagem.", "Failed to send message.", "Error al enviar el mensaje."),
                          t("Mensagem enviada.", "Message sent.", "Mensaje enviado."), messageId = messageId,
                          preview = (if f.len >= 5: f[4] else: ""))

proc guardarCopiaEnviada(chatId, msgId, arq: string, c: CategoriaMidia) =
  ## Mídia que EU enviei: o servidor costuma não conseguir baixá-la de volta ("Salvar mídia" falhava).
  ## Guarda uma cópia local ligada ao id da mensagem, como as mídias recebidas, e o Salvar passa a
  ## usar o arquivo daqui sem falar com o servidor.
  if msgId.len == 0: return
  try:
    let nome = nomeArquivoSeguro(msgId) & splitFile(arq).ext
    let destino = pastaCategoria(c) / nome
    copyFile(arq, destino)
    registrarMidias(@[RegMidia(msgId: msgId, chatId: chatId, categoria: nomePasta(c),
                               caminho: nomePasta(c) & "/" & nome, bytes: getFileSize(destino))])
  except Exception: discard

const LIMITE_COPIA_LOCAL = 64'i64 * 1024 * 1024   ## acima disso não duplica o arquivo enviado na pasta de mídia

proc erroCancelado(erro: string): bool = CANCELED_ERROR in erro

type
  SendDone = proc (e: var Estado, r: ResEnvio) {.closure, gcsafe.}   ## r is never reUploading
  StillWanted = proc (e: var Estado): bool {.closure, gcsafe.}
    ## Called when the upload ends, before sending. false: the account was disconnected meanwhile

proc sentFileKind(uploadType: int): CategoriaMidia =
  ## By what the message became (see uploadKind): media over its limit goes as a document.
  case uploadType
  of 0: cmImagem
  of 1: cmVideo
  of 2: cmAudio
  else: cmDocumento

proc sendUploadedFile(e: var Estado, up: PbUploadRet, uploadError, messageId, chatNorm, arq, sentFile, cat, mime, legenda, quotedId, originChat: string,
                      tipo: int, tam: int64, look: MediaLook): ResEnvio =
  ## The file is in the server: sends the message that points to it. sentFile: arq, or what it was converted to.
  let nome = extractFilename(arq)
  if uploadError.len > 0:
    if erroCancelado(uploadError):
      enviarEvento(EV_ACAO_OK, t("Envio de " & nome & " cancelado.", "Sending " & nome & " was canceled.", "Envío de " & nome & " cancelado."))
      return reGiveUp
    if not goRodando or not neonizeConectado() or not temInternet(): return reUnsent
    escreverLog("ANEXO: upload falhou (" & splitFile(nome).ext & "): " & uploadError)
    e.sendError = t("Falha ao enviar ", "Failed to send ", "Error al enviar ") & nome & "."
    return reFalhou

  let msgBytes = withQuote(codificarMensagemMidia(up, tipo, mime, nome, legenda, getTime().toUnix(),
                                                  (if tipo == 2: audioSeconds(sentFile) else: 0), look),
                           replyContext(e, chatNorm, quotedId, originChat))
  let ret = sendToChat(e, chatNorm, msgBytes, messageId)
  if ret.erro.len > 0 or ret.id.len == 0:
    if not goRodando or not neonizeConectado(): return reOffline
    escreverLog("ANEXO: envio falhou (" & splitFile(nome).ext & "): " & ret.erro)
    e.sendError = t("Falha ao enviar ", "Failed to send ", "Error al enviar ") & nome & "."
    return reFalhou
  if tam <= LIMITE_COPIA_LOCAL:
    guardarCopiaEnviada(chatNorm, ret.id, sentFile, sentFileKind(tipo))
  try:
    registrarMidiaProtos(@[RegMidiaProto(msgId: ret.id, chatId: chatNorm, mime: mime, proto: msgBytes)])
  except Exception: discard
  let ts = normalizarTempoSeg(if ret.timestamp > 0: ret.timestamp else: getTime().toUnix())
  let mi = pbMsgParaMsgInfo(e, chatNorm, ret.id, "", true, ts, ACK_ENVIADA, "", decodificarE2EMessage(msgBytes))
  registrarEnviada(e, chatNorm, mi, nome & t(" enviado.", " sent.", " enviado."))

proc sendFile(e: var Estado, payload, target, messageId: string, wanted: StillWanted, done: SendDone): ResEnvio =
  ## Envio pela DLL: o arquivo é cifrado e enviado aos pedaços a partir do disco (até 2 GB), com progresso
  ## na linha da mensagem. Foto acima de 16 MB e vídeo/áudio acima de 100 MB vão como documento.
  ## reUploading: the upload started, and done is called after the message is sent or fails.
  let f = campos(payload, 7)       # chat, group, path, category, caption and, in a reply, the quoted id and its chat
  if f.len < 3: return reFalhou
  let arq = f[2]
  let quotedId = if f.len >= 6: f[5] else: ""
  let originChat = if f.len >= 7: f[6] else: ""
  let nome = extractFilename(arq)
  let cat = if f.len >= 4 and f[3].len > 0: f[3] else: categoryOf(arq)
  let legenda = if f.len >= 5 and cat != CATEGORY_AUDIO: f[4] else: ""
  var tam = 0'i64
  try: tam = getFileSize(arq)
  except Exception:
    e.sendError = t("Erro ao ler o arquivo ", "Error reading the file ", "Error al leer el archivo ") & nome & "."
    return reFalhou
  if tam <= 0 or tam > MAX_DOCUMENT_BYTES:
    enviarEvento(EV_ERRO, nome & (if tam <= 0: t(" está vazio.", " is empty.", " está vacío.")
                                else: t(" excede o limite de 2 gigabytes do WhatsApp.", " exceeds WhatsApp's 2 GB limit.",
                                        " supera el límite de 2 gigabytes de WhatsApp.")))
    return reGiveUp
  if not neonizeTransfPorArquivo():
    enviarEvento(EV_ERRO, t("Esta versão do Neonize não envia arquivos. Atualize a DLL da pasta bin.",
                            "This version of Neonize can't send files. Update the DLL in the bin folder.",
                            "Esta versión de Neonize no envía archivos. Actualiza la DLL de la carpeta bin."))
    return reFalhou
  if not goRodando or not neonizeConectado(): return reUnsent

  let tipo = uploadKind(cat, tam)
  let mime = if tipo == 3 and cat == CATEGORY_DOCUMENT: mimeForSending(arq, CATEGORY_DOCUMENT) else: mimeForSending(arq, cat)
  enviarEvento(EV_PROGRESSO, t("Enviando ", "Sending ", "Enviando ") & nome & ", " & formatFileSize(tam) &
               (if tipo == 3 and cat != CATEGORY_DOCUMENT: t(", como documento.", ", as a document.", ", como documento.") else: "."))
  let chatNorm = normalizarJid(f[0])
  let m4a = if tipo == 2 and needsConversion(arq): getTempDir() / "litezapp-" & nomeArquivoSeguro(messageId) & ".m4a" else: ""
  startTransfer(TransferJob(lane: tlFileUpload, path: arq, convertTo: m4a, mediaKind: tipo, target: target,
                            total: tam, look: tipo in [NEONIZE_MIDIA_IMAGEM, NEONIZE_MIDIA_VIDEO]),
    proc (e: var Estado, r: TransferResult) {.closure, gcsafe.} =
      defer: (if m4a.len > 0: discard tryRemoveFile(m4a))
      if not wanted(e): return
      var sent = reFalhou
      let sentMime = if r.path == m4a: mimeForSending(m4a, cat) else: mime
      try: sent = sendUploadedFile(e, r.upload, r.error, messageId, chatNorm, arq, r.path, cat, sentMime, legenda, quotedId, originChat, tipo, tam, r.look)
      except Exception: registrarExcecao("File: failure to send after the upload")
      done(e, sent))     # always: without it the next files would wait forever
  reUploading

proc metadadosVoz(dados: string, segundos: var int, onda: var string) =
  ## Duração e forma de onda (64 valores 0..100, como o WhatsApp mostra) a partir do próprio .ogg.
  segundos = 0
  onda = ""
  var pcm: PcmOpus
  if decodificarOggOpus(dados, pcm) != 0: return
  try:
    let canais = max(1, int(pcm.canais))
    let frames = int(pcm.frames)
    if pcm.taxa > 0 and frames > 0:
      segundos = max(1, int(round(frames.float / pcm.taxa.float)))
      let amostras = cast[ptr UncheckedArray[int16]](pcm.dados)
      const N = 64
      var rms: array[N, float]
      var maior = 0.0
      for b in 0 ..< N:
        let ini = b * frames div N
        let fim = max(ini + 1, min(frames, (b + 1) * frames div N))
        var soma = 0.0
        for i in ini ..< fim:
          let v = float(amostras[i * canais])
          soma += v * v
        rms[b] = sqrt(soma / float(fim - ini))
        maior = max(maior, rms[b])
      for b in 0 ..< N:
        onda.add char(if maior > 0: int(rms[b] / maior * 100.0) else: 0)
  finally:
    liberarPcmOpus(pcm.dados)

proc sendUploadedVoice(e: var Estado, up: PbUploadRet, uploadError, messageId, chatNorm, sentFile, onda, context: string,
                       segundos: int, converted: bool): ResEnvio =
  ## converted: sentFile is M4A, which goes as an audio file. A voice message is always Opus.
  if uploadError.len > 0:
    if erroCancelado(uploadError):
      enviarEvento(EV_ACAO_OK, t("Envio da mensagem de voz cancelado.", "Sending the voice message was canceled.", "Envío del mensaje de voz cancelado."))
      return reGiveUp
    if not goRodando or not neonizeConectado() or not temInternet(): return reUnsent
    escreverLog("VOZ: upload falhou: " & uploadError)
    e.sendError = t("Falha ao enviar mensagem de voz. ", "Failed to send voice message. ", "Error al enviar el mensaje de voz. ")
    return reFalhou
  let mime = if converted: mimeForSending(sentFile, CATEGORY_AUDIO) else: OPUS_MIME
  let now = getTime().toUnix()
  let msgBytes = withQuote(if converted: codificarMensagemMidia(up, NEONIZE_MIDIA_AUDIO, mime, "", "", now, segundos)
                           else: codificarMensagemVoz(up, segundos, onda, now), context)
  let ret = sendToChat(e, chatNorm, msgBytes, messageId)
  if ret.erro.len > 0 or ret.id.len == 0:
    if not goRodando or not neonizeConectado(): return reOffline
    escreverLog("VOZ: envio falhou: " & ret.erro)
    e.sendError = t("Falha ao enviar mensagem de voz. ", "Failed to send voice message. ", "Error al enviar el mensaje de voz. ")
    return reFalhou
  # Cópia local (tocar sem baixar) e a mensagem com as chaves (baixar de novo se a cópia sumir).
  guardarCopiaEnviada(chatNorm, ret.id, sentFile, if converted: cmAudio else: cmVoz)
  try:
    registrarMidiaProtos(@[RegMidiaProto(msgId: ret.id, chatId: chatNorm, mime: mime, proto: msgBytes)])
  except Exception: discard
  let ts = normalizarTempoSeg(if ret.timestamp > 0: ret.timestamp else: getTime().toUnix())
  let mi = pbMsgParaMsgInfo(e, chatNorm, ret.id, "", true, ts, ACK_ENVIADA, "", decodificarE2EMessage(msgBytes))
  registrarEnviada(e, chatNorm, mi, t("Mensagem de voz enviada.", "Voice message sent.", "Mensaje de voz enviado."))

proc sendVoice(e: var Estado, chatId, arq, target, messageId, context: string, wanted: StillWanted, done: SendDone): ResEnvio =
  ## Like sendFile, for a recorded voice message. context: what it replies to (replyContext).
  ## The sound of the computer is in stereo, which the iPhone does not play in a voice message: it goes as M4A.
  if not goRodando or not neonizeConectado(): return reUnsent
  var dados: string
  try: dados = readFile(arq)
  except Exception:
    e.sendError = t("Erro ao ler o áudio gravado.", "Error reading the recorded audio.", "Error al leer el audio grabado.")
    return reFalhou
  if not ehOggOpus(dados):
    e.sendError = t("O áudio gravado não está no formato ogg Opus.", "The recorded audio isn't in ogg Opus format.", "El audio grabado no está en formato ogg Opus.")
    return reFalhou
  var segundos = 0
  var onda = ""
  metadadosVoz(dados, segundos, onda)
  let chatNorm = normalizarJid(chatId)
  let (seconds, wave) = (segundos, onda)
  let m4a = if needsConversion(arq): getTempDir() / "litezapp-" & nomeArquivoSeguro(messageId) & ".m4a" else: ""
  startTransfer(TransferJob(lane: tlVoiceUpload, path: arq, convertTo: m4a, mediaKind: NEONIZE_MIDIA_AUDIO,
                            target: target, quiet: true),
    proc (e: var Estado, r: TransferResult) {.closure, gcsafe.} =
      defer: (if m4a.len > 0: discard tryRemoveFile(m4a))
      if not wanted(e): return
      var sent = reFalhou
      try: sent = sendUploadedVoice(e, r.upload, r.error, messageId, chatNorm, r.path, wave, context, seconds,
                                    m4a.len > 0 and r.path == m4a)
      except Exception: registrarExcecao("Voice message: failure to send after the upload")
      done(e, sent))
  reUploading

proc cmdContatosEnviar(e: var Estado, payload: string) =
  ## payload: chatId SEP_CAMPO contatos (dígitos=nome, separados por SEP_REG). Vai numa mensagem só, com vCard.
  let f = campos(payload, 2)
  if f.len < 2: return
  let chatNorm = normalizarJid(f[0])
  var lista: seq[PbContato]
  for reg in f[1].split(SEP_REG):
    let p = reg.split('=', 1)
    if p.len < 2 or p[0].len < 8 or p[1].strip().len == 0: continue
    lista.add PbContato(nome: p[1].strip(), vcard: montarVcard(p[1], p[0]))
  if chatNorm.len == 0 or lista.len == 0: return
  if not goRodando or not neonizeConectado():
    enviarEvento(EV_ERRO, t("Sem conexão. O contato não foi enviado.", "No connection. The contact wasn't sent.", "Sin conexión. El contacto no se envió."))
    return
  let msgBytes = codificarMensagemContatos(lista, $lista.len & t(" contatos", " contacts", " contactos"))
  let ret = sendToChat(e, chatNorm, msgBytes)
  if ret.erro.len > 0 or ret.id.len == 0:
    escreverLog("CONTATO: envio falhou: " & ret.erro)
    enviarEvento(EV_ERRO, t("Não foi possível enviar o contato. ", "Couldn't send the contact. ", "No se pudo enviar el contacto. "))
    return
  try: registrarMidiaProtos(@[RegMidiaProto(msgId: ret.id, chatId: chatNorm, proto: msgBytes)])
  except Exception: discard
  let ts = normalizarTempoSeg(if ret.timestamp > 0: ret.timestamp else: getTime().toUnix())
  let mi = pbMsgParaMsgInfo(e, chatNorm, ret.id, "", true, ts, ACK_ENVIADA, "", decodificarE2EMessage(msgBytes))
  discard registrarEnviada(e, chatNorm, mi,
    if lista.len == 1: t("Contato enviado.", "Contact sent.", "Contacto enviado.")
    else: $lista.len & t(" contatos enviados.", " contacts sent.", " contactos enviados."))
