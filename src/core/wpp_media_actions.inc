# View, save and forward.
# Part of wppapi.nim: included by it, does not compile alone. The order of the includes matters.

proc pastaDownloads(): string = getHomeDir() / "Downloads"

proc nomeDaPasta(p: string): string =
  result = extractFilename(p)
  if result.len == 0: result = p      # raiz de unidade (ex.: D:\)

proc nomeBaseMidia(msgId: string): string =
  ## Só letras e dígitos do id, no máximo os 40 últimos.
  for c in msgId:
    if c in Letters + Digits: result.add c
  if result.len > 40: result = result[result.len - 40 .. ^1]

proc extensaoParaSalvar(mime, nomeOriginal: string): string =
  extensionOfMedia(mime, nomeOriginal)[1 .. ^1]

const
  MODO_PREVIA_MIDIA = "\x02PREVIEW\x02"
  OPEN_DOCUMENT_MODE = "\x02OPEN\x02"
  OPEN_PROGRAM_MODE = "\x02OPENPROGRAM\x02"   ## the person read the warning and wants to open it

proc openMedia(path: string) =
  enviarEvento(EV_MIDIA_ABERTA, $(%* {"status": "success", "response": {"path": path}}))

proc cmdVisualizarMidia(e: var Estado, msgId: string) =
  ## Abre fotos e vídeos no visualizador padrão do Windows; o app só baixa o arquivo quando necessário.
  let id = msgId.strip()
  if id.len == 0: return
  var caminho = arquivoLocalDaMidia(id)
  if caminho.len > 0:
    let ext = splitFile(caminho).ext.toLowerAscii()
    if ext notin [".jpg", ".jpeg", ".png", ".webp", ".gif", ".mp4", ".3gp", ".mov", ".m4v"]:
      caminho = ""
  if caminho.len > 0:
    openMedia(caminho)
    return
  downloadToCache(e, id, tlFileDownload, true, proc (e: var Estado, path, mime, error: string) {.closure, gcsafe.} =
    if path.len == 0:
      enviarEvento(EV_ERRO, (if error.len > 0: error else: t("Não foi possível baixar esta mídia para visualizar.",
                                                             "Couldn't download this media to preview it.",
                                                             "No se pudo descargar este archivo para verlo.")))
    elif categoriaDoMime(mime) notin {cmImagem, cmVideo}:
      enviarEvento(EV_ERRO, t("A prévia está disponível para fotos e vídeos.", "Preview is available for photos and videos.", "La vista previa está disponible para fotos y videos."))
    else: openMedia(caminhoAbsoluto(path)))

proc openDocument(msgId, path: string, warned: bool) =
  let name = mediaFileName(msgId, canRead = true)
  if not warned and runsWhenOpened(name):      # the window asks before; here only if it could not read the name
    enviarEvento(EV_ERRO, t("Este arquivo é um programa ou atalho e não foi aberto. Tente de novo em instantes.",
                            "This file is a program or a shortcut and was not opened. Try again in a moment.",
                            "Este archivo es un programa o un acceso directo y no se abrió. Inténtalo de nuevo en unos instantes."))
    return
  try: enviarEvento(EV_MIDIA_ABERTA, $(%* {"status": "success", "document": true, "response": {"path": copyToOpen(path, msgId, name)}}))
  except Exception:
    registrarExcecao("Could not prepare the document to open it")
    enviarEvento(EV_ERRO, t("Não foi possível abrir o documento.", "Couldn't open the document.", "No se pudo abrir el documento."))

proc cmdOpenDocument(e: var Estado, msgId: string, warned: bool) =
  let local = arquivoLocalDaMidia(msgId)
  if local.len > 0:
    openDocument(msgId, local, warned)
    return
  downloadToCache(e, msgId, tlFileDownload, true, proc (e: var Estado, path, mime, error: string) {.closure, gcsafe.} =
    if path.len > 0: openDocument(msgId, caminhoAbsoluto(path), warned)
    else: enviarEvento(EV_ERRO, (if error.len > 0: error else: t("Não foi possível baixar o documento.",
                                                                 "Couldn't download the document.", "No se pudo descargar el documento."))))

proc saveFailed(folder: string) =
  enviarEvento(EV_ERRO, t("Não foi possível salvar o arquivo na pasta ", "Couldn't save the file in the folder ",
                          "No se pudo guardar el archivo en la carpeta ") & nomeDaPasta(folder) & ".")

