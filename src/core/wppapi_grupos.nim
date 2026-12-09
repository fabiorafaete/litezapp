## LiteZapp — Normalização de agenda de contatos, grupos,
## participantes/administradores e envio de menções.
import std/[json, strutils, tables, sets, algorithm]
import sessao, mencoes

type
  RespGrupo* = object
    recebeu*: bool
    codigo*: int
    corpo*: string
    erro*: string

proc falhouGrupo*(r: RespGrupo): bool {.inline.} =
  (not r.recebeu) or r.codigo >= 400

proc jidDeJson*(n: JsonNode, sufPadrao: string = "@c.us"): string =
  if n.isNil: return ""
  case n.kind
  of JString:
    let s = normalizarJidContato(n.getStr())
    if s.len == 0: ""
    elif '@' in s or sufPadrao.len == 0: s
    else: s & sufPadrao
  of JObject:
    let s = normalizarJidContato(n{"_serialized"}.getStr())
    if s.len > 0: return s
    let u = n{"user"}.getStr().split(':')[0].strip()
    let sv = n{"server"}.getStr().strip()
    if u.len > 0 and sv.len > 0: u & "@" & sv
    elif u.len > 0 and sufPadrao.len > 0: u & sufPadrao
    else: u
  else: ""

proc primeiroNaoNumerico*(itens: openArray[string]): string =
  for it in itens:
    let t = it.strip()
    if t.len > 0 and not pareceTelefone(t): return t
  ""

proc extrairNumeroContatoJson(c: JsonNode, jid, altLid: string, lidFone: Table[string, string]): string =
  result = extrairNumeroJid(c{"phoneNumber"}.getStr())
  if result.len == 0: result = extrairNumeroJid(jidDeJson(c{"phoneNumber"}, ""))
  if result.len == 0 and jid.endsWith("@lid") and lidFone.hasKey(jid):
    result = extrairNumeroJid(lidFone[jid])
  if result.len == 0 and altLid.len > 0 and lidFone.hasKey(altLid):
    result = extrairNumeroJid(lidFone[altLid])
  if result.len == 0 and jid.len > 0 and not jid.endsWith("@lid"):
    result = extrairNumeroJid(jid)

proc extrairRegistroContatoJson*(c: JsonNode, lidFone: var Table[string, string]): tuple[jid, altLid: string, reg: RegistroContato] =
  ## Extrai contato separando estritamente nome salvo na agenda (prioridade 1) x perfil (prioridade 2).
  if c.isNil or c.kind != JObject: return
  let jid = jidDeJson(c{"id"}, "@c.us")
  let altLid = jidDeJson(c{"lid"}, "@lid")
  if jid.len == 0 or jid == "status@broadcast" or jid.endsWith("@g.us") or
     jid.endsWith("@broadcast") or jid.endsWith("@newsletter"): return
  if c{"isGroup"}.getBool(false) or c{"isMe"}.getBool(false) or c{"isPSA"}.getBool(false): return
  if not c{"isUser"}.isNil and c{"isUser"}.kind == JBool and not c{"isUser"}.getBool(true): return

  let num = extrairNumeroContatoJson(c, jid, altLid, lidFone)
  if altLid.len > 0 and num.len >= 8:
    lidFone[altLid] = num & "@c.us"
  elif jid.endsWith("@lid") and num.len >= 8:
    lidFone[jid] = num & "@c.us"

  let temIsMy = not c{"isMyContact"}.isNil
  let temFlagSalvo = temIsMy or (not c{"isAddressBookContact"}.isNil)
  let ehSalvo =
    if temIsMy: c{"isMyContact"}.getBool(false)
    else: c{"isAddressBookContact"}.getBool(false)
  let rawName = c{"name"}.getStr().strip()
  let rawFirst = c{"firstName"}.getStr().strip()
  let rawLast = c{"lastName"}.getStr().strip()
  let rawFull = if rawFirst.len > 0 and rawLast.len > 0: rawFirst & " " & rawLast else: rawFirst
  let rawShort = c{"shortName"}.getStr().strip()
  let rawDisplay = c{"displayName"}.getStr().strip()
  let rawVerif = c{"verifiedName"}.getStr().strip()
  let rawPush = c{"pushname"}.getStr().strip()
  let rawNotif = c{"notifyName"}.getStr().strip()
  let rawFmt = c{"formattedName"}.getStr().strip()

  let nomeSalvo =
    if ehSalvo or not temFlagSalvo:
      primeiroNaoNumerico([rawName, rawFull, rawShort, rawDisplay, rawFmt])
    else:
      ""

  var perfilCand = @[rawVerif, rawPush, rawNotif, rawDisplay]
  if not ehSalvo: perfilCand.add rawShort
  perfilCand.add rawFmt
  let nomePerfil = primeiroNaoNumerico(perfilCand)

  result.jid = jid
  result.altLid = altLid
  result.reg = RegistroContato(nomeSalvo: nomeSalvo, nomePerfil: nomePerfil, numero: num)

