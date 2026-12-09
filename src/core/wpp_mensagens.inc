# LiteZapp — Cache local, mesclagem e leitura de mensagens; lista de conversas; sincronização da conversa aberta.
# Parte do wppapi.nim: é incluído por ele (include) e não compila sozinho. A ordem dos includes importa.

var chatEmMemoria {.threadvar.}: string          ## conversa ABERTA cujo conteúdo está espelhado em memória
var msgsEmMemoria {.threadvar.}: seq[MsgInfo]    ## igual ao que está no banco (todo gravador mantém os dois juntos)
var horaLocalMemo {.threadvar.}: Table[int64, string]

proc esquecerMemoriaChat() =
  chatEmMemoria = ""
  msgsEmMemoria = @[]

proc horaLocalCurta(t: int64): string =
  ## "HH:mm" local. A formatação de data do Nim é lenta e era feita para cada mensagem a cada
  ## montagem da lista; o resultado só depende do minuto, então fica memoizado por minuto.
  let k = t div 60
  if horaLocalMemo.hasKey(k): return horaLocalMemo[k]
  result = fromUnix(t).local.format("HH:mm")
  if horaLocalMemo.len > 50000: horaLocalMemo.clear()
  horaLocalMemo[k] = result

proc carregarCacheChat(chatId: string): seq[MsgInfo] =
  if chatId.len > 0 and chatId == chatEmMemoria: return msgsEmMemoria
  carregarMsgs(chatId)

proc salvarCacheChat(chatId: string, msgs: seq[MsgInfo]) =
  substituirMsgs(chatId, msgs)
  if chatId == chatEmMemoria:
    if msgs.len > 0: msgsEmMemoria = msgs
    else: esquecerMemoriaChat()      # substituirMsgs não grava lista vazia: o banco manda
proc lerListaChats(): string = listaChatsSalva()
proc salvarListaChats(payload: string) = guardarListaChats(payload)
proc apagarEstadoSync() = syncLimpar()

proc midiaJaNoCache(msgId: string): bool =
  let rel = caminhoMidia(msgId)
  if rel.len > 0 and fileExists(caminhoAbsoluto(rel)): return true
  let dir = pastaCategoria(cmVoz)
  let prefixo = nomeArquivoSeguro(msgId)
  for ext in [".ogg", ".opus", ".mp3", ".m4a", ".wav", ".mp4", ".aac"]:
    let cand = dir / (prefixo & ext)
    if fileExists(cand) and getFileSize(cand) > 64: return true
  false

proc arquivoLocalDaMidia(msgId: string): string =
  ## Caminho completo do arquivo desta mídia se ela já foi baixada para o computador ("" = não há).
  let rel = caminhoMidia(msgId)
  if rel.len > 0:
    let a = caminhoAbsoluto(rel)
    if fileExists(a) and getFileSize(a) > 0: return a
  let dir = pastaCategoria(cmVoz)
  let prefixo = nomeArquivoSeguro(msgId)
  for ext in [".ogg", ".opus", ".mp3", ".m4a", ".wav", ".mp4", ".aac"]:
    let cand = dir / (prefixo & ext)
    if fileExists(cand) and getFileSize(cand) > 64: return cand
  ""

var
  nomesJidsGlobal {.threadvar.}: Table[string, string]
  contatosAgendaGlobal {.threadvar.}: Table[string, RegistroContato]
  meuNomeWpp {.threadvar.}: string
  lidFoneGlobal {.threadvar.}: Table[string, string]
  lidFalhou {.threadvar.}: Table[string, float]

proc normalizarBusca*(s: string): string =
  normalizarTextoBusca(s)

proc pareceNumero(s: string): bool = pareceTelefone(s)

proc foneExibicao(id: string): string =
  ## Contato não salvo: número formatado como no WhatsApp. @lid sem número conhecido não é telefone.
  let u = parteUsuario(id)
  if id.endsWith("@lid") or u.len < 8 or not u.allCharsInSet(Digits): u
  else: formatarFoneLimpo(u)

proc tempoInicialAck(m: MsgInfo): int64 =
  if m.euMesmo and m.ack >= 0: m.t
  else: 0

proc reconciliarAck(velha, nova: MsgInfo, preservarReacoes: bool = false): MsgInfo =
  result = nova
  if result.duracao == 0: result.duracao = velha.duracao
  if result.transcricao.len == 0: result.transcricao = velha.transcricao
  if preservarReacoes and result.reacoes.len == 0: result.reacoes = velha.reacoes
  if velha.citTipo == "status_reacao" and result.citTipo == "status":
    result.citTipo = "status_reacao"
    result.tipo = "status_reacao"
  if not nova.euMesmo: return
  if nova.ack == ACK_DESCONHECIDO:
    result.ack = velha.ack
    result.tAck = velha.tAck
  elif velha.ack == ACK_DESCONHECIDO:
    result.tAck = tempoInicialAck(nova)
  elif nova.ack >= 0 and velha.ack > nova.ack:
    result.ack = velha.ack
    result.tAck = velha.tAck
  elif nova.ack != velha.ack:
    result.tAck = int64(epochTime())
  else:
    result.tAck = if velha.tAck > 0: velha.tAck else: tempoInicialAck(nova)

