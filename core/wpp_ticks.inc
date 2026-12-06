# LiteZapp — Laços periódicos: login, conectado (tickConectado).
# Parte do wppapi.nim: é incluído por ele (include) e não compila sozinho. A ordem dos includes importa.

proc tickLogin(e: var Estado) =
  let agora = epochTime()
  let intervalo = if e.ultimaUrl.len == 0: 0.35 else: 1.0
  if agora - e.ultimoPoll < intervalo: return
  e.ultimoPoll = agora
  let limite = if e.viaFone: 180.0 else: 600.0
  if agora - e.iniciouEm > limite:
    e.modo = mOciosa
    fecharSessao(e)
    enviarEvento(EV_ERRO, "Tempo limite esgotado para leitura do QR Code.")
    enviarEvento(EV_PRONTO)
    return
  let r = api(e, HttpGet, rotaBase(e) & "/status-session", "", 5000)
  if falhou(r): return
  var j: JsonNode
  try: j = parseJson(r.corpo)
  except Exception: return
  let st = j{"status"}.getStr()
  if st == "CONNECTED":
    entrarConectado(e)
    return
  if st != e.ultimoStatus:
    e.ultimoStatus = st
    let t = traduzirStatus(st)
    if t.len > 0 and not ((not e.viaFone) and st in ["CLOSED", "QRCODE", "INITIALIZING"]):
      enviarEvento(EV_STATUS, t)

  if (not e.viaFone) and st in ["CLOSED", "notLogged", "qrReadFail", "browserClose", "autocloseCalled"] and
     agora - e.iniciouEm > 4.0 and agora - e.ultimoRestartQr > 3.0:
    e.ultimoRestartQr = agora
    discard api(e, HttpPost, rotaBase(e) & "/start-session", """{"waitQrCode": false}""", 20000)
    e.ultimaUrl = ""
    return

  if st == "QRCODE":
    let url = j{"urlcode"}.getStr()
    let qrData = j{"qrcode"}.getStr()
    let chave = if url.len > 0: url else: qrData
    if chave.len > 0 and chave != e.ultimaUrl:
      var png = decodeDataUrl(qrData)
      if png.len == 0: png = baixarQr(e)
      if png.len > 0:
        e.ultimaUrl = chave
        enviarEvento(EV_QR, png)

proc tickSync(e: var Estado) {.gcsafe.}
proc tickSaidas(e: var Estado) {.gcsafe.}
proc tickStatus(e: var Estado) {.gcsafe.}

var proxRefreshMsg = 0.0

proc tickFixadas(e: var Estado) {.gcsafe.}   # definida junto das demais rotinas de fixadas

proc tickConectado(e: var Estado) =
  let agora = epochTime()
  if e.retomou:
    e.retomou = false
    # Acordou de suspensão/hibernação. Dormiu muito, trocou de internet ou ainda está sem rede: o Chromium do
    # servidor fica com conexões mortas que o servidor ainda chama de "conectado". Reconecta de verdade.
    let rede = redeAtual()
    let mudouRede = rede.len == 0 or (e.ipRede.len > 0 and rede != e.ipRede)
    if agora - e.ultimoCheck > 180.0 or mudouRede or not temInternet():
      iniciarReconexao(e, false, "Retomando a conexão com o WhatsApp.")
      e.reconForcar = true
      return
    if not servidorNoAr(e, 2) or not sessaoViva(e):
      iniciarReconexao(e)
      return
    e.ultimoChats = 0
    e.ultimoMsgs = 0
    e.presencaChat = ""
    e.presencaProx = 0
    e.setOnlineFeito = false

  tickSaidas(e)
  tickStatus(e)

  if agora - e.bloqueadosAtualizadoEm >= 60.0:
    atualizarContatosBloqueados(e)

  if agora - e.ultimoCheck > 15.0:
    e.ultimoCheck = agora
    let rd = redeAtual()
    if rd.len > 0: e.ipRede = rd
    let r = api(e, HttpGet, rotaBase(e) & "/status-session", "")
    if r.recebeu and r.codigo == 200:
      if statusDe(r) in ["CLOSED", "ERROR", "browserClose", "notLogged", "autocloseCalled", "qrReadFail"]:
        iniciarReconexao(e)
        return
    elif not r.recebeu:
      inc e.falhas
      if e.falhas >= 2:
        iniciarReconexao(e)
        return

  if e.chamada.ativo:
    # Durante a ligação só o essencial roda: rede e processador ficam para o áudio. Já conectada e estável, as
    # conversas ainda atualizam a cada 15 s (mensagem nova continua chegando).
    if e.chamada.fase == faseEmLigacao and agora - e.ultimoChats > 15.0:
      e.ultimoChats = agora
      atualizarChats(e)
    return

  if e.chatId.len > 0 and presConsumirDirty() and not ehGrupo(e.chatId):
    var idsC = @[e.chatId]
    if e.lidFone.hasKey(e.chatId): idsC.add e.lidFone[e.chatId]
    let tx = textoDoCache(idsC, epochTime())
    if tx.len > 0 and tx != e.ultimoTextoPres:
      e.ultimoTextoPres = tx
      enviarEvento(EV_PRESENCA, e.chatId & SEP_CAMPO & tx)

  if msgConsumirDirty():
    e.ultimoChats = 0
    e.ultimoMsgs = 0
    proxRefreshMsg = agora + 1.2
  elif proxRefreshMsg > 0 and agora >= proxRefreshMsg:
    proxRefreshMsg = 0
    e.ultimoChats = 0
    e.ultimoMsgs = 0
    # Mensagem nova pode ser uma fixação feita no celular: relê as fixadas, mas só se a última leitura
    # tem mais de 8 s (a rota é a mais pesada do servidor). ultimoFixadas guarda o PRÓXIMO horário
    # previsto (última leitura + intervalo longo); um recuo maior (rota 404, falhas) não é atropelado.
    if agora > e.ultimoFixadas - 8.0: e.ultimoFixadas = 0

  # 1) A conversa aberta primeiro: é a que o usuário está lendo. Antes vinha depois da lista de
  #    TODAS as conversas, e a mensagem nova esperava essa chamada terminar para aparecer.
  # 2) Depois de cada etapa lenta, se há comando na fila (enviar, responder, abrir...) o laço volta
  #    já para executá-lo, em vez de terminar o ciclo inteiro com o envio esperando.
  if e.chatId.len > 0 and agora - e.ultimoMsgs > 3.5:
    e.ultimoMsgs = agora
    sincronizarMensagensDoChat(e, false)
    if haComandoPendente(): return

  if agora - e.ultimoChats > 6.0:
    e.ultimoChats = agora
    atualizarChats(e)
    if haComandoPendente(): return

  if e.chatId.len > 0:
    if agora - e.ultimoFixadas > 4.0:
      e.ultimoFixadas = agora
      tickFixadas(e)
      if haComandoPendente(): return

    if agora >= e.presencaProx:
      cmdPresenca(e, e.chatId)
      if haComandoPendente(): return

  tickSync(e)
