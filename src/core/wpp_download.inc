# Downloads media.
# Part of wppapi.nim: included by it, does not compile alone. The order of the includes matters.

proc chatDeMsgId(msgId: string): string =
  let p = msgId.split('_')
  if p.len >= 3 and p[1].contains("@"): p[1] else: ""

proc inferirMimeMidia(dados, sugerido: string, tipoFallback: string = ""): string =
  let sug = sugerido.strip()
  if sug.len > 0 and sug.toLowerAscii() != "application/octet-stream":
    return sug
  if dados.len >= 4 and dados[0 .. 3] == "OggS": return "audio/ogg; codecs=opus"
  if dados.len >= 12 and dados[0 .. 3] == "RIFF" and dados[8 .. 11] == "WEBP": return "image/webp"
  if dados.len >= 4 and dados[0 .. 3] == "RIFF": return "audio/wav"
  if dados.len >= 3 and dados[0 .. 2] == "\xFF\xD8\xFF": return "image/jpeg"
  if dados.len >= 8 and dados[0 .. 3] == "\x89PNG": return "image/png"
  if dados.len >= 4 and dados[0 .. 3] == "GIF8": return "image/gif"
  if dados.len >= 4 and dados[0 .. 3] == "%PDF": return "application/pdf"
  if dados.len >= 12 and dados[4 .. 7] == "ftyp":
    return if tipoFallback in ["ptt", "audio"]: "audio/mp4" else: "video/mp4"
  if dados.len >= 3 and (dados[0 .. 2] == "ID3" or (ord(dados[0]) == 0xFF and (ord(dados[1]) and 0xE0) == 0xE0)):
    return "audio/mpeg"
  if dados.len >= 4 and dados[0 .. 3] == "PK\x03\x04":
    return if sug.len > 0: sug else: "application/zip"
  if sug.len > 0: return sug
  if tipoFallback in ["ptt", "audio"]: "audio/ogg; codecs=opus" else: "application/octet-stream"

const MIDIA_ESPERA_FALHA = 600.0   ## falha temporária: o segundo plano espera isto antes de tentar de novo

var midiaFalhaLogada {.threadvar.}: HashSet[string]

proc midiaSumiuDoServidor*(erro: string): bool =
  ## HTTP 403/404/410: a mídia expirou ou foi removida no servidor do WhatsApp. Só volta se o celular a reenviar.
  let l = erro.toLowerAscii()
  for k in ["status code 403", "status code 404", "status code 410", "403 forbidden", "404 not found", "410 gone"]:
    if k in l: return true

proc falhaMidiaDefinitiva(erro: string): bool =
  ## Erros que não mudam tentando de novo: expirada no servidor, sem URL na mensagem (nunca subiu ou veio
  ## do histórico sem caminho), chave inválida. Nesses casos o segundo plano desiste da mídia.
  let l = erro.toLowerAscii()
  if midiaSumiuDoServidor(erro): return true
  for k in ["expired", "decrypt", "no url present", "media key", "invalid media"]:
    if k in l: return true
  false

const PREFIXO_MIDIA_INDISPONIVEL = "midia_indisponivel:"  ## meta do banco: mídia 404/410, não tentar no automático

proc midiaExpirada(e: Estado, msgId: string): bool =
  ## Falha definitiva (404/410/expirada/chave inválida): marcada com tempo no futuro distante.
  e.midiaFalhou.hasKey(msgId) and e.midiaFalhou[msgId] > epochTime() + 1.0e8

proc midiaEmEspera(e: Estado, msgId: string): bool =
  e.midiaFalhou.hasKey(msgId) and epochTime() - e.midiaFalhou[msgId] < MIDIA_ESPERA_FALHA

proc cabecalhoArquivo(caminho: string): string =
  ## Os primeiros bytes do arquivo (para reconhecer o formato sem ler o resto).
  var f: File
  if not open(f, caminho, fmRead): return ""
  try:
    result = newString(16)
    result.setLen(readBuffer(f, addr result[0], 16))
  finally: close(f)

proc tamanhoMidiaBytes(msgId: string): int64 =
  ## Tamanho anunciado da mídia (fileLength do protobuf), ou 0 se não souber.
  let mp = carregarMidiaProto(msgId)
  if not mp.achou: return 0
  int64(decodificarE2EMessage(mp.proto).fileLength)

type MediaSource = typeof(carregarMidiaProto(""))

type DownloadDone = proc (e: var Estado, ok: bool, chat, mime, fileName, error: string) {.closure, gcsafe.}