const TXT_APAGADA = "Mensagem apagada"
var
  apagadasParaMim {.threadvar.}: seq[string]
  ausentesMsg {.threadvar.}: Table[string, int]      ## mensagens locais que o servidor deixou de listar (consultas seguidas)
  ultimaRetomadaEm {.threadvar.}: float              ## última conexão nova ou retomada: logo depois, "vazio" não é confiável
  histAutoPedido {.threadvar.}: HashSet[string]

proc mesclarMensagens(antigas, novas: seq[MsgInfo], reconciliar: bool = false, preservarReacoes: bool = false): seq[MsgInfo] =
  ## reconciliar = true (só a conversa aberta): mensagem guardada que está DENTRO do período que o servidor
  ## devolveu e não veio, em 2 consultas seguidas, foi apagada no WhatsApp: sai daqui também. As anteriores a
  ## esse período (histórico que o servidor não carregou) nunca são tocadas.
  var mapa = initTable[string, MsgInfo]()
  var ordemChaves: seq[string]
  var corte = 0'i64
  var noServidor = initHashSet[string]()
  var faltando = initTable[string, int]()
  let recente = int64(epochTime()) - 120      # acabou de ser enviada: o servidor pode ainda não listar
  if reconciliar:
    for m in novas:
      if m.t > 0 and (corte == 0 or m.t < corte): corte = m.t
      noServidor.incl(if m.id.len > 0: m.id else: $m.t & "_" & m.remetente & "_" & m.texto)

  proc chaveDe(m: MsgInfo): string =
    if m.id.len > 0: m.id
    else: $m.t & "_" & m.remetente & "_" & m.texto

  var tChamadas: seq[int64]
  for m in novas:
    if m.tipo == "call_log": tChamadas.add m.t

  for m in antigas:
    if m.id.len > 0 and m.id in apagadasParaMim: continue
    if m.tipo == "call_log" and m.id.len == 0 and m.t in tChamadas: continue
    let k = chaveDe(m)
    let ehSintLocal = m.id.startsWith("lzstreact_")
    if not ehSintLocal and corte > 0 and m.t >= corte and m.t < recente and k notin noServidor:
      let n = ausentesMsg.getOrDefault(k, 0) + 1
      faltando[k] = n
      if n >= 2: continue
    if not mapa.hasKey(k):
      ordemChaves.add(k)
    mapa[k] = m

  for m in novas:
    if m.id.len > 0 and m.id in apagadasParaMim: continue
    let k = chaveDe(m)
    if not mapa.hasKey(k):
      ordemChaves.add(k)
      mapa[k] = m
    elif mapa[k].texto != TXT_APAGADA:
      mapa[k] = reconciliarAck(mapa[k], m, preservarReacoes)

  if reconciliar: ausentesMsg = faltando

  for k in ordemChaves:
    result.add(mapa[k])

  var ordenada = true                  # o sort é estável: lista já em ordem sairia igual, sem o custo
  for i in 1 ..< result.len:
    if result[i - 1].t > result[i].t:
      ordenada = false
      break
  if not ordenada:
    result.sort(proc (a, b: MsgInfo): int = cmp(a.t, b.t))
  if result.len > MAX_MSGS_CHAT:
    result = result[^MAX_MSGS_CHAT .. ^1]

var
  meuUsuarioCache {.threadvar.}: string
  meuUsuarioTent {.threadvar.}: int

proc usuarioDeNo(n: JsonNode): string =
  if n.isNil: return ""
  case n.kind
  of JString: result = parteUsuario(n.getStr()).split(':')[0]
  of JObject:
    result = n{"user"}.getStr().split(':')[0]
    if result.len == 0: result = usuarioDeNo(n{"_serialized"})
  else: result = ""

proc normalizarJid(id: string): string = normalizarJidContato(id)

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

proc normalizarTempoSeg(t: int64): int64 {.inline.} =
  if t > 9999999999'i64: t div 1000 else: t

proc textoDeE2E(em: PbE2EMessage, ehAudio: var bool, duracao: var int): string =
  let k = em.kind.toLowerAscii()
  let leg = if em.caption.strip().len > 0: ": " & em.caption.strip() else: ""
  duracao = em.seconds
  ehAudio = k in ["ptt", "audio", "audio_sticker", "video"] or (em.seconds > 0 and k != "call")
  case k
  of "chat": em.text
  of "image": "Imagem" & leg
  of "video": "Vídeo" & leg
  of "ptt": "Mensagem de voz"
  of "audio": "Áudio" & leg
  of "audio_sticker": "Figurinha de áudio" & leg
  of "document":
    var s = "Documento"
    if em.filename.strip().len > 0: s.add " " & em.filename.strip()
    if em.fileLength > 0'u64: s.add " (" & tamanhoTexto(int64(em.fileLength)) & ")"
    s & leg
  of "sticker": "Figurinha"
  of "location": "Localização"
  of "contact": "Contato compartilhado"
  of "poll": "Enquete"
  of "call": "Chamada"
  of "protocol_revoke": TXT_APAGADA
  of "protocol_edit": em.text
  else:
    if em.text.len > 0: em.text
    elif em.caption.len > 0: em.caption
    else: ""

