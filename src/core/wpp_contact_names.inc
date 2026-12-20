# Names of people: address book, profile name, or number.
# Part of wppapi.nim: included by it, does not compile alone. The order of the includes matters.

const NOME_LID_DESCONHECIDO = "Contato"   ## @lid cujo telefone o WhatsApp ainda não informou (raro) i18n-ok: stored and compared

proc foneDoLidSalvo(lid: string): string =
  ## Telefone de um @lid pelo mapa global ou pela base local do whatsmeow (GetPNFromLID, sem rede). Sem resposta,
  ## tenta de novo após 1 min: o par lid->telefone costuma chegar logo depois (sincronização, participantes).
  if lidFoneGlobal.hasKey(lid): return normalizarJid(lidFoneGlobal[lid])
  if epochTime() - lidFalhou.getOrDefault(lid, 0.0) < 60.0: return ""
  let pn = normalizarJid(neonizeGetPnFromLid(lid))
  if pn.len > 0 and not pn.endsWith("@lid"):
    lidFoneGlobal[lid] = pn
    return pn
  lidFalhou[lid] = epochTime()
  ""

proc foneDoLid(e: Estado, lid: string): string =
  ## Telefone (jid @c.us) de um @lid: o que já se sabe; senão a base local do whatsmeow.
  if e.lidFone.hasKey(lid): return normalizarJid(e.lidFone[lid])
  foneDoLidSalvo(lid)

var
  lidDoFoneGlobal {.threadvar.}: Table[string, string]
    ## telefone (@c.us) -> @lid: o inverso de lidFoneGlobal, mais o que a base do whatsmeow respondeu.
  lidFoneIndexados {.threadvar.}: int
    ## tamanho de lidFoneGlobal na última vez que o inverso foi montado (cresceu: monta de novo).

proc lidDoFoneSalvo(fone: string): string =
  ## @lid de um telefone: mapa global (lid -> telefone) ou base local do whatsmeow (GetLIDFromPN, sem rede).
  ## Sem resposta, tenta de novo após 1 min, como foneDoLidSalvo.
  let f = normalizarJid(fone)
  if f.len == 0 or f.endsWith("@lid") or ehGrupo(f): return ""
  if lidFoneGlobal.len != lidFoneIndexados:
    for lid, pn in lidFoneGlobal:
      if lid.endsWith("@lid"): lidDoFoneGlobal[normalizarJid(pn)] = lid
    lidFoneIndexados = lidFoneGlobal.len
  if lidDoFoneGlobal.hasKey(f): return lidDoFoneGlobal[f]
  if epochTime() - lidFalhou.getOrDefault(f, 0.0) < 60.0: return ""
  let lid = normalizarJid(neonizeGetLidFromPn(parteUsuario(f) & "@s.whatsapp.net"))
  if lid.endsWith("@lid"):
    lidDoFoneGlobal[f] = lid
    return lid
  lidFalhou[f] = epochTime()
  ""

proc jidsDaPessoa(j: string): seq[string] =
  ## O jid e o outro jid da mesma pessoa (o telefone de um @lid, o @lid de um telefone). O PushName, a agenda
  ## e o nome comercial podem estar guardados em qualquer um dos dois: buscar só num deles deixava contatos
  ## sem o "~perfil" ao lado do número.
  let jn = normalizarJid(j)
  if jn.len == 0: return
  result.add jn
  let outro = if jn.endsWith("@lid"): foneDoLidSalvo(jn) else: lidDoFoneSalvo(jn)
  if outro.len > 0 and outro != jn: result.add outro

proc foneDosJids(cands: openArray[string]): string =
  ## Telefone real (só dígitos) entre os jids da pessoa; "" se só há @lid (nunca os dígitos do @lid).
  for c in cands:
    if c.endsWith("@lid"): continue
    let u = parteUsuario(c)
    if u.len >= 8 and u.allCharsInSet(Digits): return u
  ""

proc nomeSalvoDoCelular(cands: openArray[string]): string =
  ## Nome salvo que o celular mandou com a conversa particular desta pessoa ("" se não houver).
  for cand in cands:
    let n = nomesCelularGlobal.getOrDefault(cand, "")
    if n.len > 0: return n
  ""

proc nomeSalvoDosJids(cands: openArray[string]): string =
  ## Nome da agenda (whatsmeow) ou o que o celular dá à conversa, em qualquer jid da pessoa.
  for cand in cands:
    let reg = buscarRegistroAgenda(contatosAgendaGlobal, cand, parteUsuario(cand), lidFoneGlobal)
    if reg.nomeSalvo.len > 0: return reg.nomeSalvo
  nomeSalvoDoCelular(cands)

