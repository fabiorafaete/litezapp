# Messages in the form the window receives.
# Part of wppapi.nim: included by it, does not compile alone. The order of the includes matters.

proc resolverFoneDeLid(e: var Estado, lid: string): string {.gcsafe.}

proc nomeDoOculto(chatId, nome: string): string =
  ## Nome gravado como número mascarado (mensagem antiga, sem o jid): acha o @lid pelo mascarado na base do
  ## whatsmeow (entre os participantes do grupo, quando conhecidos) e mostra o nome de hoje. Só com um candidato.
  if not ehNumeroOculto(nome): return nome
  let chave = nome.strip(chars = Whitespace + {'~'})
  var cands = lidsDoOculto.getOrDefault(chave)
  if lidsNoGrupo.hasKey(chatId):
    var noGrupo: seq[string]
    for l in cands:
      if l in lidsNoGrupo[chatId]: noGrupo.add l
      else:
        let fone = foneDoLidSalvo(l)
        if fone.len > 0 and fone in lidsNoGrupo[chatId]: noGrupo.add l
    if noGrupo.len > 0: cands = noGrupo
  if cands.len == 1:
    let n = nomeAtualDoJid(cands[0])
    if n.len > 0: return n
  let n = ocultoNoGrupo.getOrDefault(chatId).getOrDefault(chave)
  if n.len > 0: n else: nome

proc knownName(jid: string, memo: var Table[string, string], lookUp: bool): string =
  ## Name of `jid` to show now; "" when it is not known. Without `lookUp` (window thread), only what `memo` already
  ## has: the contacts and the WhatsApp library belong to the WhatsApp thread, and asking the library from the window
  ## froze it for seconds while connecting.
  if memo.hasKey(jid): return memo[jid]
  if not lookUp: return ""
  result = nomeAtualDoJid(jid)
  memo[jid] = result

proc nomeParaTela(chatId, jid, gravado: string, memo: var Table[string, string], lookUp: bool): string =
  ## Nome escolhido agora pelo jid (salvo > telefone real); sem isso, o gravado (mascarado trocado no grupo).
  ## Quem não está salvo mantém o "~perfil" gravado com a mensagem quando o de agora ainda não o conhece
  ## (mensagem com PushName, base de contatos ainda carregando): o WhatsApp mostra o perfil e o número.
  if jid.len > 0:
    let agora = knownName(jid, memo, lookUp)
    if agora.len > 0:
      let atual = lerNome(agora)
      if atual.salvo.len == 0 and atual.perfil.len == 0:
        let grav = lerNome(gravado)
        if grav.salvo.len == 0 and grav.perfil.len > 0 and (atual.fone.len == 0 or atual.fone == grav.fone):
          return nomeComposto(IdentidadeContato(fone: (if atual.fone.len > 0: atual.fone else: grav.fone),
                                                perfil: grav.perfil))
      return agora
  result = if lookUp: nomeDoOculto(chatId, gravado) else: gravado

proc mencoesNomesAtuais(chatId: string, m: MsgInfo, memo: var Table[string, string], lookUp: bool): string =
  ## Pares "jid=Nome" da mensagem com o nome de hoje de cada mencionado (salvo > telefone real).
  if m.mencionados.len == 0: return m.mencoesNomes
  var pares: seq[(string, string)]
  for item in m.mencoesNomes.split('\x1c'):
    let eq = item.find('=')
    if eq > 0: pares.add (item[0 ..< eq], item[eq + 1 .. ^1])
  for mn in m.mencionados:
    let nome = knownName(mn, memo, lookUp)
    if nome.len == 0: continue
    var achou = false
    for p in pares.mitems:
      if normalizarJid(p[0]) == normalizarJid(mn):
        p[1] = nome
        achou = true
    if not achou: pares.add (mn, nome)
  var partes: seq[string]
  for p in pares: partes.add p[0] & "=" & nomeParaMostrar(p[1]).multiReplace(("\x1c", " "), ("=", " "))
  partes.join("\x1c")

proc namesOfChat(msgs: seq[MsgInfo]): Table[string, string] =
  ## Name to show now of everyone who wrote, was answered or was mentioned in these messages.
  for m in msgs:
    for jid in [m.remJid, m.citJid]:
      if jid.len > 0 and not result.hasKey(jid): result[jid] = nomeAtualDoJid(jid)
    for jid in m.mencionados:
      if not result.hasKey(jid): result[jid] = nomeAtualDoJid(jid)