const NOME_LID_DESCONHECIDO = "Contato"   ## @lid cujo telefone o WhatsApp ainda não informou (raro)

proc foneDoLid(e: Estado, lid: string): string =
  ## Telefone (jid @c.us) de um @lid: o que já se sabe; senão a base local do whatsmeow (GetPNFromLID, sem rede).
  ## Sem resposta, só tenta de novo depois de 10 min.
  if e.lidFone.hasKey(lid): return normalizarJid(e.lidFone[lid])
  if lidFoneGlobal.hasKey(lid): return normalizarJid(lidFoneGlobal[lid])
  if epochTime() - lidFalhou.getOrDefault(lid, 0.0) < 600.0: return ""
  let pn = normalizarJid(neonizeGetPnFromLid(lid))
  if pn.len > 0 and not pn.endsWith("@lid"):
    lidFoneGlobal[lid] = pn
    return pn
  lidFalhou[lid] = epochTime()
  ""

proc resolverNomeContatoMsg(e: Estado, jidRaw, pushname: string): string =
  ## Contato salvo > nome comercial > perfil > nome conhecido > telefone formatado (como na lista de conversas).
  ## @lid é sempre traduzido para o telefone antes, para achar o contato salvo e mostrar o número real.
  let j = normalizarJid(jidRaw)
  if j.len == 0: return pushname.strip()
  let jRes = if j.endsWith("@lid"): (let f = foneDoLid(e, j); if f.len > 0: f else: j) else: j
  for cand in (if jRes != j: @[j, jRes] else: @[j]):
    let reg = buscarRegistroAgenda(e.contatosAgenda, cand, parteUsuario(cand), e.lidFone)
    if reg.nomeSalvo.len > 0: return reg.nomeSalvo
  for cand in (if jRes != j: @[j, jRes] else: @[j]):
    let comercial = nomeComercialDe(cand)
    if comercial.len > 0: return comercial
    let reg = buscarRegistroAgenda(e.contatosAgenda, cand, parteUsuario(cand), e.lidFone)
    if reg.nomePerfil.len > 0 and not pareceNumero(reg.nomePerfil): return reg.nomePerfil
    let push = e.histPushnames.getOrDefault(cand, "")
    if push.len > 0 and not pareceNumero(push): return push
    let conhecido = nomesJidsGlobal.getOrDefault(cand, "")
    if conhecido.len > 0 and not pareceNumero(conhecido): return conhecido
  if pushname.strip().len > 0 and not pareceNumero(pushname): return pushname.strip()
  if not jRes.endsWith("@lid"):
    let u = parteUsuario(jRes)
    if u.len >= 8 and u.allCharsInSet(Digits): return formatarFone(u)
    return u
  NOME_LID_DESCONHECIDO

