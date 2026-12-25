# Opens a chat.
# Part of wppapi.nim: included by it, does not compile alone. The order of the includes matters.

proc nomeRealDeLidGravado(e: var Estado, nome: string, memo: var Table[string, string]): string =
  ## Nome gravado que é só número: se esses dígitos forem de um @lid (não telefone), devolve o nome salvo
  ## ou o telefone real formatado; senão "" (fica como está).
  if nome.len == 0 or not pareceNumero(nome): return ""
  var dig = ""
  for c in nome:
    if c in Digits: dig.add c
  if dig.len < 8: return ""
  if memo.hasKey(dig): return memo[dig]
  let lid = dig & "@lid"
  result = if foneDoLid(e, lid).len > 0: resolverNomeContatoMsg(e, lid, "") else: ""
  if result == NOME_LID_DESCONHECIDO: result = ""
  memo[dig] = result

proc repararNomesLidGravados(e: var Estado, chatId: string, msgs: var seq[MsgInfo]) =
  ## Respostas e remetentes de grupo gravados antes desta versão guardaram os dígitos do @lid como nome.
  ## Corrige ao abrir a conversa e regrava só as mensagens alteradas.
  if not ehGrupo(chatId): return
  var memo = initTable[string, string]()
  var alteradas: seq[MsgInfo]
  for m in msgs.mitems:
    var mudou = false
    if not m.euMesmo:
      let r = nomeRealDeLidGravado(e, m.remetente, memo)
      if r.len > 0 and r != m.remetente: m.remetente = r; mudou = true
    if not m.citEu and m.citTipo.len > 0:
      let c = nomeRealDeLidGravado(e, m.citAutor, memo)
      if c.len > 0 and c != m.citAutor: m.citAutor = c; mudou = true
    if mudou: alteradas.add m
  if alteradas.len > 0:
    try: gravarMsgsAlteradas(chatId, alteradas)
    except CatchableError: discard
    if chatId == chatEmMemoria: esquecerMemoriaChat()

proc fillAudioLengths(chatId: string, msgs: var seq[MsgInfo]) =
  ## For the audio that was downloaded before the length was read from the file.
  var changed: seq[MsgInfo]
  for m in msgs.mitems:
    if fillAudioLength(m): changed.add m
  if changed.len == 0: return
  try: gravarMsgsAlteradas(chatId, changed)
  except CatchableError: registrarExcecao("Could not save the length of the audio")
  if chatId == chatEmMemoria: esquecerMemoriaChat()

proc emitirFonesDosLidsMencionados(e: var Estado, msgs: seq[MsgInfo]) =
  ## Mensagens já gravadas sem o nome dos mencionados: a tela recebe o telefone de cada @lid citado
  ## (base local do whatsmeow, sem rede) e mostra o nome salvo ou o número formatado.
  var pares: seq[string]
  var vistos: HashSet[string]
  for m in msgs:
    for mj in m.mencionados:
      let lid = normalizarJid(mj)
      if not lid.endsWith("@lid") or lid in vistos: continue
      vistos.incl lid
      let fone = resolverFoneDeLid(e, lid)
      if fone.len > 0: pares.add lid & SEP_CAMPO & normalizarJid(fone)
  if pares.len > 0: enviarEvento(EV_LID_FONES, pares.join($SEP_REG))

proc cmdAbrir(e: var Estado, payload: string) =
  let f = campos(payload, 3)
  if f.len < 3: return
  e.chatId = f[0]
  e.chatGrupo = f[1] == "1"
  e.chatNome = f[2]
  e.contagemMsgs = 50
  e.primeiroIdMsgs = ""
  e.emitirMsgsPendente = true          # a tela recebe a lista completa na 1ª sincronização
  e.ultimoMsgs = epochTime() + 1.5

  if e.histIniciado and not e.histConcluidos.hasKey(e.chatId):
    var nova: seq[string] = @[e.chatId]
    for x in e.histFila:
      if x != e.chatId: nova.add x
    e.histFila = nova
    e.histPassadas.del(e.chatId)

  e.presencaProx = 0
  e.ultimaAssinatura = 0
  e.ultimoTextoPres = ""

  if not ehGrupo(e.chatId):
    let tc = textoDoCache(idsDaPessoaPres(e, e.chatId), epochTime())
    if tc.len > 0: enviarEvento(EV_PRESENCA, e.chatId & SEP_CAMPO & tc)

  migrarAliasesLid(e, e.chatId)

  var emCache = carregarMsgsRecentes(e.chatId, 300)
  repararNomesLidGravados(e, e.chatId, emCache)
  fillAudioLengths(e.chatId, emCache)
  if emCache.len > 0:
    e.primeiroIdMsgs = emCache[0].id
  emitirListaMsgsParaGui(e.chatId, emCache)
  emitirFonesDosLidsMencionados(e, emCache)

  if ehGrupo(e.chatId):
    # Membros (cabeçalho, menções, Dados do grupo): o que já está em memória vai na hora; relê do servidor só
    # se a consulta tiver mais de 30 s (cmdParticipantesGrupo).
    cmdParticipantesGrupo(e, e.chatId)

  queueMedia(e, e.chatId, emCache)

  if e.modo != mConectado: return

  garantirMeusIdsWpp(e)
  if not e.chatGrupo:
    if ehMeuContato(e, e.chatId):
      registrarMeuId(e, e.chatId)
      emitirMeusIdsSeMudou(e)
  let chatNorm = normalizarJid(e.chatId)
  let tinhaNaoLidas = e.naoLidas.getOrDefault(e.chatId, 0) > 0 or
                      (e.chatsHist.hasKey(chatNorm) and e.chatsHist[chatNorm].unreadCount > 0'u32)
  if tinhaNaoLidas:
    var idsLidos: seq[string]
    var i = emCache.high
    let limite = max(0, emCache.len - 25)
    while i >= limite and idsLidos.len < 10:
      if not emCache[i].euMesmo and emCache[i].id.len > 0 and not isPlaceholder(emCache[i].tipo):
        idsLidos.add emCache[i].id
      dec i
    if idsLidos.len > 0:
      enviarReciboLeituraChat(e, e.chatId, idsLidos, played = false)
  e.naoLidas[e.chatId] = 0
  if e.chatsHist.hasKey(chatNorm) and (e.chatsHist[chatNorm].unreadCount > 0'u32 or e.chatsHist[chatNorm].markedAsUnread):
    var c = e.chatsHist[chatNorm]
    c.unreadCount = 0'u32
    c.markedAsUnread = false
    e.chatsHist[chatNorm] = c
    marcarChatsDirty(e)
