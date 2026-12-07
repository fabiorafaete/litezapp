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
proc carregarSyncEstado(): Table[string, int64] = syncCarregar()
proc salvarSyncEstado(t: Table[string, int64]) = syncSalvar(t)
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

proc normalizarBusca*(s: string): string =
  normalizarTextoBusca(s)

proc pareceNumero(s: string): bool = pareceTelefone(s)

proc formatarFone(dig: string): string = formatarFoneLimpo(dig)

proc tempoInicialAck(m: MsgInfo): int64 =
  if m.euMesmo and m.ack >= 0: m.t
  else: 0

proc reconciliarAck(velha, nova: MsgInfo): MsgInfo =
  result = nova
  if result.duracao == 0: result.duracao = velha.duracao
  if result.transcricao.len == 0: result.transcricao = velha.transcricao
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
  chatsAusentes {.threadvar.}: Table[string, int]    ## conversas locais que sumiram da lista do servidor (listas seguidas)
  vaziasChat {.threadvar.}: string
  vaziasSeguidas {.threadvar.}: int
  ultimaRetomadaEm {.threadvar.}: float              ## última conexão nova ou retomada: logo depois, "vazio" não é confiável
  proxLimpezaChats {.threadvar.}: float

proc mesclarMensagens(antigas, novas: seq[MsgInfo], reconciliar: bool = false): seq[MsgInfo] =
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
    if corte > 0 and m.t >= corte and m.t < recente and k notin noServidor:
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
      mapa[k] = reconciliarAck(mapa[k], m)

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

proc extrairArrayChats(j: JsonNode): JsonNode =
  if j.isNil: return nil
  if j.kind == JArray: return j
  if j.kind == JObject:
    for k in ["response", "chats", "data"]:
      if j.hasKey(k) and j{k}.kind == JArray: return j{k}
  nil

proc tempoJson(n: JsonNode): int64 =
  if n.isNil: return 0
  case n.kind
  of JInt: result = n.getBiggestInt()
  of JFloat: result = int64(n.getFloat())
  of JString:
    try: result = int64(parseFloat(n.getStr().strip()))
    except ValueError: result = 0
  else: result = 0
  if result > 9999999999'i64: result = result div 1000

proc instanteDaConversa(c: JsonNode): int64 =
  for k in ["t", "conversationTimestamp", "lastMsgTimestamp", "timestamp"]:
    result = tempoJson(c{k})
    if result > 0: return
  let ult = c{"lastMessage"}
  if not ult.isNil and ult.kind == JObject:
    result = tempoJson(ult{"t"})
    if result > 0: return
    result = tempoJson(ult{"timestamp"})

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

proc jidDeNo(n: JsonNode, sufPadrao: string = ""): string = jidDeJson(n, sufPadrao)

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
  ## Lê /host-device (e /contact/pn-lid uma vez para o próprio número) e notifica a tela sobre os seus IDs.
  if (e.meuUser.len == 0 or meuUsuarioCache.len == 0) and meuUsuarioTent < 3:
    inc meuUsuarioTent
    let r = api(e, HttpGet, rotaBase(e) & "/host-device", "", 10000)
    if not falhou(r):
      try:
        let j = parseJson(r.corpo)
        let resp = j{"response"}
        if not resp.isNil and resp.kind == JObject:
          for chave in ["wid", "id", "me", "user", "phoneNumber"]:
            let jid = jidDeNo(resp{chave}, "@c.us")
            if jid.len > 0: registrarMeuId(e, jid)
          let lid = jidDeNo(resp{"lid"}, "@lid")
          if lid.len > 0: registrarMeuId(e, lid)
      except Exception: discard
  if e.meuUser.len > 0:
    e.meusIds.incl(e.meuUser & "@c.us")
    e.meusIds.incl(e.meuUser & "@s.whatsapp.net")
    e.meusIds.incl(e.meuUser)
    if not e.meuLidBuscado:
      e.meuLidBuscado = true
      let rPn = api(e, HttpGet, rotaBase(e) & "/contact/pn-lid/" & encodeUrl(e.meuUser & "@c.us", usePlus = false), "", 4000)
      if not falhou(rPn):
        try:
          let j = parseJson(rPn.corpo)
          var lid = jidDeNo(j{"lid"}, "@lid")
          if lid.len == 0: lid = jidDeNo(j{"response", "lid"}, "@lid")
          if lid.len > 0 and lid.endsWith("@lid"):
            registrarMeuId(e, lid)
            e.lidFone[lid] = e.meuUser & "@c.us"
        except Exception: discard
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
  ## Seu número (sem @c.us), lido de /host-device na primeira vez (até 3 tentativas); "" se não informado.
  garantirMeusIdsWpp(e)
  if e.meuUser.len > 0: e.meuUser else: meuUsuarioCache

proc flagsGrupo(c: JsonNode, meuUser: string): string =
  ## "0" = não participa mais (saiu ou foi removido); "1" = participa e pode adicionar membros;
  ## "2" = participa, mas só administradores adicionam membros e você não é administrador.
  if c{"isReadOnly"}.getBool(false): return "0"
  var souAdmin = false
  var achei = false
  let parts = c{"groupMetadata", "participants"}
  if not parts.isNil and parts.kind == JArray and meuUser.len > 0:
    for p in parts:
      if p.kind != JObject: continue
      if parteUsuario(idDe(p{"id"})).split(':')[0] == meuUser:
        achei = true
        souAdmin = p{"isAdmin"}.getBool(false) or p{"isSuperAdmin"}.getBool(false)
        break
  if souAdmin: return "1"
  let modo = c{"groupMetadata", "memberAddMode"}
  let soAdmins = not modo.isNil and modo.kind == JString and modo.getStr() == "admin_add"
  if soAdmins and achei: "2" else: "1"