proc pbMsgParaMsgInfo(e: Estado, chatIdCanon, msgId, senderJid: string, euMesmo: bool,
                      rawTs: int64, ack: int, pushName: string, em: PbE2EMessage): MsgInfo =
  var ehAudio = false
  var dur = 0
  let txt = textoDeE2E(em, ehAudio, dur)
  if txt.len == 0: return
  let ts = normalizarTempoSeg(rawTs)
  var menc: seq[string]
  for mj in em.ctx.mentionedJids:
    let mn = normalizarJid(mj)
    if mn.len > 0 and mn notin menc: menc.add mn

  var citAutor, citTexto, citTipo = ""
  var citEu = false
  if em.ctx.stanzaId.len > 0:
    citTipo = if em.ctx.quotedKind.len > 0: em.ctx.quotedKind else: "chat"
    citTexto = em.ctx.quotedText.strip()
    if citTexto.len == 0:
      citTexto = case citTipo
        of "image": "Foto"
        of "video": "Vídeo"
        of "ptt": "Mensagem de voz"
        of "audio": "Áudio"
        of "audio_sticker": "Figurinha de áudio"
        of "document": "Documento"
        of "sticker": "Figurinha"
        else: "Mensagem"
    let pNorm = normalizarJid(em.ctx.participant)
    citEu = pNorm.len > 0 and ehMeuContato(e, pNorm)
    citAutor = if citEu: "Você"
               elif pNorm.len > 0: resolverNomeContatoMsg(e, pNorm, "")
               else: resolverNomeContatoMsg(e, chatIdCanon, pushName)

  let rem = if euMesmo: "Eu"
            else: resolverNomeContatoMsg(e, (if senderJid.len > 0: senderJid else: chatIdCanon), pushName)
  # Nome de cada mencionado, resolvido aqui (agenda, perfil, @lid -> telefone) e guardado com a mensagem:
  # sem isso a tela só tinha os dígitos do "@xxx" e mostrava os do @lid como se fossem telefone.
  var nomesMenc: seq[string]
  for mn in menc:
    if ehMeuContato(e, mn): continue
    let nm = resolverNomeContatoMsg(e, mn, "")
    if nm.len > 0 and nm != NOME_LID_DESCONHECIDO:
      nomesMenc.add mn & "=" & nm.multiReplace(("\x1c", " "), ("=", " "))
  MsgInfo(
    id: msgId,
    remetente: rem,
    texto: txt,
    hora: (if ts > 0: horaLocalCurta(ts) else: ""),
    euMesmo: euMesmo,
    ehAudio: ehAudio,
    t: ts,
    ack: ack,
    tAck: (if euMesmo and ack >= ACK_ENVIADA: ts else: 0'i64),
    duracao: dur,
    tipo: (if em.kind.len > 0: em.kind else: "chat"),
    mencionados: menc,
    mencoesNomes: nomesMenc.join("\x1c"),
    citAutor: citAutor,
    citTexto: citTexto,
    citTipo: citTipo,
    citEu: citEu
  )

proc mapearStatusWebMsg(st: int32, hasStatus: bool): int =
  if not hasStatus: return ACK_DESCONHECIDO
  case st
  of 0: ACK_FALHA
  of 1: ACK_PENDENTE
  of 2: ACK_ENVIADA
  of 3: ACK_ENTREGUE
  of 4: ACK_LIDA
  of 5: ACK_REPRODUZIDA
  else: ACK_ENVIADA

proc nomeConversaPropria(e: Estado, id: string): string =
  ## Conversa comigo mesmo, como no WhatsApp: "Meu nome (você)" ou "+55 93 99999-0000 (você)".
  let fone = if e.meuUser.len >= 8: formatarFoneLimpo(e.meuUser) else: foneExibicao(id)
  primeiroNaoVazio(meuNomeWpp.strip(), fone) & " (você)"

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

  proc preencherUltimaChat(e: Estado, ci: var ChatInfo, aliases: seq[string] = @[]) =
    let grp = ehGrupo(ci.id)
    var achouUlt = false
    var u: tuple[texto: string, euMesmo: bool, ack: int, t: int64, autor: string, senderJid: string]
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
      if (not u.euMesmo) and grp:
        ci.ultimoAutor = if u.senderJid.len > 0: resolverNomeContatoMsg(e, u.senderJid, u.autor)
                         else: u.autor
      else:
        ci.ultimoAutor = ""
      if u.t > ci.t: ci.t = u.t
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
          ci.ultimoAutor = if (not m.euMesmo) and grp: m.remetente else: ""
          if m.t > ci.t: ci.t = m.t
      except Exception: discard

  # 0) Pré-popula grupos e comunidades (grupos-pai em comOculta + nome em comNomePai antes dos subgrupos)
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
    var acheiEu = false
    var souAdm = e.grupoSouAdmin.getOrDefault(gId, false)
    for p in g.participants:
      let pj = normalizarJid(jidParaString(p.jid))
      let pl = normalizarJid(jidParaString(p.lid))
      let pp = normalizarJid(jidParaString(p.phoneNumber))
      if (pj.len > 0 and ehMeuContato(e, pj)) or (pl.len > 0 and ehMeuContato(e, pl)) or
         (pp.len > 0 and ehMeuContato(e, pp)):
        acheiEu = true
        if p.isAdmin or p.isSuperAdmin: souAdm = true
        break
    e.srvGrupo[gId] = if souAdm: "1" elif not acheiEu and g.participants.len > 0: "0" elif g.isLocked: "2" else: "1"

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
      e.srvGrupo[idCanon] = if c.locked: "2" else: "1"

  # 0.5) Consolida @lid -> @c.us conhecidos em e.lidFone para não duplicar nem perder prévia/nome
  var chatsCons = initTable[string, PbConversation]()
  var aliasesPorChat = initTable[string, seq[string]]()
  for rawId, c in e.chatsHist:
    var idCanon = normalizarJid(rawId)
    if idCanon.len == 0: continue
    let rawNorm = idCanon
    if idCanon.endsWith("@lid") and e.lidFone.hasKey(idCanon):
      idCanon = normalizarJid(e.lidFone[idCanon])
    elif c.pnJid.len > 0 and idCanon.endsWith("@lid"):
      idCanon = normalizarJid(c.pnJid)
    if idCanon.len == 0 or
       idCanon == "status@broadcast" or idCanon.endsWith("@broadcast") or
       idCanon.endsWith("@newsletter"):
      continue
    if rawNorm != idCanon:
      if not aliasesPorChat.hasKey(idCanon): aliasesPorChat[idCanon] = @[rawNorm]
      elif rawNorm notin aliasesPorChat[idCanon]: aliasesPorChat[idCanon].add rawNorm
    if not chatsCons.hasKey(idCanon):
      var copia = c
      copia.id = idCanon
      chatsCons[idCanon] = copia
    else:
      var prev = chatsCons[idCanon]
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
      chatsCons[idCanon] = prev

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
    if c.muteEndTime > 0'u64: e.srvSilencio[ci.id] = int64(c.muteEndTime)

    if grp:
      let gName = if e.gruposMeta.hasKey(ci.id): e.gruposMeta[ci.id].name else: ""
      ci.nome = primeiroNaoVazio(gName, c.displayName, c.name, parteUsuario(ci.id))
    else:
      let regAgenda = buscarRegistroAgenda(e.contatosAgenda, ci.id, parteUsuario(ci.id), e.lidFone)
      let pushHist = e.histPushnames.getOrDefault(ci.id, "")
      ci.nome = primeiroNaoVazio(
        regAgenda.nomeSalvo,
        nomeComercialDe(ci.id),
        c.displayName,
        c.name,
        pushHist,
        regAgenda.nomePerfil,
        foneExibicao(ci.id)
      )
      if not ci.id.endsWith("@lid"): ci.nome = formatarSeFone(ci.nome)
      if euProprio: ci.nome = nomeConversaPropria(e, ci.id)
      elif ci.nome.len > 0 and not pareceNumero(ci.nome):
        adicionarMapaNomes(nomesJidsGlobal, ci.id, ci.nome)
    preencherUltimaChat(e, ci, aliasesPorChat.getOrDefault(ci.id, @[]))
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
        if not e.srvGrupo.hasKey(ci.id): e.srvGrupo[ci.id] = "1"
      else:
        let regAgenda = buscarRegistroAgenda(e.contatosAgenda, ci.id, parteUsuario(ci.id), e.lidFone)
        let pushHist = e.histPushnames.getOrDefault(ci.id, "")
        ci.nome = primeiroNaoVazio(regAgenda.nomeSalvo, nomeComercialDe(ci.id), pushHist,
                                   regAgenda.nomePerfil, foneExibicao(ci.id))
        if not ci.id.endsWith("@lid"): ci.nome = formatarSeFone(ci.nome)
        if euProprio: ci.nome = nomeConversaPropria(e, ci.id)
        elif ci.nome.len > 0 and not pareceNumero(ci.nome):
          adicionarMapaNomes(nomesJidsGlobal, ci.id, ci.nome)
      preencherUltimaChat(e, ci, (if idCanon != normalizarJid(rawLocal): @[normalizarJid(rawLocal)] else: @[]))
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
    if not e.srvGrupo.hasKey(idCanon): e.srvGrupo[idCanon] = "1"
    preencherUltimaChat(e, ci)
    result.add(ci)

  # Mais recente no topo (última interação); sem data, por nome, no fim.
  result.sort(proc (a, b: ChatInfo): int =
    if a.t != b.t: cmp(b.t, a.t) else: cmpIgnoreCase(a.nome, b.nome))
  if result.len > MAX_CONVERSAS: result.setLen(MAX_CONVERSAS)
  emitirMeusIdsSeMudou(e)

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

proc restaurarChatsSalvos*(e: var Estado) =
  ## Reconstrói `e.chatsHist` e `e.ultimasHist` a partir do cache salvo no banco ao abrir o cliente,
  ## evitando perda das conversas ao reconectar na sessão já pareada da Neonize.
  var tempos = initTable[string, int64]()
  # Versões anteriores davam "agora" como horário às conversas sem horário conhecido e gravavam isso:
  # centenas de conversas sem mensagens passavam à frente das recentes. Limpa esses horários uma vez.
  var reparouTempos = false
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
      reparouTempos = true
  except Exception: discard
  try:
    let rawT = metaLer("chats_tempos")
    for l in rawT.splitLines():
      if l.len == 0: continue
      let p = l.split(SEP_CAMPO, 1)
      if p.len == 2:
        let idNorm = normalizarJid(p[0])
        let ts = try: parseBiggestInt(p[1]) except ValueError: 0'i64
        if idNorm.len > 0 and ts > tempos.getOrDefault(idNorm, 0'i64):
          tempos[idNorm] = ts
  except Exception: discard

  let cache = lerListaChats()
  if cache.len > 0:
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
          muteEndTime: (if sil > 0: uint64(sil) else: 0'u64),
          isDefaultSubgroup: (tipoCom == "C"),
          parentGroupId: paiCom,
          locked: (srvGrp == "2")
        )
      if ultimaMsg.len > 0 and not e.ultimasHist.hasKey(idCanon):
        e.ultimasHist[idCanon] = (ultimaMsg, ultimaDeMim, ultimoAck, ts, ultimoAutor, "")
      if f[1].len > 0 and not ehGrupo(idCanon) and not pareceNumero(f[1]):
        adicionarMapaNomes(nomesJidsGlobal, idCanon, f[1])
      e.tVisto[idCanon] = ts
      e.naoLidas[idCanon] = nl

  let dbS = arquivoBancoSessao()
  var mesclouSessaoDb = false
  if fileExists(dbS):
    try:
      let ds = lerDadosSessaoDb(dbS)
      var foneToLid = initTable[string, string]()
      for (l, p) in ds.lidMap:
        let ln = normalizarJid(l & (if '@' in l: "" else: "@lid"))
        let pn = normalizarJid(p & (if '@' in p: "" else: "@c.us"))
        if ln.len > 0 and pn.len > 0:
          e.lidFone[ln] = pn
          lidFoneGlobal[ln] = pn
          foneToLid[pn] = ln
      for ct in ds.contatos:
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
        if reg.nomeSalvo.len > 0 or reg.nomePerfil.len > 0: mesclouSessaoDb = true
      for cm in ds.chats:
        var jn = normalizarJid(cm.jid)
        if jn.endsWith("@lid") and e.lidFone.hasKey(jn): jn = normalizarJid(e.lidFone[jn])
        if jn.len == 0 or jn == "status@broadcast" or
           jn.endsWith("@broadcast") or jn.endsWith("@newsletter"):
          continue
        if not e.chatsHist.hasKey(jn): mesclouSessaoDb = true
        var cur = e.chatsHist.getOrDefault(jn, PbConversation(id: jn))
        # cm.t vem de tokens de privacidade/configurações do whatsmeow, não da última mensagem:
        # não serve para ordenar (jogava conversas antigas para o topo).
        if cm.arquivada: cur.archived = true
        if cm.fixada: cur.pinned = 1'u32
        if cm.silenciadaAte != 0: cur.muteEndTime = uint64(max(0'i64, cm.silenciadaAte))
        e.chatsHist[jn] = cur
    except Exception: discard

  if (cache.len == 0 or mesclouSessaoDb or reparouTempos) and
     (e.chatsHist.len > 0 or e.contatosAgenda.len > 0 or idsChatsLocais().len > 0):
    var okAux = false
    let chatsRec = listarChats(e, okAux, exigirRodando = false)
    if okAux and chatsRec.len > 0:
      let pRec = montarPayloadChats(e, chatsRec)
      if pRec.len > 0:
        e.listaSalva = pRec
        if cache.len == 0 or reparouTempos:
          salvarListaChats(pRec)
          if e.chatsHist.len > 0: salvarTemposChats(e)

proc resolverFoneDeLid(e: var Estado, lid: string): string {.gcsafe.}

proc montarPayloadMsgs(chatId: string, msgs: seq[MsgInfo]): string =
  var regs: seq[string]
  for m in msgs:
    regs.add(
      m.id & SEP_CAMPO &
      (if m.euMesmo: "1" else: "0") & SEP_CAMPO &
      limpar(m.remetente) & SEP_CAMPO &
      limpar(m.texto) & SEP_CAMPO &
      m.hora & SEP_CAMPO &
      (if m.ehAudio: "1" else: "0") & SEP_CAMPO &
      $m.ack & SEP_CAMPO &
      $m.duracao & SEP_CAMPO &
      (if m.tAck > 0 and m.tAck < 253402300799'i64: horaLocalCurta(m.tAck) else: "") & SEP_CAMPO &
      limpar(m.mencionados.join(",")) & SEP_CAMPO &
      limpar(m.mencoesNomes) & SEP_CAMPO &
      limpar(m.citAutor) & SEP_CAMPO &
      limpar(m.citTexto) & SEP_CAMPO &
      limpar(m.citTipo) & SEP_CAMPO &
      (if m.citEu: "1" else: "0") & SEP_CAMPO &
      limpar(m.transcricao) & SEP_CAMPO &
      limpar(m.reacoes)
    )
  chatId & SEP_GRUPO & regs.join($SEP_REG)

proc emitirListaMsgsParaGui(chatId: string, msgs: seq[MsgInfo]) =
  enviarEvento(EV_MSGS, montarPayloadMsgs(chatId, msgs))

const CAUDA_MIN_MSGS = 50

proc emitirCaudaMsgsParaGui(chatId: string, msgs: seq[MsgInfo], ancora: int) =
  ## Só o trecho a partir de `ancora` (mensagem que a tela JÁ tem, antes da 1ª alterada), com no
  ## mínimo as CAUDA_MIN_MSGS finais. O "+" diz à tela para manter o que vem antes. Evita montar,
  ## copiar e reprocessar a conversa inteira (até MAX_MSGS_CHAT) a cada mensagem ou recibo.
  let ini = min(ancora, msgs.len - CAUDA_MIN_MSGS)
  if ini <= 0:
    emitirListaMsgsParaGui(chatId, msgs)
    return
  enviarEvento(EV_MSGS, "+" & montarPayloadMsgs(chatId, msgs[ini .. ^1]))

proc formatarNotificacaoMsg*(m: MsgInfo, meusIds: HashSet[string]): string =
  ## Formata prévia/notificação da mensagem com menções (`mencionou ...`) e respostas (`respondeu a ...`).
  var mapa = nomesJidsGlobal
  preencherMapaNomesSerializado(mapa, m.mencoesNomes, apenasAusentes = true)
  formatarTextoMsgComContexto(
    "", m.remetente, m.texto, m.euMesmo, m.mencionados,
    m.citAutor, m.citTexto, m.citTipo, m.citEu, false, "", mapa, meusIds
  )

proc payloadMsgsLocal*(chatId: string, limite: int, antesDeId: string = ""): string =
  if leituraLocalBloqueada or not abrirBancoLeitura(): return ""
  try:
    let msgs = carregarMsgsRecentes(chatId, limite, antesDeId)
    if msgs.len > 0: result = montarPayloadMsgs(chatId, msgs)
  except Exception:
    fecharBanco()
    result = ""

proc nomeSugeridoMidia*(msgId: string): string =
  ## Nome para a janela Salvar como: o nome original do documento ou, sem ele, tipo + data e hora
  ## ("Imagem_2026-12-08_1530.jpg"). Sem caracteres que o Windows não aceita em nome de arquivo.
  var nome, ext = ""
  var tipo = "Arquivo"
  if not leituraLocalBloqueada and abrirBancoLeitura():
    try:
      let local = arquivoLocalDaMidia(msgId)
      if local.len > 0: ext = splitFile(local).ext
      let mp = carregarMidiaProto(msgId)
      if mp.achou:
        let em = decodificarE2EMessage(mp.proto)
        nome = em.filename.strip()
        tipo = case em.kind
               of "image", "sticker": "Imagem"
               of "video": "Vídeo"
               of "ptt", "audio", "audio_sticker": "Áudio"
               of "document": "Documento"
               else: tipo
        if ext.len == 0:
          let mime = if mp.mime.len > 0: mp.mime else: em.mimetype
          if mime.len > 0 and extensaoDeMime(mime) != ".bin": ext = extensaoDeMime(mime)
    except Exception:
      fecharBanco()
  if nome.len == 0: nome = tipo & "_" & now().format("yyyy-MM-dd'_'HHmm") & ext
  elif splitFile(nome).ext.len == 0: nome.add ext
  for c in nome:
    result.add(if c in {'<', '>', ':', '"', '/', '\\', '|', '?', '*'} or ord(c) < 32: '_' else: c)
  result = result.strip(chars = {' ', '.'})
  if result.len == 0: result = "Arquivo" & ext

proc listaChatsLocal*(): string =
  if leituraLocalBloqueada or not abrirBancoLeitura(): return ""
  try: result = listaChatsSalva()
  except Exception:
    fecharBanco()
    result = ""

proc ligacoesLocal*(): string =
  ## Resumo das ligações guardadas, uma por conversa: id, instante da última, perdidas seguidas, texto da última.
  if leituraLocalBloqueada or not abrirBancoLeitura(): return ""
  try:
    var regs: seq[string]
    for r in resumoLigacoes():
      regs.add(limpar(r.chatId) & SEP_CAMPO & $r.t & SEP_CAMPO & $r.perdidas & SEP_CAMPO & limpar(r.ultimo))
    result = regs.join($SEP_REG)
  except Exception:
    fecharBanco()
    result = ""

proc chaveDaMsg(m: MsgInfo): string =
  if m.id.len > 0: m.id
  else: $m.t & "_" & m.remetente & "_" & m.texto

proc msgIgual(a, b: MsgInfo): bool =
  a.texto == b.texto and a.ack == b.ack and a.tAck == b.tAck and a.t == b.t and
  a.duracao == b.duracao and a.ehAudio == b.ehAudio and a.tipo == b.tipo and
  a.hora == b.hora and a.remetente == b.remetente and a.euMesmo == b.euMesmo and
  a.mencionados == b.mencionados and a.mencoesNomes == b.mencoesNomes and
  a.citAutor == b.citAutor and a.citTexto == b.citTexto and
  a.citTipo == b.citTipo and a.citEu == b.citEu and
  a.transcricao == b.transcricao and a.reacoes == b.reacoes

proc gravarMesclado(chatId: string, antigas, novas: seq[MsgInfo]): bool =
  ## Persiste `novas` (= mesclarMensagens sobre `antigas`) e mantém a memória da conversa aberta.
  ## Só acrescentou/alterou mensagens: grava apenas essas (UPSERT). Alguma sumiu (apagada para mim,
  ## limite de mensagens, ligação duplicada): regrava a conversa inteira, como sempre foi.
  ## Devolve true se algo mudou.
  if novas.len == 0: return false
  var indice = initTable[string, int]()
  for i, m in antigas: indice[chaveDaMsg(m)] = i
  var mudadas: seq[MsgInfo]
  var reencontradas = 0
  for m in novas:
    let i = indice.getOrDefault(chaveDaMsg(m), -1)
    if i < 0: mudadas.add m
    else:
      inc reencontradas
      if not msgIgual(antigas[i], m): mudadas.add m
  if reencontradas < antigas.len:
    salvarCacheChat(chatId, novas)
    return true
  if mudadas.len == 0: return false
  try:
    gravarMsgsAlteradas(chatId, mudadas)
    if chatId == chatEmMemoria: msgsEmMemoria = novas
  except Exception:
    salvarCacheChat(chatId, novas)      # banco sem UPSERT ou falha pontual: caminho completo
  true

proc gravarEAvisar(e: var Estado, chatId: string, antigas, novas: seq[MsgInfo]) =
  ## Para quem grava mensagens de uma conversa em segundo plano: se ela é a que está aberta e algo
  ## mudou, a tela recebe a lista (o laço da conversa aberta só avisa o que ELE mesmo mudou).
  if gravarMesclado(chatId, antigas, novas) and chatId == e.chatId:
    emitirListaMsgsParaGui(chatId, novas)

proc esvaziarConversaLocal(chatId: string) =
  try: apagarConversaLocal(chatId)
  except Exception: registrarExcecao("Erro ao limpar a conversa apagada")
  if chatId == chatEmMemoria: msgsEmMemoria = @[]
  ausentesMsg.clear()

proc processarEventosNeonize(e: var Estado) {.gcsafe.}

proc migrarAliasesLid(e: Estado, chatId: string) {.gcsafe.} =
  ## Unifica registros locais antigos salvos sob `@lid` para o `chatId` canônico.
  let chatNorm = normalizarJid(chatId)
  for lidK, pnV in e.lidFone:
    if normalizarJid(pnV) == chatNorm:
      try: migrarChatIdBanco(lidK, chatNorm)
      except Exception: discard

proc solicitarHistoricoChat(e: Estado, chatId, msgId: string, fromMe: bool,
                            ts: int64, count: int = 100): PbSendMessageRet {.gcsafe.} =
  ## Pede histórico incremental ao dispositivo principal via Neonize e registra apenas erros.
  result = neonizeRequestHistorySync(chatId, msgId, fromMe, ts, count)
  if result.erro.len > 0:
    try: escreverLog("RequestHistorySync (" & chatId & "): " & result.erro)
    except Exception: discard

proc sincronizarMensagensDoChat(e: var Estado, forcarHistoricoAntigo: bool = false) =
  if e.chatId.len == 0: return
  let idAtual = e.chatId
  migrarAliasesLid(e, idAtual)
  var emCache: seq[MsgInfo]
  if idAtual == chatEmMemoria and not forcarHistoricoAntigo:
    emCache = msgsEmMemoria
  else:
    emCache = carregarMsgs(idAtual)
    chatEmMemoria = idAtual
    msgsEmMemoria = emCache
  if emCache.len > 0:
    e.primeiroIdMsgs = emCache[0].id
  e.syncOk = true
  if forcarHistoricoAntigo and e.modo == mConectado:
    let anc = msgMaisAntiga(idAtual)
    if anc.achou:
      let antesN = contarMsgsChat(idAtual)
      let antesPrim = e.primeiroIdMsgs
      let req = solicitarHistoricoChat(e, idAtual, anc.id, anc.euMesmo, anc.t, 100)
      if req.erro.len == 0:
        let t0 = epochTime()
        while epochTime() - t0 < 7.0:
          if encerrandoApp or haComandoPendente() or e.chatId != idAtual: break
          processarEventosNeonize(e)
          if contarMsgsChat(idAtual) > antesN or e.primeiroIdMsgs != antesPrim:
            break
          sleep(100)
      emCache = carregarMsgs(idAtual)
      chatEmMemoria = idAtual
      msgsEmMemoria = emCache
      if emCache.len > 0: e.primeiroIdMsgs = emCache[0].id
      e.emitirMsgsPendente = false
      emitirListaMsgsParaGui(idAtual, emCache)
      return
  if e.emitirMsgsPendente:
    e.emitirMsgsPendente = false
    emitirListaMsgsParaGui(idAtual, emCache)
    if e.modo == mConectado and emCache.len > 0 and emCache.len < 100 and
       not e.histConcluidos.hasKey(idAtual) and idAtual notin histAutoPedido:
      histAutoPedido.incl idAtual
      let anc = msgMaisAntiga(idAtual)
      if anc.achou:
        discard solicitarHistoricoChat(e, idAtual, anc.id, anc.euMesmo, anc.t, 100)
