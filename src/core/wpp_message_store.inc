# Saves messages, tells the window and syncs the open chat.
# Part of wppapi.nim: included by it, does not compile alone. The order of the includes matters.

proc saveChange(chatId: string, change: ChatChange, after: seq[MsgInfo]): bool =
  ## Writes only what changed. A chat at the limit loses its oldest message at every new one: writing it all again
  ## took more than a second in a long chat, with the next messages waiting behind.
  if after.len == 0 or change.changed.len + change.removed.len == 0: return false
  try:
    gravarMsgsAlteradas(chatId, change.changed, change.removed)
    if chatId == chatEmMemoria: msgsEmMemoria = after
  except Exception:
    salvarCacheChat(chatId, after)      # banco sem UPSERT ou falha pontual: caminho completo
  true

proc sendChangeToWindow(chatId: string, change: ChatChange, after: seq[MsgInfo]) =
  if change.first <= 0: emitirListaMsgsParaGui(chatId, after)
  else: emitirCaudaMsgsParaGui(chatId, after, change.first - 1)

proc gravarMesclado(chatId: string, antigas, novas: seq[MsgInfo]): bool =
  ## Persiste `novas` (= mesclarMensagens sobre `antigas`) e mantém a memória da conversa aberta.
  ## Devolve true se algo mudou.
  saveChange(chatId, compareMessages(antigas, novas), novas)

proc gravarEAvisar(e: var Estado, chatId: string, antigas, novas: seq[MsgInfo]) =
  ## Para quem grava mensagens de uma conversa em segundo plano: se ela é a que está aberta e algo
  ## mudou, a tela recebe a lista (o laço da conversa aberta só avisa o que ELE mesmo mudou).
  let change = compareMessages(antigas, novas)
  if saveChange(chatId, change, novas) and chatId == e.chatId: sendChangeToWindow(chatId, change, novas)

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
    sendNewestToWindow(idAtual, emCache)
    if e.modo == mConectado and emCache.len > 0 and emCache.len < 100 and
       not e.histConcluidos.hasKey(idAtual) and idAtual notin histAutoPedido:
      histAutoPedido.incl idAtual
      let anc = msgMaisAntiga(idAtual)
      if anc.achou:
        discard solicitarHistoricoChat(e, idAtual, anc.id, anc.euMesmo, anc.t, 100)
