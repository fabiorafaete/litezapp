# LiteZapp — Envio de texto, anexo e áudio; download de áudio.
# Parte do wppapi.nim: é incluído por ele (include) e não compila sozinho. A ordem dos includes importa.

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

proc registrarEnviada(e: var Estado, chatNorm: string, novaMsg: MsgInfo, msgOk: string): ResEnvio {.gcsafe.}

proc enviarMensagemNeonize(e: var Estado, chatId: string, grupo: bool, msg: string,
                           quotedId: string, mencoes: seq[string],
                           msgFalha, msgOk: string, origemChat: string = ""): ResEnvio =
  if not goRodando or not neonizeConectado():
    return reOffline
  let chatNorm = normalizarJid(chatId)
  let destJid = resolverDestinoEnvio(e, chatNorm)
  # Citada: uma leitura só da conversa (antes eram duas). Autor = eu, quem enviou no grupo ou o contato.
  var quotedTexto, quotedParticipant, quotedRaw, citAutor, citTipo = ""
  var citEu = false
  if quotedId.len > 0:
    citTipo = "chat"
    # Responder em particular: a citada está no grupo de origem, não nesta conversa.
    let chatCitada = if origemChat.len > 0: normalizarJid(origemChat) else: chatNorm
    let citadaEmGrupo = grupo or ehGrupo(chatCitada)
    for m in carregarCacheChat(chatCitada):
      if m.id != quotedId: continue
      quotedTexto = m.texto
      citEu = m.euMesmo
      citAutor = if m.euMesmo: "Você" else: m.remetente   # i18n-ok: stored in MsgInfo
      if m.tipo.len > 0: citTipo = m.tipo
      quotedParticipant =
        if m.euMesmo: (if e.meuUser.len > 0: e.meuUser & "@c.us" else: "")
        elif citadaEmGrupo:
          (let r = e.msgRemetentes.getOrDefault(quotedId, ""); if r.len > 0: r else: m.remJid)
        else: chatNorm
      if not citEu:
        # Nome pelo jid de quem foi citado (salvo > telefone real), não pelo nome gravado, que em mensagem
        # antiga pode ser o número mascarado ("+55∙∙∙∙∙∙∙∙92") ou só o nome público.
        let pelojid = if quotedParticipant.len > 0: resolverNomeContatoMsg(e, quotedParticipant, "") else: ""
        citAutor = if pelojid.len > 0 and pelojid != NOME_LID_DESCONHECIDO and "número oculto" notin pelojid:   # i18n-ok: compared with stored name
                     pelojid
                   else: nomeDoOculto(chatCitada, m.remetente)
      break
    # Mídia citada vai como a original (prévia, legenda, duração), como no celular.
    try:
      let mp = carregarMidiaProto(quotedId)
      if mp.achou and mp.proto.len > 0: quotedRaw = mensagemParaCitacao(mp.proto)
    except CatchableError: discard

  let ret = neonizeSendMessage(destJid, msg, quotedId, quotedTexto, quotedParticipant, mencoes, quotedRaw,
                               (if origemChat.len > 0: normalizarJid(origemChat) else: ""))
  if ret.erro.len > 0 or ret.id.len == 0:
    if not goRodando or not neonizeConectado():
      return reOffline
    let detalhe = if ret.erro.len > 0: msgFalha & " " & ret.erro else: msgFalha
    try: escreverLog("Envio para " & destJid & " falhou: " & ret.erro)   # sem o texto da mensagem
    except Exception: discard
    enviarEvento(EV_ERRO, detalhe)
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
    citAutor: citAutor,
    citTexto: quotedTexto,
    citTipo: citTipo,
    citEu: citEu,
    citJid: (if citEu: "" else: normalizarJid(quotedParticipant)),
    citId: quotedId
  )
  return registrarEnviada(e, chatNorm, novaMsg, msgOk)

proc registrarEnviada(e: var Estado, chatNorm: string, novaMsg: MsgInfo, msgOk: string): ResEnvio =
  ## Mensagem que EU acabei de enviar: entra na conversa, na lista de conversas e avisa a tela.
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
  reEnviada

