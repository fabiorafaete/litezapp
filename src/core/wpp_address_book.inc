# Address book: reading, saving and removing contacts.
# Part of wppapi.nim: included by it, does not compile alone. The order of the includes matters.

const META_LIDS_CONTATOS_REMOVIDOS = "contatos_lid_removidos"

proc carregarLidsContatosRemovidos(): HashSet[string] =
  result = initHashSet[string]()
  try:
    for linha in metaLer(META_LIDS_CONTATOS_REMOVIDOS).splitLines():
      let lid = normalizarJidContato(linha)
      if lid.endsWith("@lid"): result.incl lid
  except Exception: discard

proc gravarLidsContatosRemovidos(lids: HashSet[string]) =
  var linhas: seq[string]
  for l in lids:
    if l.endsWith("@lid"): linhas.add l
  try: metaGravar(META_LIDS_CONTATOS_REMOVIDOS, linhas.join("\n"))
  except Exception: discard

proc registrarLidsContatosRemovidos(ids: openArray[string]) =
  var lids = carregarLidsContatosRemovidos()
  var mudou = false
  for raw in ids:
    let j = normalizarJidContato(raw)
    if j.endsWith("@lid") and j notin lids:
      lids.incl j
      mudou = true
  if mudou: gravarLidsContatosRemovidos(lids)

proc limparLidsContatosRemovidos(ids: openArray[string]) =
  var lids = carregarLidsContatosRemovidos()
  if lids.len == 0: return
  var mudou = false
  for raw in ids:
    let j = normalizarJidContato(raw)
    if j.endsWith("@lid") and j in lids:
      lids.excl j
      mudou = true
  if mudou: gravarLidsContatosRemovidos(lids)

proc hasMuseSupportAnnouncement(): bool =
  ## Fallback when GetBotListV2/WASA secret hasn't reported Muse yet, but WhatsApp Support already sent
  ## the announcement message in the local database.
  try:
    for row in messagesWhere(
        "chat_id IN ('0@c.us','0@s.whatsapp.net','16505361212@c.us','16505361212@s.whatsapp.net') AND lower(texto) LIKE '%muse%'",
        "", 10):
      if messageMentionsMuse(row.msg.texto):
        return true
  except Exception:
    discard
  false

proc syncEnabledBots(e: var Estado) =
  ## Fetches bots enabled for this account (such as Muse) once per connection, registers their names,
  ## and notifies the UI whether Muse is available.
  if e.modo != mConectado or e.botsLoaded: return
  e.botsLoaded = true
  try:
    let ret = neonizeEnabledBots()
    if ret.erro.len > 0:
      escreverLog("GetBotListV2 failed: " & ret.erro)
    e.enabledBots = ret.bots
    var hasMuse = false
    for b in e.enabledBots:
      if isMuseBot(b.jid):
        hasMuse = true
        break
    if not hasMuse and hasMuseSupportAnnouncement():
      e.enabledBots.add (jid: MUSE_BOT_JID, name: "Muse")
      hasMuse = true
    for b in e.enabledBots:
      registrarNomeComercial(b.jid, b.name)
      adicionarMapaNomes(nomesJidsGlobal, b.jid, b.name)
    enviarEvento(EV_MUSE_AVAILABLE, if hasMuse: "1" else: "0")
  except Exception:
    discard

var nomesVerifConsultados {.threadvar.}: HashSet[string]