proc ackDe(m: JsonNode): int =
  let a = m{"ack"}
  if a.isNil: return ACK_DESCONHECIDO
  case a.kind
  of JInt: normalizarAck(a.getInt())
  of JFloat: normalizarAck(int(a.getFloat()))
  of JString:
    try: normalizarAck(parseInt(a.getStr().strip()))
    except ValueError: ACK_DESCONHECIDO
  else: ACK_DESCONHECIDO

proc rotuloMidiaPrevia(tipo, mime: string, duracao: int): string =
  ## Rótulo quando a última mensagem é mídia sem texto (type vem de WPP.chat.getMessageById).
  let ehAudio = tipo in ["ptt", "audio"] or "audio" in mime or "ogg" in mime or "opus" in mime
  let dur = if duracao > 0: " (" & textoDuracao(duracao) & ")" else: ""
  case tipo
  of "image": "Foto"
  of "video": "Vídeo" & dur
  of "document": "Documento"
  of "sticker": "Sticker"
  of "location": "Localização"
  of "vcard", "multi_vcard": "Contato"
  of "call_log": "Chamada"
  of "revoked": "Mensagem apagada"
  else: (if ehAudio: "Mensagem de voz" & dur else: "")

proc nomeConhecidoDoContato(e: var Estado, nomesPorId: Table[string, string], jid: string): string =
  ## O nome de perfil de quem mandou (ex.: "Eduardo F.") pode ser bem diferente do nome que o
  ## usuário já deu a essa pessoa na própria lista de conversas (ex.: "Eduardo Ferreira") -
  ## prefere esse, quando a pessoa também aparece como conversa 1-a-1 conhecida.
  if jid.len == 0: return ""
  if nomesPorId.hasKey(jid): return nomesPorId[jid]
  if jid.endsWith("@lid") and e.lidFone.hasKey(jid) and nomesPorId.hasKey(e.lidFone[jid]):
    return nomesPorId[e.lidFone[jid]]
  for lid, fone in e.lidFone:
    if fone == jid and nomesPorId.hasKey(lid): return nomesPorId[lid]
  ""

proc buscarUltimasMsgs(e: var Estado, chatsConhecidos: seq[ChatInfo]):
    Table[string, tuple[texto: string, deMim: bool, ack: int, autor: string]] =
  ## Para cada conversa, o texto (ou rótulo), se foi enviada por mim, o estado de entrega e, em
  ## grupo, quem enviou — como no WhatsApp.
  let r = api(e, HttpGet, rotaBase(e) & "/chats-last-messages", "", 15000)
  if falhou(r): return
  var nomesPorId = initTable[string, string]()
  for c in chatsConhecidos:
    if not ehGrupo(c.id): nomesPorId[c.id] = c.nome
  try:
    let j = parseJson(r.corpo)
    let arr = j{"response"}
    if arr.isNil or arr.kind != JArray: return
    for it in arr:
      if it.kind != JObject: continue
      let id = idDe(it{"id"})
      if id.len == 0: continue
      let corpo = it{"body"}.getStr()
      let legenda = it{"caption"}.getStr()
      var texto = if corpo.strip().len > 0: corpo
                  elif legenda.strip().len > 0: legenda
                  else: rotuloMidiaPrevia(it{"type"}.getStr(), it{"mimetype"}.getStr(""), it{"duration"}.getInt(0))
      let deMim = it{"fromMe"}.getBool(false)
      let ack = if deMim: ackDe(it) else: ACK_DESCONHECIDO
      # "sender"/"senderId": nome e id de PERFIL de quem mandou. O nome de perfil (como a
      # pessoa se autodenominou no WhatsApp) pode ser bem diferente do nome que o usuário deu
      # a ela nos próprios contatos - por isso prefere o nome já conhecido (pela conversa 1-a-1
      # com essa mesma pessoa) quando disponível, e só usa o de perfil como último recurso.
      # Numa conversa individual isso é redundante (já se sabe quem mandou) e a linha acabava
      # mostrando os dois nomes juntos ("Prê Irmã: Tamires Santesso: mensagem"); só importa
      # mesmo em grupo, pra saber qual dos participantes enviou.
      var autor = ""
      if not deMim and ehGrupo(id):
        let senderId = limpar(it{"senderId"}.getStr())
        let nomeConhecido = nomeConhecidoDoContato(e, nomesPorId, senderId)
        autor = if nomeConhecido.len > 0: nomeConhecido else: limpar(it{"sender"}.getStr())
      let textoLimpo = limparMencoesNoTexto(texto, nomesJidsGlobal, e.meusIds)
      result[id] = (limpar(textoLimpo), deMim, ack, autor)
  except Exception: discard

proc ehCanal(id: string): bool = id.endsWith("@newsletter")

proc canalDaRotaAntiga(e: var Estado): seq[ChatInfo] =
  ## Reserva, se o patch dos canais ainda não compilou: /list-chats nativo (sem prévia).
  let r = api(e, HttpPost, rotaBase(e) & "/list-chats", """{"onlyNewsletter": true}""", 15000)
  if falhou(r): return
  try:
    let arr = extrairArrayChats(parseJson(r.corpo))
    if arr.isNil: return
    for c in arr:
      if c.kind != JObject: continue
      var ci: ChatInfo
      ci.id = idDe(c{"id"})
      if not ehCanal(ci.id): continue
      ci.nome = primeiroNaoVazio(c{"name"}.getStr(), c{"formattedTitle"}.getStr(), "Canal")
      ci.naoLidas = max(c{"unreadCount"}.getInt(0), 0)
      ci.t = instanteDaConversa(c)
      if c{"muteExpiration"}.getFloat(0.0) != 0.0: e.srvSilencio[ci.id] = -1
      result.add ci
  except CatchableError: discard

