# Group data and participants.
# Part of wppapi.nim: included by it, does not compile alone. The order of the includes matters.

proc metaDoGrupo(e: var Estado, groupId: string): string =
  ## 4ª parte do EV_PARTICIPANTES_GRUPO: conhecido(1/0), descrição, id da descrição, só admins editam (1/0),
  ## só admins enviam (1/0), temporárias (segundos), descrição conhecida (1/0). Sem o grupo no cache: "0".
  if not e.gruposMeta.hasKey(groupId): return "0"
  let g = e.gruposMeta[groupId]
  "1" & SEP_CAMPO & limparTextoLongo(g.topic) & SEP_CAMPO & limpar(g.topicId) & SEP_CAMPO &
    (if g.isLocked: "1" else: "0") & SEP_CAMPO & (if g.isAnnounce: "1" else: "0") & SEP_CAMPO &
    $g.ephemeralTimer & SEP_CAMPO & (if g.temTopico: "1" else: "0") & SEP_CAMPO &
    (if g.hasMemberRules: "1" else: "0") & SEP_CAMPO & (if g.onlyAdminsAdd: "1" else: "0") & SEP_CAMPO &
    (if g.joinNeedsApproval: "1" else: "0")

proc renovarParticipante(e: var Estado, p: var ParticipanteGrupo): bool {.gcsafe.}

proc emitirParticipantesGrupo(e: var Estado, groupId: string, forcar = false) =
  ## EV_PARTICIPANTES_GRUPO: groupId SEP_GRUPO souAdmin SEP_GRUPO regs SEP_GRUPO meta (metaDoGrupo).
  ## Vai sempre com os nomes de agora: o grupo pode ter sido lido antes de a agenda e os perfis chegarem.
  ## Igual à última enviada, não vai de novo (a lista guardada vai ao abrir e a do servidor chega logo depois,
  ## quase sempre igual): a tela refazia nomes, marcas e cabeçalho à toa. `forcar`: a tela pediu e espera a lista.
  if e.grupoParticipantes.hasKey(groupId):
    for p in e.grupoParticipantes[groupId].mitems: discard renovarParticipante(e, p)
  var regs: seq[string]
  for p in e.grupoParticipantes.getOrDefault(groupId, @[]):
    regs.add(
      limpar(p.jid) & SEP_CAMPO &
      limpar(p.numero) & SEP_CAMPO &
      limpar(p.nome) & SEP_CAMPO &
      limpar(p.pushname) & SEP_CAMPO &
      limpar(p.nomeExibicao) & SEP_CAMPO &
      (if p.ehAdmin: "1" else: "0")
    )
  let dados = groupId & SEP_GRUPO & (if e.grupoSouAdmin.getOrDefault(groupId, false): "1" else: "0") & SEP_GRUPO &
              regs.join($SEP_REG) & SEP_GRUPO & metaDoGrupo(e, groupId)
  if not forcar and dados == participantesNaTela: return
  participantesNaTela = dados
  enviarEvento(EV_PARTICIPANTES_GRUPO, dados)

proc exibicaoParticipante(salvo, push, num, oculto: string, soLid: bool): string =
  ## Nome do participante na lista do grupo: salvo > "telefone ~perfil" > "~perfil" > mascarado > número.
  ## Telefone só quando é telefone mesmo (participante só com @lid não tem número conhecido).
  let foneFmt = if soLid or num.len < 8: "" else: formatarFone(num)
  primeiroNaoVazio(salvo,
                   (if foneFmt.len > 0: comPerfil(foneFmt, push) else: ""),
                   (if push.len > 0: comPerfil("", push) else: ""),
                   (if oculto.len > 0: numeroOcultoLegivel(oculto)
                    elif soLid: NOME_LID_DESCONHECIDO else: num))

