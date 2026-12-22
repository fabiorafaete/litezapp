# Restores the chats saved in the database when the program opens.
# Part of wppapi.nim: included by it, does not compile alone. The order of the includes matters.

proc salvarTemposChats(e: Estado) =
  var linhas: seq[string]
  for id, c in e.chatsHist:
    let ts = max(int64(c.lastMsgTimestamp), int64(c.conversationTimestamp))
    if ts <= 0: continue          # sem horário conhecido: não grava (viraria "agora" ao reabrir)
    linhas.add id & SEP_CAMPO & $ts
  try:
    metaGravar("chats_tempos", linhas.join("\n"))
  except Exception: discard

proc montarPayloadChats(e: var Estado, chats: seq[ChatInfo]): string {.gcsafe.}

proc repairSavedTimes(): bool =
  # Versões anteriores davam "agora" como horário às conversas sem horário conhecido e gravavam isso:
  # centenas de conversas sem mensagens passavam à frente das recentes. Limpa esses horários uma vez.
  try:
    if metaLer("tempos_v2") != "1":
      var comMsgs = initHashSet[string]()
      for id in idsChatsLocais(): comMsgs.incl normalizarJid(id)
      var mantidas: seq[string]
      for l in metaLer("chats_tempos").splitLines():
        let p = l.split(SEP_CAMPO, 1)
        if p.len == 2 and normalizarJid(p[0]) in comMsgs: mantidas.add l
      metaGravar("chats_tempos", mantidas.join("\n"))
      metaGravar("tempos_v2", "1")
      result = true
  except Exception: discard

