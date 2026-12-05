# LiteZapp — sincronização de metadados de Status (24h) e recibos de visualização.
const
  ROTA_STATUS_ATIVOS = "/status-updates"
  ROTA_STATUS_MEDIA = "/download-media-file"
  ROTA_STATUS_VISTO = "/status-read"
  INTERVALO_LIMPEZA_STATUS_SEG = 60.0
  INTERVALO_REENVIO_STATUS_SEG = 10.0
  INTERVALO_SYNC_STATUS_SEG = 20.0

var
  canalStatusWebhook: Channel[StatusMetaInfo]
  canalStatusAckWebhook: Channel[string]
  proxLimpezaStatus = 0.0
  proxReenvioStatus = 0.0
  proxSyncStatus = 0.0
  ultimoPayloadStatus {.threadvar.}: string

open(canalStatusWebhook)
open(canalStatusAckWebhook)

proc resetarSyncStatus() {.gcsafe.} =
  ## Zera a marca de sincronização de Status ao conectar, reconectar ou sair.
  ultimoPayloadStatus = ""
  proxSyncStatus = 0.0

proc enfileirarStatusWebhook(it: StatusMetaInfo) =
  try:
    canalStatusWebhook.send(it)
  except CatchableError:
    discard

proc enfileirarAckStatusWebhook(statusId: string) =
  try:
    canalStatusAckWebhook.send(statusId)
  except CatchableError:
    discard

proc statusSessaoConectada(e: var Estado): bool =
  ## A janela pode manter conversas em cache enquanto o servidor reconecta.
  ## Se o estado interno estiver atrasado, confirma a sessão com o próprio WPPConnect.
  if e.modo == mConectado: return true
  servidorNoAr(e, 1, 2500) and sessaoViva(e)

