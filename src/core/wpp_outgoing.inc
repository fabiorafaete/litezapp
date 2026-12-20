# LiteZapp — Fila de envios (saídas) e edição de mensagem.
# Parte do wppapi.nim: é incluído por ele (include) e não compila sozinho. A ordem dos includes importa.

proc avisarSaida(s: Saida, estado: string) =
  ## payload por último: pode conter SEP_CAMPO (a UI lê o restante bruto para poder reenviar).
  enviarEvento(EV_SAIDA, s.chave & SEP_CAMPO & s.chat & SEP_CAMPO & estado & SEP_CAMPO &
               $s.cmd & SEP_CAMPO & s.rotulo & SEP_CAMPO & s.payload)

const META_OUTGOING = "outgoing_queue"

proc saveOutgoing(e: Estado) =
  ## What still has to leave is kept in the database, so closing the program does not lose it.
  var items = newJArray()
  for s in e.saidas:
    items.add %*{"key": s.chave, "chat": s.chat, "label": s.rotulo, "payload": s.payload, "cmd": s.cmd, "id": s.msgId}
  try: metaGravar(META_OUTGOING, if items.len > 0: $items else: "")
  except Exception: registrarExcecao("Could not save the messages waiting to be sent")

proc restoreOutgoing(e: var Estado) =
  ## The messages that did not leave before the program closed, or before the connection was given up.
  if e.saidas.len > 0: return
  try:
    let saved = metaLer(META_OUTGOING)
    if saved.len == 0: return
    for item in parseJson(saved):
      let s = Saida(chave: item["key"].getStr, chat: item["chat"].getStr, rotulo: item["label"].getStr,
                    payload: item["payload"].getStr, cmd: item["cmd"].getInt, msgId: item["id"].getStr)
      if s.msgId.len == 0: continue
      let f = s.payload.split(SEP_CAMPO)
      if s.cmd notin [CMD_ENVIAR, CMD_RESPONDER] and (f.len < 3 or not fileExists(f[2])):
        avisarSaida(s, "f")   # its file is gone
        continue
      e.saidas.add s
      e.saidaSeq = max(e.saidaSeq, (try: parseInt(s.chave.split(':')[^1]) except ValueError: 0))
      avisarSaida(s, "p")
  except Exception: registrarExcecao("Could not read the messages waiting to be sent")
  saveOutgoing(e)

proc tamanhoDoArquivo(caminho: string): string =
  ## " (2,4 MB)" para o rótulo do envio; vazio se não deu para ler o tamanho.
  try:
    let tam = getFileSize(caminho)
    if tam > 0: result = " (" & formatFileSize(tam) & ")"
  except Exception: discard

proc enfileirarSaida(e: var Estado, cmd: int, payload: string) =
  let f = payload.split(SEP_CAMPO)
  let rotulo =
    case cmd
    of CMD_ENVIAR: (if f.len > 2: f[2] else: "")
    of CMD_RESPONDER: (if f.len > 3: f[3] else: "")
    of CMD_ANEXO: (if f.len > 2: t("Arquivo ", "File ", "Archivo ") & extractFilename(f[2]) & tamanhoDoArquivo(f[2]) else: "")
    else: (if f.len > 2: "Mensagem de voz" else: "")   # i18n-ok: marker shown and parsed as a voice message
  if rotulo.len == 0: return
  restoreOutgoing(e)          # saving only this one would erase the ones that were left for the next connection
  inc e.saidaSeq
  let s = Saida(chave: "local:" & $e.saidaSeq, chat: f[0], rotulo: limpar(rotulo), payload: payload, cmd: cmd,
                msgId: newMessageId())
  e.saidas.add s
  saveOutgoing(e)
  avisarSaida(s, if e.modo == mConectado and temInternet(): "e" else: "p")

proc outgoingIndex(e: Estado, key: string): int =
  for i, s in e.saidas:
    if s.chave == key: return i
  -1

proc finishOutgoing(e: var Estado, key: string, r: ResEnvio) {.gcsafe.}

