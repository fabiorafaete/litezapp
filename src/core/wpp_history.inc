# LiteZapp — Sincronização por conversa, histórico em segundo plano, busca e mais antigas.
# Parte do wppapi.nim: é incluído por ele (include) e não compila sozinho. A ordem dos includes importa.

var
  histUltimaAncora {.threadvar.}: Table[string, string]
  histSemCrescer {.threadvar.}: Table[string, int]

proc aprofundarHistorico(e: var Estado, c: ChatInfo, terminou: var bool): bool =
  ## Solicita páginas mais antigas do histórico ao aparelho principal via Neonize RequestHistorySync.
  terminou = false
  if e.modo != mConectado or not goRodando or not temInternet(): return false
  let anc = msgMaisAntiga(c.id)
  if not anc.achou:
    return false
  let prevAnc = histUltimaAncora.getOrDefault(c.id, "")
  if prevAnc == anc.id:
    let pedidoEm = histPedidoEm.getOrDefault(c.id, 0.0)
    if histRespostaEm.getOrDefault(c.id, 0.0) >= pedidoEm:
      # O celular respondeu e não veio nada mais antigo: só então a conversa conta como completa.
      let n = histSemCrescer.getOrDefault(c.id, 0) + 1
      histSemCrescer[c.id] = n
      if n >= 2:
        terminou = true
      return false
    # Sem resposta (celular sem internet, app fechado antes de chegar): não marca como completa
    # para sempre; pede de novo depois de 60 s.
    if epochTime() - pedidoEm < 60.0:
      return false
  let req = solicitarHistoricoChat(e, c.id, anc.id, anc.euMesmo, anc.t, 100)
  if req.erro.len == 0:
    histUltimaAncora[c.id] = anc.id
    histSemCrescer[c.id] = 0
    histPedidoEm[c.id] = epochTime()
    return true
  false

proc tickHistorico(e: var Estado) =
  if e.modo != mConectado or not temInternet() or haComandoPendente() or e.chatsSync.len == 0: return
  # Conversas antigas só depois de chegarem as mensagens acumuladas: abrir fica mais rápido.
  if emRajadaOffline(e): return
  let agora = epochTime()
  if agora < e.histPasso: return
  if not e.histIniciado:
    e.histIniciado = true
    e.histProx = 0
    e.histFila.setLen(0)
    e.histConcluidos = initTable[string, bool]()
    for id in histCarregar(): e.histConcluidos[id] = true
  if e.histFila.len == 0:
    if e.histProgIniciado and not e.histProgConcluidos:
      e.histProgConcluidos = true
      if e.histAnunciar: reportDownloadStage(dsChatsDone)
    # Nada pendente depois da sincronização inicial: avisa na hora, sem esperar os 120 s da próxima varredura.
    let concluirVazio = not e.syncPrimeira and e.histAnunciar and not e.histProgConcluidos and not e.histProgIniciado
    if agora < e.histProx and not concluirVazio: return
    e.histProx = agora + 120.0
    if e.chatId.len > 0 and not e.histConcluidos.hasKey(e.chatId) and
       e.histPassadas.getOrDefault(e.chatId, 0) < HIST_MAX_PASSADAS:
      e.histFila.add e.chatId
    for c in e.chatsSync:
      if c.id == e.chatId: continue
      if e.histConcluidos.hasKey(c.id): continue
      if e.histPassadas.getOrDefault(c.id, 0) >= HIST_MAX_PASSADAS: continue
      e.histFila.add c.id
    if e.histFila.len == 0:
      if e.histAnunciar and not e.syncPrimeira and not e.histProgConcluidos:
        e.histProgConcluidos = true
        reportDownloadStage(dsChatsDone)
      return
    if not e.histProgIniciado:
      e.histProgIniciado = true
      e.histProgConcluidos = false
      e.histProgTotal = e.histFila.len
      e.histProgFeitos = 0
      if e.histAnunciar: reportDownloadStage(dsChatsStarted)
  var tentativas = 0
  while e.histFila.len > 0 and tentativas < 50:
    inc tentativas
    let id = e.histFila[0]
    e.histFila.delete(0)
    if not msgMaisAntiga(id).achou:
      inc e.histProgFeitos
      continue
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
      inc e.histProgFeitos
    elif ok and e.histPassadas[id] < HIST_MAX_PASSADAS:
      e.histFila.add id
    elif ok:
      # já pegou as últimas 100: não pede de novo nem na próxima vez que abrir o programa
      histMarcar(id)
      e.histConcluidos[id] = true
      inc e.histProgFeitos
    if e.histProgIniciado and e.histProgTotal > 0:
      let feitosEst = min(e.histProgTotal, max(e.histProgFeitos, e.histProgTotal - e.histFila.len))
      let pct = min(99, max(1, (feitosEst * 100) div e.histProgTotal))
      if e.histAnunciar: reportDownloadStage(dsChatsProgress, pct)
    # Com a pausa, sobra tempo para enviar, receber e responder sem saturar a fila.
    e.histPasso = epochTime() + HIST_PAUSA_SEG
    return
  if e.histFila.len == 0:
    if e.histProgIniciado and not e.histProgConcluidos:
      e.histProgConcluidos = true
      if e.histAnunciar: reportDownloadStage(dsChatsDone)
    e.histPasso = epochTime() + 10.0