proc listarCanais(e: var Estado): seq[ChatInfo] =
  ## Canais que o usuário segue (aba "Canais"). Ficam fora de /all-chats (é outra coleção do WhatsApp Web).
  ## Rota canais-lz (patchcanais): nome, não lidas, silenciado e a última atualização (prévia na lista).
  ## Falhou: lista vazia, e as conversas seguem normais.
  let r = api(e, HttpPost, rotaBase(e) & "/canais-lz", "{}", 15000)
  var resp: JsonNode = nil
  if not falhou(r):
    try: resp = parseJson(r.corpo){"response"}
    except CatchableError: discard
  if resp.isNil or not resp{"ok"}.getBool:
    return canalDaRotaAntiga(e)
  for c in resp{"canais"}.getElems:
    var ci: ChatInfo
    ci.id = c{"id"}.getStr
    if not ehCanal(ci.id): continue
    ci.nome = primeiroNaoVazio(c{"nome"}.getStr, "Canal")
    ci.naoLidas = max(c{"naoLidas"}.getInt(0), 0)
    ci.t = int64(c{"t"}.getFloat(0.0))
    if c{"silenciado"}.getBool: e.srvSilencio[ci.id] = -1   # canal: silenciado é sempre "para sempre"
    let u = c{"ultima"}
    if not u.isNil and u.kind == JObject:
      let tipo = u{"tipo"}.getStr
      let texto = u{"texto"}.getStr.strip()
      let rotulo = if tipo == "poll_creation": "Enquete"
                   else: rotuloMidiaPrevia(tipo, u{"mime"}.getStr, u{"duracao"}.getInt(0))
      ci.ultimaMsg = limpar(if rotulo.len > 0 and texto.len > 0: rotulo & ": " & texto
                            elif texto.len > 0: texto
                            else: rotulo)
      if ci.t == 0: ci.t = int64(u{"t"}.getFloat(0.0))
    result.add ci

proc listarChats(e: var Estado, ok: var bool): seq[ChatInfo] =
  var r = api(e, HttpGet, rotaBase(e) & "/all-chats", "", 15000)
  if falhou(r):
    r = api(e, HttpPost, rotaBase(e) & "/list-chats", """{"count": 40}""", 15000)
  ok = not falhou(r)
  if not ok: return

  try:
    let j = parseJson(r.corpo)
    let arr = extrairArrayChats(j)
    if arr.isNil or arr.kind != JArray: return
    e.srvArquivadas.clear()
    e.srvSilencio.clear()
    e.srvFixadas.clear()
    e.srvGrupo.clear()
    e.srvCom.clear()
    e.comOculta.clear()
    e.comNomePai.clear()
    e.comAnuncio.clear()
    let meuUser = meuUsuarioWpp(e)
    for c in arr:
      if c.kind != JObject: continue
      var ci: ChatInfo
      ci.id = idDe(c{"id"})
      if ci.id.len == 0 or ci.id == "status@broadcast": continue

      ci.nome = primeiroNaoVazio(
        c{"name"}.getStr(),
        c{"formattedTitle"}.getStr(),
        c{"title"}.getStr(),
        c{"contact", "name"}.getStr(),
        c{"contact", "pushname"}.getStr(),
        c{"contact", "formattedName"}.getStr(),
        c{"groupMetadata", "subject"}.getStr(),
        parteUsuario(ci.id)
      )

      ci.naoLidas = c{"unreadCount"}.getInt(0)
      ci.t = instanteDaConversa(c)
      if c{"archive"}.getBool(false): e.srvArquivadas.incl ci.id
      var ateSrv = int64(c{"muteExpiration"}.getFloat(0.0))
      if ateSrv == 0: ateSrv = int64(c{"mute", "expiration"}.getFloat(0.0))   # builds novas: chat.mute.expiration
      if ateSrv != 0: e.srvSilencio[ci.id] = ateSrv
      if c{"pin"}.getFloat(0.0) > 0 or c{"pin"}.getBool(false) or c{"isPinned"}.getBool(false):
        e.srvFixadas.incl ci.id
      if ehGrupo(ci.id): e.srvGrupo[ci.id] = flagsGrupo(c, meuUser)
      else:
        let ehEu = c{"contact", "isMe"}.getBool(false) or c{"isMe"}.getBool(false)
        let cidContato = normalizarJid(idDe(c{"contact", "id"}))
        let foneContato = usuarioDeNo(c{"contact", "phoneNumber"})
        if ehEu or
           (meuUser.len > 0 and ((cidContato.len > 0 and not cidContato.endsWith("@lid") and parteUsuario(cidContato) == meuUser) or foneContato == meuUser)) or
           ehMeuContato(e, ci.id) or
           (cidContato.len > 0 and ehMeuContato(e, cidContato)):
          registrarMeuId(e, ci.id)
          if cidContato.len > 0: registrarMeuId(e, cidContato)
          if ci.id.endsWith("@lid") and meuUser.len > 0:
            e.lidFone[ci.id] = meuUser & "@c.us"
        if ci.nome.len > 0 and not pareceNumero(ci.nome):
          let regAgenda = buscarRegistroAgenda(e.contatosAgenda, ci.id, parteUsuario(ci.id), e.lidFone)
          let nomeFinalChat = if regAgenda.nomeSalvo.len > 0: regAgenda.nomeSalvo else: ci.nome
          adicionarMapaNomes(nomesJidsGlobal, ci.id, nomeFinalChat)
          if cidContato.len > 0: adicionarMapaNomes(nomesJidsGlobal, cidContato, nomeFinalChat)
      if ehGrupo(ci.id):
        let gm = c{"groupMetadata"}
        if not gm.isNil and gm.kind == JObject:
          let pai = gm{"parentGroup"}
          if gm{"isParentGroup"}.getBool(false):
            e.comOculta.incl ci.id               # a comunidade aparece pelo grupo de avisos, não por este
            e.comNomePai[ci.id] = ci.nome
          elif not pai.isNil and pai.kind != JNull:
            let paiId = idDe(pai)
            if paiId.len > 0:
              e.srvCom[ci.id] = (if gm{"defaultSubgroup"}.getBool(false): "C" else: "S") & "|" & paiId
              if gm{"announce"}.getBool(false): e.comAnuncio.incl ci.id
      result.add(ci)
    result.sort(proc (a, b: ChatInfo): int = cmp(b.t, a.t))
    if result.len > MAX_CONVERSAS: result.setLen(MAX_CONVERSAS)
    let ultimas = buscarUltimasMsgs(e, result)
    for canal in listarCanais(e): result.add canal      # depois das prévias: a do canal já vem pronta
    for i in 0 ..< result.len:
      if ultimas.hasKey(result[i].id):
        let u = ultimas[result[i].id]
        result[i].ultimaMsg = u.texto
        result[i].ultimaDeMim = u.deMim
        result[i].ultimoAck = u.ack
        result[i].ultimoAutor = u.autor
    emitirMeusIdsSeMudou(e)
  except Exception:
    ok = false