proc cmdEnviar(e: var Estado, payload: string): ResEnvio =
  let f = payload.split(SEP_CAMPO)
  if f.len < 3: return reFalhou
  let chatId = f[0]
  let grupo = f[1] == "1"
  let msg = f[2]
  let mencoes = if f.len >= 4: parsearJidsCsv(f[3]) else: @[]
  enviarMensagemNeonize(e, chatId, grupo, msg, "", mencoes,
                          t("Falha ao enviar mensagem.", "Failed to send message.", "Error al enviar el mensaje."),
                          t("Mensagem enviada.", "Message sent.", "Mensaje enviado."))

proc guardarCopiaEnviada(chatId, msgId, arq, cat: string) =
  ## Mídia que EU enviei: o servidor costuma não conseguir baixá-la de volta ("Salvar mídia" falhava).
  ## Guarda uma cópia local ligada ao id da mensagem, como as mídias recebidas, e o Salvar passa a
  ## usar o arquivo daqui sem falar com o servidor.
  if msgId.len == 0: return
  let c = case cat
    of CATEGORY_IMAGE: cmImagem
    of CATEGORY_VIDEO: cmVideo
    of CATEGORY_AUDIO: cmVoz
    else: cmDocumento
  try:
    let nome = nomeArquivoSeguro(msgId) & splitFile(arq).ext
    let destino = pastaCategoria(c) / nome
    copyFile(arq, destino)
    registrarMidias(@[RegMidia(msgId: msgId, chatId: chatId, categoria: nomePasta(c),
                               caminho: nomePasta(c) & "/" & nome, bytes: getFileSize(destino))])
  except Exception: discard

const LIMITE_COPIA_LOCAL = 64'i64 * 1024 * 1024   ## acima disso não duplica o arquivo enviado na pasta de mídia

proc erroCancelado(erro: string): bool = "context canceled" in erro

proc cmdAnexo(e: var Estado, payload: string): ResEnvio =
  ## Envio pela DLL: o arquivo é cifrado e enviado aos pedaços a partir do disco (até 2 GB), com progresso
  ## na linha da mensagem. Foto acima de 16 MB e vídeo/áudio acima de 100 MB vão como documento.
  let f = campos(payload, 5)
  if f.len < 3: return reFalhou
  let arq = f[2]
  let nome = extractFilename(arq)
  let cat = if f.len >= 4 and f[3].len > 0: f[3] else: categoryOf(arq)
  let legenda = if f.len >= 5 and cat != CATEGORY_AUDIO: f[4] else: ""
  var tam = 0'i64
  try: tam = getFileSize(arq)
  except Exception:
    enviarEvento(EV_ERRO, t("Erro ao ler o arquivo ", "Error reading the file ", "Error al leer el archivo ") & nome & ".")
    return reFalhou
  if tam <= 0 or tam > MAX_DOCUMENT_BYTES:
    enviarEvento(EV_ERRO, nome & (if tam <= 0: t(" está vazio.", " is empty.", " está vacío.")
                                else: t(" excede o limite de 2 gigabytes do WhatsApp.", " exceeds WhatsApp's 2 GB limit.",
                                        " supera el límite de 2 gigabytes de WhatsApp.")))
    return reFalhou
  if not neonizeTransfPorArquivo():
    enviarEvento(EV_ERRO, t("Esta versão do Neonize não envia arquivos. Atualize a DLL da pasta bin.",
                            "This version of Neonize can't send files. Update the DLL in the bin folder.",
                            "Esta versión de Neonize no envía archivos. Actualiza la DLL de la carpeta bin."))
    return reFalhou
  if not goRodando or not neonizeConectado(): return reOffline

  let tipo = uploadKind(cat, tam)
  let mime = if tipo == 3 and cat == CATEGORY_DOCUMENT: mimeForSending(arq, CATEGORY_DOCUMENT) else: mimeForSending(arq, cat)
  enviarEvento(EV_PROGRESSO, t("Enviando ", "Sending ", "Enviando ") & nome & ", " & formatFileSize(tam) &
               (if tipo == 3 and cat != CATEGORY_DOCUMENT: t(", como documento.", ", as a document.", ", como documento.") else: "."))
  let alvo = if e.saidas.len > 0: e.saidas[0].chave else: ""
  let tag = upIniciarTransferencia(false, alvo, tam)
  var up: PbUploadRet
  try: up = neonizeUploadArquivo(arq, tipo, tag)
  finally: upEncerrarTransferencia()
  if up.erro.len > 0:
    if erroCancelado(up.erro):
      enviarEvento(EV_ACAO_OK, t("Envio de " & nome & " cancelado.", "Sending " & nome & " was canceled.", "Envío de " & nome & " cancelado."))
      return reFalhou
    if not goRodando or not neonizeConectado() or not temInternet(): return reOffline
    escreverLog("ANEXO: upload falhou (" & nome & "): " & up.erro)
    enviarEvento(EV_ERRO, t("Falha ao enviar ", "Failed to send ", "Error al enviar ") & nome & ".")
    return reFalhou

  let chatNorm = normalizarJid(f[0])
  let msgBytes = codificarMensagemMidia(up, tipo, mime, nome, legenda, getTime().toUnix())
  let ret = neonizeSendRawMessage(resolverDestinoEnvio(e, chatNorm), msgBytes)
  if ret.erro.len > 0 or ret.id.len == 0:
    if not goRodando or not neonizeConectado(): return reOffline
    escreverLog("ANEXO: envio falhou (" & nome & "): " & ret.erro)
    enviarEvento(EV_ERRO, t("Falha ao enviar ", "Failed to send ", "Error al enviar ") & nome & ".")
    return reFalhou
  if tam <= LIMITE_COPIA_LOCAL:
    guardarCopiaEnviada(chatNorm, ret.id, arq, (if tipo == 3: CATEGORY_DOCUMENT else: cat))
  try:
    registrarMidiaProtos(@[RegMidiaProto(msgId: ret.id, chatId: chatNorm, mime: mime, proto: msgBytes)])
  except Exception: discard
  let ts = normalizarTempoSeg(if ret.timestamp > 0: ret.timestamp else: getTime().toUnix())
  let mi = pbMsgParaMsgInfo(e, chatNorm, ret.id, "", true, ts, ACK_ENVIADA, "", decodificarE2EMessage(msgBytes))
  registrarEnviada(e, chatNorm, mi, nome & t(" enviado.", " sent.", " enviado."))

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

