# LiteZapp — Reconexão automática, atualização da lista de conversas e sincronização inicial (bootstrap).
# Parte do wppapi.nim: é incluído por ele (include) e não compila sozinho. A ordem dos includes importa.

proc atrasoReconexao(tentativa: int): float =
  const degraus = [2.0, 3.0, 5.0, 8.0, 12.0, 20.0, 30.0, 45.0, 60.0]
  degraus[min(max(tentativa, 1), degraus.len) - 1]

proc iniciarReconexao(e: var Estado, inicial: bool = false, msg: string = "") =
  if e.modo == mReconectando and not inicial: return
  e.modo = mReconectando
  e.reconInicial = inicial
  e.reconAvisou = false
  e.reconTent = 0
  e.reconStarts = 0
  e.reconFalhasSessao = 0
  e.reconInicio = epochTime()
  e.reconProx = 0
  e.reconStartEm = 0
  e.reconQrDesde = 0
  e.reconZumbiDesde = 0
  e.reconFaseDesde = 0
  e.reconStatus = ""
  e.reconForcar = false
  e.reconZumbis = 0
  e.reconMsg = if msg.len > 0: msg else: "Conexão com o WhatsApp perdida. Reconectando automaticamente."

proc offlineAgora(e: var Estado): bool =
  if e.modo == mReconectando:
    enviarEvento(EV_ERRO, "Reconectando ao WhatsApp. Tente novamente em alguns instantes.")
    return true
  false

proc limparConversasRemovidas(e: var Estado, chats: seq[ChatInfo]) =
  ## Conversa apagada no WhatsApp deixa de vir na lista: depois de 3 listas seguidas sem ela, as mensagens
  ## guardadas aqui são apagadas também. Roda no máximo a cada 20 s. Lista curta demais ou com muitas
  ## "faltas" de uma vez é tratada como resposta incompleta do servidor e não apaga nada.
  let agora = epochTime()
  if agora < proxLimpezaChats or agora - ultimaRetomadaEm < 90.0 or e.modo != mConectado: return
  if chats.len == 0 or chats.len >= MAX_CONVERSAS: return
  if e.chamada.ativo: return
  proxLimpezaChats = agora + 20.0
  var presentes = initHashSet[string]()
  for c in chats: presentes.incl c.id
  var faltando = initTable[string, int]()
  try:
    for id in idsChatsLocais():
      if ehCanal(id): continue          # canais vêm de outra rota; falha nela não apaga nada
      if id notin presentes: faltando[id] = chatsAusentes.getOrDefault(id, 0) + 1
  except Exception:
    return
  if faltando.len > 10 or faltando.len > max(2, chats.len div 3):
    chatsAusentes.clear()
    return
  var seguem = initTable[string, int]()
  for id, n in faltando:
    if n < 3:
      seguem[id] = n
      continue
    esvaziarConversaLocal(id)
    if id == e.chatId: emitirListaMsgsParaGui(id, @[])
  chatsAusentes = seguem

proc cmdParticipantesGrupo(e: var Estado, payload: string) {.gcsafe.}

