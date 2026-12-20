# Saves messages, tells the window and syncs the open chat.
# Part of wppapi.nim: included by it, does not compile alone. The order of the includes matters.

proc chaveDaMsg(m: MsgInfo): string =
  if m.id.len > 0: m.id
  else: $m.t & "_" & m.remetente & "_" & m.texto

proc msgIgual(a, b: MsgInfo): bool =
  a.texto == b.texto and a.ack == b.ack and a.tAck == b.tAck and a.t == b.t and
  a.duracao == b.duracao and a.ehAudio == b.ehAudio and a.tipo == b.tipo and
  a.hora == b.hora and a.remetente == b.remetente and a.euMesmo == b.euMesmo and
  a.mencionados == b.mencionados and a.mencoesNomes == b.mencoesNomes and
  a.citAutor == b.citAutor and a.citTexto == b.citTexto and
  a.citTipo == b.citTipo and a.citEu == b.citEu and
  a.transcricao == b.transcricao and a.reacoes == b.reacoes and a.remJid == b.remJid and a.citJid == b.citJid and a.citId == b.citId

proc gravarMesclado(chatId: string, antigas, novas: seq[MsgInfo]): bool =
  ## Persiste `novas` (= mesclarMensagens sobre `antigas`) e mantém a memória da conversa aberta.
  ## Só acrescentou/alterou mensagens: grava apenas essas (UPSERT). Alguma sumiu (apagada para mim,
  ## limite de mensagens, ligação duplicada): regrava a conversa inteira, como sempre foi.
  ## Devolve true se algo mudou.
  if novas.len == 0: return false
  var indice = initTable[string, int]()
  for i, m in antigas: indice[chaveDaMsg(m)] = i
  var mudadas: seq[MsgInfo]
  var reencontradas = 0
  for m in novas:
    let i = indice.getOrDefault(chaveDaMsg(m), -1)
    if i < 0: mudadas.add m
    else:
      inc reencontradas
      if not msgIgual(antigas[i], m): mudadas.add m
  if reencontradas < antigas.len:
    salvarCacheChat(chatId, novas)
    return true
  if mudadas.len == 0: return false
  try:
    gravarMsgsAlteradas(chatId, mudadas)
    if chatId == chatEmMemoria: msgsEmMemoria = novas
  except Exception:
    salvarCacheChat(chatId, novas)      # banco sem UPSERT ou falha pontual: caminho completo
  true

proc gravarEAvisar(e: var Estado, chatId: string, antigas, novas: seq[MsgInfo]) =
  ## Para quem grava mensagens de uma conversa em segundo plano: se ela é a que está aberta e algo
  ## mudou, a tela recebe a lista (o laço da conversa aberta só avisa o que ELE mesmo mudou).
  if gravarMesclado(chatId, antigas, novas) and chatId == e.chatId:
    emitirListaMsgsParaGui(chatId, novas)

proc esvaziarConversaLocal(chatId: string) =
  try: apagarConversaLocal(chatId)
  except Exception: registrarExcecao("Erro ao limpar a conversa apagada")
  if chatId == chatEmMemoria: msgsEmMemoria = @[]
  ausentesMsg.clear()

proc processarEventosNeonize(e: var Estado) {.gcsafe.}

proc migrarAliasesLid(e: Estado, chatId: string) {.gcsafe.} =
  ## Unifica registros locais antigos salvos sob `@lid` para o `chatId` canônico.
  let chatNorm = normalizarJid(chatId)
  for lidK, pnV in e.lidFone:
    if normalizarJid(pnV) == chatNorm:
      try: migrarChatIdBanco(lidK, chatNorm)
      except Exception: discard

proc solicitarHistoricoChat(e: Estado, chatId, msgId: string, fromMe: bool,
                            ts: int64, count: int = 100): PbSendMessageRet {.gcsafe.} =
  ## Pede histórico incremental ao dispositivo principal via Neonize e registra apenas erros.
  gravarLoteAberto()
  result = neonizeRequestHistorySync(chatId, msgId, fromMe, ts, count)
  if result.erro.len > 0:
    try: escreverLog("RequestHistorySync (" & chatId & "): " & result.erro)
    except Exception: discard

proc sincronizarMensagensDoChat(e: var Estado, forcarHistoricoAntigo: bool = false) =
  if e.chatId.len == 0: return
  let idAtual = e.chatId
  migrarAliasesLid(e, idAtual)
  var emCache: seq[MsgInfo]
  if idAtual == chatEmMemoria and not forcarHistoricoAntigo:
    emCache = msgsEmMemoria
  else:
    emCache = carregarMsgs(idAtual)
    chatEmMemoria = idAtual
    msgsEmMemoria = emCache
  if emCache.len > 0:
    e.primeiroIdMsgs = emCache[0].id
  e.syncOk = true
  if forcarHistoricoAntigo and e.modo == mConectado:
    let anc = msgMaisAntiga(idAtual)
    if anc.achou:
      let antesN = contarMsgsChat(idAtual)
      let antesPrim = e.primeiroIdMsgs
      let req = solicitarHistoricoChat(e, idAtual, anc.id, anc.euMesmo, anc.t, 100)
      if req.erro.len == 0:
        let t0 = epochTime()
        while epochTime() - t0 < 7.0:
          if encerrandoApp or haComandoPendente() or e.chatId != idAtual: break
          processarEventosNeonize(e)
          if contarMsgsChat(idAtual) > antesN or e.primeiroIdMsgs != antesPrim:
            break
          sleep(100)
      emCache = carregarMsgs(idAtual)
      chatEmMemoria = idAtual
      msgsEmMemoria = emCache
      if emCache.len > 0: e.primeiroIdMsgs = emCache[0].id
      e.emitirMsgsPendente = false
      emitirListaMsgsParaGui(idAtual, emCache)
      return
  if e.emitirMsgsPendente:
    e.emitirMsgsPendente = false
    emitirListaMsgsParaGui(idAtual, emCache)
    if e.modo == mConectado and emCache.len > 0 and emCache.len < 100 and
       not e.histConcluidos.hasKey(idAtual) and idAtual notin histAutoPedido:
      histAutoPedido.incl idAtual
      let anc = msgMaisAntiga(idAtual)
      if anc.achou:
        discard solicitarHistoricoChat(e, idAtual, anc.id, anc.euMesmo, anc.t, 100)