proc buscarNomesComerciais(e: var Estado) =
  ## Conversas sem nome salvo: consulta GetUserInfo para obter o nome verificado
  ## de contas comerciais (ex.: "Amazon Brasil"), como o WhatsApp oficial exibe.
  if e.modo != mConectado: return
  var pend: seq[string]
  var vistos = initHashSet[string]()
  var ids: seq[string]
  for k in e.chatsHist.keys: ids.add k
  for k in e.ultimasHist.keys: ids.add k
  block coleta:
    for raw in ids:
      let j = normalizarJid(raw)
      if j.len == 0 or j in vistos or j in nomesVerifConsultados or ehGrupo(j) or
         j.endsWith("@broadcast") or j.endsWith("@newsletter") or ehMeuContato(e, j):
        continue
      vistos.incl j
      if nomeComercialDe(j).len > 0: continue
      let reg = buscarRegistroAgenda(e.contatosAgenda, j, parteUsuario(j), e.lidFone)
      if reg.nomeSalvo.len > 0: continue
      pend.add j
      if pend.len >= 300: break
  var i = 0
  while i < pend.len:
    let lote = pend[i ..< min(i + 50, pend.len)]
    for j in lote: nomesVerifConsultados.incl j
    try:
      for (jid, nome) in neonizeNomesVerificados(lote):
        registrarNomeComercial(jid, nome)
        let jn = normalizarJid(jid)
        if jn.endsWith("@lid") and e.lidFone.hasKey(jn):
          registrarNomeComercial(e.lidFone[jn], nome)
        adicionarMapaNomes(nomesJidsGlobal, jn, nome)
    except Exception: discard
    i += 50

var nomesReemitidos {.threadvar.}: string
  ## conversa + nomes novos que já foram reenviados à tela: a mesma mudança não vai duas vezes (a agenda é
  ## relida a cada PushName/ContactSync e o cache continua com o nome da época da mensagem).

proc reemitirChatComOculto(e: var Estado) =
  ## Contatos ou participantes chegaram depois de a conversa aberta ir para a tela (ela abre com as mensagens
  ## gravadas, antes de conectar): se ela mostrava algum número mascarado, ou se agora se conhece o nome salvo
  ## ou o nome de perfil (novo ou trocado) ou o telefone de quem enviou, vai de novo com os nomes de agora.
  if e.chatId.len == 0: return
  let msgs = carregarCacheChat(e.chatId)
  var memo = initTable[string, string]()
  var mudou = false
  for m in msgs:
    if (not m.euMesmo and ehNumeroOculto(m.remetente)) or (not m.citEu and ehNumeroOculto(m.citAutor)):
      sendNewestToWindow(e.chatId, msgs)
      return
    if m.euMesmo or m.remJid.len == 0 or memo.hasKey(m.remJid): continue
    memo[m.remJid] = nomeAtualDoJid(m.remJid)
    let agora = lerNome(memo[m.remJid])
    let gravado = lerNome(m.remetente)
    if agora.salvo != gravado.salvo and agora.salvo.len > 0 or
       agora.salvo.len == 0 and (agora.perfil.len > 0 and agora.perfil != gravado.perfil or
                                 agora.fone.len > 0 and gravado.fone.len == 0):
      mudou = true
  if not mudou: return
  var assinatura = e.chatId
  for jid, nome in memo: assinatura.add "\x1c" & jid & "=" & nome
  if assinatura == nomesReemitidos: return
  nomesReemitidos = assinatura
  sendNewestToWindow(e.chatId, msgs)

const META_COPIA_AGENDA = "agenda_copia_pedida_2"
  ## no banco: some ao desconectar o aparelho (limparTudoLocal). "_2": a marca antiga foi gravada quando a cópia
  ## ainda era descartada pelo whatsmeow (versão igual à da base); vale pedir mais uma vez.

var
  agendaPedidaEm {.threadvar.}: float    ## última vez que a agenda foi pedida ao celular
  agendaPedidas {.threadvar.}: int       ## quantas vezes nesta sessão

proc copiaAgendaJaPedida(): bool =
  try: metaLer(META_COPIA_AGENDA) == "1"
  except Exception: true   # sem banco não há onde marcar: não arrisca pedir em toda conexão