proc aplicarChats(e: var Estado, chats: seq[ChatInfo]) =
  e.falhas = 0
  conciliarSilencio(e)       # silêncio confirmado pelo servidor deixa de ser "escolha local" (vale o que o celular mudar)
  conciliarFixadas(e)        # o mesmo para as conversas fixadas
  var chatsAtualizados = chats
  e.chatsSync = chatsAtualizados
  e.idsBusca.setLen(0)
  for c in chatsAtualizados: e.idsBusca.add c.id
  var avisos = 0
  for idxChat, c in chatsAtualizados:
    let antes = e.naoLidas.getOrDefault(c.id, 0)
    if (not e.primeiraLista) and c.naoLidas > antes and avisos < 3:
      inc avisos
      var ok2 = false
      let msgs = listarMsgs(e, c.id, ehGrupo(c.id), c.nome, ok2)
      if ok2 and msgs.len > 0:
        let emCache = carregarCacheChat(c.id)
        gravarEAvisar(e, c.id, emCache, mesclarMensagens(emCache, msgs))
        var ultimaIdx = -1
        for i in countdown(msgs.high, 0):
          if not msgs[i].euMesmo:
            ultimaIdx = i
            break
        if ultimaIdx >= 0:
          let mUlt = msgs[ultimaIdx]
          if ehGrupo(c.id) and mUlt.mencionados.len > 0 and not e.grupoParticipantes.hasKey(c.id):
            cmdParticipantesGrupo(e, c.id)
          let ultima = formatarNotificacaoMsg(mUlt, e.meusIds)
          if ultima.len > 0 and silencioEf(e, c.id) == 0 and not arquivadaEf(e, c.id):   # canal vem silenciado do WhatsApp; ativado, avisa como no celular   # silenciada ou arquivada: sem aviso nem som
            enviarEvento(EV_NOVA, limpar(c.id) & SEP_CAMPO & (if ehGrupo(c.id): "1" else: "0") & SEP_CAMPO &
                                  limpar(c.nome) & SEP_CAMPO & limpar(ultima))
          if mUlt.mencionados.len > 0 or mUlt.citTexto.len > 0 or mUlt.citAutor.len > 0:
            chatsAtualizados[idxChat].ultimaMsg = ultima
            chatsAtualizados[idxChat].ultimoAutor = ""
    elif (not e.primeiraLista) and c.id != e.chatId and
         (c.naoLidas > antes or c.t > e.tVisto.getOrDefault(c.id, c.t)):
      e.syncPendente = true
    e.tVisto[c.id] = c.t
    e.naoLidas[c.id] = c.naoLidas
  e.chatsSync = chatsAtualizados
  e.primeiraLista = false
  let payloadChats = montarPayloadChats(e, chatsAtualizados)
  if payloadChats != e.listaSalva:
    e.listaSalva = payloadChats
    salvarListaChats(payloadChats)
  e.chatsAplicadas = true
  limparConversasRemovidas(e, chatsAtualizados)
  enviarEvento(EV_CHATS, payloadChats)

proc atualizarChats(e: var Estado) =
  var ok = false
  let chats = listarChats(e, ok)
  if not ok:
    inc e.falhas
    if e.falhas >= 2 and e.modo == mConectado:
      iniciarReconexao(e)
    return
  aplicarChats(e, chats)

proc bootProgresso(ultimo: var int, pct: int, rotulo: string) =
  let p = max(1, min(100, pct))
  if p <= ultimo: return
  ultimo = p
  enviarEvento(EV_BOOT_PROGRESSO, $p & SEP_CAMPO & rotulo & " " & $p & "%")

proc candidatasMidia(chatId: string, msgs: seq[MsgInfo], jobs: var seq[Job],
                     dono: var Table[string, string]) =
  var voz, imagens, docs = 0
  for i in countdown(msgs.high, 0):
    let m = msgs[i]
    if m.id.len == 0: continue
    var cat: CategoriaMidia
    if not categoriaMidiaDe(m.tipo, m.ehAudio, cat): continue
    if cat == cmVoz:
      if voz >= BOOT_MAX_VOZ: continue
      inc voz
    elif cat == cmImagem:
      if imagens >= BOOT_MAX_IMAGENS: continue
      inc imagens
    elif cat == cmDocumento:
      if docs >= BOOT_MAX_DOCS: continue
      inc docs
    else:
      continue
    if midiaJaNoCache(m.id): continue
    jobs.add Job(tipo: tjMidia, id: m.id, cat: cat)
    dono[m.id] = chatId