proc canDownload(e: var Estado, msgId: string, pedidoUsuario: bool, mp: var MediaSource, erroOut: var string): bool =
  ## What is known without asking the server: media that expired, that failed a moment ago or without an address.
  if not pedidoUsuario and midiaExpirada(e, msgId):
    erroOut = t("Esta mídia não está mais disponível para download no WhatsApp.",
                "This media is no longer available to download from WhatsApp.",
                "Este archivo ya no está disponible para descargar en WhatsApp.")
    return false
  if not pedidoUsuario and midiaEmEspera(e, msgId):
    erroOut = t("Não foi possível baixar esta mídia agora. Tente de novo em instantes.",
                "Couldn't download this media right now. Try again in a moment.",
                "No se pudo descargar este archivo ahora. Inténtalo de nuevo en unos instantes.")
    return false
  let indisponivel = try: metaLer(PREFIXO_MIDIA_INDISPONIVEL & msgId) == "1" except Exception: false
  if not pedidoUsuario and indisponivel:
    # 404/410 numa sessão anterior: o download automático não tenta mais (o pedido do usuário ainda tenta).
    e.midiaFalhou[msgId] = epochTime() + 1.0e9
    erroOut = t("Esta mídia não está mais disponível para download no WhatsApp.",
                "This media is no longer available to download from WhatsApp.",
                "Este archivo ya no está disponible para descargar en WhatsApp.")
    return false

  mp = carregarMidiaProto(msgId)
  if not mp.achou:
    e.midiaFalhou[msgId] = epochTime()
    erroOut = t("Esta mídia ainda não foi sincronizada do celular ou não está disponível.",
                "This media hasn't been synced from the phone yet or isn't available.",
                "Este archivo aún no se ha sincronizado desde el teléfono o no está disponible.")
    return false

  if not midiaTemEndereco(mp.proto):
    # Sem url nem directPath: a DLL só diria "no url present". Desiste de vez, sem ir à rede nem ao log.
    e.midiaFalhou[msgId] = epochTime() + 1.0e9
    erroOut = t("Esta mídia não pode ser baixada: o WhatsApp não enviou o endereço dela. Peça para reenviarem.",
                "This media can't be downloaded: WhatsApp didn't send its address. Ask them to send it again.",
                "Este archivo no se puede descargar: WhatsApp no envió su dirección. Pide que lo reenvíen.")
    return false

  if e.modo != mConectado:
    erroOut = t("Sem conexão com o WhatsApp para baixar esta mídia.", "No connection to WhatsApp to download this media.",
                "Sin conexión con WhatsApp para descargar este archivo.")
    return false
  if not neonizeTransfPorArquivo():
    erroOut = t("Esta versão do Neonize não baixa arquivos. Atualize a DLL da pasta bin.",
                "This version of Neonize can't download files. Update the DLL in the bin folder.",
                "Esta versión de Neonize no descarga archivos. Actualiza la DLL de la carpeta bin.")
    return false

  true

proc downloadFailed(e: var Estado, msgId, tmp, error: string): string =
  ## Sorts the failure out, for the next tries, and returns the text for the person ("" = the file is fine).
  var erro = error
  if erro.len == 0 and (not fileExists(tmp) or getFileSize(tmp) == 0):
    erro = "arquivo vazio"   # i18n-ok: internal error, only goes to the log
  if erro.len == 0: return ""
  try:
    if fileExists(tmp): removeFile(tmp)
  except Exception: discard
  if erroCancelado(erro): return t("Download cancelado.", "Download canceled.", "Descarga cancelada.")
  e.midiaFalhou[msgId] = if falhaMidiaDefinitiva(erro): epochTime() + 1.0e9 else: epochTime()
  if midiaSumiuDoServidor(erro):
    try: metaGravar(PREFIXO_MIDIA_INDISPONIVEL & msgId, "1")   # vale também depois de reabrir o app
    except Exception: discard
  if msgId notin midiaFalhaLogada:   # uma linha por mídia: o segundo plano tenta de novo sem encher o log
    midiaFalhaLogada.incl msgId
    try: escreverLog("DownloadMidia (" & msgId & "): " & erro)
    except Exception: discard
  if midiaExpirada(e, msgId): t("Esta mídia não está mais disponível para download no WhatsApp.",
                                "This media is no longer available to download from WhatsApp.",
                                "Este archivo ya no está disponible para descargar en WhatsApp.")
  else: t("Não foi possível baixar esta mídia agora. Verifique a conexão e tente de novo.",
          "Couldn't download this media right now. Check your connection and try again.",
          "No se pudo descargar este archivo ahora. Comprueba tu conexión e inténtalo de nuevo.")