proc montarPayloadMsgs(chatId: string, msgs: seq[MsgInfo], names = initTable[string, string](), lookUp = true): string =
  ## `names`: the ones already known (see shareNames). `lookUp` = false on the window thread: a name it does not have
  ## stays the one saved with the message, and the next list from the WhatsApp thread brings the current one.
  var regs: seq[string]
  var memo = names
  for m in msgs:
    regs.add(
      m.id & SEP_CAMPO &
      (if m.euMesmo: "1" else: "0") & SEP_CAMPO &
      limpar(if m.euMesmo: m.remetente
             else: nomeParaMostrar(nomeParaTela(chatId, m.remJid, m.remetente, memo, lookUp))) & SEP_CAMPO &
      limparTextoLongo(m.texto) & SEP_CAMPO &
      m.hora & SEP_CAMPO &
      (if m.ehAudio: "1" else: "0") & SEP_CAMPO &
      $m.ack & SEP_CAMPO &
      $m.duracao & SEP_CAMPO &
      (if m.tAck > 0 and m.tAck < 253402300799'i64: horaLocalCurta(m.tAck) else: "") & SEP_CAMPO &
      limpar(m.mencionados.join(",")) & SEP_CAMPO &
      limpar(mencoesNomesAtuais(chatId, m, memo, lookUp)) & SEP_CAMPO &
      limpar(if m.citEu: m.citAutor else: nomeParaMostrar(nomeParaTela(chatId, m.citJid, m.citAutor, memo, lookUp))) & SEP_CAMPO &
      limpar(m.citTexto) & SEP_CAMPO &
      limpar(m.citTipo) & SEP_CAMPO &
      (if m.citEu: "1" else: "0") & SEP_CAMPO &
      limpar(m.transcricao) & SEP_CAMPO &
      limpar(m.reacoes) & SEP_CAMPO &
      limpar(m.tipo) & SEP_CAMPO &
      limpar(m.mime) & SEP_CAMPO &
      limpar(if m.euMesmo: "" else: m.remJid) & SEP_CAMPO &
      limpar(m.citId)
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

const NEWEST_FOR_WINDOW = 1000

proc sendNewestToWindow(chatId: string, msgs: seq[MsgInfo]) =
  ## The newest part of the chat. The window reads the older pages from the database when it needs them: a long chat
  ## sent whole froze the window for seconds.
  shareNames(chatId, namesOfChat(msgs))
  emitirCaudaMsgsParaGui(chatId, msgs, msgs.len - NEWEST_FOR_WINDOW)

proc formatarNotificacaoMsg*(chatId: string, m: MsgInfo, meusIds: HashSet[string]): string =
  ## Formata prévia/notificação da mensagem com menções (`mencionou ...`) e respostas (`respondeu a ...`).
  ## Quem enviou, como na prévia da lista (contact_display.nim): "~perfil" de quem não está salvo; sem
  ## perfil, o número.
  var mapa = nomesJidsGlobal
  preencherMapaNomesSerializado(mapa, m.mencoesNomes, apenasAusentes = true)
  let quem = nomeParaMostrar(m.remetente)
  # Áudio e vídeo: a duração vai junto ("Mensagem de voz, 1 minuto e 5 segundos"), como na conversa.
  let rotulo = displayText(m.tipo, m.texto)
  let texto = if m.ehAudio and m.duracao > 0: rotulo & ", " & duracaoPorExtenso(m.duracao) else: rotulo
  formatarTextoMsgComContexto(
    "", quem, texto, m.euMesmo, m.mencionados,
    (if m.citEu: m.citAutor else: nomeParaMostrar(m.citAutor)), m.citTexto, m.citTipo, m.citEu, false, "",
    mapa, meusIds
  )

type LocalMessage* = tuple[chatId: string, time: int64, payload: string]   ## `payload` is for parseMessages

proc localMessages(read: proc (): seq[StoredMessage] {.gcsafe.}): seq[LocalMessage] =
  ## Messages of any chat, read by the window itself.
  if leituraLocalBloqueada or not abrirBancoLeitura(): return
  try:
    for found in read():
      result.add (found.chatId, found.msg.t, montarPayloadMsgs(found.chatId, @[found.msg], lookUp = false).split(SEP_GRUPO, 1)[^1])
  except Exception:
    registrarExcecao("Local list of messages")
    fecharBanco()

proc reactionsLocal*(msgId: string): seq[Reaction] =
  ## Who reacted to a message, read by the window itself.
  if leituraLocalBloqueada or not abrirBancoLeitura(): return
  try: result = reactionsOf(msgId)
  except Exception:
    registrarExcecao("Local list of reactions")
    fecharBanco()

proc starredLocal*(): seq[LocalMessage] =
  localMessages(proc (): seq[StoredMessage] = starredMessages())

proc chatFilesLocal*(chatId: string, kind: ChatFileKind): seq[LocalMessage] =
  localMessages(proc (): seq[StoredMessage] = chatFiles(chatId, kind))

proc payloadMsgsLocal*(chatId: string, limite: int, antesDeId: string = ""): string =
  if leituraLocalBloqueada or not abrirBancoLeitura(): return ""
  try:
    let msgs = carregarMsgsRecentes(chatId, limite, antesDeId)
    if msgs.len > 0: result = montarPayloadMsgs(chatId, msgs, namesShared(chatId), lookUp = false)
  except Exception:
    registrarExcecao("Leitura local da conversa")
    fecharBanco()
    result = ""
