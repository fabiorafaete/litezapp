# LiteZapp — Progresso de envio/download de arquivos grandes e webhook do servidor.
# Parte do wppapi.nim: é incluído por ele (include) e não compila sozinho. A ordem dos includes importa.

# Progresso de envio/download de arquivos grandes (eventos do wppconnect-server)
const
  URL_PROGRESSO = "http://127.0.0.1:" & $PORTA_WEBHOOK & "/wpp"
  UP_ALVO_MAX = 160

type
  UpEstado = object
    ativo, baixando: bool
    tagTam, alvoTam, idTam: int
    tag: array[24, char]
    alvo: array[UP_ALVO_MAX, char]   ## mensagem na tela que recebe o progresso (chave local ou id)
    idMsg: array[UP_ALVO_MAX, char]  ## id real da mensagem em envio
    est: Estimador
    fase: int                        ## envio: 0 preparando, 1 enviando, 2 finalizando (nunca volta atrás)
    pct: int                         ## último % recebido
    pctTela, etaTela: int            ## último % e último tempo restante (s, -1 = nenhum) enviados à tela

var
  upEst: UpEstado
  lockUp: Lock
initLock(lockUp)

proc paraTexto(a: openArray[char], n: int): string =
  for i in 0 ..< n: result.add a[i]

proc guardarTexto(a: var openArray[char], s: string): int =
  result = min(s.len, a.len)
  for i in 0 ..< result: a[i] = s[i]

proc upAvisarTela(alvo: string, pct: int, texto: string, idMsg: string = "") =
  ## Chamado com lockUp preso: o aviso final nunca é ultrapassado por um aviso atrasado.
  if alvo.len > 0:
    enviarEvento(EV_MIDIA_PROG, alvo & SEP_CAMPO & $pct & SEP_CAMPO & texto & SEP_CAMPO & idMsg)

proc upIniciar(baixando: bool, alvo: string = ""): string =
  result = $int64(epochTime() * 1000.0)
  let a = if alvo.len <= UP_ALVO_MAX: alvo else: ""
  acquire(lockUp)
  try:
    upEst = UpEstado()
    upEst.ativo = true
    upEst.baixando = baixando
    upEst.tagTam = guardarTexto(upEst.tag, result)
    upEst.alvoTam = guardarTexto(upEst.alvo, a)
    upEst.etaTela = -1
    iniciarEstimador(upEst.est, epochTime())
    upAvisarTela(a, 0, textoProgresso(baixando, 0, ""))
  finally:
    release(lockUp)

proc upAlvoAtual(): string =
  paraTexto(upEst.alvo, upEst.alvoTam)

proc upIdMsgAtual(): string =
  paraTexto(upEst.idMsg, upEst.idTam)

proc upEncerrar() =
  acquire(lockUp)
  try:
    if upEst.ativo: upAvisarTela(upAlvoAtual(), -1, "", upIdMsgAtual())
    upEst.ativo = false
  finally: release(lockUp)

proc upTagConfere(tag: string): bool =
  upEst.ativo and tag == paraTexto(upEst.tag, upEst.tagTam)

proc upTratarEvento(j: JsonNode, agora: float = epochTime()) =
  ## Leitura de progresso do servidor: vira o texto "Enviando: 45% concluído, faltam ..." na linha da mensagem.
  try:
    let tag = j{"tag"}.getStr()
    var pct = j{"pct"}.getInt(-1)
    if pct < 0 or pct > 100: return
    let idMsg = j{"msgId"}.getStr()
    let carregado = j{"loaded"}.getFloat(0.0)
    let total = j{"total"}.getFloat(0.0)
    var pf = if total > 0.0 and carregado >= 0.0: min(100.0, carregado * 100.0 / total) else: float(pct)
    acquire(lockUp)
    try:
      if not upTagConfere(tag): return
      if idMsg.len > 0 and idMsg.len <= UP_ALVO_MAX and upEst.idTam == 0:
        upEst.idTam = guardarTexto(upEst.idMsg, idMsg)
      var calcularEta = true
      if upEst.baixando:
        if pct < upEst.pct: reiniciarAmostras(upEst.est)
        if pct == 0 and total <= 0.0: return
      else:
        var fase = j{"fase"}.getStr()
        if fase notin ["preparando", "enviando", "finalizando"]:
          fase = if pct > 0: "enviando" else: "preparando"
        let rank = if fase == "finalizando": 2 elif fase == "enviando": 1 else: 0
        if rank < upEst.fase: return
        upEst.fase = rank
        if rank == 2:
          pct = 100
          pf = 100.0
          calcularEta = false
        else:
          pct = max(pct, upEst.pct)
      upEst.pct = pct
      var eta = -1.0
      if calcularEta:
        if pf > 0.0: registrarAmostra(upEst.est, pf, agora)
        eta = estimarEta(upEst.est, pf, agora)
      let etaTela = etaArredondado(eta)
      if pct == upEst.pctTela and etaTela == upEst.etaTela: return
      upEst.pctTela = pct
      upEst.etaTela = etaTela
      upAvisarTela(upAlvoAtual(), pct, textoProgresso(upEst.baixando, pct, textoEta(eta)), upIdMsgAtual())
    finally:
      release(lockUp)
  except Exception: discard