proc enviarVozNeonize(e: var Estado, chatId, arq: string): ResEnvio =
  if not goRodando or not neonizeConectado(): return reOffline
  var dados: string
  try: dados = readFile(arq)
  except Exception:
    enviarEvento(EV_ERRO, t("Erro ao ler o áudio gravado.", "Error reading the recorded audio.", "Error al leer el audio grabado."))
    return reFalhou
  if not ehOggOpus(dados):
    enviarEvento(EV_ERRO, t("O áudio gravado não está no formato ogg Opus.", "The recorded audio isn't in ogg Opus format.", "El audio grabado no está en formato ogg Opus."))
    return reFalhou
  var segundos = 0
  var onda = ""
  metadadosVoz(dados, segundos, onda)
  let up = neonizeUpload(dados, NEONIZE_MIDIA_AUDIO)
  if up.erro.len > 0:
    if not goRodando or not neonizeConectado() or not temInternet(): return reOffline
    escreverLog("VOZ: upload falhou: " & up.erro)
    enviarEvento(EV_ERRO, t("Falha ao enviar mensagem de voz. ", "Failed to send voice message. ", "Error al enviar el mensaje de voz. ") & up.erro)
    return reFalhou
  let chatNorm = normalizarJid(chatId)
  let msgBytes = codificarMensagemVoz(up, segundos, onda, getTime().toUnix())
  let ret = neonizeSendRawMessage(resolverDestinoEnvio(e, chatNorm), msgBytes)
  if ret.erro.len > 0 or ret.id.len == 0:
    if not goRodando or not neonizeConectado(): return reOffline
    escreverLog("VOZ: envio falhou: " & ret.erro)
    enviarEvento(EV_ERRO, t("Falha ao enviar mensagem de voz. ", "Failed to send voice message. ", "Error al enviar el mensaje de voz. ") & ret.erro)
    return reFalhou
  # Cópia local (tocar sem baixar) e a mensagem com as chaves (baixar de novo se a cópia sumir).
  guardarCopiaEnviada(chatNorm, ret.id, arq, CATEGORY_AUDIO)
  try:
    registrarMidiaProtos(@[RegMidiaProto(msgId: ret.id, chatId: chatNorm,
                                         mime: "audio/ogg; codecs=opus", proto: msgBytes)])
  except Exception: discard
  let ts = normalizarTempoSeg(if ret.timestamp > 0: ret.timestamp else: getTime().toUnix())
  let mi = pbMsgParaMsgInfo(e, chatNorm, ret.id, "", true, ts, ACK_ENVIADA, "", decodificarE2EMessage(msgBytes))
  registrarEnviada(e, chatNorm, mi, t("Mensagem de voz enviada.", "Voice message sent.", "Mensaje de voz enviado."))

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
  let ret = neonizeSendRawMessage(resolverDestinoEnvio(e, chatNorm), msgBytes)
  if ret.erro.len > 0 or ret.id.len == 0:
    escreverLog("CONTATO: envio falhou: " & ret.erro)
    enviarEvento(EV_ERRO, t("Não foi possível enviar o contato. ", "Couldn't send the contact. ", "No se pudo enviar el contacto. ") & ret.erro)
    return
  try: registrarMidiaProtos(@[RegMidiaProto(msgId: ret.id, chatId: chatNorm, proto: msgBytes)])
  except Exception: discard
  let ts = normalizarTempoSeg(if ret.timestamp > 0: ret.timestamp else: getTime().toUnix())
  let mi = pbMsgParaMsgInfo(e, chatNorm, ret.id, "", true, ts, ACK_ENVIADA, "", decodificarE2EMessage(msgBytes))
  discard registrarEnviada(e, chatNorm, mi,
    if lista.len == 1: t("Contato enviado.", "Contact sent.", "Contacto enviado.")
    else: $lista.len & t(" contatos enviados.", " contacts sent.", " contactos enviados."))