proc sendSearchResult(query: string, found: seq[string]) {.nimcall, gcsafe.} =
  enviarEvento(EV_BUSCA, query & SEP_GRUPO & found.join($SEP_REG))

proc cmdBuscar(e: var Estado, payload: string) =
  let consulta = payload.strip()
  let q = normalizarBusca(consulta)
  if q.len >= 2: startSearch(consulta, q, e.idsBusca, normalizarBusca, sendSearchResult)
  else: sendSearchResult(consulta, @[])

proc cmdMaisAntigas(e: var Estado) =
  if e.chatId.len == 0: return
  if offlineAgora(e): return
  let idChat = e.chatId
  let antes = e.primeiroIdMsgs
  let antesN = contarMsgsChat(idChat)
  sincronizarMensagensDoChat(e, true)
  let cresceu = e.primeiroIdMsgs != antes or contarMsgsChat(idChat) > antesN
  e.ultimoMsgs = epochTime()
  if e.syncOk and not cresceu:
    enviarEvento(EV_FIM_HISTORICO, idChat)

# ---------------------------------------------------------------- mídias em segundo plano (Neonize)

var
  midiaFila {.threadvar.}: seq[PendingMedia]
  midiaProxMontagem {.threadvar.}: float
  midiaPasso {.threadvar.}: float
  midiaFalhasSeguidas {.threadvar.}: int
  midiaDesistidas {.threadvar.}: HashSet[string]   ## expiradas no servidor: não tenta de novo em segundo plano
  midiaConexaoVista {.threadvar.}: int
  policySeen {.threadvar.}: DownloadPolicy

const
  VOICE_PAUSE = 0.2   ## seconds between two automatic downloads of voice messages
  FILE_PAUSE = 1.5

proc collectMedia(e: var Estado, chatId: string, msgs: seq[MsgInfo], policy: DownloadPolicy,
                  countSaved: bool): seq[PendingMedia] =
  ## What may download by itself, from the newest to the oldest, up to a limit of each kind.
  ## countSaved: what is already on the computer also counts in the limit.
  var counts: array[CategoriaMidia, int]
  for i in countdown(msgs.high, 0):
    let m = msgs[i]
    var cat: CategoriaMidia
    if m.id.len == 0 or m.id.startsWith("sint:") or
       not categoriaMidiaDe(messageKind(m.tipo, m.texto), m.ehAudio, cat): continue
    if not policy.allows(cat) or counts[cat] >= AUTO_MAX_PER_CHAT[cat]: continue
    if countSaved: inc counts[cat]
    if m.id in midiaDesistidas or midiaEmEspera(e, m.id) or m.id == autoVoice.id or m.id == autoFile.id or
       midiaJaNoCache(m.id): continue
    if not countSaved: inc counts[cat]
    result.add (m.t, m.id, chatId, cat)

proc queueMedia(e: var Estado, chatId: string, msgs: seq[MsgInfo]) =
  ## What just arrived and the latest of the chat that was opened go first. Voice messages are ready before the
  ## person plays them, like in WhatsApp. msgs: from the oldest to the newest.
  midiaFila.putFirst(collectMedia(e, chatId, msgs, downloadPolicy(), countSaved = true))

proc montarFilaMidias(e: var Estado, policy: DownloadPolicy) =
  ## Só com "Baixar mídias automaticamente" marcada: o que ainda não foi baixado das conversas mais recentes. Ordem:
  ## conversa aberta primeiro; depois todas por data da mensagem, da mais recente para a mais antiga.
  midiaFila.setLen(0)
  var abertas, demais: seq[PendingMedia]
  var ids: seq[string]
  if e.chatId.len > 0: ids.add e.chatId
  for c in e.chatsSync:
    if c.id != e.chatId: ids.add c.id
  var comMsgs = 0
  for chatId in ids:
    if comMsgs >= BOOT_CHATS_MIDIA: break
    let msgs = try: carregarCacheChat(chatId) except Exception: @[]
    if msgs.len == 0: continue          # conversa sem mensagens guardadas não ocupa a cota
    inc comMsgs
    let found = collectMedia(e, chatId, msgs, policy, countSaved = false)
    if chatId == e.chatId: abertas.add found else: demais.add found
  demais.sort(proc (a, b: PendingMedia): int = cmp(b.t, a.t))
  midiaFila = abertas & demais

proc stopUnwanted(policy: DownloadPolicy) =
  ## Stops the automatic download that the setting no longer allows. What the person also asked for goes on.
  for item in [autoVoice, autoFile]:
    if item.id.len == 0 or policy.allows(item.cat): continue
    if item.id notin stoppedDownloads and mediaWaiting.getOrDefault(item.id).len != 1: continue
    stoppedDownloads.incl item.id
    cancelDownloadTo(partialPath(item.id))

