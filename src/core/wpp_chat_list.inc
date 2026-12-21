# Builds the chat list.
# Part of wppapi.nim: included by it, does not compile alone. The order of the includes matters.

const META_REMOVED_CHATS = "removed_chats"

proc loadRemovedChats(e: var Estado) =
  if e.removedLoaded: return
  e.removedLoaded = true
  try:
    e.removedChats = decodeRemovedChats(metaLer(META_REMOVED_CHATS))
    e.removedChats.prune(getTime().toUnix())
  except Exception: registrarExcecao("Could not read the deleted chats")

proc saveRemovedChats(e: var Estado) =
  try: metaGravar(META_REMOVED_CHATS, e.removedChats.encode())
  except Exception: registrarExcecao("Could not save the deleted chats")

proc chatHidden(e: var Estado, chat: string, lastActivity: int64): bool =
  ## Deleted, and nothing newer than the deletion arrived for it.
  loadRemovedChats(e)
  e.removedChats.hides(chat, lastActivity)

proc nomeConversaPropria(e: Estado, id: string): string =
  ## Conversa comigo mesmo, como no WhatsApp: "Meu nome (você)" ou "+55 93 99999-0000 (você)".
  let fone = if e.meuUser.len >= 8: formatarFoneLimpo(e.meuUser) else: foneExibicao(id)
  primeiroNaoVazio(meuNomeWpp.strip(), fone) & t(" (você)", " (you)", " (tú)")

proc idNaLista(e: Estado, rawId, pnJid: string): string =
  ## Id com que a conversa aparece na lista: o @lid vira o número quando ele é conhecido.
  ## "" = não é conversa (Status, lista de transmissão ou canal).
  result = normalizarJid(rawId)
  if result.endsWith("@lid"):
    if e.lidFone.hasKey(result): result = normalizarJid(e.lidFone[result])
    elif pnJid.len > 0: result = normalizarJid(pnJid)
  if result.endsWith("@broadcast") or result.endsWith("@newsletter"): result = ""

proc zerarNaoLidasSeEnviei(e: Estado, ci: var ChatInfo) =
  ## A última mensagem é minha: ao enviar, o WhatsApp marca a conversa como lida.
  ## Se foi marcada como não lida de propósito, fica 1.
  if not ci.ultimaDeMim: return
  if e.chatsHist.hasKey(ci.id) and e.chatsHist[ci.id].markedAsUnread:
    if ci.naoLidas == 0: ci.naoLidas = 1
  else:
    ci.naoLidas = 0

proc preencherUltimaChat(e: Estado, ci: var ChatInfo, aliases: seq[string] = @[]) =
  let grp = ehGrupo(ci.id)
  var achouUlt = false
  var u: tuple[texto: string, euMesmo: bool, ack: int, t: int64, autor: string, senderJid: string, duracao: int]
  if e.ultimasHist.hasKey(ci.id):
    u = e.ultimasHist[ci.id]
    achouUlt = true
  else:
    for al in aliases:
      if e.ultimasHist.hasKey(al):
        u = e.ultimasHist[al]
        achouUlt = true
        break
  if achouUlt:
    ci.ultimaMsg = limpar(limparMencoesNoTexto(u.texto, nomesJidsGlobal, e.meusIds))
    ci.ultimaDeMim = u.euMesmo
    ci.ultimoAck = u.ack
    ci.ultimaDuracao = u.duracao
    if (not u.euMesmo) and grp:
      ci.ultimoAutor = if u.senderJid.len > 0: resolverNomeContatoMsg(e, u.senderJid, u.autor)
                       else: u.autor
    else:
      ci.ultimoAutor = ""
    if u.t > ci.t: ci.t = u.t
    zerarNaoLidasSeEnviei(e, ci)
  else:
    try:
      var rec = carregarMsgsRecentes(ci.id, 1)
      if rec.len == 0:
        for al in aliases:
          rec = carregarMsgsRecentes(al, 1)
          if rec.len > 0: break
      if rec.len > 0:
        let m = rec[^1]
        ci.ultimaMsg = limpar(limparMencoesNoTexto(m.texto, nomesJidsGlobal, e.meusIds))
        ci.ultimaDeMim = m.euMesmo
        ci.ultimoAck = m.ack
        ci.ultimaDuracao = m.duracao
        ci.ultimoAutor = ""
        if (not m.euMesmo) and grp:
          # Nome de agora pelo jid (o gravado pode ter vindo do histórico antes do perfil chegar).
          let agora = if m.remJid.len > 0: resolverNomeContatoMsg(e, m.remJid, lerNome(m.remetente).perfil)
                      else: ""
          ci.ultimoAutor = if agora.len > 0 and agora != NOME_LID_DESCONHECIDO: agora else: m.remetente
        if m.t > ci.t: ci.t = m.t
        zerarNaoLidasSeEnviei(e, ci)
    except Exception: discard

