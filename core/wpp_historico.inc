# LiteZapp — Sincronização por conversa, histórico em segundo plano, busca e mais antigas.
# Parte do wppapi.nim: é incluído por ele (include) e não compila sozinho. A ordem dos includes importa.

proc primeiroT(l: seq[MsgInfo]): int64 =
  for m in l:
    if m.t > 0: return m.t
  0

proc sincronizarUmaConversa(e: var Estado, c: ChatInfo, completo: bool, tAnterior: int64,
                            ok: var bool, ultimoT: var int64): seq[string] =
  let grupo = ehGrupo(c.id)
  let emCache = carregarCacheChat(c.id)
  var recebidas: seq[MsgInfo]
  ok = false
  var okLote = false
  if completo:
    let idEnc = encodeUrl(c.id, usePlus = false)
    let grpStr = if grupo: "true" else: "false"
    var anterior = 0
    var semCrescer = 0
    for rodada in 1 .. SYNC_RODADAS_HIST:
      if rodada > 1 and haComandoPendente(): break     # enviar/receber tem prioridade sobre o histórico
      let rl = api(e, HttpGet, rotaBase(e) & "/load-messages-in-chat/" & idEnc & "?isGroup=" & grpStr, "", 15000)
      if not falhou(rl): sleep(500)
      let lote = listarMsgs(e, c.id, grupo, c.nome, okLote, min(max(anterior, 100) + 600, LIMITE_PEDIDO))
      if not okLote: break
      ok = true
      recebidas = lote
      if falhou(rl): break
      if lote.len <= anterior:
        inc semCrescer
        if semCrescer >= 2: break
      else:
        semCrescer = 0
      anterior = max(anterior, lote.len)
  else:
    var cont = 100
    while true:
      let lote = listarMsgs(e, c.id, grupo, c.nome, okLote, cont)
      if not okLote: break
      ok = true
      recebidas = lote
      if emCache.len == 0 or lote.len == 0 or primeiroT(lote) <= tAnterior or cont >= 900: break
      cont *= 3
  if not ok: return

  let consolidadas = mesclarMensagens(emCache, recebidas)
  gravarEAvisar(e, c.id, emCache, consolidadas)
  ultimoT = c.t
  if consolidadas.len > 0: ultimoT = max(ultimoT, consolidadas[^1].t)

  for i in countdown(consolidadas.high, 0):
    let m = consolidadas[i]
    if m.t <= tAnterior: break
    if m.ehAudio and m.id.len > 0 and not midiaJaNoCache(m.id):
      result.add m.id
      if result.len >= SYNC_MAX_MIDIAS: break

proc aprofundarHistorico(e: var Estado, c: ChatInfo, terminou: var bool): bool =
  terminou = false
  let grupo = ehGrupo(c.id)
  let idEnc = encodeUrl(c.id, usePlus = false)
  let grpStr = if grupo: "true" else: "false"
  let emCache = carregarCacheChat(c.id)
  var recebidas: seq[MsgInfo]
  var anterior = 0
  var semCrescer = 0
  var leu = false
  for rodada in 1 .. HIST_RODADAS_PASSO:
    if rodada > 1 and haComandoPendente(): break
    let rl = api(e, HttpGet, rotaBase(e) & "/load-messages-in-chat/" & idEnc & "?isGroup=" & grpStr, "", 15000)
    if not falhou(rl): sleep(900)
    var okLote = false
    let lote = listarMsgs(e, c.id, grupo, c.nome, okLote,
                          min(max(anterior, emCache.len) + 600, LIMITE_PEDIDO))
    if not okLote: break
    leu = true
    recebidas = lote
    if falhou(rl): break
    if lote.len <= anterior:
      inc semCrescer
      if semCrescer >= 3:
        terminou = true
        break
    else:
      semCrescer = 0
    anterior = max(anterior, lote.len)
  if not leu: return false
  gravarEAvisar(e, c.id, emCache, mesclarMensagens(emCache, recebidas))
  true

proc tickHistorico(e: var Estado) =
  if e.modo != mConectado or haComandoPendente() or e.chatsSync.len == 0: return
  let agora = epochTime()
  if agora < e.histPasso: return
  if not e.histIniciado:
    e.histIniciado = true
    e.histProx = 0
    e.histFila.setLen(0)
    e.histConcluidos = initTable[string, bool]()
    for id in histCarregar(): e.histConcluidos[id] = true
  if e.histFila.len == 0:
    if agora < e.histProx: return
    e.histProx = agora + 120.0
    if e.chatId.len > 0 and not ehCanal(e.chatId) and not e.histConcluidos.hasKey(e.chatId) and
       e.histPassadas.getOrDefault(e.chatId, 0) < HIST_MAX_PASSADAS:
      e.histFila.add e.chatId
    for c in e.chatsSync:
      if c.id == e.chatId: continue
      if ehCanal(c.id): continue           # canal: atualizações antigas só quando o usuário pede (rola até o topo)
      if e.histConcluidos.hasKey(c.id): continue
      if e.histPassadas.getOrDefault(c.id, 0) >= HIST_MAX_PASSADAS: continue
      e.histFila.add c.id
    if e.histFila.len == 0: return
  let id = e.histFila[0]
  e.histFila.delete(0)
  var info = ChatInfo(id: id, nome: parteUsuario(id))
  for c in e.chatsSync:
    if c.id == id:
      info = c
      break
  e.histPassadas[id] = e.histPassadas.getOrDefault(id, 0) + 1
  var terminou = false
  let ok = aprofundarHistorico(e, info, terminou)
  if terminou:
    histMarcar(id)
    e.histConcluidos[id] = true
  elif ok and e.histPassadas[id] < HIST_MAX_PASSADAS:
    e.histFila.add id
  # Sem respiro, o laço martelava o servidor/Chromium sem parar (até 8 rodadas por conversa, uma
  # conversa atrás da outra). Com a pausa, sobra tempo para enviar, receber e responder.
  e.histPasso = epochTime() + HIST_PAUSA_SEG

