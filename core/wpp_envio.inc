# LiteZapp — Envio de texto, anexo e áudio; download de áudio.
# Parte do wppapi.nim: é incluído por ele (include) e não compila sozinho. A ordem dos includes importa.

proc campos(s: string, n: int): seq[string] = s.split(SEP_CAMPO, n - 1)

proc corpoEnvio(base: JsonNode, phone: string, grupo, lid: bool): string =
  var o = copy(base)
  o["phone"] = %phone
  o["isGroup"] = %grupo
  if lid: o["isLid"] = %true
  $o

proc resumoEnvio(base: JsonNode, phone: string, grupo, lid: bool): string =
  ## Parametros enviados, sem o conteudo (textos e base64 entram so com o tamanho).
  var partes = @["phone=" & phone, "isGroup=" & $grupo, "isLid=" & $lid]
  for k, v in base:
    if v.kind == JString: partes.add(k & "=<" & $v.getStr().len & " chars>")
    else: partes.add(k & "=" & $v)
  partes.join(" ")

proc enviarParaChat(e: var Estado, rota: string, base: JsonNode, chatId: string, grupo: bool,
                    timeoutMs: int, maxVariantes: int = 2): Resp =
  result = api(e, HttpPost, rota, corpoEnvio(base, chatId, grupo, false), timeoutMs)
  if not falhou(result): return
  escreverLog("ENVIO: " & rota & " [" & resumoEnvio(base, chatId, grupo, false) & "] -> " & (if result.recebeu: $result.codigo & " " & result.corpo[0 ..< min(500, result.corpo.len)] else: result.erro))
  if grupo or not result.recebeu or result.codigo in [401, 403, 413] or maxVariantes <= 0: return

  var alternativas: seq[(string, bool)]
  if chatId.endsWith("@lid"):
    alternativas.add((chatId, true))
    let real = resolverFoneDeLid(e, chatId)
    if real.len > 0:
      alternativas.add((real, false))
      let dig = parteUsuario(real)
      if dig != real and dig.len > 0: alternativas.add((dig, false))
  elif chatId.endsWith("@c.us") or chatId.endsWith("@s.whatsapp.net"):
    let dig = parteUsuario(chatId)
    if dig.len > 0 and dig.allCharsInSet(Digits): alternativas.add((dig, false))

  var feitas = 0
  for (phone, lid) in alternativas:
    if feitas >= maxVariantes: break
    inc feitas
    let r = api(e, HttpPost, rota, corpoEnvio(base, phone, grupo, lid), timeoutMs)
    if not falhou(r):
      escreverLog("ENVIO: " & rota & " ok com destino alternativo (lid=" & $lid & ")")
      return r
    escreverLog("ENVIO: " & rota & " alternativo [" & resumoEnvio(base, phone, grupo, lid) & "] -> " & (if r.recebeu: $r.codigo & " " & r.corpo[0 ..< min(500, r.corpo.len)] else: r.erro))

proc resultadoEnvio(e: var Estado, r: Resp, falha, ok: string): ResEnvio =
  if not falhou(r):
    enviarEvento(EV_ENVIADO, ok)
    e.ultimoMsgs = 0
    return reEnviada
  if not r.recebeu:
    if not temInternet() or not servidorNoAr(e, 1, 800): return reOffline
    return reSemResposta
  enviarEvento(EV_ERRO, erroFalado(r, falha))
  reFalhou

proc respDeGrupo(r: RespGrupo): Resp =
  Resp(recebeu: r.recebeu, codigo: r.codigo, corpo: r.corpo, erro: r.erro)

proc parsearJidsCsv(csv: string): seq[string] =
  if csv.len == 0: return
  for j in csv.split(','):
    let norm = normalizarJidContato(j)
    if norm.len > 0 and norm notin result:
      result.add norm

proc cmdEnviar(e: var Estado, payload: string): ResEnvio =
  let f = payload.split(SEP_CAMPO)
  if f.len < 3: return reFalhou
  let chatId = f[0]
  let grupo = f[1] == "1"
  let msg = f[2]
  let mencoes = if f.len >= 4: parsearJidsCsv(f[3]) else: @[]
  if mencoes.len > 0:
    let rg = enviarMensagemComMencoes(e.cfg, chatId, grupo, msg, mencoes, "", 30000)
    return resultadoEnvio(e, respDeGrupo(rg), "Falha ao enviar mensagem.", "Mensagem enviada.")
  let r = enviarParaChat(e, rotaBase(e) & "/send-message", %* {"message": msg}, chatId, grupo, 30000)
  resultadoEnvio(e, r, "Falha ao enviar mensagem.", "Mensagem enviada.")