proc executarSaida(e: var Estado, s: Saida): ResEnvio =
  let key = s.chave
  let payload = s.payload
  let wanted = proc (e: var Estado): bool {.closure, gcsafe.} =
    outgoingIndex(e, key) >= 0
  case s.cmd
  of CMD_ENVIAR: result = cmdEnviar(e, payload, s.msgId)
  of CMD_RESPONDER: result = cmdResponder(e, payload, s.msgId)
  of CMD_ANEXO:
    result = sendFile(e, payload, key, s.msgId, wanted, proc (e: var Estado, r: ResEnvio) {.closure, gcsafe.} =
      finishOutgoing(e, key, r))
  else:
    let f = campos(payload, 5)       # chat, group, path and, in a reply, the quoted id and its chat
    if f.len < 3: return reGiveUp
    let context = if f.len >= 4: replyContext(e, normalizarJid(f[0]), f[3], (if f.len >= 5: f[4] else: "")) else: ""
    let file = f[2]
    result = sendVoice(e, f[0], file, key, s.msgId, context, wanted, proc (e: var Estado, r: ResEnvio) {.closure, gcsafe.} =
      # offline ou falha dura: o arquivo fica para a nova tentativa da fila (automática ou reenvio manual).
      if r == reEnviada:
        try: removeFile(file)
        except Exception: discard
      finishOutgoing(e, key, r))

proc saidaConcluida(e: var Estado, s: Saida, enviada: bool) =
  let i = outgoingIndex(e, s.chave)
  if i >= 0: e.saidas.delete(i)
  saveOutgoing(e)
  if enviada: e.ultimoMsgs = 0
  avisarSaida(s, if enviada: "x" else: "f")

const MAX_TENTATIVAS_SAIDA = 2   ## tentativas extras depois de uma falha dura, antes de desistir de vez

proc tentarDeNovoOuDesistir(e: var Estado, s: Saida): bool =
  ## true: ainda vai tentar de novo (fica na fila). false: desistiu (chamador deve concluir como falha).
  let i = outgoingIndex(e, s.chave)
  if i < 0 or e.saidas[i].tentativas >= MAX_TENTATIVAS_SAIDA:
    if e.sendError.len > 0: enviarEvento(EV_ERRO, e.sendError)
    return false
  inc e.saidas[i].tentativas
  avisarSaida(s, "p")
  e.saidaProx = epochTime() + (if e.saidas[i].tentativas == 1: 3.0 else: 8.0)
  return true

proc nextOutgoing(e: Estado): int =
  var items: seq[OutgoingItem]
  for s in e.saidas:
    let kind = case s.cmd
      of CMD_ENVIAR, CMD_RESPONDER: okText
      of CMD_ANEXO: okFile
      else: okVoice
    items.add OutgoingItem(chat: s.chat, kind: kind, uploading: s.uploading)
  nextToSend(items)

proc finishOutgoing(e: var Estado, key: string, r: ResEnvio) {.gcsafe.} =
  ## What happens with a message after the try to send it.
  let i = outgoingIndex(e, key)
  if i < 0: return
  e.saidas[i].uploading = r == reUploading
  let s = e.saidas[i]
  case r
  of reUploading: discard
  of reOffline, reUnsent:
    avisarSaida(s, "p")
    e.saidaProx = epochTime() + 3.0
  of reFalhou:
    if not tentarDeNovoOuDesistir(e, s):
      saidaConcluida(e, s, false)
  of reEnviada, reGiveUp:
    saidaConcluida(e, s, r == reEnviada)

proc tickSaidas(e: var Estado) {.gcsafe.} =
  if e.saidas.len == 0 or epochTime() < e.saidaProx: return
  let i = nextOutgoing(e)
  if i < 0: return
  let s = e.saidas[i]
  if not temInternet():
    e.saidaProx = epochTime() + 3.0
    return
  e.sendError = ""
  avisarSaida(s, "e")
  finishOutgoing(e, s.chave, executarSaida(e, e.saidas[i]))

proc cmdEditar(e: var Estado, payload: string) =
  let f = campos(payload, 3)
  if f.len < 3 or f[2].len == 0: return
  if offlineAgora(e): return
  if e.modo != mConectado:
    enviarEvento(EV_ERRO, t("Sem conexão com o WhatsApp. Não foi possível editar a mensagem.",
                            "No connection to WhatsApp. Couldn't edit the message.",
                            "Sin conexión con WhatsApp. No se pudo editar el mensaje."))
    return
  let r = neonizeEditMessage(resolverDestinoEnvio(e, f[0]), f[1], f[2])
  if r.erro.len > 0:
    escreverLog("EDITAR (" & f[1] & "): " & r.erro)
    enviarEvento(EV_ERRO, t("Falha ao editar. O WhatsApp só permite editar até 15 minutos depois do envio.",
                            "Failed to edit. WhatsApp only allows editing up to 15 minutes after sending.",
                            "Error al editar. WhatsApp solo permite editar hasta 15 minutos después del envío."))
    return
  aplicarEdicaoLocal(e, f[0], f[1], f[2])
  enviarEvento(EV_ACAO_OK, t("Mensagem editada.", "Message edited.", "Mensaje editado."))