proc pedirAgendaAoCelular(e: Estado, totalContatos, salvos: int) =
  ## A agenda (FullName/FirstName) vem no pacote de AppState "critical_unblock_low", que muitas vezes chega
  ## incompleto (visto: 195 nomes salvos, contra 926 da cópia completa) ou é recusado na verificação
  ## ("mismatching LTHash"). Pede ao celular a cópia completa (recuperação, como o WhatsApp Web); o whatsmeow
  ## a aplica (mesmo na versão igual à da base: whatsmeow-lz) e o evento 56 relê a agenda. Só depois da
  ## sincronização inicial: durante ela a agenda ainda está vazia por natureza, e o pedido disputava com os
  ## pacotes que o celular manda logo após o pareamento (Status, nomes de perfil, histórico recente). Pede:
  ##  - uma vez por pareamento;
  ##  - sem nenhum nome salvo: no máximo a cada 2 min e 5 vezes por sessão.
  if totalContatos == 0 or agendaPedidas >= 5 or e.modo != mConectado or e.syncPrimeira: return
  let agora = epochTime()
  if agendaPedidaEm > 0.0 and agora - agendaPedidaEm < 120.0: return
  if salvos > 0 and copiaAgendaJaPedida(): return
  agendaPedidaEm = agora
  inc agendaPedidas
  let err = neonizePedirRecuperacaoAppState("critical_unblock_low", int64(agora))
  if err.len > 0:
    try: escreverLog("Agenda: falha ao pedir a cópia completa ao celular: " & err)
    except Exception: discard
    return
  try: logInfo("Agenda com " & $salvos & " nomes salvos: cópia completa pedida ao celular.")
  except Exception: discard
  try: metaGravar(META_COPIA_AGENDA, "1")
  except Exception: discard

proc esquecerNomesDaConta() =
  ## Desconectar o aparelho: sai da memória tudo o que se sabia de nomes e números da conta (o banco é apagado
  ## à parte). Sem isso, o novo pareamento herdava caches antigos (nomes comerciais, mascarados, perfis
  ## gravados) e o limite de pedidos da agenda já gasto.
  nomesJidsGlobal.clear()
  contatosAgendaGlobal.clear()
  meuNomeWpp = ""
  lidFoneGlobal.clear()
  lidDoFoneGlobal.clear()
  lidFoneIndexados = 0
  lidFalhou.clear()
  ocultoDoLid.clear()
  lidsDoOculto.clear()
  lidsNoGrupo.clear()
  ocultoNoGrupo.clear()
  nomesCelularGlobal.clear()
  nomesComerciais.clear()
  nomesComerciaisLidos = false
  perfisGravados.clear()
  perfisGravadosLidos = false
  nomesVerifConsultados.clear()
  nomesReemitidos = ""
  agendaPedidas = 0
  agendaPedidaEm = 0.0