proc executarBootstrap(e: var Estado): bool =
  var ok = false
  let chats = listarChats(e, ok)
  if not ok or chats.len == 0:
    return false

  aplicarChats(e, chats)

  var ultimoPct = 0
  bootProgresso(ultimoPct, 1, "Sincronizando conversas")

  var nomes = initTable[string, string]()
  var tChat = initTable[string, int64]()
  var posicao = initTable[string, int]()
  for i, c in chats:
    nomes[c.id] = c.nome
    tChat[c.id] = c.t
    posicao[c.id] = i

  let jaSync = carregarSyncEstado()
  var jobs: seq[Job]
  var feitos = 0
  var retomadas: seq[string]
  for c in chats:
    if jaSync.hasKey(c.id) and chatTemMensagens(c.id):
      inc feitos
      if posicao.getOrDefault(c.id, high(int)) < BOOT_CHATS_MIDIA: retomadas.add c.id
    else: jobs.add Job(tipo: tjMensagens, id: c.id, grupo: ehGrupo(c.id), rodadas: BOOT_RODADAS_HIST)

  var midiaJobs: seq[Job]
  var donoMidia = initTable[string, string]()
  var lote: seq[LoteChat]
  var acumulado, sucessos, falhasSeguidas = 0
  var abortou = false
  var falhaGravar = false
  var saida: seq[Resultado]

  if jobs.len > 0:
    let pool = novoPool(e.cfg.servidor, e.cfg.sessao, e.cfg.token, jobs, BOOT_THREADS)
    try:
      while restantes(pool) > 0:
        if encerrandoApp or haComandoPendente():
          abortou = true
          break
        saida.setLen(0)
        if coletar(pool, saida) == 0:
          sleep(15)
          continue
        for r in saida:
          let job = jobs[r.indice]
          inc feitos
          var gravou = false
          if r.ok:
            try:
              let msgs = parsearArrayMsgs(parseJson(r.dado), job.grupo,
                                          nomes.getOrDefault(job.id, parteUsuario(job.id)),
                                          e.meusIds, nomesJidsGlobal)
              let consolidadas = mesclarMensagens(@[], msgs)
              var ultimoT = tChat.getOrDefault(job.id, 0'i64)
              if consolidadas.len > 0: ultimoT = max(ultimoT, consolidadas[^1].t)
              lote.add LoteChat(chatId: job.id, msgs: consolidadas, ultimoT: ultimoT)
              acumulado += consolidadas.len
              if posicao.getOrDefault(job.id, high(int)) < BOOT_CHATS_MIDIA:
                candidatasMidia(job.id, consolidadas, midiaJobs, donoMidia)
              gravou = true
            except Exception:
              discard
          if gravou:
            inc sucessos
            falhasSeguidas = 0
          else:
            inc falhasSeguidas
          bootProgresso(ultimoPct, 1 + (feitos * (BOOT_PCT_TEXTO - 1)) div max(chats.len, 1),
                        "Sincronizando conversas")
        if acumulado >= BOOT_FLUSH_MSGS:
          gravarLote(lote)
          lote.setLen(0)
          acumulado = 0
        if falhasSeguidas >= BOOT_MAX_FALHAS_SEGUIDAS:
          abortou = true
          break
    finally:
      try: gravarLote(lote)
      except Exception:
        falhaGravar = true
        registrarExcecao("Gravação do lote da sincronização falhou")
      lote.setLen(0)
      acumulado = 0
      encerrar(pool)

  if not abortou:
    for id in retomadas:
      try: candidatasMidia(id, carregarCacheChat(id), midiaJobs, donoMidia)
      except Exception: discard

  if not abortou and midiaJobs.len > 0:
    let pool = novoPool(e.cfg.servidor, e.cfg.sessao, e.cfg.token, midiaJobs, BOOT_THREADS)
    var regs: seq[RegMidia]
    var feitosM = 0
    try:
      while restantes(pool) > 0:
        if encerrandoApp or haComandoPendente():
          abortou = true
          break
        saida.setLen(0)
        if coletar(pool, saida) == 0:
          sleep(15)
          continue
        for r in saida:
          inc feitosM
          if r.ok:
            let job = midiaJobs[r.indice]
            var tam = 0'i64
            try: tam = getFileSize(caminhoAbsoluto(r.dado))
            except Exception: discard
            regs.add RegMidia(msgId: job.id, chatId: donoMidia.getOrDefault(job.id, ""),
                              categoria: nomePasta(job.cat), caminho: r.dado, bytes: tam)
          bootProgresso(ultimoPct,
                        BOOT_PCT_TEXTO + (feitosM * (99 - BOOT_PCT_TEXTO)) div midiaJobs.len,
                        "Baixando mídias")
        if regs.len >= 100:
          registrarMidias(regs)
          regs.setLen(0)
    finally:
      try: registrarMidias(regs)
      except Exception:
        falhaGravar = true
        registrarExcecao("Registro das mídias falhou")
      regs.setLen(0)
      encerrar(pool)

  if abortou or falhaGravar or (jobs.len > 0 and sucessos == 0): return false
  marcarBootstrapConcluido()
  bootProgresso(ultimoPct, 100, "Sincronização concluída")
  true
