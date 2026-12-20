# Merging of messages that arrive with the ones already saved: receipts, edits and repeats.
# Part of wppapi.nim: included by it, does not compile alone. The order of the includes matters.

var
  nomesJidsGlobal {.threadvar.}: Table[string, string]
  contatosAgendaGlobal {.threadvar.}: Table[string, RegistroContato]
  meuNomeWpp {.threadvar.}: string
  lidFoneGlobal {.threadvar.}: Table[string, string]
  lidFalhou {.threadvar.}: Table[string, float]
  ocultoDoLid {.threadvar.}: Table[string, string]
    ## @lid -> número mascarado que o WhatsApp mostra dele (whatsmeow_contacts.redacted_phone).
  lidsDoOculto {.threadvar.}: Table[string, seq[string]]
    ## número mascarado -> @lids que têm esse mascarado (o inverso, para mensagens antigas sem o jid).
  lidsNoGrupo {.threadvar.}: Table[string, HashSet[string]]
    ## grupo -> @lid e telefone (@c.us) de cada participante (para escolher, entre os do mesmo mascarado, quem
    ## está no grupo).
  ocultoNoGrupo {.threadvar.}: Table[string, Table[string, string]]
    ## grupo -> número mascarado do participante ("+55∙∙∙∙∙∙∙∙92") -> nome a mostrar ("" = mais de um igual).
    ## Mensagens antigas só guardaram o mascarado: no grupo dá para saber de quem é.

var nomesCelularGlobal {.threadvar.}: Table[string, string]
  ## conversa particular -> nome que o celular dá a ela (HistorySync `name`): o nome salvo na agenda do
  ## celular. Vale enquanto a agenda do whatsmeow (GetAllContacts) ainda não carregou; a agenda tem prioridade.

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
  if result.remJid.len == 0: result.remJid = velha.remJid
  if result.citJid.len == 0: result.citJid = velha.citJid
  if result.citId.len == 0: result.citId = velha.citId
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

const TXT_APAGADA = DELETED_TEXT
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