proc placeOfMessage(e: Estado, chat, msgId: string): MessagePlace =
  ## What the phone needs to find the media and send it again.
  try:
    for found in messagesWhere("id = ?", msgId, 1):
      let m = found.msg
      let sender = if m.euMesmo: "" elif ehGrupo(chat): m.remJid else: chat
      if not m.euMesmo and sender.len == 0: return
      return MessagePlace(chat: wireJid(chat), sender: (if sender.len > 0: wireJid(sender) else: ""), msgId: msgId,
                          fromMe: m.euMesmo)
  except Exception: registrarExcecao("Could not find the message of a media")

proc downloadMedia(e: var Estado, msgId, tmp: string, lane: TransferLane, userRequest: bool, done: DownloadDone) =
  ## Downloads and decrypts straight into `tmp`, outside this thread. userRequest: the person opened, saved or played
  ## it, so it tries again even after a recent failure and shows the progress on the message.
  var mp: MediaSource
  var error = ""
  if not canDownload(e, msgId, userRequest, mp, error):
    done(e, false, "", "", "", error)
    return
  let media = decodificarE2EMessage(mp.proto)
  let chat = mp.chatId
  let mime = if mp.mime.len > 0: mp.mime else: media.mimetype
  let kind = media.kind
  let fileName = media.filename.strip()
  let job = TransferJob(lane: lane, path: tmp, proto: mp.proto, total: int64(media.fileLength),
                        target: (if userRequest: msgId else: ""),
                        place: (if userRequest: placeOfMessage(e, chat, msgId) else: MessagePlace()))
  startTransfer(job, proc (e: var Estado, r: TransferResult) {.closure, gcsafe.} =
    var failure = downloadFailed(e, msgId, tmp, r.error)
    var realMime = mime
    if failure.len == 0:
      try: realMime = inferirMimeMidia(cabecalhoArquivo(tmp), mime, kind)
      except Exception as ex: failure = downloadFailed(e, msgId, tmp, ex.msg)
    if failure.len > 0: done(e, false, chat, "", "", failure)
    else: done(e, true, chat, realMime, fileName, ""))

proc categoriaDoMime(mime: string): CategoriaMidia =
  let m = mime.toLowerAscii()
  if m.startsWith("audio/"): cmAudio
  elif m.startsWith("image/"): cmImagem
  elif m.startsWith("video/"): cmVideo
  else: cmDocumento

proc downloadedKind(msgId, mime: string): CategoriaMidia =
  ## Voice messages and audio files have the same MIME: the message tells which one it is.
  result = categoriaDoMime(mime)
  if result == cmAudio:
    let source = carregarMidiaProto(msgId)
    if source.achou and decodificarE2EMessage(source.proto).kind in ["ptt", "audio_sticker"]: result = cmVoz

proc showAudioLength(e: var Estado, msgId: string) =
  ## After the download, for a message that came without its length.
  for found in messagesWhere("id = ?", msgId, 1):
    var one = found.msg
    if not fillAudioLength(one): return
    let before = carregarCacheChat(found.chatId)
    var after = before
    for m in after.mitems:
      if m.id == msgId: m.duracao = one.duracao
    gravarEAvisar(e, found.chatId, before, after)

proc keepDownloaded(e: var Estado, msgId, tmp, chat, mime, fileName: string, error: var string): string =
  ## Puts the file in the media folder and in the database. Returns the relative path ("" = it failed).
  let cat = downloadedKind(msgId, mime)
  let arquivo = nomeArquivoSeguro(msgId) & extensionOfMedia(mime, fileName)
  let destino = pastaCategoria(cat) / arquivo
  try:
    if fileExists(destino): removeFile(destino)
    moveFile(tmp, destino)
  except Exception:
    try: removeFile(tmp)
    except Exception: discard
    error = t("Não foi possível guardar a mídia no computador.", "Couldn't save the media on this computer.", "No se pudo guardar el archivo en el equipo.")
    return ""
  result = nomePasta(cat) & "/" & arquivo
  let chatReg = if chat.len > 0: chat elif e.chatId.len > 0: e.chatId else: chatDeMsgId(msgId)
  var tam = 0'i64
  try: tam = getFileSize(destino)
  except Exception: discard
  registrarMidias(@[RegMidia(msgId: msgId, chatId: chatReg, categoria: nomePasta(cat), caminho: result, bytes: tam)])
  if cat in {cmAudio, cmVoz}:
    try: showAudioLength(e, msgId)
    except Exception: registrarExcecao("Could not show the length of an audio")