proc atualizarAgendaContatos(e: var Estado, forcar: bool = false) {.gcsafe.} =
  ## Sincroniza contatos via Neonize GetAllContacts() + inline/pushnames de HistorySyncEv,
  ## garantindo prioridade de nome salvo na agenda > perfil > número.
  if e.modo != mConectado: return
  let agora = epochTime()
  if not forcar and e.agendaAtualizadaEm > 0.0 and agora - e.agendaAtualizadaEm < 300.0:
    return
  e.agendaRecarregarEm = 0.0   # esta releitura já cobre a que estava marcada
  e.perfisTelaEm = 0.0         # e também leva os perfis novos para a tela
  let ignorarLids = carregarLidsContatosRemovidos()
  var novos = initTable[string, RegistroContato]()
  var foneToLid = initTable[string, string]()
  for lidKey, pnVal in e.lidFone:
    let pNorm = normalizarJid(pnVal)
    if pNorm.len > 0 and lidKey.endsWith("@lid"):
      foneToLid[pNorm] = lidKey

  let ret = neonizeGetAllContacts()
  var novosOcultos: Table[string, string]
  var novosLidsDoOculto: Table[string, seq[string]]
  for c in ret.contacts:
    if c.jid.user.len == 0: continue
    let sv = c.jid.server.toLowerAscii()
    if sv in ["g.us", "broadcast", "newsletter"]: continue
    let rawJid = if sv.len > 0: c.jid.user & "@" & sv else: c.jid.user & "@c.us"
    let jidNorm = normalizarJid(rawJid)
    if jidNorm.len == 0 or ehGrupo(jidNorm) or jidNorm == "status@broadcast" or
       jidNorm.endsWith("@newsletter") or jidNorm in ignorarLids:
      continue
    var jidReg = jidNorm
    var altLid = ""
    var num = ""
    if jidNorm.endsWith("@lid"):
      altLid = jidNorm
      let red = c.info.redactedPhone.strip(chars = Whitespace + {'~'})
      if ehNumeroOculto(red):
        novosOcultos[jidNorm] = red
        novosLidsDoOculto.mgetOrPut(red, @[]).add jidNorm
      let pn = foneDoLid(e, jidNorm)   # mapa do projeto ou base local do whatsmeow (lid_map)
      if pn.len > 0:
        e.lidFone[jidNorm] = pn
        jidReg = pn
        num = extrairNumeroJid(jidReg)
    else:
      num = extrairNumeroJid(jidNorm)
      if foneToLid.hasKey(jidNorm): altLid = foneToLid[jidNorm]
    let candSalvo = primeiroNaoNumerico([c.info.fullName, c.info.firstName])
    let candPerfil = primeiroPerfil([c.info.businessName, c.info.pushName])
    let reg = RegistroContato(
      nomeSalvo: candSalvo,
      nomePerfil: candPerfil,
      numero: num
    )
    registrarContatoAgenda(novos, jidReg, altLid, reg)

  for k, ic in e.histContatos:
    let pn = normalizarJid(ic.pnJid)
    let lid = normalizarJid(ic.lidJid)
    let jidNorm = if pn.len > 0: pn else: lid
    if jidNorm.len == 0 or ehGrupo(jidNorm) or jidNorm in ignorarLids: continue
    let candSalvo = primeiroNaoNumerico([ic.fullName, ic.firstName])
    let reg = RegistroContato(
      nomeSalvo: candSalvo,
      numero: (if not jidNorm.endsWith("@lid"): extrairNumeroJid(jidNorm) else: "")
    )
    registrarContatoAgenda(novos, jidNorm, lid, reg)

  var salvos = 0
  for reg in novos.values:
    if reg.nomeSalvo.len > 0: inc salvos
  pedirAgendaAoCelular(e, ret.contacts.len, salvos)
  if novos.len > 0:
    e.agendaAtualizadaEm = agora
  e.contatosAgenda = novos
  contatosAgendaGlobal = novos
  if ret.contacts.len > 0:
    ocultoDoLid = novosOcultos
    lidsDoOculto = novosLidsDoOculto
  for k, v in e.lidFone:
    lidFoneGlobal[k] = v
  if ret.contacts.len > 0 or e.histContatos.len > 0: reemitirChatComOculto(e)
  var regsContatos: seq[string]
  var vistosChave, vistosNomesSalvos = initHashSet[string]()
  var ordens = newSeq[string]()
  for k in novos.keys:
    if k.endsWith("@c.us"): ordens.add k
  for k in novos.keys:
    if k.endsWith("@lid"): ordens.add k
  for k in ordens:
    let reg = novos[k]
    let melhor = escolherMelhorNome(reg.nomeSalvo, reg.nomePerfil, reg.numero, "")
    if melhor.len == 0 or (pareceTelefone(melhor) and not ehNomePerfil(melhor)): continue   # só o número
    adicionarMapaNomes(nomesJidsGlobal, k, melhor)
    var jidCanon = k
    if k.endsWith("@lid"):
      if e.lidFone.hasKey(k): jidCanon = e.lidFone[k]
      elif reg.numero.len >= 8: jidCanon = reg.numero & "@c.us"
    elif reg.numero.len >= 8:
      jidCanon = reg.numero & "@c.us"
    if ehGrupo(jidCanon) or jidCanon == "status@broadcast" or ehMeuContato(e, jidCanon): continue
    let chave = chaveCanonicaContato(jidCanon)
    if chave.len == 0 or chave in vistosChave: continue
    let tipo = if reg.nomeSalvo.len > 0 and not pareceTelefone(reg.nomeSalvo): "s" else: "p"
    let nmEnviar = if tipo == "s": reg.nomeSalvo else: melhor
    let nmNorm = normalizarTextoBusca(nmEnviar)
    if tipo == "s" and nmNorm in vistosNomesSalvos: continue
    vistosChave.incl chave
    if tipo == "s": vistosNomesSalvos.incl nmNorm
    regsContatos.add(limpar(jidCanon) & SEP_CAMPO & limpar(nmEnviar) & SEP_CAMPO & tipo)
  if e.modo == mConectado:
    syncEnabledBots(e)
  for b in e.enabledBots:
    let jidBot = normalizarJid(b.jid)
    if jidBot.len == 0 or b.name.len == 0: continue
    let chave = chaveCanonicaContato(jidBot)
    if chave.len == 0 or chave in vistosChave: continue
    vistosChave.incl chave
    regsContatos.add(limpar(jidBot) & SEP_CAMPO & limpar(b.name) & SEP_CAMPO & "s")
  if regsContatos.len > 0:
    enviarEvento(EV_CONTATOS_SALVOS, regsContatos.join($SEP_REG))
  try: buscarNomesComerciais(e)
  except Exception: discard
  atualizarNomesParticipantes(e, initHashSet[string]())
  e.perfisNovos.clear()
  if e.modo == mConectado:
    # A conversa aberta (ex.: grupo) foi para a tela antes de os nomes chegarem (PUSH_NAME, agenda):
    # vai de novo com os nomes de agora. Só reenvia quando algum remetente mudou.
    reemitirChatComOculto(e)
    atualizarChats(e)
    statusSinalizar()   # nomes novos também na lista de Status, sem esperar a revisão periódica
  else:
    reenviarListaChats(e)