proc renovarParticipante(e: var Estado, p: var ParticipanteGrupo): bool {.gcsafe.} =
  ## Participante já guardado com o que se sabe agora: nome salvo, perfil e o telefone de quem só tinha @lid.
  ## Nunca perde o perfil já conhecido (pode ter vindo só com o grupo). true se algo mudou.
  var jid = p.jid
  var numero = p.numero
  if jid.endsWith("@lid"):
    let fone = foneDoLid(e, jid)
    if fone.len > 0 and not fone.endsWith("@lid"):
      jid = fone
      numero = parteUsuario(fone)
  var nome = p.nome
  if e.contatosAgenda.len > 0: nome = buscarRegistroAgenda(e.contatosAgenda, jid, numero, e.lidFone).nomeSalvo
  let push = primeiroNaoVazio(perfilDe(e, jidsDaPessoa(jid)), p.pushname)
  if jid == p.jid and numero == p.numero and nome == p.nome and push == p.pushname: return false
  p.jid = jid
  p.numero = numero
  p.nome = nome
  p.pushname = push
  p.nomeExibicao = exibicaoParticipante(nome, push, numero, "", jid.endsWith("@lid"))
  registrarParticipanteNoMapa(nomesJidsGlobal, p)
  true

proc atualizarNomesParticipantes(e: var Estado, apenas: HashSet[string]) {.gcsafe.} =
  ## A agenda foi relida (PushName, contatos ou nome comercial que chegaram depois): os participantes já
  ## guardados ganham o que se sabe agora. Sem isso, ficavam só com o número até o grupo ser consultado de novo.
  ## No grupo aberto, todos (perfil trocado, contato salvo, telefone descoberto), e a tela recebe a lista nova. Nos
  ## outros, só quem está sem nome: o resto se renova ao ir para a tela (emitirParticipantesGrupo).
  ## `apenas`: só estas pessoas (perfil novo); vazio = todas.
  for gId, parts in e.grupoParticipantes.mpairs:
    var mudou = false
    for p in parts.mitems:
      if gId != e.chatId and (p.nome.len > 0 or p.pushname.len > 0): continue
      if apenas.len > 0 and normalizarJid(p.jid) notin apenas: continue
      if renovarParticipante(e, p): mudou = true
    if mudou and gId == e.chatId:
      emitirParticipantesGrupo(e, gId)

proc atualizarPerfisNaTela(e: var Estado) {.gcsafe.} =
  ## Chegaram nomes de perfil que o app ainda não conhecia (mensagens do histórico ou ao vivo): os participantes
  ## sem nome e a conversa aberta passam a mostrá-los já, sem esperar a próxima releitura da agenda.
  e.perfisTelaEm = 0.0
  var pessoas = initHashSet[string]()
  for j in e.perfisNovos:
    for outro in jidsDaPessoa(j): pessoas.incl outro   # no grupo, a pessoa pode estar pelo telefone ou pelo @lid
  e.perfisNovos.clear()
  if e.modo != mConectado or pessoas.len == 0: return
  atualizarNomesParticipantes(e, pessoas)
  reemitirChatComOculto(e)
  statusSinalizar()   # a lista de Status refaz os nomes (só vai à tela se algum mudou)

var communityMembers {.threadvar.}: Table[string, seq[PbJid]]   ## announcements group -> everyone in the community
var communityRefused {.threadvar.}: HashSet[string]   ## announcements groups whose community does not show its members to me

proc withCommunityMembers(g: PbGroupInfo, gId: string): PbGroupInfo =
  ## The announcements group with the members of the community that the server left out of it. Each person once, even if
  ## one list has the phone and the other the @lid.
  result = g
  if gId notin communityMembers: return
  var known: HashSet[string]
  for p in g.participants:
    for j in [p.jid, p.lid, p.phoneNumber]:
      let id = normalizarJid(jidParaString(j))
      if id.len > 0: known.incl id
  for member in communityMembers[gId]:
    let id = normalizarJid(jidParaString(member))
    if id.len == 0 or id in known: continue
    var same = false
    for other in jidsDaPessoa(id):
      if other in known: same = true
    known.incl id
    if not same: result.participants.add PbGroupParticipant(jid: member)

proc readCommunityMembers(g: PbGroupInfo) =
  ## Asks who is in the community of this announcements group. Only numbers go to the log.
  let community = normalizarJid(jidParaString(g.linkedParentJid))
  if not g.isDefaultSubGroup or community.len == 0: return
  let gId = normalizarJid(jidParaString(g.jid))
  let r = neonizeCommunityMembers(community)
  if saysForbidden(r.error):
    # Not a failure: the list keeps the members of the announcements. Asked again with the group, as the person may
    # become an admin, but told only once.
    if not communityRefused.containsOrIncl(gId): logInfo("COMMUNITY members: not shown to this account (403).")
    return
  if r.error.len > 0:
    escreverLog("COMMUNITY members: " & r.error)
    return
  communityRefused.excl gId
  communityMembers[gId] = r.members
  logInfo("COMMUNITY members: " & $g.participants.len & " in the announcements, " & $r.members.len &
              " in its groups, " & $withCommunityMembers(g, gId).participants.len & " in all")