proc readSavedTimes(): Table[string, int64] =
  try:
    let rawT = metaLer("chats_tempos")
    for l in rawT.splitLines():
      if l.len == 0: continue
      let p = l.split(SEP_CAMPO, 1)
      if p.len == 2:
        let idNorm = normalizarJid(p[0])
        let ts = try: parseBiggestInt(p[1]) except ValueError: 0'i64
        if idNorm.len > 0 and ts > result.getOrDefault(idNorm, 0'i64):
          result[idNorm] = ts
  except Exception: discard

proc restoreSavedList(e: var Estado, cache: string, tempos: Table[string, int64]) =
  e.idsBusca.setLen(0)
  e.listaSalva = cache
  let regs = cache.split(SEP_REG)
  var idx = 0
  for reg in regs:
    if reg.len == 0: continue
    let f = reg.split(SEP_CAMPO)
    if f.len < 3 or f[0].len == 0: continue
    let idCanon = normalizarJid(f[0])
    if idCanon.len == 0 or
       idCanon == "status@broadcast" or idCanon.endsWith("@broadcast") or
       idCanon.endsWith("@newsletter"):
      continue
    e.idsBusca.add idCanon
    let nl = try: parseInt(f[2]) except ValueError: 0
    let arq = f.len >= 4 and f[3] == "1"
    let sil = if f.len >= 5: (try: parseBiggestInt(f[4]) except ValueError: 0'i64) else: 0'i64
    let fix = f.len >= 6 and f[5] == "1"
    let srvGrp = if f.len >= 7: f[6] else: ""
    let tipoCom = if f.len >= 8: f[7] else: ""
    let paiCom = if f.len >= 9: normalizarJid(f[8]) else: ""
    let nomePaiCom = if f.len >= 10: f[9] else: ""
    let comAnun = f.len >= 11 and f[10] == "1"
    let ultimaMsg = if f.len >= 13: f[12] else: ""
    let ultimaDeMim = f.len >= 14 and f[13] == "1"
    let ultimoAck = if f.len >= 15: (try: parseInt(f[14]) except ValueError: ACK_DESCONHECIDO) else: ACK_DESCONHECIDO
    let ultimoAutor = if f.len >= 16: f[15] else: ""
    let ultimaDur = if f.len >= 20: (try: parseInt(f[19]) except ValueError: 0) else: 0
    # Sem horário salvo: 0 (fica no fim). A última mensagem do banco corrige ao montar a lista.
    let ts = tempos.getOrDefault(idCanon, 0'i64)
    inc idx

    if srvGrp.len > 0 and ehGrupo(idCanon):
      e.srvGrupo[idCanon] = srvGrp
    if tipoCom.len > 0 and paiCom.len > 0:
      e.srvCom[idCanon] = tipoCom & "|" & paiCom
      if nomePaiCom.len > 0: e.comNomePai[paiCom] = nomePaiCom
    if comAnun:
      e.comAnuncio.incl idCanon

    if not e.chatsHist.hasKey(idCanon):
      e.chatsHist[idCanon] = PbConversation(
        id: idCanon,
        lastMsgTimestamp: uint64(ts),
        conversationTimestamp: uint64(ts),
        unreadCount: uint32(max(0, nl)),
        name: f[1],
        displayName: f[1],
        archived: arq,
        pinned: (if fix: 1'u32 else: 0'u32),
        muteEndTime: silencioParaPb(sil),
        isDefaultSubgroup: (tipoCom == "C"),
        parentGroupId: paiCom,
        locked: (srvGrp == "2")
      )
    if ultimaMsg.len > 0 and not e.ultimasHist.hasKey(idCanon):
      e.ultimasHist[idCanon] = (ultimaMsg, ultimaDeMim, ultimoAck, ts, ultimoAutor, "", ultimaDur)
    if f[1].len > 0 and not ehGrupo(idCanon) and not pareceNumero(f[1]):
      adicionarMapaNomes(nomesJidsGlobal, idCanon, f[1])
    e.tVisto[idCanon] = ts
    e.naoLidas[idCanon] = nl

proc mergeSessionContacts(e: var Estado, lidMap: seq[(string, string)], contatos: seq[SessaoContatoMeta], merged: var bool) =
  ## merged: something new came in.
  var foneToLid = initTable[string, string]()
  for (l, p) in lidMap:
    let ln = normalizarJid(l & (if '@' in l: "" else: "@lid"))
    let pn = normalizarJid(p & (if '@' in p: "" else: "@c.us"))
    if ln.len > 0 and pn.len > 0:
      e.lidFone[ln] = pn
      lidFoneGlobal[ln] = pn
      foneToLid[pn] = ln
  for ct in contatos:
    let jn = normalizarJid(ct.jid)
    if jn.len == 0 or ehGrupo(jn): continue
    var jidReg = jn
    var altLid = ""
    var num = ""
    if jn.endsWith("@lid"):
      altLid = jn
      if e.lidFone.hasKey(jn):
        jidReg = normalizarJid(e.lidFone[jn])
        num = extrairNumeroJid(jidReg)
    else:
      num = extrairNumeroJid(jn)
      if foneToLid.hasKey(jn): altLid = foneToLid[jn]
    let reg = RegistroContato(nomeSalvo: ct.nomeSalvo, nomePerfil: ct.nomePerfil, numero: num)
    registrarContatoAgenda(e.contatosAgenda, jidReg, altLid, reg)
    registrarContatoAgenda(contatosAgendaGlobal, jidReg, altLid, reg)
    let melhor = primeiroNaoNumerico([ct.nomeSalvo, ct.nomePerfil])
    if melhor.len > 0:
      adicionarMapaNomes(nomesJidsGlobal, jidReg, melhor)
      if altLid.len > 0: adicionarMapaNomes(nomesJidsGlobal, altLid, melhor)
    if reg.nomeSalvo.len > 0 or reg.nomePerfil.len > 0: merged = true

proc mergeSessionChats(e: var Estado, chats: seq[SessaoChatMeta], merged: var bool) =
  for cm in chats:
    var jn = normalizarJid(cm.jid)
    if jn.endsWith("@lid") and e.lidFone.hasKey(jn): jn = normalizarJid(e.lidFone[jn])
    if jn.len == 0 or jn == "status@broadcast" or
       jn.endsWith("@broadcast") or jn.endsWith("@newsletter"):
      continue
    if not e.chatsHist.hasKey(jn): merged = true
    var cur = e.chatsHist.getOrDefault(jn, PbConversation(id: jn))
    # cm.t vem de tokens de privacidade/configurações do whatsmeow, não da última mensagem:
    # não serve para ordenar (jogava conversas antigas para o topo).
    if cm.arquivada: cur.archived = true
    if cm.fixada: cur.pinned = 1'u32
    if cm.silenciadaAte != 0: cur.muteEndTime = silencioParaPb(cm.silenciadaAte)   # -1 = para sempre
    e.chatsHist[jn] = cur

proc restoreSilentChats(e: var Estado) =
  ## The messages that arrive on connecting come before the first list: the muted and archived chats are already known.
  for rawId, c in e.chatsHist:
    let id = idNaLista(e, rawId, c.pnJid)
    if id.len == 0: continue
    if c.archived: e.srvArquivadas.incl id
    if c.muteEndTime > silencioParaPb(e.srvSilencio.getOrDefault(id, 0)): e.srvSilencio[id] = silencioDePb(c.muteEndTime)

proc restaurarChatsSalvos*(e: var Estado) =
  ## Reconstrói `e.chatsHist` e `e.ultimasHist` a partir do cache salvo no banco ao abrir o cliente,
  ## evitando perda das conversas ao reconectar na sessão já pareada da Neonize.
  let reparouTempos = repairSavedTimes()
  let tempos = readSavedTimes()
  let cache = lerListaChats()
  if cache.len > 0:
    restoreSavedList(e, cache, tempos)

  let dbS = sessionDatabase()
  var mesclouSessaoDb = false
  if fileExists(dbS):
    try:
      let ds = lerDadosSessaoDb(dbS)
      mergeSessionContacts(e, ds.lidMap, ds.contatos, mesclouSessaoDb)
      mergeSessionChats(e, ds.chats, mesclouSessaoDb)
    except Exception: discard
  restoreSilentChats(e)

  if (cache.len == 0 or mesclouSessaoDb or reparouTempos) and
     (e.chatsHist.len > 0 or e.contatosAgenda.len > 0 or hasSavedMessages()):
    var okAux = false
    let chatsRec = listarChats(e, okAux, exigirRodando = false)
    if okAux and chatsRec.len > 0:
      let pRec = montarPayloadChats(e, chatsRec)
      if pRec.len > 0:
        e.listaSalva = pRec
        if cache.len == 0 or reparouTempos:
          salvarListaChats(pRec)
          if e.chatsHist.len > 0: salvarTemposChats(e)