var
  myMembership {.threadvar.}: Table[string, tuple[member, admin: bool]]
    ## group -> whether I am in it and manage it. Looking for me among all participants of all groups took most of
    ## the time of each rebuild of the chat list.
  membershipBasis {.threadvar.}: tuple[ids, lids: int, user: string]   ## what was known about me for the above

proc membershipIn(e: Estado, gId: string, g: PbGroupInfo): tuple[member, admin: bool] =
  let basis = (e.meusIds.len, e.lidFone.len, e.meuUser)
  if basis != membershipBasis:
    myMembership.clear()
    membershipBasis = basis
  if myMembership.hasKey(gId): return myMembership[gId]
  for p in g.participants:
    let pj = normalizarJid(jidParaString(p.jid))
    let pl = normalizarJid(jidParaString(p.lid))
    let pp = normalizarJid(jidParaString(p.phoneNumber))
    if (pj.len > 0 and ehMeuContato(e, pj)) or (pl.len > 0 and ehMeuContato(e, pl)) or
       (pp.len > 0 and ehMeuContato(e, pp)):
      result = (true, p.isAdmin or p.isSuperAdmin)
      break
  myMembership[gId] = result

proc indexGroups(e: var Estado) =
  ## Groups and communities: parent groups go to comOculta, with the name in comNomePai, before their subgroups.
  for gId, g in e.gruposMeta:
    if not ehGrupo(gId): continue
    if g.isParent:
      e.comOculta.incl gId
      let chPai = e.chatsHist.getOrDefault(gId, PbConversation())
      let np = primeiroNaoVazio(g.name, chPai.displayName, chPai.name)
      if np.len > 0: e.comNomePai[gId] = np
    else:
      let pai = normalizarJid(jidParaString(g.linkedParentJid))
      if pai.len > 0:
        e.srvCom[gId] = (if g.isDefaultSubGroup: "C" else: "S") & "|" & pai
        if g.isAnnounce: e.comAnuncio.incl gId
    let me = membershipIn(e, gId, g)
    let souAdm = me.admin or e.grupoSouAdmin.getOrDefault(gId, false)
    # "1" só para admin: a DLL não informa se membros comuns podem adicionar (MemberAddMode), então quem não é
    # admin fica com "2" (participa, sem Adicionar membros), o caso seguro.
    e.srvGrupo[gId] = if souAdm: "1" elif not me.member and g.participants.len > 0: "0" else: "2"

  for rawId, c in e.chatsHist:
    let idCanon = normalizarJid(rawId)
    if not ehGrupo(idCanon): continue
    if c.isParentGroup:
      e.comOculta.incl idCanon
      if not e.comNomePai.hasKey(idCanon):
        let np = primeiroNaoVazio(c.displayName, c.name)
        if np.len > 0: e.comNomePai[idCanon] = np
    elif c.parentGroupId.len > 0 and not e.srvCom.hasKey(idCanon):
      let pai = normalizarJid(c.parentGroupId)
      if pai.len > 0:
        e.srvCom[idCanon] = (if c.isDefaultSubgroup: "C" else: "S") & "|" & pai
    if not e.srvGrupo.hasKey(idCanon):
      e.srvGrupo[idCanon] = "2"   # ainda sem os dados do grupo: participa, sem Adicionar membros