proc segundosDe(n: JsonNode): int =
  if n.isNil: return 0
  case n.kind
  of JInt: n.getInt()
  of JFloat: int(n.getFloat() + 0.5)
  of JString:
    try: int(parseFloat(n.getStr().strip()) + 0.5)
    except ValueError: 0
  else: 0

proc duracaoPorExtenso(s: int): string =
  var p: seq[string]
  let h = s div 3600
  let mi = (s mod 3600) div 60
  let se = s mod 60
  if h > 0: p.add $h & (if h == 1: " hora" else: " horas")
  if mi > 0: p.add $mi & (if mi == 1: " minuto" else: " minutos")
  if se > 0 or p.len == 0: p.add $se & (if se == 1: " segundo" else: " segundos")
  p.join(" e ")

proc textoLigacao(m: JsonNode): string =
  let sub = m{"subtype"}.getStr("").toLowerAscii()
  let res = (m{"callOutcome"}.getStr("") & " " & m{"outcome"}.getStr("")).toLowerAscii()
  let video = m{"isVideoCall"}.getBool(false) or ("video" in sub)
  let grupo = m{"isGroupCall"}.getBool(false) or ("group" in sub)
  let minha = m{"fromMe"}.getBool(false)
  var dur = segundosDe(m{"callDuration"})
  if dur == 0: dur = segundosDe(m{"duration"})
  let perdida = sub.startsWith("miss") or "miss" in res or "reject" in res or
                "cancel" in res or "unanswered" in res
  let estado =
    if perdida: (if minha: "não atendida" else: "perdida")
    else: (if minha: "realizada" else: "recebida")
  result = "Chamada de " & (if video: "vídeo" else: "voz") & (if grupo: " em grupo" else: "") &
           " " & estado
  if dur > 0 and not perdida: result &= ", duração " & duracaoPorExtenso(dur)

proc tamanhoDe(m: JsonNode): int64 =
  let t = m{"size"}
  if t.isNil: return 0
  case t.kind
  of JInt: t.getBiggestInt()
  of JFloat: int64(t.getFloat())
  of JString:
    try: int64(parseFloat(t.getStr().strip()))
    except ValueError: 0
  else: 0

proc textoDocumento(m: JsonNode, leg: string): string =
  ## "Documento relatorio.pdf (2,4 MB)" + legenda. O nome e o tamanho vêm da própria mensagem.
  result = "Documento"
  let nome = m{"filename"}.getStr("").strip()
  if nome.len > 0: result.add " " & nome
  let tam = tamanhoDe(m)
  if tam > 0: result.add " (" & tamanhoTexto(tam) & ")"
  result.add leg

proc textoDe(m: JsonNode, ehAudio: var bool): string =
  let tipo = m{"type"}.getStr("chat").toLowerAscii()
  let mime = m{"mimetype"}.getStr("").toLowerAscii()
  let duracao = m{"duration"}.getInt(0)
  let corpo = m{"body"}.getStr()
  let legenda = m{"caption"}.getStr()
  let leg = if legenda.len > 0: ": " & legenda else: ""

  ehAudio = (tipo in ["ptt", "audio", "video"]) or
            ("audio" in mime) or ("ogg" in mime) or ("opus" in mime) or ("video" in mime) or
            (duracao > 0 and tipo != "call_log")

  case tipo
  of "chat":
    if ehAudio: "Mensagem de voz"
    else: corpo
  of "image": "Imagem" & leg
  of "video": "Vídeo" & leg
  of "ptt": "Mensagem de voz"
  of "audio": "Áudio" & leg
  of "document":
    if ehAudio: "Áudio" & leg else: textoDocumento(m, leg)
  of "sticker":
    # Figurinha com som (WhatsApp, nov/2026): o áudio vem ligado à figurinha; Enter toca (CMD_FIGURINHA_SOM).
    let comSom = (m{"stickerAudio"} != nil and m{"stickerAudio"}.kind != JNull) or
                 (m{"mediaData"} != nil and m{"mediaData"}{"stickerAudio"} != nil and
                  m{"mediaData"}{"stickerAudio"}.kind != JNull) or m{"isSoundSticker"}.getBool(false)
    var desc = m{"accessibilityLabel"}.getStr("")
    if desc.len == 0 and m{"mediaData"} != nil: desc = m{"mediaData"}{"accessibilityLabel"}.getStr("")
    (if comSom: "Figurinha com som" else: "Figurinha") & (if desc.len in 1 .. 200: ": " & desc else: "")
  of "location": "Localização"
  of "vcard", "multi_vcard": "Contato compartilhado"
  of "revoked": "Mensagem apagada"
  of "ptv": "Vídeo curto" & leg
  of "album": "Álbum de fotos" & leg
  of "call_log": textoLigacao(m)
  of "poll_creation": "Enquete" & (if corpo.len in 1 .. 300: ": " & corpo else: "")
  of "ciphertext": "Mensagem ainda não disponível. O WhatsApp está aguardando o celular"
  of "e2e_notification", "notification_template", "notification", "gp2", "protocol",
     "broadcast_notification", "pinned_message", "pin_message":
    ""
  else:
    if ehAudio: "Áudio" & leg
    elif corpo.len > 0 and (corpo.len <= 600 or ' ' in corpo): corpo
    elif legenda.len > 0: legenda
    else: "Mensagem de tipo não suportado" & (if tipo.len > 0: " (" & tipo & ")" else: "")