proc cmdEnviarAudio(e: var Estado, payload: string): ResEnvio =
  let f = campos(payload, 3)
  if f.len < 3: return reFalhou
  let arq = f[2]
  result = enviarVozNeonize(e, f[0], arq)
  # offline ou falha dura: o arquivo fica para a nova tentativa da fila (automática ou reenvio manual).
  if result == reEnviada:
    try: removeFile(arq)
    except Exception: discard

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

proc falhaMidiaDefinitiva(erro: string): bool =
  ## Erros que não mudam tentando de novo: expirada no servidor, sem URL na mensagem (nunca subiu ou veio
  ## do histórico sem caminho), chave inválida. Nesses casos o segundo plano desiste da mídia.
  let l = erro.toLowerAscii()
  for k in ["404", "410", "expired", "decrypt", "no url present", "media key", "invalid media"]:
    if k in l: return true
  false

proc midiaSumiuDoServidor*(erro: string): bool =
  ## HTTP 404/410: a mídia expirou ou foi removida no servidor do WhatsApp; nunca volta.
  let l = erro.toLowerAscii()
  "status code 404" in l or "status code 410" in l or "404 not found" in l or "410 gone" in l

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

proc baixarMidiaPara(e: var Estado, msgId, tmp: string,
                     chatOut, mimeOut, nomeArqOut, erroOut: var string,
                     pedidoUsuario = false): bool =
  ## Baixa e decifra a mídia direto em `tmp`, aos pedaços (nada inteiro na memória). pedidoUsuario: a pessoa
  ## abriu/salvou/deu play: tenta de novo mesmo após falha temporária recente e mostra o progresso na mensagem.
  chatOut = ""
  mimeOut = ""
  nomeArqOut = ""
  erroOut = ""
  if midiaExpirada(e, msgId):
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

  let mp = carregarMidiaProto(msgId)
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

  chatOut = mp.chatId
  let emMeta = decodificarE2EMessage(mp.proto)
  nomeArqOut = emMeta.filename.strip()
  let mimeSug = if mp.mime.len > 0: mp.mime else: emMeta.mimetype

  if e.modo != mConectado:
    erroOut = t("Sem conexão com o WhatsApp para baixar esta mídia.", "No connection to WhatsApp to download this media.",
                "Sin conexión con WhatsApp para descargar este archivo.")
    return false
  if not neonizeTransfPorArquivo():
    erroOut = t("Esta versão do Neonize não baixa arquivos. Atualize a DLL da pasta bin.",
                "This version of Neonize can't download files. Update the DLL in the bin folder.",
                "Esta versión de Neonize no descarga archivos. Actualiza la DLL de la carpeta bin.")
    return false

  let tag = if pedidoUsuario: upIniciarTransferencia(true, msgId, int64(emMeta.fileLength))
            else: ""
  var erro = ""
  try: erro = neonizeBaixarParaArquivo(mp.proto, tmp, tag)
  finally:
    if pedidoUsuario: upEncerrarTransferencia()
  if erro.len == 0 and (not fileExists(tmp) or getFileSize(tmp) == 0):
    erro = "arquivo vazio"   # i18n-ok: internal error, only goes to the log
  if erro.len > 0:
    try:
      if fileExists(tmp): removeFile(tmp)
    except Exception: discard
    if erroCancelado(erro):
      erroOut = t("Download cancelado.", "Download canceled.", "Descarga cancelada.")
      return false
    e.midiaFalhou[msgId] = if falhaMidiaDefinitiva(erro): epochTime() + 1.0e9 else: epochTime()
    if midiaSumiuDoServidor(erro):
      try: metaGravar(PREFIXO_MIDIA_INDISPONIVEL & msgId, "1")   # vale também depois de reabrir o app
      except Exception: discard
    if msgId notin midiaFalhaLogada:   # uma linha por mídia: o segundo plano tenta de novo sem encher o log
      midiaFalhaLogada.incl msgId
      try: escreverLog("DownloadMidia (" & msgId & "): " & erro)
      except Exception: discard
    erroOut = if midiaExpirada(e, msgId): t("Esta mídia não está mais disponível para download no WhatsApp.",
                "This media is no longer available to download from WhatsApp.",
                "Este archivo ya no está disponible para descargar en WhatsApp.")
              else: t("Não foi possível baixar esta mídia agora. Verifique a conexão e tente de novo.",
                      "Couldn't download this media right now. Check your connection and try again.",
                      "No se pudo descargar este archivo ahora. Comprueba tu conexión e inténtalo de nuevo.")
    return false

  mimeOut = inferirMimeMidia(cabecalhoArquivo(tmp), mimeSug, emMeta.kind)
  true