proc registrarGrupoNeonize(e: var Estado, fromServer: PbGroupInfo, agora: float) {.gcsafe.} =
  ## Um grupo vindo do Neonize (GetJoinedGroups ou GetGroupInfo): metadados, participantes, admins e vínculos.
  let gId = normalizarJid(jidParaString(fromServer.jid))
  if gId.len == 0 or not ehGrupo(gId): return
  let g = withCommunityMembers(fromServer, gId)
  e.gruposMeta[gId] = g
  myMembership.del gId
  let parentId = normalizarJid(jidParaString(g.linkedParentJid))
  var parts: seq[ParticipanteGrupo]
  var souAdmin = false
  var ocultos: Table[string, string]
  var lidsGrupo: HashSet[string]
  for gp in g.participants:
    let jStr = normalizarJid(jidParaString(gp.jid))
    let lStr = normalizarJid(jidParaString(gp.lid))
    var pnStr = normalizarJid(jidParaString(gp.phoneNumber))
    if lStr.endsWith("@lid") and (pnStr.len == 0 or pnStr.endsWith("@lid")) and
       (jStr.len == 0 or jStr.endsWith("@lid")):
      pnStr = foneDoLid(e, lStr)   # grupo sem o telefone do participante: base local do whatsmeow
    if lStr.endsWith("@lid") and pnStr.len > 0 and not pnStr.endsWith("@lid"):
      e.lidFone[lStr] = pnStr
      lidFoneGlobal[lStr] = pnStr
    elif lStr.endsWith("@lid") and jStr.len > 0 and not jStr.endsWith("@lid"):
      e.lidFone[lStr] = jStr
      lidFoneGlobal[lStr] = jStr
    let jidPref = if pnStr.len > 0 and not pnStr.endsWith("@lid"): pnStr
                  elif jStr.len > 0 and not jStr.endsWith("@lid"): jStr
                  elif lStr.len > 0: lStr
                  else: jStr
    if jidPref.len == 0: continue
    if (ehMeuContato(e, jidPref) or (jStr.len > 0 and ehMeuContato(e, jStr)) or
        (lStr.len > 0 and ehMeuContato(e, lStr)) or (pnStr.len > 0 and ehMeuContato(e, pnStr))) and
       (gp.isAdmin or gp.isSuperAdmin):
      souAdmin = true
    let num = if not jidPref.endsWith("@lid"): parteUsuario(jidPref)
              elif pnStr.len > 0: parteUsuario(pnStr)
              else: parteUsuario(jidPref)
    let reg = buscarRegistroAgenda(e.contatosAgenda, jidPref, num, e.lidFone)
    # Quem esconde o telefone vem com DisplayName = número mascarado ("+55∙∙∙∙∙∙∙∙92"): isso não é nome.
    # Como no WhatsApp: salvo > telefone real > nome público > mascarado (só quando não há mais nada).
    # Grupo em modo @lid traz o lid em `jid` (e `lid` vazio); outros trazem o telefone. Guarda tudo o que
    # identifica o participante, para achar quem é o dono de um número mascarado neste grupo.
    for x in [jStr, lStr, pnStr]:
      if x.len > 0: lidsGrupo.incl x
    let disp = gp.displayName.strip()
    let oculto = if ehNumeroOculto(disp): disp.strip(chars = Whitespace + {'~'}) else: ""
    # Perfil: o DisplayName do grupo; senão o conhecido por qualquer jid da pessoa (grupo em modo @lid traz
    # o lid em `jid` e o PushName costuma estar guardado só nele).
    var candsPerfil = jidsDaPessoa(jidPref)
    for x in [jStr, lStr]:
      if x.len > 0 and x notin candsPerfil: candsPerfil.add x
    var push = if oculto.len == 0: perfilDoNome(disp) else: ""
    if push.len == 0: push = perfilDe(e, candsPerfil)
    let foneFmt = if jidPref.endsWith("@lid") or num.len < 8: "" else: formatarFone(num)
    let exib = exibicaoParticipante(reg.nomeSalvo, push, num, oculto, jidPref.endsWith("@lid"))
    if oculto.len > 0:
      ocultos[oculto] = (if ocultos.hasKey(oculto): "" else: exib)   # dois iguais no grupo: não adivinha
    let pObj = ParticipanteGrupo(
      jid: jidPref,
      numero: num,
      nome: reg.nomeSalvo,
      pushname: push,
      nomeExibicao: exib,
      ehAdmin: gp.isAdmin or gp.isSuperAdmin
    )
    parts.add pObj
    registrarParticipanteNoMapa(nomesJidsGlobal, pObj)
    if lStr.len > 0 and exib.len > 0 and not pareceNumero(exib):
      adicionarMapaNomes(nomesJidsGlobal, lStr, exib)
    elif lStr.len > 0 and foneFmt.len > 0 and not nomesJidsGlobal.hasKey(lStr):
      # Menção "@<lid>" de quem não está salvo: mostra o telefone formatado, não os dígitos do @lid.
      adicionarMapaNomes(nomesJidsGlobal, lStr, foneFmt)
  e.grupoParticipantes[gId] = parts
  ocultoNoGrupo[gId] = ocultos
  lidsNoGrupo[gId] = lidsGrupo
  e.grupoSouAdmin[gId] = souAdmin
  e.grupoPartConsulta[gId] = agora
  if g.isParent:
    var cur = e.chatsHist.getOrDefault(gId, PbConversation(id: gId))
    if g.name.len > 0: cur.name = g.name
    cur.isParentGroup = true
    e.chatsHist[gId] = cur
  else:
    var cur = e.chatsHist.getOrDefault(gId, PbConversation(id: gId))
    if cur.name.len == 0 and g.name.len > 0: cur.name = g.name
    if cur.displayName.len == 0 and g.name.len > 0: cur.displayName = g.name
    cur.isDefaultSubgroup = cur.isDefaultSubgroup or g.isDefaultSubGroup
    cur.locked = cur.locked or g.isLocked
    if parentId.len > 0 and cur.parentGroupId.len == 0:
      cur.parentGroupId = parentId
    e.chatsHist[gId] = cur