proc idDaRespostaEnvio(corpo: string): string =
  ## Id da mensagem que o servidor acabou de enviar. O formato varia entre versões (lista ou objeto,
  ## id em texto ou objeto), então procura nos lugares conhecidos. Vazio = não achou.
  try:
    let j = parseJson(corpo)
    var n = j{"response"}
    if n.isNil: n = j
    if n.kind == JArray and n.len > 0: n = n[0]
    for k in ["id", "messageId", "_serialized"]:
      let v = idDe(n{k})
      if v.startsWith("true_"): return v
  except Exception: discard

proc guardarCopiaEnviada(chatId, msgId, arq, cat: string) =
  ## Mídia que EU enviei: o servidor costuma não conseguir baixá-la de volta ("Salvar mídia" falhava).
  ## Guarda uma cópia local ligada ao id da mensagem, como as mídias recebidas, e o Salvar passa a
  ## usar o arquivo daqui sem falar com o servidor.
  if msgId.len == 0: return
  let c = case cat
    of "Imagem": cmImagem
    of "Vídeo": cmVideo
    of "Áudio": cmVoz
    else: cmDocumento
  try:
    let nome = nomeArquivoSeguro(msgId) & splitFile(arq).ext
    let destino = pastaCategoria(c) / nome
    copyFile(arq, destino)
    registrarMidias(@[RegMidia(msgId: msgId, chatId: chatId, categoria: nomePasta(c),
                               caminho: nomePasta(c) & "/" & nome, bytes: getFileSize(destino))])
  except Exception: discard

const
  LIMITE_ENVIO_COM_PROGRESSO = 2'i64 * 1024 * 1024   ## acima disso o envio vai pelo disco, com progresso
  LIMITE_BASE64 = 36'i64 * 1024 * 1024   ## o wppconnect-server recusa corpo JSON acima de 50 MB (express.json limit 50mb); em base64 o arquivo cresce 1/3
  LIMITE_COPIA_LOCAL = 64'i64 * 1024 * 1024   ## acima disso não duplica o arquivo enviado na pasta de mídia

proc cmdAnexo(e: var Estado, payload: string): ResEnvio =
  let f = campos(payload, 5)
  if f.len < 3: return reFalhou
  let arq = f[2]
  let nome = extractFilename(arq)
  let cat = if f.len >= 4 and f[3].len > 0: f[3] else: categoriaDe(arq)
  let legenda = if f.len >= 5: f[4] else: ""
  var tam = 0'i64
  try: tam = getFileSize(arq)
  except Exception:
    enviarEvento(EV_ERRO, "Erro ao ler o arquivo " & nome & ".")
    return reFalhou
  if tam > limiteDe(cat):
    enviarEvento(EV_ERRO, nome & " excede o limite de tamanho do WhatsApp.")
    return reFalhou

  # Até 2 MB: base64 no corpo. Acima disso: /send-local-file lê do disco e informa o progresso do envio.
  let porCaminho = tam > LIMITE_ENVIO_COM_PROGRESSO

  var obj: JsonNode
  var rota = "/send-file-base64"
  var tempoMs = 180000
  if porCaminho:
    rota = "/send-local-file"
    let tipoWa = case cat
      of "Documento": "document"
      of "Imagem": "image"
      of "Vídeo": "video"
      of "Áudio": "audio"
      else: "auto"
    obj = %* {"path": arq, "filename": nome, "type": tipoWa}
    if legenda.len > 0 and cat != "Áudio":
      obj["caption"] = %legenda
    # 15 s por MB, no máximo 2 h: o servidor só responde quando termina
    tempoMs = int(min(7_200_000'i64, max(180_000'i64, (tam div (1024 * 1024)) * 15_000)))
  else:
    var dados: string
    try: dados = readFile(arq)
    except Exception:
      enviarEvento(EV_ERRO, "Erro ao ler o arquivo " & nome & ".")
      return reFalhou
    obj = %* {
      "filename": nome,
      "base64": "data:" & mimeParaEnvio(arq, cat) & ";base64," & encode(dados)
    }
    if legenda.len > 0 and cat != "Áudio": obj["caption"] = %legenda
  if porCaminho:
    obj["waitMs"] = %max(0, tempoMs - 15_000)
    obj["progressUrl"] = %URL_PROGRESSO
    obj["progressTag"] = %upIniciar(false, if e.saidas.len > 0: e.saidas[0].chave else: "")
    enviarEvento(EV_PROGRESSO, "Enviando " & nome & ", " & tamanhoTexto(tam) & ".")
  var r: Resp
  try:
    r = enviarParaChat(e, rotaBase(e) & rota, obj, f[0], f[1] == "1", tempoMs, 1)
  finally:
    if porCaminho: upEncerrar()
  if not falhou(r):
    let idEnv = idDaRespostaEnvio(r.corpo)
    if idEnv.len > 0:
      if tam <= LIMITE_COPIA_LOCAL: guardarCopiaEnviada(f[0], idEnv, arq, cat)
    else: escreverLog("ANEXO: id da mensagem não encontrado na resposta: " & r.corpo[0 ..< min(300, r.corpo.len)])
  resultadoEnvio(e, r, "Falha ao enviar " & nome & ".", nome & " enviado.")