proc duracaoDe(m: JsonNode): int =
  let d = m{"duration"}
  if d.isNil: return 0
  case d.kind
  of JInt: d.getInt()
  of JFloat: int(d.getFloat() + 0.5)
  of JString:
    try: int(parseFloat(d.getStr().strip()) + 0.5)
    except ValueError: 0
  else: 0

var lidFoneGlobal {.threadvar.}: Table[string, string]
var lidFalhou {.threadvar.}: Table[string, float]

proc nomeDoParticipante(m: JsonNode): string =
  ## Prioridade estrita: 1) contato salvo na agenda; 2) nome do perfil no WhatsApp.
  for id in [idDe(m{"author"}), idDe(m{"sender", "id"}), idDe(m{"participant"})]:
    if id.len == 0 or ehGrupo(id): continue
    let reg = buscarRegistroAgenda(contatosAgendaGlobal, id, "", lidFoneGlobal)
    if reg.nomeSalvo.len > 0: return reg.nomeSalvo

  let ehSalvo = m{"sender", "isMyContact"}.getBool(false) or
                m{"sender", "isAddressBookContact"}.getBool(false)
  let candsSalvo =
    if ehSalvo: @[m{"sender", "name"}.getStr(), m{"sender", "shortName"}.getStr()]
    else: @[m{"sender", "name"}.getStr()]
  for n in candsSalvo:
    let t = n.strip()
    if t.len > 0 and not pareceNumero(t): return t

  for id in [idDe(m{"author"}), idDe(m{"sender", "id"}), idDe(m{"participant"})]:
    if id.len == 0 or ehGrupo(id): continue
    let reg = buscarRegistroAgenda(contatosAgendaGlobal, id, "", lidFoneGlobal)
    if reg.nomePerfil.len > 0: return reg.nomePerfil

  for n in [m{"sender", "verifiedName"}.getStr(), m{"sender", "pushname"}.getStr(),
            m{"notifyName"}.getStr(), m{"sender", "shortName"}.getStr(),
            m{"sender", "formattedName"}.getStr()]:
    let t = n.strip()
    if t.len > 0 and not pareceNumero(t): return t
  ""

proc foneDoParticipante(m: JsonNode): string =
  for id in [idDe(m{"author"}), idDe(m{"sender", "id"}), idDe(m{"participant"})]:
    if id.len == 0: continue
    var base = id
    if id.endsWith("@lid"):
      if not lidFoneGlobal.hasKey(id): continue
      base = lidFoneGlobal[id]
    let u = parteUsuarioJid(base)
    if u.len >= 8 and u.allCharsInSet(Digits): return u
  ""

proc remetenteDeGrupo(m: JsonNode): string =
  let nome = nomeDoParticipante(m)
  if nome.len > 0: return nome
  let fone = foneDoParticipante(m)
  if fone.len > 0: return formatarFone(fone)
  "Participante"

proc registrandoNomesChat(mapa: var Table[string, string], m: JsonNode) =
  let nome = nomeDoParticipante(m)
  if nome.len == 0: return
  for jid in [idDe(m{"author"}), idDe(m{"sender", "id"}), idDe(m{"participant"}), idDe(m{"from"})]:
    if jid.len > 0 and not ehGrupo(jid):
      # Contato salvo na agenda nunca é sobrescrito pelo pushname da mensagem.
      let reg = buscarRegistroAgenda(contatosAgendaGlobal, jid, "", lidFoneGlobal)
      let escolhido = if reg.nomeSalvo.len > 0: reg.nomeSalvo else: nome
      adicionarMapaNomes(mapa, jid, escolhido)
      if jid.endsWith("@lid") and lidFoneGlobal.hasKey(jid):
        adicionarMapaNomes(mapa, lidFoneGlobal[jid], escolhido)

proc extrairJidsMencionados(m: JsonNode): seq[string] =
  let arr = m{"mentionedJidList"}
  if arr.isNil or arr.kind != JArray: return
  var vistos = initHashSet[string]()
  for item in arr:
    let j = jidDeNo(item, "@c.us")
    if j.len > 0 and j notin vistos:
      vistos.incl j
      result.add j

proc textoCitacaoDe(q: JsonNode): tuple[previa, tipo: string] =
  if q.isNil or q.kind != JObject: return
  result.tipo = q{"type"}.getStr("chat").toLowerAscii()
  let legenda = q{"caption"}.getStr().strip()
  let corpo = q{"body"}.getStr().strip()
  case result.tipo
  of "ptt", "audio":
    result.previa = if legenda.len > 0: legenda else: rotuloPreviaMidia(result.tipo)
  of "image", "video", "ptv", "document", "sticker":
    result.previa = if legenda.len > 0: legenda else: rotuloPreviaMidia(result.tipo)
  of "chat":
    var ehAud = false
    let t = textoDe(q, ehAud).strip()
    result.previa = if t.len > 0: t else: corpo
  else:
    var ehAud = false
    let t = textoDe(q, ehAud).strip()
    result.previa = if t.len > 0: t elif legenda.len > 0: legenda else: rotuloPreviaMidia(result.tipo)