proc announceSaved(target: string) =
  let folder = parentDir(target)
  let rotulo = if folder == pastaDownloads(): t("Downloads", "Downloads", "Descargas") else: nomeDaPasta(folder)
  enviarEvento(EV_ACAO_OK, t("Salvo na pasta ", "Saved in the folder ", "Guardado en la carpeta ") & rotulo & ": " & extractFilename(target))

const PARTIAL_SAVES = "partial_saves"   ## database entry: "Save as" downloads that did not end yet

proc notePartialSave(path: string, running: bool) =
  try:
    var paths: seq[string]
    for p in metaLer(PARTIAL_SAVES).split('\n'):
      if p.len > 0 and p != path: paths.add p
    if running: paths.add path
    metaGravar(PARTIAL_SAVES, paths.join("\n"))
  except Exception: registrarExcecao("Save as: could not note the partial file")

proc removePartialFiles() =
  ## When the program starts: what was being downloaded when it was closed by force.
  removePartialDownloads()
  clearOpened()
  try:
    let saved = metaLer(PARTIAL_SAVES)
    if saved.len == 0: return
    for p in saved.split('\n'):
      if p.endsWith(".part"):
        try: removeFile(p)
        except OSError: discard
    metaGravar(PARTIAL_SAVES, "")
  except Exception: registrarExcecao("Save as: could not delete the partial files")

proc cmdSalvarMidia(e: var Estado, payload: string) =
  ## payload: msgId [SEP_CAMPO caminho completo escolhido na janela Salvar como]. Sem caminho (ou só uma
  ## pasta) grava com nome gerado em Downloads/na pasta. Sem cópia local, baixa direto no destino, aos
  ## pedaços e com progresso na mensagem (nada do arquivo fica inteiro na memória).
  let f = campos(payload, 2)
  let msgId = f[0].strip()
  if msgId.len == 0: return
  let pedida = if f.len > 1: f[1].strip() else: ""
  if pedida == MODO_PREVIA_MIDIA:
    cmdVisualizarMidia(e, msgId)
    return
  if pedida in [OPEN_DOCUMENT_MODE, OPEN_PROGRAM_MODE]:
    cmdOpenDocument(e, msgId, warned = pedida == OPEN_PROGRAM_MODE)
    return

  var destino = pedida
  let semExtensao = destino.len == 0 or dirExists(destino)
  if semExtensao:
    destino = (if destino.len > 0: destino else: pastaDownloads()) / ("WhatsApp_" & nomeBaseMidia(msgId))
  let pasta = parentDir(destino)
  let origem = arquivoLocalDaMidia(msgId)
  try:
    createDir(pasta)
    if origem.len > 0:
      if semExtensao: destino.add splitFile(origem).ext
      copyFile(origem, destino)
      announceSaved(destino)
      return
  except Exception:
    saveFailed(pasta)
    return
  let target = destino
  let tmp = target & ".part"
  notePartialSave(tmp, running = true)
  downloadMedia(e, msgId, tmp, tlFileDownload, true,
    proc (e: var Estado, ok: bool, chat, mime, fileName, error: string) {.closure, gcsafe.} =
      defer: notePartialSave(tmp, running = false)
      if not ok:
        enviarEvento(EV_ERRO, (if error.len > 0: error else: t("Não foi possível baixar esta mídia.",
                                                               "Couldn't download this media.",
                                                               "No se pudo descargar este archivo.")))
        return
      let final = if semExtensao: target & "." & extensaoParaSalvar(mime, fileName) else: target
      try:
        if fileExists(final): removeFile(final)
        moveFile(tmp, final)
        announceSaved(final)
      except Exception:
        try: removeFile(tmp)
        except Exception: discard
        saveFailed(pasta))

proc meuNome(e: var Estado): string =
  if meuNomeWpp.len == 0:
    let (okMe, dev) = neonizeGetMe()
    if okMe and dev.pushName.len > 0:
      meuNomeWpp = dev.pushName
  if meuNomeWpp.len > 0: meuNomeWpp else: "Eu"   # i18n-ok: name sent inside forwarded content