proc markGroupLeft(e: var Estado, id: string) =
  ## I am not in the group any more. The chat list works out who takes part from the saved members, so I leave that list
  ## instead of the group being forgotten, which would show it as active again.
  e.srvGrupo[id] = "0"
  e.grupoSouAdmin[id] = false
  if e.gruposMeta.hasKey(id):
    var rest: seq[PbGroupParticipant]
    for p in e.gruposMeta[id].participants:
      let me = ehMeuContato(e, normalizarJid(jidParaString(p.jid))) or
               ehMeuContato(e, normalizarJid(jidParaString(p.lid))) or
               ehMeuContato(e, normalizarJid(jidParaString(p.phoneNumber)))
      if not me: rest.add p
    e.gruposMeta[id].participants = rest
    myMembership.del id
  if e.grupoParticipantes.hasKey(id):
    var rest: seq[ParticipanteGrupo]
    for p in e.grupoParticipantes[id]:
      if not jidEhMeu(p.jid, e.meusIds): rest.add p
    e.grupoParticipantes[id] = rest

proc atualizarGruposNeonize(e: var Estado, forcar: bool = false) {.gcsafe.} =
  ## Sincroniza grupos e comunidades via Neonize GetJoinedGroups() (nomes, participantes, admins e vínculos).
  if e.modo != mConectado: return
  let agora = epochTime()
  if not forcar and e.gruposAtualizadosEm > 0.0 and agora - e.gruposAtualizadosEm < 45.0:
    return
  e.gruposAtualizadosEm = agora
  let res = neonizeGetJoinedGroups()
  if res.erro.len > 0 or res.groups.len == 0: return
  var joined: HashSet[string]
  loadRemovedChats(e)
  var rejoined = false
  for g in res.groups:
    let gid = normalizarJid(jidParaString(g.jid))
    if e.removedChats.hasKey(gid):
      # Deleted after leaving: right after that the server may still list it. Later, you are in it again.
      if not e.removedChats.joinedAgain(gid, int64(agora), confirmed = false): continue
      rejoined = true
    registrarGrupoNeonize(e, g, agora)
    joined.incl gid
  if rejoined: saveRemovedChats(e)
  var left: seq[string]
  for id, g in e.gruposMeta:
    if not g.isParent and id notin joined: left.add id   # left or removed, on the phone or by an admin
  for id in left: markGroupLeft(e, id)
  reemitirChatComOculto(e)
  let gasto = epochTime() - agora
  if gasto >= 1.0:
    try: logInfo("ABERTURA: " & $res.groups.len & " grupos lidos em " & formatFloat(gasto, ffDecimal, 1) & " s.")
    except Exception: discard