proc startAutoDownload(e: var Estado, item: PendingMedia) =
  let voice = item.cat == cmVoz
  let pause = if voice: VOICE_PAUSE else: FILE_PAUSE
  let id = item.id
  if voice: autoVoice = item else: autoFile = item
  downloadToCache(e, id, (if voice: tlAudioDownload else: tlAutoDownload), false,
    proc (e: var Estado, path, mime, error: string) {.closure, gcsafe.} =
      if voice: autoVoice.id = "" else: autoFile.id = ""
      midiaPasso = epochTime() + pause
      if voice: audioDownloaded(id, true, path, mime, error)   # avisa a interface (transcrição/fila de áudio)
      if path.len > 0: midiaFalhasSeguidas = 0
      elif midiaExpirada(e, id): midiaDesistidas.incl id       # expired: says nothing about the network
      else: inc midiaFalhasSeguidas
      if midiaFalhasSeguidas >= BOOT_MAX_FALHAS_SEGUIDAS:
        midiaFila.setLen(0)             # muitas falhas seguidas (rede ruim): tenta de novo na próxima montagem
        midiaFalhasSeguidas = 0
        midiaPasso = epochTime() + 30.0)

proc tickMidias(e: var Estado) =
  ## Um download de voz e um de arquivo por vez, com pausa, para não atrasar envio e recebimento.
  ## Desligado nas Configurações (padrão): só as mensagens de voz de queueMedia baixam sozinhas.
  let policy = downloadPolicy()
  if policy != policySeen:
    policySeen = policy
    midiaFila = afterPolicyChange(midiaFila, policy, e.chatId)
    midiaProxMontagem = epochTime() + 1.0   # the person may still be changing other items
    midiaPasso = 0
    midiaFalhasSeguidas = 0
  stopUnwanted(policy)
  if e.modo != mConectado or e.syncPrimeira or not temInternet() or haComandoPendente(): return
  let agora = epochTime()
  if e.conexaoSeq != midiaConexaoVista:
    midiaConexaoVista = e.conexaoSeq
    # Reconectou (ConnectedEv): falhas temporárias da queda não valem mais. A fila continua (o que chegou com o
    # programa fechado já está nela) e é remontada assim que esvaziar.
    var temporarias: seq[string]
    for id, t in e.midiaFalhou:
      if t <= agora + 1.0e8: temporarias.add id
    for id in temporarias: e.midiaFalhou.del id
    midiaProxMontagem = 0
    midiaPasso = 0
    midiaFalhasSeguidas = 0
  if agora < midiaPasso: return
  if midiaFila.len == 0:
    if not policy.everything or agora < midiaProxMontagem: return
    midiaProxMontagem = agora + 120.0
    midiaFalhasSeguidas = 0
    montarFilaMidias(e, policy)
    if midiaFila.len == 0: return
  let next = nextDownload(midiaFila, autoVoice.id.len > 0, autoFile.id.len > 0)
  if next < 0: return
  let item = midiaFila[next]
  midiaFila.delete(next)
  midiaPasso = epochTime() + (if item.cat == cmVoz: VOICE_PAUSE else: FILE_PAUSE)
  if midiaJaNoCache(item.id): return
  let limit = case item.cat
    of cmVoz: BOOT_MAX_BYTES_VOZ
    of cmAudio: AUTO_MAX_AUDIO_BYTES
    of cmVideo: AUTO_MAX_VIDEO_BYTES
    else: 0
  if limit > 0 and tamanhoMidiaBytes(item.id) > limit:
    midiaDesistidas.incl item.id        # grande: só baixa quando a pessoa der play
    return
  startAutoDownload(e, item)

var
  etapaMidiaAtiva {.threadvar.}: bool
  etapaDownloadAvisada {.threadvar.}: bool

proc reiniciarEtapaMidia() =
  ## Conexão nova: a tela voltou ao título normal quando a anterior caiu e precisa ser avisada de novo.
  etapaMidiaAtiva = false

proc avisarEtapaDownload(e: var Estado) =
  ## O título "baixando mídias" só existe com o download automático ligado e com fila de mídia.
  ## O fim das conversas, nas aberturas seguintes, continua avisando sem porcentagem.
  if e.modo != mConectado or e.syncPrimeira: return
  if not e.histAnunciar and not (e.histFila.len > 0) and e.histIniciado and not etapaDownloadAvisada:
    etapaDownloadAvisada = true
    reportDownloadStage(dsChatsDone)
  let midiaAtiva = baixarMidiasAuto() and (midiaFila.len > 0 or autoVoice.id.len > 0 or autoFile.id.len > 0)
  if midiaAtiva and not etapaMidiaAtiva:
    etapaMidiaAtiva = true
    reportDownloadStage(dsMediaStarted)
  elif not midiaAtiva and etapaMidiaAtiva:
    etapaMidiaAtiva = false
    reportDownloadStage(dsMediaDone)