proc partialPath(msgId: string): string = pastaMidia() / nomeArquivoSeguro(msgId) & ".part"

proc downloadToCache(e: var Estado, msgId: string, lane: TransferLane, userRequest: bool, done: MediaDone) {.gcsafe.}

proc downloadToCache(e: var Estado, msgId: string, lane: TransferLane, userRequest: bool, done: MediaDone) =
  ## Downloads to the media folder of the app. A second request for the same message waits for the first one.
  if mediaWaiting.hasKey(msgId):
    mediaWaiting[msgId].add done
    return
  mediaWaiting[msgId] = @[done]
  let tmp = partialPath(msgId)
  let finish: DownloadDone =
    proc (e: var Estado, ok: bool, chat, mime, fileName, error: string) {.closure, gcsafe.} =
      var waiting: seq[MediaDone]
      discard mediaWaiting.pop(msgId, waiting)
      let stopped = msgId in stoppedDownloads
      stoppedDownloads.excl msgId
      var failure = error
      var path = ""
      if ok:
        try: path = keepDownloaded(e, msgId, tmp, chat, mime, fileName, failure)
        except Exception:
          registrarExcecao("Download: failure when keeping the file")
          failure = t("Não foi possível guardar a mídia no computador.", "Couldn't save the media on this computer.", "No se pudo guardar el archivo en el equipo.")
      for i, next in waiting:
        if stopped and path.len == 0 and i > 0:
          # The automatic one (the first) was stopped, but meanwhile the person asked for it.
          downloadToCache(e, msgId, (if lane == tlAutoDownload: tlFileDownload else: lane), true, next)
          continue
        try: next(e, path, mime, failure)
        except Exception: registrarExcecao("Download: failure after it finished")
  try: downloadMedia(e, msgId, tmp, lane, userRequest, finish)
  except Exception:
    registrarExcecao("Download: could not start")
    finish(e, false, "", "", "", t("Não foi possível baixar esta mídia agora. Tente de novo em instantes.",
                                   "Couldn't download this media right now. Try again in a moment.",
                                   "No se pudo descargar este archivo ahora. Inténtalo de nuevo en unos instantes."))

proc audioDownloaded(msgId: string, onlyCache: bool, path, mime, error: string) =
  ## onlyCache: nobody asked to listen to it now, so a failure is not spoken.
  ## Without a path it failed, and the reason goes in the place of the type.
  if path.len == 0:
    enviarEvento(EV_AUDIO_PRONTO, msgId & SEP_CAMPO & (if onlyCache: "1" else: "0") & SEP_CAMPO &
                 (if onlyCache: "" else: limpar(error)) & SEP_CAMPO & "")
    return
  enviarEvento(EV_AUDIO_PRONTO, msgId & SEP_CAMPO & (if onlyCache: "1" else: "0") & SEP_CAMPO &
               mime & SEP_CAMPO & caminhoAbsoluto(path))

proc cmdBaixarAudio(e: var Estado, payload: string, apenasCache: bool) =
  let msgId = payload.strip()
  if msgId.len == 0: return

  let relExist = caminhoMidia(msgId)
  if relExist.len > 0:
    let absExist = caminhoAbsoluto(relExist)
    if fileExists(absExist) and getFileSize(absExist) > 64:
      enviarEvento(EV_AUDIO_PRONTO, msgId & SEP_CAMPO & (if apenasCache: "1" else: "0") &
                   SEP_CAMPO & "audio/ogg" & SEP_CAMPO & absExist)
      return

  downloadToCache(e, msgId, tlAudioDownload, not apenasCache,
    proc (e: var Estado, path, mime, error: string) {.closure, gcsafe.} =
      audioDownloaded(msgId, apenasCache, path, mime, error))

proc cmdMinhaPresenca(e: var Estado, payload: string) =
  ## O que os outros veem no topo da conversa: digitando, gravando áudio ou nada.
  let f = campos(payload, 2)
  if f.len < 2 or f[0].len == 0 or e.modo != mConectado: return
  let (estado, midia) = case f[1]
    of "1": (0, 0)
    of "2": (0, 1)
    else: (1, 0)
  let erro = neonizeChatPresence(resolverDestinoEnvio(e, normalizarJid(f[0])), estado, midia)
  if erro.len > 0: escreverLog("PRESENCA: " & erro)