proc mesclarRegistroContato(base, novo: RegistroContato): RegistroContato =
  result = base
  if result.nomeSalvo.len == 0: result.nomeSalvo = novo.nomeSalvo
  if result.nomePerfil.len == 0: result.nomePerfil = novo.nomePerfil
  if result.numero.len == 0: result.numero = novo.numero

proc guardarRegistroPorChave(agenda: var Table[string, RegistroContato], chave: string, reg: RegistroContato) =
  let k = normalizarJidContato(chave)
  if k.len == 0: return
  if agenda.hasKey(k): agenda[k] = mesclarRegistroContato(agenda[k], reg)
  else: agenda[k] = reg

proc registrarContatoAgenda*(agenda: var Table[string, RegistroContato], jid, altLid: string, reg: RegistroContato) =
  if reg.nomeSalvo.len == 0 and reg.nomePerfil.len == 0 and reg.numero.len == 0: return
  guardarRegistroPorChave(agenda, jid, reg)
  if altLid.len > 0: guardarRegistroPorChave(agenda, altLid, reg)
  if reg.numero.len >= 8:
    guardarRegistroPorChave(agenda, reg.numero, reg)
    guardarRegistroPorChave(agenda, reg.numero & "@c.us", reg)
    let altBr = chaveBrAlternativa(reg.numero)
    if altBr.len > 0:
      guardarRegistroPorChave(agenda, altBr, reg)
      guardarRegistroPorChave(agenda, altBr & "@c.us", reg)

proc buscarRegistroAgenda*(agenda: Table[string, RegistroContato], jid, num: string,
                           lidFone: Table[string, string]): RegistroContato =
  let jNorm = normalizarJidContato(jid)
  var chaves = @[jNorm]
  if jNorm.endsWith("@lid") and lidFone.hasKey(jNorm):
    let res = normalizarJidContato(lidFone[jNorm])
    chaves.add res
    let dRes = extrairNumeroJid(res)
    if dRes.len > 0: chaves.add dRes
  let dJid = if not jNorm.endsWith("@lid"): extrairNumeroJid(jNorm) else: ""
  for d in [num, dJid]:
    if d.len > 0:
      chaves.add(d & "@c.us")
      chaves.add d
      let alt = chaveBrAlternativa(d)
      if alt.len > 0:
        chaves.add(alt & "@c.us")
        chaves.add alt
  for k in chaves:
    if k.len > 0 and agenda.hasKey(k):
      result = mesclarRegistroContato(result, agenda[k])

proc parsearAgendaContatos*(j: JsonNode, lidFone: var Table[string, string],
                            ignorarLids: HashSet[string] = initHashSet[string]()): Table[string, RegistroContato] =
  result = initTable[string, RegistroContato]()
  if j.isNil: return
  var arr = j{"response"}
  if arr.isNil and j.kind == JArray: arr = j
  if arr.isNil or arr.kind != JArray: return
  for c in arr:
    let ext = extrairRegistroContatoJson(c, lidFone)
    if ext.jid.len == 0: continue
    if ext.jid.endsWith("@lid") and ext.jid in ignorarLids: continue
    registrarContatoAgenda(result, ext.jid, ext.altLid, ext.reg)

proc extrairListaAdmins*(j: JsonNode): HashSet[string] =
  if j.isNil: return
  var arr = j{"response"}
  if arr.isNil: arr = j
  if arr.kind != JArray: return

  proc coletar(n: JsonNode, dst: var HashSet[string]) =
    if n.isNil: return
    case n.kind
    of JArray:
      for sub in n: coletar(sub, dst)
    of JString, JObject:
      let jid = jidDeJson(n, "@c.us")
      if jid.len > 0: dst.incl jid
    else: discard

  coletar(arr, result)

proc extrairAdminsDeInfo*(j: JsonNode, mapaAdmin: var Table[string, bool],
                          ordemIds: var seq[string]) =
  if j.isNil: return
  var resp = j{"response"}
  if resp.isNil or resp.kind != JObject: resp = j
  let parts = resp{"participants"}
  if parts.isNil or parts.kind != JArray: return
  for p in parts:
    if p.kind != JObject: continue
    let jid = jidDeJson(p{"id"}, "@c.us")
    if jid.len == 0: continue
    let adm = p{"isAdmin"}.getBool(false) or p{"isSuperAdmin"}.getBool(false) or
              p{"admin"}.getBool(false)
    mapaAdmin[jid] = adm
    if jid notin ordemIds: ordemIds.add jid