proc audioToSendAgain(msgId, proto: string, mine: bool): string =
  ## The local copy of an audio that would not arrive or play if its message was only copied. "" = forward it as it is.
  if campoBytes(proto, 8).len == 0: return
  let copy = arquivoLocalDaMidia(msgId)
  if copy.len > 0 and (isIncompleteAudio(proto) or (mine and needsConversion(copy))): copy else: ""

proc cmdEncaminhar(e: var Estado, payload: string) =
  let f = campos(payload, 3)
  if f.len < 3: return
  if offlineAgora(e): return
  let itens = f[1].split(SEP_REG)
  let eu = meuNome(e)
  var total, ok, falhas = 0
  for it in itens:
    if it.len > 1 and it[0] != 'h': inc total
  # Monta cada item uma vez só (a mesma mensagem vai para todos os destinos).
  let origem = normalizarJid(f[0])
  var msgsOrigem: seq[MsgInfo]
  var carregou = false
  var pacotes, sendAgain: seq[string]
  proc loadOrigin() =
    if carregou: return
    msgsOrigem = carregarCacheChat(origem)
    carregou = true
  for it in itens:
    if it.len < 2: continue
    let conteudo = it[1 .. ^1].replace("\x02", eu)
    if it[0] == 'm':
      let mp = carregarMidiaProto(conteudo)
      if mp.achou and mp.proto.len > 0:
        loadOrigin()
        let audio = audioToSendAgain(conteudo, mp.proto, msgsOrigem.anyIt(it.id == conteudo and it.euMesmo))
        if audio.len > 0: sendAgain.add audio
        else: pacotes.add codificarEncaminhada(mp.proto)
      else:
        loadOrigin()
        var texto = ""
        for m in msgsOrigem:
          if m.id == conteudo:
            if canForwardAsText(m.tipo, m.texto): texto = m.texto
            break
        if texto.len == 0:
          enviarEvento(EV_ERRO, t("Não foi possível encaminhar: a mensagem não está guardada neste computador.",
                                  "Couldn't forward: the message isn't stored on this computer.",
                                  "No se pudo reenviar: el mensaje no está guardado en este equipo."))
          return
        pacotes.add codificarTextoEncaminhado(texto)
    else:
      pacotes.add codificarMensagemTexto(conteudo)
  for d in f[2].split(','):
    if d.len == 0: continue
    let destNorm = normalizarJid(d)
    var deuErro = false
    for pacote in pacotes:
      let ret = sendToChat(e, destNorm, pacote)
      if ret.erro.len > 0 or ret.id.len == 0:
        escreverLog("ENCAMINHAR (" & d & "): " & ret.erro)
        deuErro = true
        break
      let em = decodificarE2EMessage(pacote)
      if isFileKind(em.kind) or em.kind == "contact":
        try: registrarMidiaProtos(@[RegMidiaProto(msgId: ret.id, chatId: destNorm, mime: em.mimetype, proto: pacote)])
        except Exception: discard
      let ts = normalizarTempoSeg(if ret.timestamp > 0: ret.timestamp else: getTime().toUnix())
      discard registrarEnviada(e, destNorm,
        pbMsgParaMsgInfo(e, destNorm, ret.id, "", true, ts, ACK_ENVIADA, "", em), "")
    if deuErro: inc falhas else: inc ok
    for audio in sendAgain:      # goes as a new file, which shows and speaks its own progress
      enfileirarSaida(e, CMD_ANEXO, destNorm & SEP_CAMPO & (if destNorm.endsWith("@g.us"): "1" else: "0") & SEP_CAMPO &
                                    audio & SEP_CAMPO & CATEGORY_AUDIO)
  total -= sendAgain.len
  if pacotes.len == 0: discard
  elif falhas > 0:
    enviarEvento(EV_ERRO, t("Falha ao enviar para ", "Failed to send to ", "Error al enviar a ") & $falhas &
                 t(" de ", " of ", " de ") & $(ok + falhas) & t(" destinatários.", " recipients.", " destinatarios."))
  else:
    enviarEvento(EV_ENVIADO, $total & (if total == 1: t(" mensagem enviada", " message sent", " mensaje enviado")
                                       else: t(" mensagens enviadas", " messages sent", " mensajes enviados")) &
                 t(" para ", " to ", " a ") & $ok &
                 (if ok == 1: t(" destinatário.", " recipient.", " destinatario.")
                  else: t(" destinatários.", " recipients.", " destinatarios.")))
  e.ultimoMsgs = 0