proc mergeAliases(e: Estado, chats: var Table[string, PbConversation], aliases: var Table[string, seq[string]]) =
  ## Joins the @lid and the phone number of the same person, so the chat does not repeat or lose its name.
  for rawId, c in e.chatsHist:
    let rawNorm = normalizarJid(rawId)
    let idCanon = idNaLista(e, rawId, c.pnJid)
    if idCanon.len == 0: continue
    if rawNorm != idCanon:
      if not aliases.hasKey(idCanon): aliases[idCanon] = @[rawNorm]
      elif rawNorm notin aliases[idCanon]: aliases[idCanon].add rawNorm
    if not chats.hasKey(idCanon):
      var copia = c
      copia.id = idCanon
      chats[idCanon] = copia
    else:
      var prev = chats[idCanon]
      if c.lastMsgTimestamp > prev.lastMsgTimestamp: prev.lastMsgTimestamp = c.lastMsgTimestamp
      if c.conversationTimestamp > prev.conversationTimestamp: prev.conversationTimestamp = c.conversationTimestamp
      if c.unreadCount > prev.unreadCount: prev.unreadCount = c.unreadCount
      if c.markedAsUnread: prev.markedAsUnread = true
      if prev.displayName.len == 0: prev.displayName = c.displayName
      if prev.name.len == 0: prev.name = c.name
      if c.archived: prev.archived = true
      if c.pinned > prev.pinned: prev.pinned = c.pinned
      if c.muteEndTime > prev.muteEndTime: prev.muteEndTime = c.muteEndTime
      if c.isParentGroup: prev.isParentGroup = true
      if c.isDefaultSubgroup: prev.isDefaultSubgroup = true
      if prev.parentGroupId.len == 0: prev.parentGroupId = c.parentGroupId
      if c.locked: prev.locked = true
      chats[idCanon] = prev