proc parsearParticipantesDeRespostas*(jsonMembers, jsonInfo, jsonAdmins: JsonNode,
                                     meusIds: HashSet[string],
                                     lidFone: var Table[string, string],
                                     contatosAgenda: Table[string, RegistroContato] = initTable[string, RegistroContato]()): tuple[souAdmin: bool, participantes: seq[ParticipanteGrupo]] =
  ## Unifica `/group-members`, `/group-info`, `/group-admins` e agenda salva, com prioridade:
  ## 1) contato salvo; 2) nome do perfil; 3) número formatado.
  var mapaAdmin = initTable[string, bool]()
  var todosIds: seq[string]
  if not jsonInfo.isNil:
    extrairAdminsDeInfo(jsonInfo, mapaAdmin, todosIds)
  if not jsonAdmins.isNil:
    for admJid in extrairListaAdmins(jsonAdmins):
      mapaAdmin[admJid] = true
      if admJid notin todosIds: todosIds.add admJid

  var porJid = initTable[string, ParticipanteGrupo]()
  var arrMembros = if not jsonMembers.isNil: jsonMembers{"response"} else: nil
  if arrMembros.isNil and not jsonMembers.isNil and jsonMembers.kind == JArray:
    arrMembros = jsonMembers

  if not arrMembros.isNil and arrMembros.kind == JArray:
    for c in arrMembros:
      let ext = extrairRegistroContatoJson(c, lidFone)
      let jid = ext.jid
      if jid.len == 0: continue
      if jid notin todosIds: todosIds.add jid

      let daAgenda = buscarRegistroAgenda(contatosAgenda, jid, ext.reg.numero, lidFone)
      let reg = mesclarRegistroContato(ext.reg, daAgenda)
      let numReal = if reg.numero.len > 0: reg.numero
                    elif jid.endsWith("@lid") and lidFone.hasKey(jid): extrairNumeroJid(lidFone[jid])
                    elif jid.endsWith("@lid"): ""
                    else: extrairNumeroJid(jid)
      let adm = mapaAdmin.getOrDefault(jid, false) or
                c{"isAdmin"}.getBool(false) or c{"isSuperAdmin"}.getBool(false)
      let exib = escolherMelhorNome(reg.nomeSalvo, reg.nomePerfil, numReal, parteUsuarioJid(jid))
      porJid[jid] = ParticipanteGrupo(
        jid: jid,
        numero: numReal,
        nome: reg.nomeSalvo,
        pushname: reg.nomePerfil,
        nomeExibicao: exib,
        ehAdmin: adm
      )

  for jid in todosIds:
    var p = porJid.getOrDefault(jid, ParticipanteGrupo(jid: jid))
    let daAgenda = buscarRegistroAgenda(contatosAgenda, jid, p.numero, lidFone)
    if p.nome.len == 0: p.nome = daAgenda.nomeSalvo
    if p.pushname.len == 0: p.pushname = daAgenda.nomePerfil
    if p.numero.len == 0:
      if daAgenda.numero.len > 0: p.numero = daAgenda.numero
      elif jid.endsWith("@lid") and lidFone.hasKey(jid): p.numero = extrairNumeroJid(lidFone[jid])
      elif not jid.endsWith("@lid"): p.numero = extrairNumeroJid(jid)
    p.nomeExibicao = escolherMelhorNome(p.nome, p.pushname, p.numero, parteUsuarioJid(jid))
    p.ehAdmin = p.ehAdmin or mapaAdmin.getOrDefault(jid, false)

    let ehEu = participanteEhEu(p, meusIds) or
               (p.numero.len > 0 and (p.numero & "@c.us") in mapaAdmin and jidEhMeu(p.numero & "@c.us", meusIds))
    if ehEu and p.ehAdmin:
      result.souAdmin = true
    result.participantes.add p

  if not result.souAdmin:
    for admJid, flag in mapaAdmin:
      if not flag: continue
      if jidEhMeu(admJid, meusIds) or
         (admJid.endsWith("@lid") and lidFone.hasKey(admJid) and jidEhMeu(lidFone[admJid], meusIds)):
        result.souAdmin = true
        break

  result.participantes.sort(proc (a, b: ParticipanteGrupo): int =
    cmp(normalizarTextoBusca(a.nomeExibicao), normalizarTextoBusca(b.nomeExibicao))
  )

proc montarPayloadEnvioGrupo*(chatId: string, grupo: bool, texto: string,
                              mentionedJids: seq[string],
                              quotedMsgId: string = ""): tuple[rota: string, corpo: JsonNode] =
  ## Monta payload de envio preservando respostas e menções.
  if quotedMsgId.len > 0 and mentionedJids.len > 0:
    result.rota = "/send-message"
    result.corpo = %* {
      "phone": chatId,
      "isGroup": grupo,
      "message": texto,
      "options": {
        "quotedMsg": quotedMsgId,
        "mentionedList": mentionedJids
      }
    }
  elif mentionedJids.len > 0:
    result.rota = "/send-mentioned"
    result.corpo = %* {
      "phone": chatId,
      "isGroup": grupo,
      "message": texto,
      "mentioned": mentionedJids
    }
  elif quotedMsgId.len > 0:
    result.rota = "/send-reply"
    result.corpo = %* {
      "phone": chatId,
      "isGroup": grupo,
      "message": texto,
      "messageId": quotedMsgId
    }
  else:
    result.rota = "/send-message"
    result.corpo = %* {
      "phone": chatId,
      "isGroup": grupo,
      "message": texto
    }
