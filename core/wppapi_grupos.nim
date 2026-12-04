## LiteZapp — Rotas HTTP/JSON do WPPConnect Server para agenda de contatos, grupos,
## participantes/administradores e envio de menções.
import std/[httpclient, json, strutils, uri, tables, sets, algorithm]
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

proc chamarHttpGrupo(cfg: Config, metodo: HttpMethod, rota, corpo: string, timeoutMs: int): RespGrupo =
  var c: HttpClient = nil
  try:
    c = newHttpClient(timeout = timeoutMs)
    c.headers = newHttpHeaders({"Content-Type": "application/json"})
    if cfg.token.len > 0:
      c.headers["Authorization"] = "Bearer " & cfg.token
    let r =
      if metodo == HttpGet: c.request(cfg.servidor & rota, httpMethod = HttpGet)
      else: c.request(cfg.servidor & rota, httpMethod = metodo, body = corpo)
    result.recebeu = true
    result.codigo = r.code.int
    result.corpo = r.body
  except Exception:
    result.erro = "Não consegui falar com o servidor WhatsApp em " & cfg.servidor & "."
  finally:
    if c != nil:
      try: c.close()
      except Exception: discard

proc renovarTokenGrupo(cfg: var Config): string =
  cfg.token = ""
  let rota = "/api/" & cfg.sessao & "/" & cfg.segredo & "/generate-token"
  let r = chamarHttpGrupo(cfg, HttpPost, rota, "{}", 10000)
  if not r.recebeu: return r.erro
  if r.codigo != 200 and r.codigo != 201:
    return "O servidor recusou gerar o token. Código " & $r.codigo
  try:
    cfg.token = parseJson(r.corpo){"token"}.getStr()
  except Exception:
    discard
  if cfg.token.len == 0: return "Resposta inesperada ao gerar o token."
  salvarConfig(cfg)
  ""

proc apiGrupo*(cfg: var Config, metodo: HttpMethod, rota: string,
               corpo: string = "", timeoutMs: int = 12000): RespGrupo =
  if cfg.token.len == 0:
    let err = renovarTokenGrupo(cfg)
    if err.len > 0: return RespGrupo(erro: err)
  result = chamarHttpGrupo(cfg, metodo, rota, corpo, timeoutMs)
  if result.recebeu and result.codigo == 401:
    let err = renovarTokenGrupo(cfg)
    if err.len > 0: return RespGrupo(erro: err)
    result = chamarHttpGrupo(cfg, metodo, rota, corpo, timeoutMs)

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
  if jid.len == 0 or jid == "status@broadcast": return

  let num = extrairNumeroContatoJson(c, jid, altLid, lidFone)
  if altLid.len > 0 and num.len >= 8:
    lidFone[altLid] = num & "@c.us"
  elif jid.endsWith("@lid") and num.len >= 8:
    lidFone[jid] = num & "@c.us"

  let ehSalvo = c{"isMyContact"}.getBool(false) or c{"isAddressBookContact"}.getBool(false)
  let rawName = c{"name"}.getStr().strip()
  let rawShort = c{"shortName"}.getStr().strip()
  let rawVerif = c{"verifiedName"}.getStr().strip()
  let rawPush = c{"pushname"}.getStr().strip()
  let rawNotif = c{"notifyName"}.getStr().strip()
  let rawFmt = c{"formattedName"}.getStr().strip()

  let nomeSalvo =
    if ehSalvo:
      primeiroNaoNumerico([rawName, rawShort])
    else:
      # Em contatos da agenda, `WAPI.getContact.name` vem do catálogo salvo mesmo se `isMyContact` faltar.
      primeiroNaoNumerico([rawName])

  var perfilCand = @[rawVerif, rawPush, rawNotif]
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

proc parsearAgendaContatos*(j: JsonNode, lidFone: var Table[string, string]): Table[string, RegistroContato] =
  result = initTable[string, RegistroContato]()
  if j.isNil: return
  var arr = j{"response"}
  if arr.isNil and j.kind == JArray: arr = j
  if arr.isNil or arr.kind != JArray: return
  for c in arr:
    let ext = extrairRegistroContatoJson(c, lidFone)
    if ext.jid.len > 0:
      registrarContatoAgenda(result, ext.jid, ext.altLid, ext.reg)

proc carregarContatosAgenda*(cfg: var Config, lidFone: var Table[string, string]): tuple[ok: bool, contatos: Table[string, RegistroContato]] =
  let r = apiGrupo(cfg, HttpGet, "/api/" & cfg.sessao & "/all-contacts", "", 15000)
  if falhouGrupo(r): return
  try:
    let j = parseJson(r.corpo)
    result.contatos = parsearAgendaContatos(j, lidFone)
    result.ok = true
  except Exception:
    discard

proc resolverPnLidViaApi(cfg: var Config, lid: string): string =
  let rPn = apiGrupo(cfg, HttpGet, "/api/" & cfg.sessao & "/contact/pn-lid/" & encodeUrl(lid, usePlus = false), "", 4000)
  if not falhouGrupo(rPn):
    try:
      let j = parseJson(rPn.corpo)
      for chave in ["phoneNumber", "phone_number", "pn"]:
        let pn = j{chave}
        if not pn.isNil:
          let ser = jidDeJson(pn, "@c.us")
          if ser.len > 0 and not ser.endsWith("@lid"):
            let dig = extrairNumeroJid(ser)
            if dig.len >= 8: return dig & "@c.us"
        let respPn = j{"response", chave}
        if not respPn.isNil:
          let ser = jidDeJson(respPn, "@c.us")
          if ser.len > 0 and not ser.endsWith("@lid"):
            let dig = extrairNumeroJid(ser)
            if dig.len >= 8: return dig & "@c.us"
    except Exception: discard
  ""

