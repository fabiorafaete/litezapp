# LiteZapp — Fila de envios (saídas) e edição de mensagem.
# Parte do wppapi.nim: é incluído por ele (include) e não compila sozinho. A ordem dos includes importa.

proc avisarSaida(s: Saida, estado: string) =
  ## payload por último: pode conter SEP_CAMPO (a UI lê o restante bruto para poder reenviar).
  enviarEvento(EV_SAIDA, s.chave & SEP_CAMPO & s.chat & SEP_CAMPO & estado & SEP_CAMPO &
               $s.cmd & SEP_CAMPO & s.rotulo & SEP_CAMPO & s.payload)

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
  inc e.saidaSeq
  let s = Saida(chave: "local:" & $e.saidaSeq, chat: f[0], rotulo: limpar(rotulo), payload: payload, cmd: cmd)
  e.saidas.add s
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
    let i = outgoingIndex(e, key)
    if i >= 0: e.saidas[i].tentativaT = getTime().toUnix()   # it only leaves now: the upload may have taken minutes
    i >= 0
  case s.cmd
  of CMD_ENVIAR: result = cmdEnviar(e, payload)
  of CMD_RESPONDER: result = cmdResponder(e, payload)
  of CMD_ANEXO:
    result = sendFile(e, payload, key, wanted, proc (e: var Estado, r: ResEnvio) {.closure, gcsafe.} =
      finishOutgoing(e, key, r))
  else:
    let f = campos(payload, 3)
    if f.len < 3: return reGiveUp
    let file = f[2]
    result = sendVoice(e, f[0], file, key, wanted, proc (e: var Estado, r: ResEnvio) {.closure, gcsafe.} =
      # offline ou falha dura: o arquivo fica para a nova tentativa da fila (automática ou reenvio manual).
      if r == reEnviada:
        try: removeFile(file)
        except Exception: discard
      finishOutgoing(e, key, r))

proc chaveSaida(s: Saida): string =
  ## Conteúdo que identifica o envio (a mesma coisa que o servidor devolve em texto da mensagem).
  let f = s.payload.split(SEP_CAMPO)
  case s.cmd
  of CMD_ENVIAR: s.chat & "|T|" & limpar(if f.len > 2: f[2] else: "").strip()
  of CMD_RESPONDER: s.chat & "|T|" & limpar(if f.len > 3: f[3] else: "").strip()
  of CMD_ANEXO: s.chat & "|A|" & limpar(if f.len > 4: f[4] else: "").strip()
  else: s.chat & "|V|"

proc casaComSaida(s: Saida, m: MsgInfo): bool =
  let t = limpar(m.texto).strip()
  case s.cmd
  of CMD_ENVIAR, CMD_RESPONDER: s.chat & "|T|" & t == chaveSaida(s)
  of CMD_ANEXO:
    let leg = chaveSaida(s).split("|A|", 1)[1]
    (t.startsWith(CATEGORY_IMAGE) or t.startsWith(CATEGORY_VIDEO) or t.startsWith(CATEGORY_DOCUMENT) or
     t.startsWith(CATEGORY_AUDIO)) and
      (leg.len == 0 or t.endsWith(": " & leg))
  else: t.startsWith("Mensagem de voz") or t.startsWith(CATEGORY_AUDIO)   # i18n-ok: stored voice message marker

proc jaFoiEnviada(e: var Estado, s: Saida): int =
  ## Conferência local depois de uma queda durante o envio.
  let msgs = carregarCacheChat(s.chat)
  if msgs.len == 0: return 0
  let chave = chaveSaida(s)
  var casam = 0
  for m in msgs:
    var t = m.t
    if t > 9999999999'i64: t = t div 1000
    if m.euMesmo and t >= s.tentativaT - 30 and casaComSaida(s, m): inc casam
  var jaContados = 0
  for (k, q) in e.okRecentes:
    if k == chave and q >= s.tentativaT - 30 and q <= s.tentativaT: inc jaContados
  if casam > jaContados: 1 else: 0

proc saidaConcluida(e: var Estado, s: Saida, enviada: bool) =
  let i = outgoingIndex(e, s.chave)
  if i >= 0: e.saidas.delete(i)
  if enviada:
    e.okRecentes.add((chaveSaida(s), getTime().toUnix()))
    if e.okRecentes.len > 20: e.okRecentes.delete(0)
    e.ultimoMsgs = 0
  avisarSaida(s, if enviada: "x" else: "f")

const MAX_TENTATIVAS_SAIDA = 2   ## tentativas extras depois de uma falha dura, antes de desistir de vez

proc tentarDeNovoOuDesistir(e: var Estado, s: Saida, msgErroSeDesistir: string): bool =
  ## true: ainda vai tentar de novo (fica na fila). false: desistiu (chamador deve concluir como falha).
  let i = outgoingIndex(e, s.chave)
  if i < 0 or e.saidas[i].tentativas >= MAX_TENTATIVAS_SAIDA:
    if msgErroSeDesistir.len > 0: enviarEvento(EV_ERRO, msgErroSeDesistir)
    return false
  inc e.saidas[i].tentativas
  e.saidas[i].incerta = false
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
    e.saidas[i].incerta = r == reOffline
    avisarSaida(s, "p")
    e.saidaProx = epochTime() + 3.0
  of reSemResposta:
    if jaFoiEnviada(e, s) == 1: saidaConcluida(e, s, true)
    elif not tentarDeNovoOuDesistir(e, s, t("Falha ao enviar mensagem. O servidor demorou demais para responder.",
                                              "Failed to send message. The server took too long to respond.",
                                              "Error al enviar el mensaje. El servidor tardó demasiado en responder.")):
      saidaConcluida(e, s, false)
  of reFalhou:
    if not tentarDeNovoOuDesistir(e, s, ""):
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
  if s.incerta:
    # A tentativa anterior ficou sem resposta (queda): se a mensagem já saiu, só atualiza o estado.
    case jaFoiEnviada(e, s)
    of 1:
      enviarEvento(EV_ENVIADO, t("Mensagem enviada.", "Message sent.", "Mensaje enviado."))
      saidaConcluida(e, s, true)
      return
    of -1:
      e.saidaProx = epochTime() + 3.0
      return
    else: discard
  e.saidas[i].tentativaT = getTime().toUnix()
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