proc emitirResultadoContato(ok: bool, acao, jid, nome, msg: string) =
  enviarEvento(EV_CONTATO_RESULTADO,
    (if ok: "1" else: "0") & SEP_CAMPO & limpar(acao) & SEP_CAMPO & limpar(jid) &
    SEP_CAMPO & limpar(nome) & SEP_CAMPO & limpar(msg))

proc lidDoNumero(e: var Estado, jid: string): string =
  for lid, pn in e.lidFone:
    if normalizarJid(pn) == jid: return lid
  ""

proc esquecerContatoLocal(e: var Estado, jid: string) =
  ## Tira o nome salvo da base local (número e @lid) e do que veio no histórico.
  let lid = if jid.endsWith("@lid"): jid else: lidDoNumero(e, jid)
  let pn = if jid.endsWith("@lid"): normalizarJid(e.lidFone.getOrDefault(jid, "")) else: jid
  for j in [pn, lid]:
    if j.len == 0: continue
    let err = neonizePutContactName(j, "", "")
    if err.len > 0: escreverLog("CONTATO_REMOVER local (" & j & "): " & err)
  var apagar: seq[string]
  for k, ic in e.histContatos:
    let a = normalizarJid(ic.pnJid)
    let b = normalizarJid(ic.lidJid)
    if (a.len > 0 and a in [pn, lid]) or (b.len > 0 and b in [pn, lid]): apagar.add k
  for k in apagar: e.histContatos.del(k)
  if lid.len > 0: registrarLidsContatosRemovidos([lid])
  # O nome salvo também veio na própria conversa (HistorySync: displayName/name) e no mapa de nomes:
  # sem limpar, a lista de conversas continuava com o nome antigo até reiniciar.
  var chavesConv: seq[string]
  for k in e.chatsHist.keys:
    let kn = normalizarJid(k)
    if kn == pn or (lid.len > 0 and kn == lid): chavesConv.add k
  for k in chavesConv:
    e.chatsHist[k].displayName = ""
    e.chatsHist[k].name = ""
  for j in [pn, lid]:
    if j.len == 0: continue
    nomesJidsGlobal.del(j)
    nomesJidsGlobal.del(parteUsuario(j))

proc removerContatoNoServidor(e: var Estado, jid: string): string =
  ## Exclui da agenda do WhatsApp (some também do celular). O mesmo contato pode estar gravado pelo número, pelo
  ## número com/sem o 9º dígito ou pelo @lid. "" = excluído; senão o erro.
  let pn = if jid.endsWith("@lid"): normalizarJid(e.lidFone.getOrDefault(jid, "")) else: jid
  var formas = @[jid, pn, (if jid.endsWith("@lid"): "" else: lidDoNumero(e, jid))]
  let alt = chaveBrAlternativa(digitosTelefone(pn))
  if alt.len > 0: formas.add alt & "@c.us"
  neonizeRemoverContato(formas)

