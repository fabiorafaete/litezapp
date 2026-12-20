# Who I am (phone and @lid), and verified names of business accounts.
# Part of wppapi.nim: included by it, does not compile alone. The order of the includes matters.

var
  meuUsuarioCache {.threadvar.}: string
  meuUsuarioTent {.threadvar.}: int


proc normalizarJid(id: string): string = normalizarJidContato(id)

proc knownChatId(e: Estado, jid: string): string =
  ## Id of the chat or person: an @lid becomes the phone number when it is known.
  result = normalizarJid(jid)
  if result.endsWith("@lid") and e.lidFone.hasKey(result): result = normalizarJid(e.lidFone[result])

proc wireJid(jid: string): string =
  ## The DLL wants @s.whatsapp.net instead of @c.us. Groups and @lid go as they are.
  result = normalizarJid(jid)
  if result.endsWith("@c.us"): result = result[0 ..< result.len - 5] & "@s.whatsapp.net"

proc senderOf(e: Estado, msgId: string): string =
  ## Who sent a group message. Memory only knows the ones of this session: the others come from the database.
  result = e.msgRemetentes.getOrDefault(msgId)
  if result.len > 0 or msgId.len == 0: return
  try:
    for found in messagesWhere("id = ?", msgId, 1): result = found.msg.remJid
  except Exception: registrarExcecao("Could not read who sent a message")

# Nome verificado de contas comerciais (ex.: "Amazon Brasil"), como o WhatsApp oficial mostra
# quando o número não está salvo. Vem nas mensagens (VerifiedName) e no histórico (verifiedBizName).
var
  nomesComerciais {.threadvar.}: Table[string, string]
  nomesComerciaisLidos {.threadvar.}: bool

proc carregarNomesComerciais() =
  if nomesComerciaisLidos: return
  nomesComerciaisLidos = true
  try:
    for l in metaLer("nomes_comerciais").splitLines():
      let p = l.split(SEP_CAMPO, 1)
      if p.len == 2 and p[0].len > 0 and p[1].len > 0: nomesComerciais[p[0]] = p[1]
  except Exception: discard

proc nomeComercialDe(id: string): string =
  carregarNomesComerciais()
  let j = normalizarJid(id)
  if nomesComerciais.hasKey(j): return nomesComerciais[j]
  let alt = if j.endsWith("@lid") and lidFoneGlobal.hasKey(j): normalizarJid(lidFoneGlobal[j]) else: ""
  if alt.len > 0 and nomesComerciais.hasKey(alt): return nomesComerciais[alt]
  ""

proc registrarNomeComercial(id, nome: string) =
  let j = normalizarJid(id)
  let n = nome.strip()
  if j.len == 0 or n.len == 0 or ehGrupo(j): return
  carregarNomesComerciais()
  if nomesComerciais.getOrDefault(j, "") == n: return
  nomesComerciais[j] = n
  var linhas: seq[string]
  for k, v in nomesComerciais: linhas.add k & SEP_CAMPO & v
  try: metaGravar("nomes_comerciais", linhas.join("\n"))
  except Exception: discard

proc formatarFone(dig: string): string = formatarFoneLimpo(dig)


proc registrarMeuId(e: var Estado, id: string) =
  let norm = normalizarJid(id)
  if norm.len == 0 or ehGrupo(norm): return
  e.meusIds.incl norm
  if not norm.endsWith("@lid"):
    let u = parteUsuario(norm)
    if u.len > 0:
      e.meusIds.incl u
      if e.meuUser.len == 0 and u.allCharsInSet(Digits):
        e.meuUser = u
        meuUsuarioCache = u

proc emitirMeusIdsSeMudou(e: var Estado) =
  if e.meusIds.len == 0: return
  var lista: seq[string]
  for x in e.meusIds: lista.add x
  lista.sort()
  let payload = lista.join($SEP_CAMPO)
  if payload != e.ultimoEvMeusIds:
    e.ultimoEvMeusIds = payload
    enviarEvento(EV_MEUS_IDS, payload)

proc esquecerMeuUsuarioWpp() =
  meuUsuarioCache = ""
  meuUsuarioTent = 0

proc garantirMeusIdsWpp(e: var Estado) =
  ## Lê GetMe() da Neonize (e GetLIDFromPN se necessário) e notifica a tela sobre os seus IDs.
  if (e.meuUser.len == 0 or meuUsuarioCache.len == 0) and meuUsuarioTent < 3:
    inc meuUsuarioTent
    let (okMe, dev) = neonizeGetMe()
    if okMe:
      let jStr = jidParaString(dev.jid)
      if jStr.len > 0: registrarMeuId(e, jStr)
      elif dev.jid.user.len > 0: registrarMeuId(e, dev.jid.user & "@c.us")
      let lidStr = jidParaString(dev.lid)
      if lidStr.len > 0: registrarMeuId(e, lidStr)
      if dev.pushName.len > 0:
        meuNomeWpp = dev.pushName
  if e.meuUser.len > 0:
    e.meusIds.incl(e.meuUser & "@c.us")
    e.meusIds.incl(e.meuUser & "@s.whatsapp.net")
    e.meusIds.incl(e.meuUser)
    if not e.meuLidBuscado:
      e.meuLidBuscado = true
      let lidStr = normalizarJid(neonizeGetLidFromPn(e.meuUser & "@s.whatsapp.net"))
      if lidStr.len > 0 and lidStr.endsWith("@lid"):
        registrarMeuId(e, lidStr)
        e.lidFone[lidStr] = e.meuUser & "@c.us"
        lidFoneGlobal[lidStr] = e.meuUser & "@c.us"
  emitirMeusIdsSeMudou(e)

proc ehMeuContato(e: Estado, id: string): bool =
  let norm = normalizarJid(id)
  if norm.len == 0 or ehGrupo(norm): return false
  if norm in e.meusIds: return true
  if not norm.endsWith("@lid"):
    let u = parteUsuario(norm)
    if u.len > 0 and (u == e.meuUser or u in e.meusIds): return true
  if norm.endsWith("@lid") and e.lidFone.hasKey(norm):
    let fone = normalizarJid(e.lidFone[norm])
    if fone in e.meusIds or (e.meuUser.len > 0 and parteUsuario(fone) == e.meuUser): return true
  false

proc meuUsuarioWpp(e: var Estado): string =
  ## Seu número (sem @c.us), lido via Neonize GetMe(); "" se ainda não disponível.
  garantirMeusIdsWpp(e)
  if e.meuUser.len > 0: e.meuUser else: meuUsuarioCache