proc analisarMetasStatusDeJson(corpo: string, okSrv: var bool): seq[StatusMetaInfo] =
  okSrv = false
  try:
    let j = parseJson(corpo)
    if j{"status"}.getStr() != "success": return
    let itens = j{"response"}
    if itens.isNil or itens.kind != JArray: return
    okSrv = true
    let agora = int64(epochTime())
    for item in itens.getElems():
      let sid = item{"messageId"}.getStr()
      if sid.len == 0: continue
      var ts = item{"t"}.getBiggestInt(0)
      if ts > 9999999999'i64: ts = ts div 1000
      if ts <= 0: ts = agora
      let cap = limparCaptionStatus(item{"text"}.getStr())
      result.add StatusMetaInfo(
        statusId: sid,
        authorJid: item{"chatId"}.getStr(),
        contato: item{"contact"}.getStr("Contato"),
        timestamp: ts,
        expiration: ts + DURACAO_STATUS_SEG,
        mediaType: item{"type"}.getStr("Status"),
        caption: cap,
        horario: item{"time"}.getStr(),
        media: item{"media"}.getBool(false),
        isViewed: item{"visto"}.getBool(false),
        corFundo: uint32(item{"backgroundColor"}.getBiggestInt(0) and 0xFFFFFFFF'i64),
        corTexto: uint32(item{"textColor"}.getBiggestInt(0) and 0xFFFFFFFF'i64)
      )
  except CatchableError:
    okSrv = false

proc enviarReciboStatusServidor(e: var Estado, chatId, statusId: string, erroOut: var string): bool =
  erroOut = ""
  if chatId.len == 0 or statusId.len == 0:
    erroOut = "Este Status não pode ser marcado como visto."
    return false
  if not statusSessaoConectada(e):
    erroOut = "Não consegui confirmar a conexão do LiteZapp com o WhatsApp."
    return false
  let corpo = %* {"chatId": chatId, "statusId": statusId}
  let r = api(e, HttpPost, rotaBase(e) & ROTA_STATUS_VISTO, $corpo, 15000)
  if falhou(r):
    let detalhe = detalheServidor(r)
    erroOut = if detalhe.len > 0: detalhe else: "O WhatsApp não confirmou a visualização."
    return false
  true

proc tickStatus(e: var Estado) =
  let agora = epochTime()
  var lote: seq[StatusMetaInfo]
  while true:
    let tent = canalStatusWebhook.tryRecv()
    if not tent.dataAvailable: break
    lote.add tent.msg
  if lote.len > 0:
    try: salvarStatusMetasBanco(lote, reconciliarAusentes = false)
    except Exception: discard

  while true:
    let tentAck = canalStatusAckWebhook.tryRecv()
    if not tentAck.dataAvailable: break
    try:
      marcarStatusVistoBanco(tentAck.msg, "", enfileirarRecibo = false)
      confirmarReciboStatusBanco(tentAck.msg)
    except Exception: discard

  if agora >= proxLimpezaStatus:
    proxLimpezaStatus = agora + INTERVALO_LIMPEZA_STATUS_SEG
    try: limparStatusExpiradosBanco()
    except Exception: discard

  if agora >= proxReenvioStatus:
    proxReenvioStatus = agora + INTERVALO_REENVIO_STATUS_SEG
    if not statusSessaoConectada(e): return
    var pend: seq[tuple[statusId, authorJid: string]]
    try: pend = listarRecibosStatusPendentesBanco(3, int64(agora))
    except Exception: return
    for it in pend:
      var erro = ""
      if enviarReciboStatusServidor(e, it.authorJid, it.statusId, erro):
        try: confirmarReciboStatusBanco(it.statusId)
        except Exception: discard
      else:
        try: adiarReciboStatusBanco(it.statusId, int64(agora) + 45)
        except Exception: discard
      if haComandoPendente(): return

  let dirtyStatus = statusConsumirDirty()
  if e.modo != mConectado:
    proxSyncStatus = 0.0
    ultimoPayloadStatus = ""
  elif not e.chamada.ativo and not haComandoPendente():
    if dirtyStatus or proxSyncStatus == 0.0 or agora >= proxSyncStatus:
      proxSyncStatus = agora + INTERVALO_SYNC_STATUS_SEG
      try: limparStatusExpiradosBanco()
      except Exception: discard
      let r = api(e, HttpGet, rotaBase(e) & ROTA_STATUS_ATIVOS, "", 15000)
      if not falhou(r):
        var okSrv = false
        let metas = analisarMetasStatusDeJson(r.corpo, okSrv)
        if okSrv and r.corpo != ultimoPayloadStatus:
          ultimoPayloadStatus = r.corpo
          try: salvarStatusMetasBanco(metas, reconciliarAusentes = true)
          except Exception: discard
          enviarEvento(EV_STATUS_LISTA, r.corpo)

proc cmdListarStatus(e: var Estado) =
  try: limparStatusExpiradosBanco()
  except Exception: discard
  if not statusSessaoConectada(e):
    enviarEvento(EV_STATUS_LISTA, "{\"status\":\"error\",\"message\":\"Não consegui confirmar a conexão do LiteZapp com o WhatsApp.\"}")
    return
  let r = api(e, HttpGet, rotaBase(e) & ROTA_STATUS_ATIVOS, timeoutMs = 60000)
  if falhou(r):
    var detalhe = detalheServidor(r)
    if detalhe.len == 0 and r.erro.len > 0: detalhe = r.erro
    if detalhe.len == 0: detalhe = "Não consegui carregar os Status agora."
    enviarEvento(EV_STATUS_LISTA, "{\"status\":\"error\",\"message\":" & $(%detalhe) & "}")
  else:
    var okSrv = false
    let metas = analisarMetasStatusDeJson(r.corpo, okSrv)
    if okSrv:
      ultimoPayloadStatus = r.corpo
      proxSyncStatus = epochTime() + INTERVALO_SYNC_STATUS_SEG
      try: salvarStatusMetasBanco(metas, reconciliarAusentes = true)
      except Exception: discard
    enviarEvento(EV_STATUS_LISTA, r.corpo)

proc enviarErroStatus(evento: int, mensagem: string) =
  enviarEvento(evento, $(%* {"status": "error", "message": mensagem}))

proc cmdMarcarStatusVisto(e: var Estado, payload: string) =
  let camposStatus = payload.split(SEP_CAMPO, 1)
  if camposStatus.len < 2 or camposStatus[0].len == 0 or camposStatus[1].len == 0:
    enviarErroStatus(EV_STATUS_VISTO, "Este Status não pode ser marcado como visto.")
    return
  let chatId = camposStatus[0]
  let statusId = camposStatus[1]
  # Atualização otimista imediata no SQLite; recibo pendente é confirmado ou reenviado no tick.
  try: marcarStatusVistoBanco(statusId, chatId, enfileirarRecibo = true)
  except Exception: discard

  var erro = ""
  if enviarReciboStatusServidor(e, chatId, statusId, erro):
    try: confirmarReciboStatusBanco(statusId)
    except Exception: discard
    enviarEvento(EV_STATUS_VISTO, $(%* {"status": "success", "response": {"statusId": statusId, "chatId": chatId}}))
  else:
    try: adiarReciboStatusBanco(statusId, int64(epochTime()) + 30)
    except Exception: discard
    enviarErroStatus(EV_STATUS_VISTO, erro)

proc buscarCacheMidiaStatus(pastaCache, prefixo: string): string =
  if pastaCache.len == 0 or prefixo.len == 0 or not dirExists(pastaCache): return ""
  try:
    for f in walkFiles(pastaCache / (prefixo & ".*")):
      let baixo = f.toLowerAscii()
      if baixo.endsWith(".part") or baixo.endsWith(".tmp"): continue
      if getFileSize(f) > 64: return f
  except CatchableError: discard
  ""

proc buscarCacheStatusWpp*(messageId, pastaCache: string): string {.gcsafe.} =
  ## Verifica em disco se a mídia de um Status já está em cache sem bloquear ou chamar a rede.
  if messageId.len == 0: return ""
  buscarCacheMidiaStatus(pastaCache, nomeArquivoSeguro(messageId))

proc baixarMidiaStatusWpp*(chatId, messageId, pastaCache: string, erroOut: var string): string {.gcsafe.} =
  ## Baixa a mídia de um Status via WPPConnect (reutilizando `chamar` e o cache local) sem travar a UI
  ## e sem marcar visto antecipadamente (usado também no prefetch N+1).
  erroOut = ""
  if messageId.len == 0 or chatId.len == 0:
    erroOut = "Este Status não tem uma mídia válida."
    return ""
  let prefixo = nomeArquivoSeguro(messageId)
  let emCache = buscarCacheMidiaStatus(pastaCache, prefixo)
  if emCache.len > 0: return emCache

  try: createDir(pastaCache)
  except CatchableError:
    erroOut = "Não consegui criar a pasta de cache para a mídia."
    return ""

  var cfg = snapshotCfgStatus()
  if cfg.servidor.len == 0 or cfg.sessao.len == 0:
    erroOut = "Sessão do WhatsApp ainda não conectada."
    return ""
  if cfg.token.len == 0 and cfg.segredo.len > 0:
    let rt = chamar(cfg, HttpPost, "/api/" & cfg.sessao & "/" & cfg.segredo & "/generate-token", "{}", 10000)
    try:
      let tok = parseJson(rt.corpo){"token"}.getStr()
      if tok.len > 0:
        cfg.token = tok
        atualizarCfgStatus(cfg)
    except CatchableError: discard

  let corpo = %* {"messageId": messageId, "dir": pastaCache, "base": prefixo}
  var r = chamar(cfg, HttpPost, "/api/" & cfg.sessao & ROTA_STATUS_MEDIA, $corpo, 90000)
  if r.recebeu and r.codigo == 401 and cfg.segredo.len > 0:
    let rt = chamar(cfg, HttpPost, "/api/" & cfg.sessao & "/" & cfg.segredo & "/generate-token", "{}", 10000)
    try:
      let tok = parseJson(rt.corpo){"token"}.getStr()
      if tok.len > 0:
        cfg.token = tok
        atualizarCfgStatus(cfg)
        r = chamar(cfg, HttpPost, "/api/" & cfg.sessao & ROTA_STATUS_MEDIA, $corpo, 90000)
    except CatchableError: discard

  if falhou(r):
    let detalhe = detalheServidor(r)
    if r.codigo in [404, 410] or "expirad" in detalhe.toLowerAscii() or "não está mais disponível" in detalhe.toLowerAscii():
      erroOut = "A mídia expirou ou não está mais disponível no WhatsApp."
    elif not r.recebeu and r.erro.len > 0:
      erroOut = r.erro
    elif detalhe.len > 0:
      erroOut = detalhe
    else:
      erroOut = "Não consegui baixar a mídia deste Status."
    return ""

  try:
    let jr = parseJson(r.corpo)
    if jr{"status"}.getStr() == "success":
      let cam = jr{"response", "path"}.getStr()
      if cam.len > 0 and fileExists(cam): return cam
    let msg = jr{"message"}.getStr()
    erroOut = if msg.len > 0: msg else: "Não consegui abrir a mídia baixada."
  except CatchableError:
    erroOut = "Resposta inesperada ao baixar a mídia do Status."
  ""