proc consultarContatoIndividual(cfg: var Config, idContato: string, lidFone: var Table[string, string]): RegistroContato =
  let r = apiGrupo(cfg, HttpGet, "/api/" & cfg.sessao & "/contact/" & encodeUrl(idContato, usePlus = false), "", 5000)
  if falhouGrupo(r): return
  try:
    let j = parseJson(r.corpo)
    var node = j{"response"}
    if node.isNil or node.kind != JObject: node = j{"contact"}
    if node.isNil or node.kind != JObject: node = j
    result = extrairRegistroContatoJson(node, lidFone).reg
  except Exception: discard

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

proc buscarParticipantesGrupo*(cfg: var Config, groupId: string,
                               meusIds: HashSet[string],
                               lidFone: var Table[string, string],
                               contatosAgenda: Table[string, RegistroContato] = initTable[string, RegistroContato]()): tuple[ok: bool, souAdmin: bool, participantes: seq[ParticipanteGrupo]] =
  ## Consulta `/group-info`, `/group-members` (e `/group-admins`), resolvendo `@lid` para casar contatos salvos.
  if groupId.len == 0 or not groupId.endsWith("@g.us"): return
  let encId = encodeUrl(groupId, usePlus = false)
  let base = "/api/" & cfg.sessao

  var jInfo, jMembers, jAdmins: JsonNode = nil
  let rInfo = apiGrupo(cfg, HttpGet, base & "/group-info/" & encId, "", 12000)
  if not falhouGrupo(rInfo):
    try: jInfo = parseJson(rInfo.corpo)
    except Exception: discard

  let rMembers = apiGrupo(cfg, HttpGet, base & "/group-members/" & encId, "", 15000)
  if not falhouGrupo(rMembers):
    try: jMembers = parseJson(rMembers.corpo)
    except Exception: discard

  if jInfo.isNil:
    let rAdmins = apiGrupo(cfg, HttpGet, base & "/group-admins/" & encId, "", 10000)
    if not falhouGrupo(rAdmins):
      try: jAdmins = parseJson(rAdmins.corpo)
      except Exception: discard

  if jInfo.isNil and jMembers.isNil and jAdmins.isNil:
    return

  var parsed = parsearParticipantesDeRespostas(jMembers, jInfo, jAdmins, meusIds, lidFone, contatosAgenda)

  # Para participantes sem nome salvo (sobretudo `@lid`), resolve telefone real via `pn-lid` e reconsulta agenda/contato.
  var lidsResolvidos = 0
  var individuaisBuscados = 0
  for i in 0 ..< parsed.participantes.len:
    var p = parsed.participantes[i]
    if participanteEhEu(p, meusIds) or p.nome.len > 0: continue
    if p.jid.endsWith("@lid") and not lidFone.hasKey(p.jid) and lidsResolvidos < 25:
      inc lidsResolvidos
      let pnJid = resolverPnLidViaApi(cfg, p.jid)
      if pnJid.len > 0:
        lidFone[p.jid] = pnJid
        p.numero = extrairNumeroJid(pnJid)
    var daAgenda = buscarRegistroAgenda(contatosAgenda, p.jid, p.numero, lidFone)
    if daAgenda.nomeSalvo.len == 0 and individuaisBuscados < 15:
      inc individuaisBuscados
      let alvoId = if p.numero.len >= 8: p.numero & "@c.us" else: p.jid
      let extra = consultarContatoIndividual(cfg, alvoId, lidFone)
      daAgenda = mesclarRegistroContato(daAgenda, extra)
    if daAgenda.nomeSalvo.len > 0: p.nome = daAgenda.nomeSalvo
    if p.pushname.len == 0 and daAgenda.nomePerfil.len > 0: p.pushname = daAgenda.nomePerfil
    p.nomeExibicao = escolherMelhorNome(p.nome, p.pushname, p.numero, parteUsuarioJid(p.jid))
    parsed.participantes[i] = p

  parsed.participantes.sort(proc (a, b: ParticipanteGrupo): int =
    cmp(normalizarTextoBusca(a.nomeExibicao), normalizarTextoBusca(b.nomeExibicao))
  )

  result.ok = true
  result.souAdmin = parsed.souAdmin
  result.participantes = parsed.participantes

proc montarPayloadEnvioGrupo*(chatId: string, grupo: bool, texto: string,
                              mentionedJids: seq[string],
                              quotedMsgId: string = ""): tuple[rota: string, corpo: JsonNode] =
  ## Seleciona a rota mais apropriada do WPPConnect Server preservando respostas e menções.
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

proc enviarMensagemComMencoes*(cfg: var Config, chatId: string, grupo: bool,
                                texto: string, mentionedJids: seq[string],
                                quotedMsgId: string = "", timeoutMs: int = 30000): RespGrupo =
  ## Envia mensagem (ou resposta) com `mentionedJidList` via WPPConnect Server.
  let base = "/api/" & cfg.sessao
  let reqInfo = montarPayloadEnvioGrupo(chatId, grupo, texto, mentionedJids, quotedMsgId)
  result = apiGrupo(cfg, HttpPost, base & reqInfo.rota, $reqInfo.corpo, timeoutMs)
  if falhouGrupo(result) and reqInfo.rota == "/send-mentioned":
    let fallback = %* {
      "phone": chatId,
      "isGroup": grupo,
      "message": texto,
      "options": {
        "mentionedList": mentionedJids
      }
    }
    result = apiGrupo(cfg, HttpPost, base & "/send-message", $fallback, timeoutMs)
