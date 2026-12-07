# LiteZapp — Comando de presença da conversa aberta.
# Parte do wppapi.nim: é incluído por ele (include) e não compila sozinho. A ordem dos includes importa.

proc cmdPresenca(e: var Estado, payload: string) =
  if e.modo != mConectado: return
  let chatId = payload.strip()
  if chatId.len == 0 or ehGrupo(chatId) or ehCanal(chatId): return   # canal não tem presença

  var statusEnviado = ""
  block:
    var idsC = @[chatId]
    if e.lidFone.hasKey(chatId): idsC.add e.lidFone[chatId]
    statusEnviado = textoDoCache(idsC, epochTime())
    if statusEnviado.len > 0: enviarEvento(EV_PRESENCA, chatId & SEP_CAMPO & statusEnviado)

  var idReal = if chatId.endsWith("@lid"): resolverFoneDeLid(e, chatId) else: chatId

  let agora = epochTime()
  if e.presencaChat == chatId and agora < e.presencaProx: return
  let mudouChat = e.presencaChat != chatId
  let precisaAssinar = mudouChat or (agora - e.ultimaAssinatura > 40.0)
  if precisaAssinar:
    e.presencaChat = chatId
    e.ultimaAssinatura = agora
    e.presencaLogs = 0

  let logar = e.presencaLogs < 8
  if logar: inc e.presencaLogs

  var cands: seq[string]
  for id in [idReal, chatId]:
    if id.len == 0: continue
    if id notin cands: cands.add(id)
    if id.endsWith("@c.us"):
      let dig = parteUsuario(id)
      if dig.len > 0 and dig notin cands: cands.add(dig)

  if precisaAssinar:
    if not e.setOnlineFeito:
      discard api(e, HttpPost, rotaBase(e) & "/set-online-presence", $(%* {"isOnline": true}), 3000)
      e.setOnlineFeito = true
    let tAssinou = epochTime()
    for id in cands:
      if haComandoPendente(): break
      discard api(e, HttpPost, rotaBase(e) & "/subscribe-presence", $(%* {"phone": id, "isGroup": false, "all": false}), 3000)
    var esperou = 0
    while esperou < 1200 and not haComandoPendente():
      var chegou = false
      for id in cands:
        var dg = ""
        for ch in parteUsuario(id):
          if ch in Digits: dg.add ch
        var o1 = false
        var t1 = 0.0
        var f1 = 0'i64
        if presGet(dg, o1, t1, f1) and t1 >= tAssinou: chegou = true
      if chegou: break
      sleep(100)
      esperou += 100

  var isOnline = false
  var achouOnline = false
  var lastSeen = 0'i64

  var viaWebhook = false
  block:
    var melhorT = 0.0
    for id in cands:
      var on0 = false
      var t0 = 0.0
      var off0 = 0'i64
      var dig = ""
      for c in parteUsuario(id):
        if c in Digits: dig.add c
      if presGet(dig, on0, t0, off0) and t0 > melhorT:
        melhorT = t0
        if on0:
          if agora - t0 < 180.0:
            isOnline = true
            achouOnline = true
            lastSeen = 0
            viaWebhook = true
        elif off0 > 0:
          isOnline = false
          achouOnline = true
          lastSeen = off0
          viaWebhook = true

  for id in (if viaWebhook: newSeq[string]() else: cands):
    if haComandoPendente():
      # deixa a presença para o próximo ciclo: assina de novo e refaz a consulta
      e.presencaChat = ""
      e.presencaProx = 0
      return
    let idEnc = encodeUrl(id, usePlus = false)
    if not (achouOnline and isOnline) and lastSeen <= 0 and not e.semPresenceInfo:
      let r0 = api(e, HttpGet, rotaBase(e) & "/presence-info/" & idEnc, "", 6000)
      if r0.recebeu and r0.codigo == 404: e.semPresenceInfo = true
      elif not falhou(r0):
        var on0 = false
        var ach0 = false
        extrairPresenca(r0.corpo, on0, ach0, lastSeen)
        if ach0:
          achouOnline = true
          if on0: isOnline = true

    if not (achouOnline and isOnline):
      let r1 = api(e, HttpGet, rotaBase(e) & "/chat-is-online/" & idEnc, "", 3000)
      if not falhou(r1):
        var on1 = false
        var ach1 = false
        try: on1 = lerBoolJson(parseJson(r1.corpo), ach1)
        except Exception: discard
        if not ach1: extrairPresenca(r1.corpo, on1, ach1, lastSeen)
        if ach1:
          achouOnline = true
          if on1: isOnline = true

    if not (achouOnline and isOnline) and lastSeen <= 0:
      let r2 = api(e, HttpGet, rotaBase(e) & "/last-seen/" & idEnc, "", 3000)
      if not falhou(r2):
        try: lastSeen = max(lastSeen, lerLastSeen(parseJson(r2.corpo)))
        except Exception: discard
        var dummyOn = false
        var dummyAch = false
        extrairPresenca(r2.corpo, dummyOn, dummyAch, lastSeen)

    if (achouOnline and isOnline) or lastSeen > 0: break

  var textoStatus = ""
  if achouOnline and isOnline:
    textoStatus = "online"
  elif lastSeen > 0:
    textoStatus = formatarVistoPorUltimo(lastSeen)

  e.presencaProx = agora + (
    if textoStatus == "online": 8.0
    elif textoStatus.len > 0: 12.0
    elif e.presencaLogs < 6: 3.0
    else: 18.0
  )

  if textoStatus.len == 0 and statusEnviado.len > 0: textoStatus = statusEnviado
  enviarEvento(EV_PRESENCA, chatId & SEP_CAMPO & textoStatus)