var fixacoesLogadas {.threadvar.}: Table[string, bool]   ## notificações de fixação cujo JSON já foi para o log

proc logarNotificacaoFixacao(m: JsonNode) =
  ## A notificação "pinned_message" só traz o id dela mesma, o horário e quem fixou: não diz qual mensagem foi
  ## fixada. Fica uma linha curta no log (uma vez por mensagem) só para saber que o WhatsApp avisou.
  try:
    let chave = idDe(m{"id"}) & "|" & $m{"t"}.getBiggestInt()
    if fixacoesLogadas.hasKey(chave): return
    if fixacoesLogadas.len > 500: fixacoesLogadas.clear()
    fixacoesLogadas[chave] = true
    if LOG_FIXADAS_DETALHADO:
      escreverLog("FIXADAS: notificação de fixação | chat=" & idDe(m{"chatId"}) & " | t=" & $m{"t"}.getBiggestInt())
  except Exception: discard

proc parsearArrayMsgs(j: JsonNode, grupo: bool, nomeChat: string,
                      meusIds: HashSet[string] = initHashSet[string](),
                      mapaNomesInicial: Table[string, string] = initTable[string, string]()): seq[MsgInfo] =
  if j.isNil: return
  var arr: JsonNode = nil
  if j.kind == JArray: arr = j
  elif j.kind == JObject:
    for k in ["response", "messages", "data"]:
      if j.hasKey(k) and j{k}.kind == JArray:
        arr = j{k}
        break
  if arr.isNil or arr.kind != JArray: return

  var mapaNomes = mapaNomesInicial
  var indicePorId = initTable[string, int]()
  for m in arr:
    if m.kind != JObject: continue
    registrandoNomesChat(mapaNomes, m)

  for m in arr:
    if m.kind != JObject: continue
    try:
      var mi: MsgInfo
      mi.texto = textoDe(m, mi.ehAudio)
      if mi.texto.len == 0:
        if m{"type"}.getStr("").toLowerAscii() in ["pinned_message", "pin_message"]: logarNotificacaoFixacao(m)
        continue
      mi.tipo = m{"type"}.getStr("chat").toLowerAscii()
      mi.euMesmo = m{"fromMe"}.getBool()
      mi.t = m{"t"}.getBiggestInt()
      if mi.t == 0:
        for k in ["timestamp", "ts", "callTimestamp"]:
          if mi.t == 0: mi.t = m{k}.getBiggestInt()
      mi.id = idDe(m{"id"})
      if mi.id.len == 0 and not m{"id"}.isNil and m{"id"}.kind == JObject:
        let sid = m{"id"}{"id"}.getStr()
        if sid.len > 0:
          mi.id = (if mi.euMesmo: "true_" else: "false_") & idDe(m{"id"}{"remote"}) & "_" & sid
      if mi.id.len == 0 and mi.tipo == "call_log":
        mi.id = "call_" & $mi.t & "_" & (if mi.euMesmo: "1" else: "0") & "_" &
                m{"subtype"}.getStr("")
      mi.duracao = if mi.tipo == "call_log": 0 else: duracaoDe(m)
      mi.ack = if mi.euMesmo: ackDe(m) else: ACK_DESCONHECIDO
      if grupo and mi.ack > ACK_ENTREGUE: mi.ack = ACK_ENTREGUE
      mi.tAck = tempoInicialAck(mi)
      if mi.euMesmo:
        mi.remetente = "Você"
      elif grupo:
        mi.remetente = remetenteDeGrupo(m)
      else:
        mi.remetente = nomeChat
      if mi.t > 0 and mi.t < 253402300799'i64:
        mi.hora = horaLocalCurta(mi.t)

      # Menções (`mentionedJidList`)
      for jMent in extrairJidsMencionados(m):
        var jFinal = jMent
        if jFinal.endsWith("@lid") and lidFoneGlobal.hasKey(jFinal):
          let resLid = normalizarJidContato(lidFoneGlobal[jFinal])
          if resLid.len > 0:
            if jidEhMeu(resLid, meusIds):
              jFinal = resLid
            elif mapaNomes.hasKey(resLid) and not mapaNomes.hasKey(jFinal):
              adicionarMapaNomes(mapaNomes, jFinal, mapaNomes[resLid])
        if jFinal notin mi.mencionados:
          mi.mencionados.add jFinal
      mi.mencoesNomes = serializarMapaNomes(mapaNomes, mi.mencionados, meusIds)

      # Resposta / citação (`quotedMsg` / `quotedMsgObj` / `quotedMsgId`)
      var qObj = m{"quotedMsg"}
      if qObj.isNil or qObj.kind != JObject:
        qObj = m{"quotedMsgObj"}
      if not qObj.isNil and qObj.kind != JObject:
        qObj = nil
      let citId = primeiroNaoVazio(
        idDe(m{"quotedMsgId"}),
        m{"quotedStanzaID"}.getStr(),
        (if not qObj.isNil: idDe(qObj{"id"}) else: "")
      )
      let rawFrom = if not qObj.isNil: idDe(qObj{"from"}) else: ""
      let citAutorJid = primeiroNaoVazio(
        idDe(m{"quotedParticipant"}),
        (if not qObj.isNil: idDe(qObj{"author"}) else: ""),
        (if not qObj.isNil: idDe(qObj{"sender", "id"}) else: ""),
        (if not qObj.isNil: idDe(qObj{"participant"}) else: ""),
        (if rawFrom.len > 0 and not ehGrupo(rawFrom): rawFrom else: "")
      )
      if not qObj.isNil:
        registrandoNomesChat(mapaNomes, qObj)
        let qt = textoCitacaoDe(qObj)
        mi.citTipo = qt.tipo
        mi.citTexto = limparMencoesNoTexto(qt.previa, mapaNomes, meusIds)
        mi.citEu = qObj{"fromMe"}.getBool(false) or citId.startsWith("true_") or
                   (citAutorJid.len > 0 and (jidEhMeu(citAutorJid, meusIds) or
                    (citAutorJid.endsWith("@lid") and lidFoneGlobal.hasKey(citAutorJid) and
                     jidEhMeu(lidFoneGlobal[citAutorJid], meusIds))))
        if mi.citEu:
          mi.citAutor = "Você"
        else:
          var nomeCit = nomeDoParticipante(qObj)
          if nomeCit.len == 0 and citAutorJid.len > 0:
            nomeCit = resolverNomeJid(citAutorJid, mapaNomes, meusIds)
          if nomeCit.len == 0 and not grupo:
            nomeCit = nomeChat
          mi.citAutor = nomeCit
      elif citId.len > 0 or citAutorJid.len > 0:
        mi.citEu = citId.startsWith("true_") or
                   (citAutorJid.len > 0 and (jidEhMeu(citAutorJid, meusIds) or
                    (citAutorJid.endsWith("@lid") and lidFoneGlobal.hasKey(citAutorJid) and
                     jidEhMeu(lidFoneGlobal[citAutorJid], meusIds))))
        if citId.len > 0 and indicePorId.hasKey(citId):
          let refMsg = result[indicePorId[citId]]
          mi.citEu = refMsg.euMesmo
          mi.citAutor = if refMsg.euMesmo: "Você" else: refMsg.remetente
          mi.citTipo = refMsg.tipo
          mi.citTexto = refMsg.texto
        else:
          mi.citAutor = if mi.citEu: "Você"
                        elif citAutorJid.len > 0: resolverNomeJid(citAutorJid, mapaNomes, meusIds)
                        elif not grupo: nomeChat
                        else: "Participante"
          mi.citTexto = "[Mensagem]"

      if mi.id.len > 0:
        indicePorId[mi.id] = result.len
        let partesId = mi.id.split('_')
        if partesId.len >= 3 and partesId[2].len > 0 and not indicePorId.hasKey(partesId[2]):
          indicePorId[partesId[2]] = result.len
      result.add(mi)
    except Exception:
      discard