var
  perfisGravados {.threadvar.}: Table[string, string]
    ## jid -> último nome de perfil gravado com uma mensagem recebida (ver perfisGravadosBanco).
  perfisGravadosLidos {.threadvar.}: bool

proc perfilGravadoDe(jid: string): string =
  ## Nome de perfil que chegou com uma mensagem desta pessoa em outra sessão e ficou só no banco do app (a base
  ## do whatsmeow não o guarda quando veio pelo histórico). Lido do banco uma vez por sessão.
  if not perfisGravadosLidos:
    try:
      for (j, nome) in perfisGravadosBanco():
        let jn = normalizarJid(j)
        let p = lerNome(nome).perfil   # só a parte "~perfil": um nome salvo com til não conta
        if jn.len > 0 and not ehGrupo(jn) and ehNomePerfil(p): perfisGravados[jn] = p
      perfisGravadosLidos = true
    except Exception: return ""   # banco ainda fechado: tenta de novo na próxima
  perfisGravados.getOrDefault(normalizarJid(jid), "")

proc perfilDosJids(cands: openArray[string], hist: Table[string, string], pushname = ""): string =
  ## Nome do perfil de quem não está salvo, em qualquer jid da pessoa: comercial > agenda (PushName do
  ## whatsmeow) > histórico > nomes conhecidos > gravado com mensagens antigas > o que veio com a mensagem.
  for cand in cands:
    let comercial = nomeComercialDe(cand)
    if comercial.len > 0: return comercial
    let reg = buscarRegistroAgenda(contatosAgendaGlobal, cand, parteUsuario(cand), lidFoneGlobal)
    for nome in [reg.nomePerfil, hist.getOrDefault(cand, ""), nomesJidsGlobal.getOrDefault(cand, ""),
                 perfilGravadoDe(cand)]:
      let p = perfilDoNome(nome)
      if p.len > 0: return p
  perfilDoNome(pushname)

proc perfilDe(e: Estado, cands: openArray[string], pushname = ""): string {.inline.} =
  perfilDosJids(cands, e.histPushnames, pushname)

proc aprenderPerfil(e: var Estado, jid, nome: string): bool =
  ## Guarda o nome de perfil (PushName) que veio com uma mensagem ou um Status de `jid`. true quando é um nome
  ## que o app ainda não conhecia para esse jid: quem chama atualiza a tela (atualizarPerfisNaTela).
  let n = nome.strip()
  if jid.len == 0 or n.len == 0 or ehGrupo(jid): return false
  let valido = ehNomePerfil(n)
  result = valido and e.histPushnames.getOrDefault(jid, "") != n
  if result: e.perfisNovos.incl normalizarJid(jid)
  e.histPushnames[jid] = n
  if valido: adicionarMapaNomes(nomesJidsGlobal, jid, n)

proc nomeAtualDoJid(jidRaw: string): string =
  ## Nome para mostrar AGORA, pelo jid: contato salvo; senão "telefone ~perfil"; "" se ainda não se sabe
  ## nada (fica o nome gravado). Usado ao mandar mensagens para a tela, porque o telefone de um @lid
  ## muitas vezes só chega depois da mensagem (sincronização, lista de participantes).
  let j = normalizarJid(jidRaw)
  if j.len == 0 or ehGrupo(j): return ""
  let cands = jidsDaPessoa(j)
  let salvo = nomeSalvoDosJids(cands)
  if salvo.len > 0: return salvo
  # Sem telefone conhecido (oculto pela pessoa), sobra só o perfil.
  let vazio = initTable[string, string]()
  let perfil = perfilDosJids(cands, vazio)
  nomeComposto(identidade("", perfil, foneDosJids(cands)))

proc digitosDoChat(e: Estado, id: string, reg: RegistroContato): string =
  ## Telefone real (só dígitos) de uma conversa particular; @lid é traduzido pelo mapa ou pela base do whatsmeow.
  ## "" quando não se sabe (nunca os dígitos do @lid).
  if not id.endsWith("@lid"): return extrairNumeroJid(id)
  let pn = foneDoLid(e, id)
  if pn.len > 0 and not pn.endsWith("@lid"): return extrairNumeroJid(pn)
  if reg.numero.len >= 8 and reg.numero.allCharsInSet(Digits): reg.numero else: ""