proc cmdSalvarContato(e: var Estado, payload: string) {.gcsafe.} =
  ## idAnterior SEP_CAMPO numeroOuJid SEP_CAMPO nome SEP_CAMPO sobrenome SEP_CAMPO modo(a/e)
  ## Vai para a agenda do celular (app state "contact") e para a base local na hora.
  let f = campos(payload, 5)
  if f.len < 5: return
  let idAnterior = normalizarJid(f[0].strip())
  let contatoAlvo = normalizarJid(f[1].strip())
  let nome = f[2].strip()
  let sobrenome = f[3].strip()
  let modo = if f[4].strip() == "e": "e" else: "a"
  let completo = if sobrenome.len > 0: nome & " " & sobrenome else: nome
  if e.modo != mConectado:
    emitirResultadoContato(false, modo, contatoAlvo, completo,
      t("Sem conexão com o WhatsApp. Conecte-se para sincronizar o contato.",
        "No connection to WhatsApp. Connect to sync the contact.",
        "Sin conexión con WhatsApp. Conéctate para sincronizar el contacto."))
    return
  {.cast(gcsafe).}:
    let lid = if contatoAlvo.endsWith("@lid"): "" else: lidDoNumero(e, contatoAlvo)
    let err = neonizeSendAppState(codificarPatchContato(contatoAlvo, completo, nome,
                                    (if lid.len > 0: jidParaWhatsAppString(lid) else: ""),
                                    int64(epochTime() * 1000.0)))
    if err.len > 0:
      escreverLog((if modo == "e": "CONTATO_EDITAR (" else: "CONTATO_ADICIONAR (") & contatoAlvo & "): " & err)
      emitirResultadoContato(false, modo, contatoAlvo, completo,
        if modo == "e": t("Não foi possível editar o contato.", "Couldn't edit the contact.", "No se pudo editar el contacto.")
        else: t("Não foi possível adicionar o contato.", "Couldn't add the contact.", "No se pudo añadir el contacto."))
      return
    for j in [contatoAlvo, lid]:
      if j.len > 0:
        let errLocal = neonizePutContactName(j, completo, nome)
        if errLocal.len > 0: escreverLog("CONTATO local (" & j & "): " & errLocal)
    # Editou e trocou o número: o número antigo deixa de ser este contato aqui.
    if modo == "e" and idAnterior.len > 0 and idAnterior != contatoAlvo and idAnterior != lid:
      let errAnt = removerContatoNoServidor(e, idAnterior)
      if errAnt.len > 0: escreverLog("CONTATO_EDITAR: o número antigo não saiu da agenda: " & errAnt)
      esquecerContatoLocal(e, idAnterior)
    limparLidsContatosRemovidos([idAnterior, contatoAlvo, lid])
    e.ultimoChats = 0
    atualizarAgendaContatos(e, forcar = true)
    emitirResultadoContato(true, modo, contatoAlvo, completo, "")

proc cmdRemoverContato(e: var Estado, payload: string) {.gcsafe.} =
  ## Exclui no servidor do WhatsApp (e, com isso, no celular) e só então esquece aqui. Se o servidor não
  ## aceitar, a tela recebe o nome de volta para repor o contato na lista.
  let jid = normalizarJid(payload.strip())
  if jid.len == 0: return
  {.cast(gcsafe).}:
    let nome = buscarRegistroAgenda(e.contatosAgenda, jid, parteUsuario(jid), e.lidFone).nomeSalvo
    if e.modo != mConectado:
      emitirResultadoContato(false, "r", jid, nome,
        t("Sem conexão com o WhatsApp. O contato não foi removido.", "No connection to WhatsApp. The contact wasn't removed.", "Sin conexión con WhatsApp. El contacto no se quitó."))
      return
    let err = removerContatoNoServidor(e, jid)
    if err.len > 0:
      escreverLog("CONTATO_REMOVER: o servidor não excluiu: " & err)
      emitirResultadoContato(false, "r", jid, nome,
        t("Não foi possível remover o contato no WhatsApp. Tente de novo.", "Couldn't remove the contact on WhatsApp. Try again.", "No se pudo quitar el contacto en WhatsApp. Inténtalo de nuevo."))
      return
    logInfo("CONTATO_REMOVER: excluído no servidor.")
    esquecerContatoLocal(e, jid)
    e.ultimoChats = 0
    atualizarAgendaContatos(e, forcar = true)
    emitirResultadoContato(true, "r", jid, "", "")
