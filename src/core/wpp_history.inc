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

type MidiaPendente = tuple[t: int64, id, chatId: string, cat: CategoriaMidia]

var
  midiaFila {.threadvar.}: seq[MidiaPendente]
  midiaProxMontagem {.threadvar.}: float
  midiaPasso {.threadvar.}: float
  midiaFalhasSeguidas {.threadvar.}: int
  midiaDesistidas {.threadvar.}: HashSet[string]   ## expiradas no servidor: não tenta de novo em segundo plano
  midiaConexaoVista {.threadvar.}: int

proc montarFilaMidias(e: var Estado) =
  ## Só com "Baixar mídias automaticamente" marcada: mensagens de voz (até BOOT_MAX_BYTES_VOZ cada), imagens e
  ## documentos ainda não baixados, das conversas mais recentes. Vídeo só quando a pessoa pede. Ordem: conversa
  ## aberta primeiro; depois todas por data da mensagem, da mais recente para a mais antiga.
  midiaFila.setLen(0)
  var abertas, demais: seq[MidiaPendente]
  var ids: seq[string]
  if e.chatId.len > 0: ids.add e.chatId
  for c in e.chatsSync:
    if c.id != e.chatId: ids.add c.id
  var comMsgs = 0
  for chatId in ids:
    if comMsgs >= BOOT_CHATS_MIDIA: break
    var voz, imagens, docs = 0
    let msgs = try: carregarCacheChat(chatId) except Exception: @[]
    if msgs.len == 0: continue          # conversa sem mensagens guardadas não ocupa a cota
    inc comMsgs
    for i in countdown(msgs.high, 0):
      let m = msgs[i]
      if m.id.len == 0 or m.id.startsWith("sint:") or m.id in midiaDesistidas or midiaEmEspera(e, m.id): continue
      var cat: CategoriaMidia
      if not categoriaMidiaDe(m.tipo, m.ehAudio, cat): continue
      case cat
      of cmVoz: (if voz >= BOOT_MAX_VOZ: continue)
      of cmImagem: (if imagens >= BOOT_MAX_IMAGENS: continue)
      of cmDocumento: (if docs >= BOOT_MAX_DOCS: continue)
      else: continue                    # vídeo só sob demanda (arquivos grandes travariam a fila)
      if midiaJaNoCache(m.id): continue
      case cat
      of cmVoz: inc voz
      of cmImagem: inc imagens
      else: inc docs
      let item: MidiaPendente = (m.t, m.id, chatId, cat)
      if chatId == e.chatId: abertas.add item else: demais.add item
  demais.sort(proc (a, b: MidiaPendente): int = cmp(b.t, a.t))
  midiaFila = abertas & demais

proc tickMidias(e: var Estado) =
  ## Um download por vez, com pausa, para não atrasar envio e recebimento.
  ## Desligado nas Configurações (padrão): nada baixa sozinho; abrir a mídia continua baixando.
  if not baixarMidiasAuto():
    midiaFila.setLen(0)
    return
  if e.modo != mConectado or e.syncPrimeira or not temInternet() or haComandoPendente() or mediaDownloading: return
  let agora = epochTime()
  if e.conexaoSeq != midiaConexaoVista:
    midiaConexaoVista = e.conexaoSeq
    # Reconectou (ConnectedEv): falhas temporárias da queda não valem mais; remonta a fila já.
    var temporarias: seq[string]
    for id, t in e.midiaFalhou:
      if t <= agora + 1.0e8: temporarias.add id
    for id in temporarias: e.midiaFalhou.del id
    midiaFila.setLen(0)
    midiaProxMontagem = 0
    midiaPasso = 0
    midiaFalhasSeguidas = 0
  if agora < midiaPasso: return
  if midiaFila.len == 0:
    if agora < midiaProxMontagem: return
    midiaProxMontagem = agora + 120.0
    midiaFalhasSeguidas = 0
    montarFilaMidias(e)
    if midiaFila.len == 0: return
  let item = midiaFila[0]
  midiaFila.delete(0)
  midiaPasso = epochTime() + 1.5
  if midiaJaNoCache(item.id): return
  if item.cat == cmVoz:
    if tamanhoMidiaBytes(item.id) > BOOT_MAX_BYTES_VOZ:
      midiaDesistidas.incl item.id      # áudio grande: só baixa quando a pessoa der play
      return
  let voice = item.cat == cmVoz
  let id = item.id
  mediaDownloading = true
  downloadToCache(e, id, (if voice: tlAudioDownload else: tlFileDownload), false,
    proc (e: var Estado, path, mime, error: string) {.closure, gcsafe.} =
      mediaDownloading = false
      midiaPasso = epochTime() + 1.5
      if voice: audioDownloaded(id, true, path, mime, error)   # avisa a interface (transcrição/fila de áudio)
      if path.len == 0:
        if midiaExpirada(e, id): midiaDesistidas.incl id
        inc midiaFalhasSeguidas
      else: midiaFalhasSeguidas = 0
      if midiaFalhasSeguidas >= BOOT_MAX_FALHAS_SEGUIDAS:
        midiaFila.setLen(0)             # muitas falhas seguidas (rede ruim): tenta de novo na próxima montagem
        midiaPasso = epochTime() + 30.0)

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
  let midiaAtiva = baixarMidiasAuto() and (midiaFila.len > 0 or mediaDownloading)
  if midiaAtiva and not etapaMidiaAtiva:
    etapaMidiaAtiva = true
    reportDownloadStage(dsMediaStarted)
  elif not midiaAtiva and etapaMidiaAtiva:
    etapaMidiaAtiva = false
    reportDownloadStage(dsMediaDone)