proc resolverFoneDeLid(e: var Estado, lid: string): string {.gcsafe.}

proc resolverLidsAutores(e: var Estado, j: JsonNode) =
  if j.isNil: return
  var arr: JsonNode = nil
  if j.kind == JArray: arr = j
  elif j.kind == JObject:
    for k in ["response", "messages", "data"]:
      if j.hasKey(k) and j{k}.kind == JArray:
        arr = j{k}
        break
  if arr.isNil: return
  var pendentes: seq[string]
  for m in arr:
    if m.kind != JObject: continue
    for mentJid in extrairJidsMencionados(m):
      if mentJid.endsWith("@lid") and not lidFoneGlobal.hasKey(mentJid) and mentJid notin pendentes and
         epochTime() - lidFalhou.getOrDefault(mentJid, 0.0) > 600.0:
        pendentes.add mentJid
    if nomeDoParticipante(m).len > 0 or foneDoParticipante(m).len > 0: continue
    for id in [idDe(m{"author"}), idDe(m{"sender", "id"})]:
      if id.endsWith("@lid") and id notin pendentes and
         epochTime() - lidFalhou.getOrDefault(id, 0.0) > 600.0:
        pendentes.add id
  let t0 = epochTime()
  var feitos = 0
  for lid in pendentes:
    if feitos >= 6 or epochTime() - t0 > 8.0 or haComandoPendente(): break
    inc feitos
    let fone = resolverFoneDeLid(e, lid)
    if fone.len > 0: lidFoneGlobal[lid] = fone
    else: lidFalhou[lid] = epochTime()

proc listarMsgs(e: var Estado, id: string, grupo: bool, nomeChat: string,
                ok: var bool, contagem: int = 50): seq[MsgInfo] =
  let idEnc = encodeUrl(id, usePlus = false)
  let grpStr = if grupo: "true" else: "false"

  var r = api(e, HttpGet, rotaBase(e) & "/get-messages/" & idEnc &
              "?count=" & $min(max(contagem, 50), LIMITE_PEDIDO) & "&isGroup=" & grpStr & "&includeMe=true", "", 25000)

  if falhou(r):
    r = api(e, HttpGet, rotaBase(e) & "/all-messages-in-chat/" & idEnc &
            "?isGroup=" & grpStr & "&includeMe=true&includeNotifications=false", "", 25000)

  ok = not falhou(r)
  if not ok: return
  try:
    let jm = parseJson(r.corpo)
    if grupo:
      if e.grupoParticipantes.hasKey(id):
        for p in e.grupoParticipantes[id]:
          registrarParticipanteNoMapa(nomesJidsGlobal, p)
      resolverLidsAutores(e, jm)
    result = parsearArrayMsgs(jm, grupo, nomeChat, e.meusIds, nomesJidsGlobal)
    result.sort(proc (a, b: MsgInfo): int = cmp(a.t, b.t))
  except Exception:
    ok = false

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
      limpar(m.transcricao)
    )
  chatId & SEP_GRUPO & regs.join($SEP_REG)