proc categoriaDoMime(mime: string): CategoriaMidia =
  let m = mime.toLowerAscii()
  if m.startsWith("audio/"): cmVoz
  elif m.startsWith("image/"): cmImagem
  elif m.startsWith("video/"): cmVideo
  else: cmDocumento

proc baixarMidiaParaCache(e: var Estado, msgId: string,
                          chatOut, mimeOut, nomeArqOut, erroOut: var string,
                          pedidoUsuario = false): string =
  ## Baixa para a pasta de mídia do app e registra no banco. Devolve o caminho RELATIVO ("" se falhou).
  let base = nomeArquivoSeguro(msgId)
  let tmp = pastaMidia() / base & ".part"
  if not baixarMidiaPara(e, msgId, tmp, chatOut, mimeOut, nomeArqOut, erroOut, pedidoUsuario): return ""
  let cat = categoriaDoMime(mimeOut)
  let arquivo = base & extensaoDeMime(mimeOut)
  let destino = pastaCategoria(cat) / arquivo
  try:
    if fileExists(destino): removeFile(destino)
    moveFile(tmp, destino)
  except Exception:
    try: removeFile(tmp)
    except Exception: discard
    erroOut = t("Não foi possível guardar a mídia no computador.", "Couldn't save the media on this computer.", "No se pudo guardar el archivo en el equipo.")
    return ""
  result = nomePasta(cat) & "/" & arquivo
  let chatReg = if chatOut.len > 0: chatOut elif e.chatId.len > 0: e.chatId else: chatDeMsgId(msgId)
  var tam = 0'i64
  try: tam = getFileSize(destino)
  except Exception: discard
  registrarMidias(@[RegMidia(msgId: msgId, chatId: chatReg, categoria: nomePasta(cat), caminho: result, bytes: tam)])

proc emitirAudioIndisponivel(msgId: string, apenasCache: bool, msgErro: string) =
  if not apenasCache: enviarEvento(EV_ERRO, msgErro)
  else: enviarEvento(EV_AUDIO_PRONTO, msgId & SEP_CAMPO & "1" & SEP_CAMPO & "" & SEP_CAMPO & "")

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

  var chatOut, mime, nomeArq, erro = ""
  let rel = baixarMidiaParaCache(e, msgId, chatOut, mime, nomeArq, erro, pedidoUsuario = not apenasCache)
  if rel.len == 0:
    emitirAudioIndisponivel(msgId, apenasCache, erro)
    return
  enviarEvento(EV_AUDIO_PRONTO, msgId & SEP_CAMPO & (if apenasCache: "1" else: "0") & SEP_CAMPO &
               mime & SEP_CAMPO & caminhoAbsoluto(rel))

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