proc chatIdDoWebhook(j: JsonNode): string =
  ## "from" é o chat de onde a mensagem veio; alguns builds mandam em "chatId"/"to".
  for k in ["from", "chatId", "to"]:
    let n = j{k}
    if not n.isNil:
      let s = idDe(n)
      if s.len > 0: return s
  ""

proc enfileirarStatusWebhook(it: StatusMetaInfo) {.gcsafe.}
proc enfileirarAckStatusWebhook(statusId: string) {.gcsafe.}

proc limparCaptionStatus(s: string): string =
  let t = s.strip()
  if t.len > 256 and t.allCharsInSet({'A'..'Z', 'a'..'z', '0'..'9', '+', '/', '=', '-', '_'}):
    return ""
  if t.len <= 240: return t
  var corte = 240
  while corte > 0 and (ord(t[corte]) and 0xC0) == 0x80:
    dec corte
  t[0 ..< corte] & "…"

proc timestampWebhookStatus(j: JsonNode): int64 =
  for k in ["t", "timestamp"]:
    let n = j{k}
    if not n.isNil and n.kind in {JInt, JFloat}:
      var v = n.getBiggestInt(0)
      if v > 9999999999'i64: v = v div 1000
      if v > 0: return v
  int64(epochTime())

proc tratarStatusAoVivo(j: JsonNode) =
  ## Captura Status recebido via webhook (status@broadcast), persiste só metadados (24h) e notifica a UI.
  try:
    let idStr = idDoEvento(j{"id"})
    if idStr.len == 0: return
    let autorNode = buscaChave(j, ["author", "participant", "sender"])
    var contato = ""
    if not autorNode.isNil:
      if autorNode.kind == JObject:
        contato = autorNode{"pushname"}.getStr(autorNode{"formattedName"}.getStr(
          autorNode{"name"}.getStr(autorNode{"id"}.getStr(idDe(autorNode{"id"})))))
      elif autorNode.kind == JString:
        contato = autorNode.getStr()
    let chatIdAutor = idDe(buscaChave(j, ["author", "participant"]))
    if contato.len == 0: contato = j{"notifyName"}.getStr("Contato")
    let tipo = j{"type"}.getStr("status")
    let texto = limparCaptionStatus(primeiroNaoVazio(j{"caption"}.getStr(), j{"body"}.getStr(), j{"content"}.getStr()))
    let media = j{"isMedia"}.getBool(tipo notin ["chat", "text"])
    let ts = timestampWebhookStatus(j)
    let corFundo = uint32(j{"backgroundColor"}.getBiggestInt(0) and 0xFFFFFFFF'i64)
    let corTexto = uint32(j{"textColor"}.getBiggestInt(0) and 0xFFFFFFFF'i64)
    let jidAutor = if chatIdAutor.len > 0: chatIdAutor else: contato
    enfileirarStatusWebhook(StatusMetaInfo(
      statusId: idStr,
      authorJid: jidAutor,
      contato: contato,
      timestamp: ts,
      expiration: ts + DURACAO_STATUS_SEG,
      mediaType: tipo,
      caption: texto,
      horario: "",
      media: media,
      isViewed: false,
      corFundo: corFundo,
      corTexto: corTexto
    ))
    let corpo = %* {
      "status": "success",
      "response": [%* {
        "contact": contato,
        "chatId": jidAutor,
        "type": tipo,
        "text": texto,
        "time": "",
        "t": ts,
        "messageId": idStr,
        "media": media,
        "backgroundColor": corFundo,
        "textColor": corTexto
      }]
    }
    enviarEvento(EV_STATUS_AO_VIVO, $corpo)
  except Exception: discard

proc tratarAckStatusAoVivo(j: JsonNode) =
  ## Captura visualização de Status feita em outro dispositivo (ex.: celular) via evento onack.
  try:
    let ack = j{"ack"}.getInt(0)
    if ack < 3: return
    let idStr = idDoEvento(j{"id"})
    if idStr.len == 0: return
    enfileirarAckStatusWebhook(idStr)
    statusSinalizar()
    enviarEvento(EV_STATUS_VISTO_EXT, idStr)
  except Exception: discard

proc processarWebhook(corpo: string) =
  try:
    let j = parseJson(corpo)
    let ev = j{"event"}.getStr().toLowerAscii()
    if ev == "litezapp-progresso":
      upTratarEvento(j)
      return
    if ev == "incomingcall":
      tratarLigacaoRecebida(j)
      return
    if ev == "onpollresponse":
      # Alguém votou: a janela da enquete (se aberta nessa enquete) pede os votos de novo e fala a mudança.
      let idEnq = idDoEvento(j{"msgId"})
      if idEnq.len > 0: enviarEvento(EV_ENQUETE_VOTO, idEnq)
      return
    if "presence" notin ev:
      if ev == "onmessage":
        msgSinalizar()
        if chatIdDoWebhook(j) == "status@broadcast": tratarStatusAoVivo(j)
      elif ev == "onack":
        if chatIdDoWebhook(j) == "status@broadcast": tratarAckStatusAoVivo(j)
      return
    let idStr = idDoEvento(j{"id"})
    if idStr.len == 0: return
    var dig = ""
    for c in parteUsuario(idStr):
      if c in Digits: dig.add c
    if dig.len == 0: return
    var online = false
    var achou = false
    let jo = buscaChave(j, ["isOnline", "online"])
    if not jo.isNil and jo.kind == JBool:
      online = jo.getBool()
      achou = true
    let js = buscaChave(j, ["state"])
    if not js.isNil and js.kind == JString:
      let s = js.getStr().toLowerAscii()
      if s in ["available", "composing", "recording", "recording_audio"]:
        online = true
        achou = true
      elif s == "unavailable":
        online = false
        achou = true
    if not achou: return
    var offT = 0'i64
    if not online:
      let jt = buscaChave(j, ["lastSeen", "last_seen", "t"])
      offT = lerLastSeen(jt)
      if offT > 9999999999'i64: offT = offT div 1000
      if offT <= 0:
        var on0 = false
        var t0 = 0.0
        var o0 = 0'i64
        if presGet(dig, on0, t0, o0) and on0: offT = getTime().toUnix()
    presSet(dig, online, offT)
  except Exception: discard

proc threadWebhook() {.thread.} =
  var server: net.Socket
  try:
    server = net.newSocket()
    net.setSockOpt(server, net.OptReuseAddr, true)
    net.bindAddr(server, net.Port(PORTA_WEBHOOK), "127.0.0.1")
    net.listen(server)
  except Exception:
    return
  while true:
    var client: net.Socket
    try:
      net.accept(server, client)
      var tam = 0
      while true:
        let linha = net.recvLine(client, timeout = 3000)
        if linha.len == 0 or linha == "\r\n" or linha == "\n": break
        let baixa = linha.toLowerAscii()
        if baixa.startsWith("content-length:"):
          try: tam = parseInt(baixa.split(':')[1].strip())
          except ValueError: tam = 0
      if tam > 0 and tam <= 4_000_000:
        var corpo = ""
        while corpo.len < tam:
          var buf = ""
          let n = net.recv(client, buf, min(65536, tam - corpo.len), 3000)
          if n <= 0: break
          corpo.add buf
        processarWebhook(corpo)
      net.send(client, "HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok")
    except Exception:
      sleep(200)
    if client != nil:
      try: net.close(client)
      except Exception: discard

proc iniciarWebhook() =
  if webhookIniciado: return
  webhookIniciado = true
  createThread(thrWebhook, threadWebhook)