proc recarregarGrupo(e: var Estado, groupId: string): bool {.gcsafe, discardable.} =
  ## Relê só este grupo (GetGroupInfo, leve) e manda à tela. Sem a função na DLL (ou com erro), relê todos.
  ## false: it had to read all of them.
  if e.modo != mConectado: return
  let r = neonizeGetGroupInfo(groupId)
  if r.erro.len == 0 and r.info.jid.user.len > 0:
    readCommunityMembers(r.info)
    registrarGrupoNeonize(e, r.info, epochTime())
    reemitirChatComOculto(e)
    result = true
  elif saysNotInGroup(r.erro):
    # Expected right after leaving: WhatsApp tells that the group changed. Nothing else has to be read again.
    if e.srvGrupo.getOrDefault(groupId) != "0":
      markGroupLeft(e, groupId)
      marcarChatsDirty(e)
    reemitirChatComOculto(e)
    result = true
  else:
    if r.erro.len > 0: escreverLog("GRUPO (" & groupId & "): GetGroupInfo: " & r.erro)
    atualizarGruposNeonize(e, forcar = true)
  if e.grupoParticipantes.hasKey(groupId): emitirParticipantesGrupo(e, groupId)

const
  CHANGED_GROUP_PAUSE = 3.0          ## seconds between two of them: after days away, dozens change at once
  CHANGED_GROUP_FAILURE_PAUSE = 60.0

var
  groupsToReload {.threadvar.}: seq[string]   ## groups that the person opened: asked to the server right away
  changedGroups {.threadvar.}: seq[string]    ## groups that changed by themselves: asked little by little
  nextChangedGroup {.threadvar.}: float

proc reloadGroupLater(e: Estado, groupId: string) =
  ## Something changed in the group: name, members, permissions.
  if not ehGrupo(groupId) or groupId in groupsToReload: return
  if groupId == e.chatId: groupsToReload.add groupId
  elif groupId notin changedGroups: changedGroups.add groupId

proc cmdParticipantesGrupo(e: var Estado, payload: string) {.gcsafe.} =
  let groupId = payload.strip()
  if groupId.len == 0 or not ehGrupo(groupId): return
  garantirMeusIdsWpp(e)
  # Only when the address book was never read: each change of a contact already schedules a new reading, which takes
  # seconds, and opening a group had to wait for it.
  if e.agendaAtualizadaEm == 0.0: atualizarAgendaContatos(e)
  if e.grupoParticipantes.hasKey(groupId):
    emitirParticipantesGrupo(e, groupId, forcar = true)
    # The list of all the groups has no members of the community: for announcements, that is asked the first time.
    let missing = groupId notin communityMembers and groupId notin communityRefused and
                  e.gruposMeta.getOrDefault(groupId).isDefaultSubGroup
    if not missing and epochTime() - e.grupoPartConsulta.getOrDefault(groupId, 0.0) < 30.0:
      return
  else:
    participantesNaTela = ""   # the window waits for this group: the answer of the server always goes
  if e.modo != mConectado: return
  if groupId notin groupsToReload: groupsToReload.add groupId

proc tickGroupReload(e: var Estado) {.gcsafe.} =
  ## Asks the server for the data of a group, when nothing that the person did is waiting.
  if haComandoPendente(): return
  if groupsToReload.len > 0:
    let groupId = groupsToReload[0]
    groupsToReload.delete(0)
    recarregarGrupo(e, groupId)
    return
  if changedGroups.len == 0 or epochTime() < nextChangedGroup or emRajadaOffline(e): return
  let groupId = changedGroups[0]
  changedGroups.delete(0)
  if recarregarGrupo(e, groupId): nextChangedGroup = epochTime() + CHANGED_GROUP_PAUSE
  else:
    changedGroups.setLen(0)          # all the groups were read instead
    nextChangedGroup = epochTime() + CHANGED_GROUP_FAILURE_PAUSE