proc cmdEnviarAudio(e: var Estado, payload: string): ResEnvio =
  let f = campos(payload, 3)
  if f.len < 3: return reFalhou
  let arq = f[2]
  var dados: string
  try: dados = readFile(arq)
  except Exception:
    enviarEvento(EV_ERRO, "Erro ao ler o áudio gravado.")
    return reFalhou
  let b64 = encode(dados)
  let grupoAud = f[1] == "1"
  var r = enviarParaChat(e, rotaBase(e) & "/send-voice-base64",
                         %* {"base64Ptt": "data:audio/ogg;codecs=opus;base64," & b64}, f[0], grupoAud, 60000, 1)
  if falhou(r) and r.recebeu:
    r = enviarParaChat(e, rotaBase(e) & "/send-voice-base64",
                       %* {"base64Ptt": "data:audio/ogg;base64," & b64}, f[0], grupoAud, 60000, 0)
  if falhou(r) and r.recebeu:
    r = enviarParaChat(e, rotaBase(e) & "/send-file-base64",
                       %* {"filename": "audio.ogg", "base64": "data:audio/ogg;base64," & b64}, f[0], grupoAud, 60000, 1)
  result = resultadoEnvio(e, r, "Falha ao enviar mensagem de voz em formato ogg.", "Mensagem de voz (.ogg) enviada.")
  if result != reOffline:
    try: removeFile(arq)
    except Exception: discard

proc cmdEnviarContato(e: var Estado, payload: string) =
  ## Botão Anexar > Contato: cartão de contato (vCard) de um ou mais contatos.
  let f = campos(payload, 3)
  if f.len < 3 or f[0].len == 0: return
  if e.modo != mConectado:
    enviarEvento(EV_ERRO, "Conecte o WhatsApp antes de enviar um contato.")
    return
  var ids: seq[string]
  for c in f[2].split(SEP_REG):
    if c.strip().len > 0: ids.add c.strip()
  if ids.len == 0: return
  let r = enviarParaChat(e, rotaBase(e) & "/contact-vcard", %* {"contactsId": ids}, f[0], f[1] == "1", 30000)
  if falhou(r):
    enviarEvento(EV_ERRO, erroFalado(r, "Não foi possível enviar o contato."))
    return
  enviarEvento(EV_ACAO_OK, if ids.len == 1: "Contato enviado." else: $ids.len & " contatos enviados.")
  e.ultimoMsgs = 0

