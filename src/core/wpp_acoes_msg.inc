# LiteZapp — Apagar, reagir e responder mensagens.
# Parte do wppapi.nim: é incluído por ele (include) e não compila sozinho. A ordem dos includes importa.

proc ocultarFixadas(chat: string, ids: seq[string]) {.gcsafe.}   # definida junto das demais rotinas de fixadas

proc cmdApagarMensagem(e: var Estado, payload: string) =
  let f = campos(payload, 3)
  if f.len < 3: return
  if offlineAgora(e): return
  let chatNorm = normalizarJid(f[0])
  let emCache = carregarCacheChat(chatNorm)
  var porId = initTable[string, MsgInfo]()
  for m in emCache:
    if m.id.len > 0: porId[m.id] = m
  garantirMeusIdsWpp(e)

  var total, falhas = 0
  var paraTodos, soMim: seq[string]
  let agoraMs = int64(epochTime() * 1000.0)
  for it in f[2].split(','):
    if it.len < 2: continue
    inc total
    let id = it[1 .. ^1]
    let m = porId.getOrDefault(id, MsgInfo())
    if it[0] == '1':
      let sender = if m.id.len == 0 or m.euMesmo: ""
                   else: e.msgRemetentes.getOrDefault(id, "")
      let req = neonizeRevokeMessage(chatNorm, sender, id)
      if req.erro.len > 0:
        inc falhas
        try: escreverLog("Revoke (" & chatNorm & "): " & req.erro)
        except Exception: discard
      else:
        paraTodos.add id
    else:
      let ts = if m.t > 0: m.t else: getTime().toUnix()
      let part = if ehGrupo(chatNorm) and not m.euMesmo: e.msgRemetentes.getOrDefault(id, "") else: ""
      let patch = codificarPatchDeleteMessageForMe(chatNorm, id, m.euMesmo, part, ts, true, agoraMs)
      let err = neonizeSendAppState(patch)
      if err.len > 0:
        inc falhas
        try: escreverLog("DeleteForMe (" & chatNorm & "): " & err)
        except Exception: discard
      else:
        soMim.add id

  for id in soMim:
    apagadasParaMim.add id
    try: apagarMensagemPorId(chatNorm, id)
    except Exception: discard
  var novo: seq[MsgInfo]
  for m in emCache:
    if m.id in soMim: continue
    var mm = m
    if m.id in paraTodos:
      mm.texto = TXT_APAGADA
      mm.ehAudio = false
      mm.duracao = 0
    novo.add mm
  salvarCacheChat(chatNorm, novo)
  if chatNorm == e.chatId: emitirListaMsgsParaGui(chatNorm, novo)
  if paraTodos.len + soMim.len > 0:
    ocultarFixadas(chatNorm, paraTodos & soMim)
    if novo.len > 0:
      let ult = novo[^1]
      let ultAutor = if (not ult.euMesmo) and ehGrupo(chatNorm): ult.remetente else: ""
      e.ultimasHist[chatNorm] = (limpar(limparMencoesNoTexto(ult.texto, nomesJidsGlobal, e.meusIds)),
                                 ult.euMesmo, ult.ack, ult.t, ultAutor,
                                 (if ult.euMesmo: "" else: e.msgRemetentes.getOrDefault(ult.id, "")), ult.duracao)
    else:
      e.ultimasHist.del(chatNorm)
    atualizarChats(e)

  if falhas > 0: enviarEvento(EV_ERRO, t("Falha ao apagar ", "Failed to delete ", "Error al eliminar ") & $falhas &
                            t(" de ", " of ", " de ") & $total & t(" mensagens.", " messages.", " mensajes."))
  else:
    enviarEvento(EV_APAGADO, (if total == 1: t("Mensagem apagada.", "Message deleted.", "Mensaje eliminado.")
                              else: $total & t(" mensagens apagadas.", " messages deleted.", " mensajes eliminados.")))
  e.ultimoMsgs = 0

# ---------------------------------------------------------------------------------------------
# Ações sobre mensagens (menu da tecla Aplicação).
# ---------------------------------------------------------------------------------------------

proc cmdReagir(e: var Estado, payload: string) =
  let f = campos(payload, 3)
  if f.len < 3: return
  let chatId = f[0]
  let msgId = f[1]
  let emoji = f[2]
  if offlineAgora(e): return
  # Remetente da mensagem: vazio = minha (BuildReaction monta a chave fromMe); grupo = participante.
  # Lido ANTES da atualização otimista abaixo, que já troca a reação em memória.
  let chatNorm = normalizarJid(chatId)
  var euMesmo = false
  var minhaAtual = ""
  for m in carregarCacheChat(chatId):
    if m.id == msgId:
      euMesmo = m.euMesmo
      minhaAtual = minhaReacaoNaMsg(m.reacoes)
      break
  let sender = if euMesmo: ""
               elif ehGrupo(chatNorm): e.msgRemetentes.getOrDefault(msgId, "")
               else: chatNorm
  # Mesmo emoji de novo = tirar a reação (como na tela); o WhatsApp remove com reação vazia.
  let emojiEnvio = if emoji.len > 0 and emoji == minhaAtual: "" else: emoji
  var reacaoAnterior = ""
  if chatId == chatEmMemoria:
    for m in msgsEmMemoria.mitems:
      if m.id == msgId:
        reacaoAnterior = m.reacoes
        m.reacoes = alternarReacaoMsg(m.reacoes, emoji).nova
        try: atualizarReacaoMsgBanco(chatId, msgId, m.reacoes)
        except Exception: discard
        if e.chatId == chatId:
          enviarEvento(EV_REACAO_MSG, chatId & SEP_CAMPO & msgId & SEP_CAMPO & m.reacoes)
        break
  let ret = if not euMesmo and sender.len == 0:
              PbSendMessageRet(erro: "autor da mensagem desconhecido")   # i18n-ok: internal error, only goes to the log
            else: neonizeReactMessage(chatNorm, sender, msgId, emojiEnvio)
  if ret.erro.len > 0:
    escreverLog("REAGIR (" & msgId & "): " & ret.erro)
    if chatId == chatEmMemoria:
      for m in msgsEmMemoria.mitems:
        if m.id == msgId:
          m.reacoes = reacaoAnterior
          try: atualizarReacaoMsgBanco(chatId, msgId, reacaoAnterior)
          except Exception: discard
          if e.chatId == chatId:
            enviarEvento(EV_REACAO_MSG, chatId & SEP_CAMPO & msgId & SEP_CAMPO & reacaoAnterior)
          break
    enviarEvento(EV_ERRO, t("Falha ao reagir.", "Failed to react.", "Error al reaccionar."))
  else:
    e.ultimoMsgs = 0

proc cmdResponder(e: var Estado, payload: string): ResEnvio =
  let f = payload.split(SEP_CAMPO)
  if f.len < 4 or f[3].len == 0: return reFalhou
  let chatId = f[0]
  let grupo = f[1] == "1"
  let quotedId = f[2]
  let msg = f[3]
  let mencoes = if f.len >= 5 and f[4].len > 0: parsearJidsCsv(f[4]) else: @[]
  let origem = if f.len >= 6: f[5] else: ""
  enviarMensagemNeonize(e, chatId, grupo, msg, quotedId, mencoes,
                          t("Falha ao responder.", "Failed to reply.", "Error al responder."),
                          t("Resposta enviada.", "Reply sent.", "Respuesta enviada."), origem)