proc listarChats(e: var Estado, ok: var bool, exigirRodando: bool = true): seq[ChatInfo] =
  ## Monta a lista de conversas (individuais, grupos e comunidades) a partir de Neonize + histórico local,
  ## preservando os metadados da interface original e ordenando da mais recente para a mais antiga.
  if exigirRodando and not goRodando:
    ok = false
    return
  ok = true
  e.srvArquivadas.clear()
  e.srvSilencio.clear()
  e.srvFixadas.clear()
  e.srvGrupo.clear()
  e.srvCom.clear()
  e.comOculta.clear()
  e.comNomePai.clear()
  e.comAnuncio.clear()

  discard meuUsuarioWpp(e)
  var adicionados = initHashSet[string]()
  # Conversas individuais só entram na lista com histórico real (como no WhatsApp oficial).
  # Contatos da agenda e participantes de grupo sem conversa ficam na pesquisa e em "Nova conversa".
  var comMensagens = initHashSet[string]()
  var idsLocais: seq[string]
  try: idsLocais = idsChatsLocais()
  except Exception: discard
  for rawLocal in idsLocais:
    let n = normalizarJid(rawLocal)
    comMensagens.incl n
    if n.endsWith("@lid") and e.lidFone.hasKey(n): comMensagens.incl normalizarJid(e.lidFone[n])

  indexGroups(e)
  var chatsCons = initTable[string, PbConversation]()
  var aliasesPorChat = initTable[string, seq[string]]()
  mergeAliases(e, chatsCons, aliasesPorChat)

  # 1) Conversas recebidas via HistorySyncEv, grupos da Neonize ou movimentadas ao vivo
  for idCanon, c in chatsCons:
    if idCanon in e.comOculta: continue
    let euProprio = ehMeuContato(e, idCanon)
    let grp = ehGrupo(idCanon)
    if not grp:
      var temHistorico = max(c.conversationTimestamp, c.lastMsgTimestamp) > 0'u64 or
                         idCanon in comMensagens or e.ultimasHist.hasKey(idCanon) or
                         c.unreadCount > 0'u32 or c.markedAsUnread or c.pinned > 0'u32
      if not temHistorico:
        for al in aliasesPorChat.getOrDefault(idCanon, @[]):
          if al in comMensagens or e.ultimasHist.hasKey(al):
            temHistorico = true
            break
      if not temHistorico: continue
    let chave = if grp: idCanon else: chaveCanonicaContato(idCanon)
    if chave.len > 0 and chave in adicionados: continue
    if chave.len > 0: adicionados.incl chave

    var ci: ChatInfo
    ci.id = idCanon
    ci.naoLidas = if c.unreadCount > 0'u32: int(c.unreadCount) elif c.markedAsUnread: 1 else: 0
    let ts = max(c.conversationTimestamp, c.lastMsgTimestamp)
    ci.t = normalizarTempoSeg(int64(ts))
    if c.archived: e.srvArquivadas.incl ci.id
    if c.pinned > 0'u32: e.srvFixadas.incl ci.id
    if c.muteEndTime > 0'u64: e.srvSilencio[ci.id] = silencioDePb(c.muteEndTime)

    if grp:
      let gName = if e.gruposMeta.hasKey(ci.id): e.gruposMeta[ci.id].name else: ""
      ci.nome = primeiroNaoVazio(gName, c.displayName, c.name, parteUsuario(ci.id))
    else:
      let nomeReal = nomeChatPrivado(e, ci, c.name, c.displayName)
      if euProprio:
        ci.nome = nomeConversaPropria(e, ci.id)
      elif nomeReal:
        adicionarMapaNomes(nomesJidsGlobal, ci.id, ci.nome)
    preencherUltimaChat(e, ci, aliasesPorChat.getOrDefault(ci.id, @[]))
    if chatHidden(e, ci.id, ci.t): continue
    result.add(ci)

  # 2) Conversas já existentes no banco local que ainda não vieram no HistorySyncEv atual
  try:
    for rawLocal in idsLocais:
      var idCanon = normalizarJid(rawLocal)
      if idCanon.endsWith("@lid") and e.lidFone.hasKey(idCanon):
        idCanon = normalizarJid(e.lidFone[idCanon])
      if idCanon.len == 0 or
         idCanon == "status@broadcast" or idCanon.endsWith("@broadcast") or
         idCanon.endsWith("@newsletter"):
        continue
      if idCanon in e.comOculta: continue
      let euProprio = ehMeuContato(e, idCanon)
      let grp = ehGrupo(idCanon)
      let chave = if grp: idCanon else: chaveCanonicaContato(idCanon)
      if chave.len == 0 or chave in adicionados: continue
      adicionados.incl chave
      var ci: ChatInfo
      ci.id = idCanon
      if grp:
        let gName = if e.gruposMeta.hasKey(ci.id): e.gruposMeta[ci.id].name else: ""
        ci.nome = primeiroNaoVazio(gName, parteUsuario(ci.id))
        if not e.srvGrupo.hasKey(ci.id): e.srvGrupo[ci.id] = "2"
      else:
        let nomeReal = nomeChatPrivado(e, ci)
        if euProprio:
          ci.nome = nomeConversaPropria(e, ci.id)
        elif nomeReal:
          adicionarMapaNomes(nomesJidsGlobal, ci.id, ci.nome)
      preencherUltimaChat(e, ci, (if idCanon != normalizarJid(rawLocal): @[normalizarJid(rawLocal)] else: @[]))
      if chatHidden(e, ci.id, ci.t): continue
      result.add(ci)
  except Exception: discard

  # 3) Todos os grupos em que participo (GetJoinedGroups), mesmo sem mensagem guardada ainda.
  #    Grupo-pai de comunidade fica oculto (comOculta): aparece pelos subgrupos/avisos, como antes.
  for gId, g in e.gruposMeta:
    let idCanon = normalizarJid(gId)
    if not ehGrupo(idCanon) or g.isParent or idCanon in e.comOculta or idCanon in adicionados: continue
    adicionados.incl idCanon
    var ci: ChatInfo
    ci.id = idCanon
    ci.nome = primeiroNaoVazio(g.name, parteUsuario(idCanon))
    if not e.srvGrupo.hasKey(idCanon): e.srvGrupo[idCanon] = "2"
    preencherUltimaChat(e, ci)
    if chatHidden(e, ci.id, ci.t): continue
    result.add(ci)

  # Mais recente no topo (última interação); sem data, por nome, no fim.
  result.sort(proc (a, b: ChatInfo): int =
    if a.t != b.t: cmp(b.t, a.t) else: cmpIgnoreCase(a.nome, b.nome))
  if result.len > MAX_CONVERSAS: result.setLen(MAX_CONVERSAS)
  emitirMeusIdsSeMudou(e)