proc emitirListaMsgsParaGui(chatId: string, msgs: seq[MsgInfo]) =
  enviarEvento(EV_MSGS, montarPayloadMsgs(chatId, msgs))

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

proc buscarNaConversaLocal*(chatId, consulta: string): seq[tuple[id, remetente, texto, hora: string, eu: bool]] =
  ## Busca dentro da conversa aberta (Ctrl+Shift+F), no histórico salvo neste computador.
  let q = normalizarBusca(consulta)
  if q.len < 2 or leituraLocalBloqueada or not abrirBancoLeitura(): return
  try: result = msgsDaConversaComTexto(chatId, q, normalizarBusca)
  except Exception:
    fecharBanco()
    result = @[]

proc mensagensComArquivoLocal*(chatId: string): seq[tuple[m: MsgInfo, arquivo: string]] =
  ## "Dados da conversa": mensagens salvas da conversa e, para mídia já baixada, o arquivo completo.
  if chatId.len == 0 or leituraLocalBloqueada or not abrirBancoLeitura(): return
  try:
    let dirVoz = pastaCategoria(cmVoz)
    for (m, rel) in msgsComArquivoDoChat(chatId):
      var arquivo = ""
      if rel.len > 0:
        let a = caminhoAbsoluto(rel)
        if fileExists(a): arquivo = a
      if arquivo.len == 0 and m.tipo in ["ptt", "audio"] and m.id.len > 0:
        let prefixo = nomeArquivoSeguro(m.id)
        for ext in [".ogg", ".opus", ".mp3", ".m4a", ".wav", ".aac"]:
          if fileExists(dirVoz / (prefixo & ext)):
            arquivo = dirVoz / (prefixo & ext)
            break
      result.add((m, arquivo))
  except Exception:
    fecharBanco()
    result = @[]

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
  a.transcricao == b.transcricao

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

proc servidorConfirmaVazia(e: var Estado, id: string, grupo: bool, nome: string): bool =
  ## Antes de apagar o histórico local, pede ao WhatsApp para carregar a conversa de verdade e confere de novo.
  ## Sem conseguir confirmar, devolve false (nada é apagado).
  let idEnc = encodeUrl(id, usePlus = false)
  let rl = api(e, HttpGet, rotaBase(e) & "/load-messages-in-chat/" & idEnc & "?isGroup=" &
               (if grupo: "true" else: "false"), "", 15000)
  if falhou(rl): return false
  sleep(900)
  var ok = false
  let msgs = listarMsgs(e, id, grupo, nome, ok)
  ok and msgs.len == 0

proc sincronizarMensagensDoChat(e: var Estado, forcarHistoricoAntigo: bool = false) =
  if e.chatId.len == 0: return
  let idAtual = e.chatId
  var emCache: seq[MsgInfo]
  if idAtual == chatEmMemoria:
    emCache = msgsEmMemoria                 # sem reler nem decifrar a conversa do banco a cada 3,5 s
  else:
    emCache = carregarMsgs(idAtual)
    chatEmMemoria = idAtual
    msgsEmMemoria = emCache

  if forcarHistoricoAntigo:
    let idEnc = encodeUrl(idAtual, usePlus = false)
    let grpStr = if e.chatGrupo: "true" else: "false"
    for tentativa in 1 .. 2:
      # Canal: o WhatsApp Web busca as atualizações antigas no servidor do canal (rota canal-anteriores).
      let rLoad = if ehCanal(idAtual): api(e, HttpPost, rotaBase(e) & "/canal-anteriores", $(%* {"id": idAtual}), 20000)
                  else: api(e, HttpGet, rotaBase(e) & "/load-messages-in-chat/" & idEnc & "?isGroup=" & grpStr, "", 15000)
      if falhou(rLoad): break
      sleep(900)

  var ok = false
  let pedido = if forcarHistoricoAntigo: e.contagemMsgs else: 100
  let doServidor = listarMsgs(e, idAtual, e.chatGrupo, e.chatNome, ok, pedido)
  e.syncOk = ok
  if not ok:
    if emCache.len > 0:
      emitirListaMsgsParaGui(idAtual, emCache)
      e.emitirMsgsPendente = false
    return

  # Logo depois de conectar/acordar o servidor pode listar pouco: só confia em "sumiu" passado um tempo.
  let confiavel = e.modo == mConectado and epochTime() - ultimaRetomadaEm > 90.0
  if vaziasChat != idAtual:
    vaziasChat = idAtual
    vaziasSeguidas = 0
  if doServidor.len == 0 and emCache.len > 0 and confiavel:
    inc vaziasSeguidas
    if vaziasSeguidas >= 2:
      if servidorConfirmaVazia(e, idAtual, e.chatGrupo, e.chatNome):
        esvaziarConversaLocal(idAtual)
        vaziasSeguidas = 0
        e.emitirMsgsPendente = false
        emitirListaMsgsParaGui(idAtual, @[])
        return
      vaziasSeguidas = 0
  elif doServidor.len > 0:
    vaziasSeguidas = 0

  let consolidadas = mesclarMensagens(emCache, doServidor, confiavel)
  if consolidadas.len > 0: e.primeiroIdMsgs = consolidadas[0].id
  let mudou = gravarMesclado(idAtual, emCache, consolidadas)
  # A lista inteira só vai para a tela quando algo mudou (ou na 1ª vez depois de abrir, ou se foi
  # pedido histórico antigo). Antes ia de 3,5 em 3,5 s mesmo sem novidade: montava e copiava a
  # conversa toda (até 20 000 mensagens) para a tela ignorar por ser igual.
  if mudou or forcarHistoricoAntigo or e.emitirMsgsPendente:
    e.emitirMsgsPendente = false
    emitirListaMsgsParaGui(idAtual, consolidadas)