proc cmdEnviarLocal(e: var Estado, payload: string) =
  ## Botão Anexar > Localização: latitude/longitude, com nome do lugar e endereço opcionais.
  let f = campos(payload, 6)
  if f.len < 4 or f[0].len == 0 or f[2].len == 0 or f[3].len == 0: return
  if e.modo != mConectado:
    enviarEvento(EV_ERRO, "Conecte o WhatsApp antes de enviar uma localização.")
    return
  var base = %* {"lat": f[2], "lng": f[3]}
  if f.len > 4 and f[4].strip().len > 0: base["title"] = %f[4].strip()
  if f.len > 5 and f[5].strip().len > 0: base["address"] = %f[5].strip()
  let r = enviarParaChat(e, rotaBase(e) & "/send-location", base, f[0], f[1] == "1", 30000)
  if falhou(r):
    enviarEvento(EV_ERRO, erroFalado(r, "Não foi possível enviar a localização."))
    return
  enviarEvento(EV_ACAO_OK, "Localização enviada.")
  e.ultimoMsgs = 0

proc chatDeMsgId(msgId: string): string =
  let p = msgId.split('_')
  if p.len >= 3 and p[1].contains("@"): p[1] else: ""

proc tentarBaixarMidia(e: var Estado, msgId: string, insistir: bool): Resp =
  let idEnc = encodeUrl(msgId, usePlus = false)
  result = api(e, HttpGet, rotaBase(e) & "/get-media-by-message/" & idEnc, "", 20000)
  if not falhou(result): return
  if haComandoPendente(): return
  result = api(e, HttpPost, rotaBase(e) & "/download-media", $(%* {"messageId": msgId}), 20000)
  if not falhou(result) or not insistir: return
  if haComandoPendente(): return

  let chat = chatDeMsgId(msgId)
  if chat.len == 0: return
  let chatEnc = encodeUrl(chat, usePlus = false)
  let grp = if ehGrupo(chat): "true" else: "false"
  discard api(e, HttpGet, rotaBase(e) & "/load-messages-in-chat/" & chatEnc & "?isGroup=" & grp, "", 8000)
  result = api(e, HttpGet, rotaBase(e) & "/get-media-by-message/" & idEnc, "", 20000)

proc cmdBaixarAudio(e: var Estado, payload: string, apenasCache: bool) =
  let msgId = payload.strip()
  if msgId.len == 0: return

  if e.midiaFalhou.hasKey(msgId) and epochTime() - e.midiaFalhou[msgId] < 600.0:
    if not apenasCache: enviarEvento(EV_ERRO, "Este áudio não está mais disponível para download no WhatsApp.")
    else: enviarEvento(EV_AUDIO_PRONTO, msgId & SEP_CAMPO & "1" & SEP_CAMPO & "" & SEP_CAMPO & "")
    return

  var r = tentarBaixarMidia(e, msgId, not apenasCache)
  if falhou(r):
    e.midiaFalhou[msgId] = epochTime()
    if "Decrypt file error" in r.corpo: e.midiaFalhou[msgId] = epochTime() + 1.0e9
    if not apenasCache: enviarEvento(EV_ERRO, "Não foi possível baixar este áudio. O WhatsApp pode não ter mais a mídia disponível.")
    else: enviarEvento(EV_AUDIO_PRONTO, msgId & SEP_CAMPO & "1" & SEP_CAMPO & "" & SEP_CAMPO & "")
    return

  var bytes, mime: string
  if not decodificarRespostaMidia(r.corpo, bytes, mime):
    if not apenasCache: enviarEvento(EV_ERRO, "O servidor não retornou os dados deste áudio.")
    else: enviarEvento(EV_AUDIO_PRONTO, msgId & SEP_CAMPO & "1" & SEP_CAMPO & "" & SEP_CAMPO & "")
    return

  let rel = salvarBytes(msgId, mime, bytes, cmVoz)
  if rel.len == 0:
    if not apenasCache: enviarEvento(EV_ERRO, "Não foi possível salvar este áudio no computador.")
    else: enviarEvento(EV_AUDIO_PRONTO, msgId & SEP_CAMPO & "1" & SEP_CAMPO & "" & SEP_CAMPO & "")
    return
  registrarMidias(@[RegMidia(msgId: msgId, chatId: chatDeMsgId(msgId), categoria: nomePasta(cmVoz),
                             caminho: rel, bytes: int64(bytes.len))])
  enviarEvento(EV_AUDIO_PRONTO, msgId & SEP_CAMPO & (if apenasCache: "1" else: "0") & SEP_CAMPO &
               mime & SEP_CAMPO & caminhoAbsoluto(rel))