proc tickSync(e: var Estado) {.gcsafe.} =
  if not e.syncAtiva:
    if not (e.syncPendente and e.chatsSync.len > 0):
      tickHistorico(e)
      return
    e.syncPendente = false
    e.syncT = carregarSyncEstado()
    e.syncFila.setLen(0)
    e.syncMidias.setLen(0)
    var semEntrada = 0
    for c in e.chatsSync:
      let conhecida = e.syncT.hasKey(c.id)
      if not conhecida: inc semEntrada
      if conhecida and e.syncT[c.id] >= c.t and chatTemMensagens(c.id): continue
      e.syncFila.add c.id
    if e.syncFila.len == 0:
      e.syncAvisaFim = false
      return
    e.syncPrimeira = semEntrada >= 3
    e.syncMostrar = e.syncPrimeira or (not e.syncJaRodou) or e.syncFila.len >= SYNC_MIN_PROGRESSO
    e.syncJaRodou = true
    e.syncTotal = e.syncFila.len
    e.syncFeitos = 0
    e.syncAvisou = false
    e.syncUltimoPct = 0
    e.syncInicio = epochTime()
    e.syncAtiva = true
    e.syncFimFalar = e.syncAvisaFim and not e.syncPrimeira
    e.syncAvisaFim = false
    if e.syncPrimeira: enviarEvento(EV_PROGRESSO, "Baixando todas as conversas. Você pode continuar usando o aplicativo.")
    return

  if haComandoPendente(): return
  let agora = epochTime()
  let pct = min(99, (e.syncFeitos * 100) div max(e.syncTotal, 1))
  if pct > e.syncUltimoPct and (e.syncMostrar or agora - e.syncInicio >= SYNC_AVISO_SEG):
    e.syncUltimoPct = pct
    e.syncAvisou = true
    if e.syncPrimeira: enviarEvento(EV_PROGRESSO, "Baixando conversas " & $pct & "%")

  if e.syncMidias.len > 0:
    let id = e.syncMidias[0]
    e.syncMidias.delete(0)
    cmdBaixarAudio(e, id, true)
    if e.midiaFalhou.hasKey(id): inc e.syncFalhasMidia
    else: e.syncFalhasMidia = 0
    if e.syncFalhasMidia >= SYNC_MAX_FALHAS_MIDIA: e.syncMidias.setLen(0)
    if e.syncMidias.len == 0: inc e.syncFeitos
    return

  if e.syncFila.len > 0:
    let id = e.syncFila[0]
    e.syncFila.delete(0)
    var info = ChatInfo(id: id, nome: parteUsuario(id))
    for c in e.chatsSync:
      if c.id == id:
        info = c
        break
    let completo = not (e.syncT.hasKey(id) and chatTemMensagens(id))
    let tAnt = if completo: 0'i64 else: e.syncT[id]
    var ok = false
    var ultimoT = 0'i64
    let midias = sincronizarUmaConversa(e, info, completo, tAnt, ok, ultimoT)
    if ok:
      e.syncT[id] = ultimoT
      salvarSyncEstado({id: ultimoT}.toTable)
      if midias.len > 0:
        e.syncMidias = midias
        e.syncFalhasMidia = 0
        return
    inc e.syncFeitos
    return

  e.syncAtiva = false
  if e.syncPrimeira: enviarEvento(EV_PROGRESSO, "Download das conversas concluído.")
  elif e.syncFimFalar: enviarEvento(EV_PROGRESSO, "Mensagens atualizadas.")
  e.syncFimFalar = false

proc cmdBuscar(e: var Estado, payload: string) =
  let consulta = payload.strip()
  let q = normalizarBusca(consulta)
  var achados: seq[string]
  if q.len >= 2:
    let casam = chatsComTexto(q, normalizarBusca)
    for id in e.idsBusca:
      if id in casam: achados.add id
  enviarEvento(EV_BUSCA, consulta & SEP_GRUPO & achados.join($SEP_REG))

proc cmdMaisAntigas(e: var Estado) =
  if e.chatId.len == 0: return
  if offlineAgora(e): return
  let idChat = e.chatId
  let antes = e.primeiroIdMsgs
  let antesN = contarMsgsChat(idChat)
  var cresceu = false
  for tentativa in 1 .. 3:
    e.contagemMsgs = min(max(e.contagemMsgs, contarMsgsChat(idChat)) + 500, LIMITE_PEDIDO)
    sincronizarMensagensDoChat(e, true)
    if not e.syncOk: break
    if e.primeiroIdMsgs != antes or contarMsgsChat(idChat) > antesN:
      cresceu = true
      break
    if tentativa < 3: sleep(1200)
  e.ultimoMsgs = epochTime()
  if e.syncOk and not cresceu:
    enviarEvento(EV_FIM_HISTORICO, idChat)