proc comPerfil(fone, perfil: string): string =
  ## Nome guardado de quem não está salvo: "+55 11 99999-0000 ~Nome do perfil" (forma única: contact_display.nim).
  ## A tela mostra com nomeParaMostrar; o número guardado serve aos Dados do contato.
  nomeComposto(IdentidadeContato(fone: fone, perfil: limparPerfil(perfil)))

proc nomeDoCelularValido(t, id: string): bool =
  ## Nome que o celular mandou com a conversa e que é um nome de verdade: não é número (nem mascarado), nem
  ## "~perfil", nem os dígitos de um @lid.
  let n = t.strip()
  n.len > 0 and n[0] != '~' and not pareceNumero(n) and n != parteUsuario(id)

proc nomeChatPrivado(e: Estado, ci: var ChatInfo, nomeCelular = "", exibicaoCelular = ""): bool =
  ## Título da conversa particular na lista, no padrão do WhatsApp (contact_display.nim): nome salvo (agenda do
  ## whatsmeow, comercial ou o nome que o celular dá à conversa); senão o "~perfil"; senão o
  ## número real. Sem número nem perfil: o número mascarado legível ou "Contato"
  ## (nunca um @lid cru). true quando o título é um nome de verdade, que pode ir ao mapa de nomes.
  let reg = buscarRegistroAgenda(e.contatosAgenda, ci.id, parteUsuario(ci.id), e.lidFone)
  let cands = jidsDaPessoa(ci.id)
  let perfil = perfilDe(e, cands)
  # `name` (HistorySync, campo 13) é o nome que o celular dá à conversa: o da agenda dele, mesmo que seja igual
  # ao nome de perfil (muita gente salva o contato com o nome que a pessoa usa). `displayName` (38) pode ser
  # o PushName: só vale como nome salvo quando é diferente do perfil conhecido.
  if nomeDoCelularValido(nomeCelular, ci.id):
    nomesCelularGlobal[ci.id] = nomeCelular.strip()
  elif nomeDoCelularValido(exibicaoCelular, ci.id):
    let exib = exibicaoCelular.strip()
    var ehPerfil = cmpIgnoreCase(exib, perfil) == 0
    for cand in cands:
      if cmpIgnoreCase(exib, perfilDoNome(e.histPushnames.getOrDefault(cand, ""))) == 0: ehPerfil = true
    if not ehPerfil: nomesCelularGlobal[ci.id] = exib
  let ident = identidade(primeiroNaoVazio(reg.nomeSalvo, nomeComercialDe(ci.id), nomeSalvoDoCelular(cands)),
                         perfil, digitosDoChat(e, ci.id, reg))
  ci.nome = nomeParaMostrar(ident)
  if ci.nome.len > 0: return ident.salvo.len > 0
  let oculto = ocultoDoLid.getOrDefault(ci.id, "")
  ci.nome = if oculto.len > 0: numeroOcultoLegivel(oculto)
            elif ci.id.endsWith("@lid"): NOME_LID_DESCONHECIDO
            else: foneExibicao(ci.id)

proc resolverNomeContatoMsg(e: Estado, jidRaw, pushname: string): string =
  ## Ordem do WhatsApp: contato salvo > telefone real + "~perfil" > "~perfil" (telefone oculto pela pessoa) >
  ## número mascarado legível > "Contato". @lid é traduzido para o telefone (mapas e base do whatsmeow) antes.
  let j = normalizarJid(jidRaw)
  if j.len == 0: return pushname.strip()
  var cands = @[j]
  let outro = if j.endsWith("@lid"): foneDoLid(e, j) else: lidDoFoneSalvo(j)
  if outro.len > 0 and outro != j: cands.add outro
  for cand in cands:
    let reg = buscarRegistroAgenda(e.contatosAgenda, cand, parteUsuario(cand), e.lidFone)
    if reg.nomeSalvo.len > 0: return reg.nomeSalvo
  let doCelular = nomeSalvoDoCelular(cands)
  if doCelular.len > 0: return doCelular
  let perfil = perfilDe(e, cands, pushname)
  let fone = foneDosJids(cands)
  if fone.len > 0:
    return comPerfil(formatarFone(fone), perfil)
  if not j.endsWith("@lid"):   # jid sem telefone de verdade (robô, serviço): o perfil ou o próprio id
    return if perfil.len > 0: perfil else: parteUsuario(j)
  if perfil.len > 0: return comPerfil("", perfil)
  let oculto = ocultoDoLid.getOrDefault(j, "")
  if oculto.len > 0: return numeroOcultoLegivel(oculto)
  if ehNumeroOculto(pushname): return numeroOcultoLegivel(pushname)
  NOME_LID_DESCONHECIDO
