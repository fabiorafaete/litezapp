# LiteZapp — Enquetes pelo Neonize: guardar as que chegam, abrir os votos, votar e criar.
# Parte do wppapi.nim: é incluído por ele (include) e não compila sozinho. As funções que o wpp_incoming.inc
# usa (registrarEnqueteRecebida, tratarVotoNeonize, meuJidParaEnquete) são declaradas antes, lá.
#
# Os votos chegam cifrados (PollUpdateMessage): o DecryptPollVote devolve o SHA-256 do nome de cada opção
# escolhida, e aqui se compara com o hash das opções guardadas. Só os votos que chegam com o LiteZapp
# aberto são contados: o WhatsApp não manda de novo os votos antigos.

proc meuJidParaEnquete(): string {.gcsafe.} =
  ## Meu número (sem aparelho): autor das enquetes que eu crio, para montar o voto nelas.
  let (ok, dev) = neonizeGetMe()
  if not ok or dev.jid.user.len == 0: return ""
  jidParaString(PbJid(user: dev.jid.user, server: dev.jid.server))

proc registrarEnqueteRecebida(chatCanon, msgId: string, m: PbE2EMessage, info: string, substituir: bool) {.gcsafe.} =
  if msgId.len == 0 or m.kind != "poll" or m.pollOpcoes.len == 0: return
  try:
    registrarEnquete(EnqueteGuardada(msgId: msgId, chatId: chatCanon, pergunta: m.text, opcoes: m.pollOpcoes,
                                     maximo: m.pollMax, info: info), substituir)
  except Exception: discard

proc tratarVotoNeonize(e: var Estado, payload: string, nm: PbNeonizeMessage, chatCanon, senderCanon: string) {.gcsafe.} =
  let alvo = nm.msg.targetId.strip()
  if alvo.len == 0: return
  var en: EnqueteGuardada
  try: en = carregarEnquete(alvo)
  except Exception: return
  if en.msgId.len == 0:
    # A enquete ainda pode chegar (histórico): guarda o voto e abre quando ela for registrada.
    if e.votosEsperando.len >= 200: e.votosEsperando.delete(0)
    e.votosEsperando.add VotoEsperando(alvo: alvo, payload: payload, nm: nm, chat: chatCanon, sender: senderCanon)
    escreverLog("ENQUETE: voto guardado até a enquete chegar: " & alvo)
    return
  let r = neonizeAbrirVoto(payload)
  if r.erro.len > 0:
    escreverLog("ENQUETE: não abriu o voto: " & r.erro)
    return
  var escolhidas: seq[string]
  for o in en.opcoes:
    if sha256Bytes(o) in r.opcoes: escolhidas.add o
  let eu = nm.info.source.isFromMe
  var nome = ""
  if not eu:
    nome = nomeAtualDoJid(senderCanon)
    if nome.len == 0: nome = nm.info.pushname.strip()
    if nome.len == 0: nome = senderCanon.split('@')[0]
  try:
    registrarVotoEnquete(alvo, VotoGuardado(eleitor: (if eu: "eu" else: senderCanon), nome: nome,
                                            opcoes: escolhidas, eu: eu))
  except Exception: discard
  enviarEvento(EV_ENQUETE_VOTO, alvo)

proc registrarVotosDoHistorico(e: Estado, chatCanon, msgId: string, opcoes: seq[string],
                               votos: seq[PbVotoHistorico]) {.gcsafe.} =
  ## Votos que o histórico traz junto da enquete (já decifrados): contam os de quando o LiteZapp estava
  ## fechado ou antes de parear. Não trocam um voto que já chegou ao vivo.
  if msgId.len == 0 or opcoes.len == 0: return
  for v in votos:
    var escolhidas: seq[string]
    for o in opcoes:
      if sha256Bytes(o) in v.opcoes: escolhidas.add o
    if escolhidas.len == 0: continue
    var eleitor = "eu"
    var nome = ""
    if not v.fromMe:
      var raw = normalizarJid(if v.participant.len > 0: v.participant else: v.remoteJid)
      if raw.endsWith("@lid") and e.lidFone.hasKey(raw): raw = normalizarJid(e.lidFone[raw])
      if raw.len == 0 or (ehGrupo(chatCanon) and raw == chatCanon): continue
      eleitor = raw
      nome = nomeAtualDoJid(raw)
      if nome.len == 0: nome = raw.split('@')[0]
    try:
      registrarVotoEnquete(msgId, VotoGuardado(eleitor: eleitor, nome: nome, opcoes: escolhidas, eu: v.fromMe), false)
    except Exception: discard

proc jsonDaEnquete(en: EnqueteGuardada): string =
  ## O formato que a tela (ui/poll_dialog.nim) lê: pergunta, máximo, opções (id = posição) e votos.
  var opcoes = newJArray()
  for i, o in en.opcoes: opcoes.add %*{"id": i, "nome": o}
  var votos = newJArray()
  var lidos: seq[VotoGuardado]
  try: lidos = carregarVotosEnquete(en.msgId)
  except Exception: discard
  for v in lidos:
    var ids = newJArray()
    for i, o in en.opcoes:
      if o in v.opcoes: ids.add %i
    if ids.len == 0: continue
    let nome = if v.nome.len > 0: v.nome else: v.eleitor.split('@')[0]
    votos.add %*{"de": v.eleitor, "nome": nome, "opcoes": ids, "eu": v.eu}
  $(%*{"msgId": en.msgId, "pergunta": en.pergunta, "maximo": max(en.maximo, 0),
       "opcoes": opcoes, "votos": votos})

proc carregarEnqueteOuAvisar(msgId: string): EnqueteGuardada =
  try: result = carregarEnquete(msgId.strip())
  except Exception: result = EnqueteGuardada()
  if result.msgId.len == 0:
    enviarEvento(EV_ERRO, t("As opções desta enquete não estão guardadas.", "This poll's options aren't saved.", "Las opciones de esta encuesta no están guardadas."))

proc pedirEnqueteAoCelular(e: Estado, chatId, msgId: string): bool =
  ## Enquete que chegou antes desta versão: pede ao celular o trecho do histórico que termina nela
  ## (ancorado na mensagem seguinte); ao chegar, o histórico guarda a enquete e os votos.
  let chat = normalizarJid(chatId)
  if chat.len == 0 or msgId.len == 0 or not neonizeConectado(): return false
  var msgs: seq[MsgInfo]
  try: msgs = carregarCacheChat(chat)
  except Exception: return false
  for i, m in msgs:
    if m.id == msgId:
      if i + 1 >= msgs.len: return false
      let ancora = msgs[i + 1]
      if ancora.id.len == 0 or ancora.id.startsWith("sint:"): return false
      return solicitarHistoricoChat(e, chat, ancora.id, ancora.euMesmo, ancora.t, 20).erro.len == 0
  false

proc cmdEnqueteInfo(e: var Estado, payload: string) =
  ## payload: msgId [SEP_CAMPO chatId]. Sem a enquete guardada, tenta buscar no celular.
  let f = campos(payload, 2)
  let msgId = f[0].strip()
  var en: EnqueteGuardada
  try: en = carregarEnquete(msgId)
  except Exception: discard
  if en.msgId.len > 0:
    enviarEvento(EV_ENQUETE, jsonDaEnquete(en))
  elif f.len > 1 and pedirEnqueteAoCelular(e, f[1], msgId):
    enviarEvento(EV_ERRO, t(
      "Esta enquete chegou antes desta versão. Pedi as opções ao celular: abra a enquete de novo em alguns segundos.",
      "This poll arrived before this version. I asked the phone for the options: open the poll again in a few seconds.",
      "Esta encuesta llegó antes de esta versión. Pedí las opciones al teléfono: abre la encuesta de nuevo en unos segundos."))
  else:
    enviarEvento(EV_ERRO, t("As opções desta enquete não estão guardadas, e o celular não mandou de novo.", "This poll's options aren't saved, and the phone didn't send them again.", "Las opciones de esta encuesta no están guardadas y el teléfono no las volvió a enviar."))

proc cmdEnqueteVotar(e: var Estado, payload: string) =
  ## payload: msgId SEP_CAMPO posições das opções separadas por vírgula (vazio = tirar o voto).
  let f = campos(payload, 2)
  if f.len < 2: return
  let en = carregarEnqueteOuAvisar(f[0])
  if en.msgId.len == 0: return
  var nomes: seq[string]
  for x in f[1].split(','):
    let i = try: parseInt(x.strip()) except ValueError: -1
    if i >= 0 and i < en.opcoes.len and en.opcoes[i] notin nomes: nomes.add en.opcoes[i]
  if not goRodando or not neonizeConectado():
    enviarEvento(EV_ERRO, t("Sem conexão. O voto não foi enviado.", "No connection. The vote wasn't sent.", "Sin conexión. El voto no se envió."))
    return
  let info = if en.info.len > 0: en.info
             else: codificarMessageInfoMinima(en.chatId, "", false, ehGrupo(en.chatId), en.msgId)
  let (ok, dev) = neonizeGetMe()
  var voto = PbBuildMessageRet(erro: "sem tentativa")
  # Minha enquete: o celular abre o voto pelas identificações LID (a minha e a da conversa). Tenta primeiro
  # assim; se o segredo da enquete não for achado desse jeito, cai no número, como antes.
  let autorGuardado = campoBytes(campoBytes(info, 1), 2)
  let minha = ok and ((dev.jid.user.len > 0 and autorGuardado.contains(dev.jid.user)) or
                       (dev.lid.user.len > 0 and autorGuardado.contains(dev.lid.user)))
  if minha and dev.lid.user.len > 0:
    let meuLid = jidParaString(PbJid(user: dev.lid.user, server: dev.lid.server))
    var chatLid = en.chatId
    if not ehGrupo(en.chatId) and not en.chatId.endsWith("@lid"):
      let l = lidDoFoneSalvo(en.chatId)
      if l.len > 0: chatLid = l
    voto = neonizeMontarVoto(codificarMessageInfoMinima(chatLid, meuLid, true, ehGrupo(en.chatId), en.msgId), nomes)
    escreverLog("ENQUETE: voto pelo LID " & (if voto.erro.len == 0: "montado" else: "falhou: " & voto.erro))
  if voto.erro.len > 0 or voto.msgBytes.len == 0:
    voto = neonizeMontarVoto(info, nomes)
  if voto.erro.len > 0 or voto.msgBytes.len == 0:
    # Minha enquete num grupo que usa LID: o segredo fica guardado com o meu LID, não com o número.
    if ok and dev.lid.user.len > 0:
      let meuLid = jidParaString(PbJid(user: dev.lid.user, server: dev.lid.server))
      let outra = neonizeMontarVoto(codificarMessageInfoMinima(en.chatId, meuLid, true, ehGrupo(en.chatId), en.msgId), nomes)
      if outra.erro.len == 0 and outra.msgBytes.len > 0: voto = outra
  if voto.erro.len > 0 or voto.msgBytes.len == 0:
    escreverLog("ENQUETE: não montou o voto: " & voto.erro)
    enviarEvento(EV_ERRO, t("Não foi possível votar nesta enquete. ", "Couldn't vote in this poll. ", "No se pudo votar en esta encuesta. ") & voto.erro)
    return
  let ret = neonizeSendRawMessage(resolverDestinoEnvio(e, en.chatId), voto.msgBytes)
  if ret.erro.len > 0:
    escreverLog("ENQUETE: voto não enviado: " & ret.erro)
    enviarEvento(EV_ERRO, t("Não foi possível enviar o voto. ", "Couldn't send the vote. ", "No se pudo enviar el voto. ") & ret.erro)
    return
  escreverLog("ENQUETE: voto enviado " & ret.id & " na enquete " & en.msgId & " (" & $nomes.len & " opções)")
  try: registrarVotoEnquete(en.msgId, VotoGuardado(eleitor: "eu", opcoes: nomes, eu: true))
  except Exception: discard
  enviarEvento(EV_ENQUETE, jsonDaEnquete(en))

proc cmdEnqueteCriar(e: var Estado, payload: string) =
  ## payload: chatId, grupo (1/0), várias respostas (1/0), pergunta e opções (separadas por SEP_REG).
  let f = campos(payload, 5)
  if f.len < 5: return
  let chatNorm = normalizarJid(f[0])
  let pergunta = f[3].strip()
  var opcoes: seq[string]
  for o in f[4].split(SEP_REG):
    let t = o.strip()
    if t.len > 0 and t notin opcoes: opcoes.add t
  if chatNorm.len == 0 or pergunta.len == 0 or opcoes.len < 2: return
  if not goRodando or not neonizeConectado():
    enviarEvento(EV_ERRO, t("Sem conexão. A enquete não foi enviada.", "No connection. The poll wasn't sent.", "Sin conexión. La encuesta no se envió."))
    return
  let montada = neonizeMontarEnquete(pergunta, opcoes, f[2] != "1")
  if montada.erro.len > 0 or montada.msgBytes.len == 0:
    escreverLog("ENQUETE: não montou a enquete: " & montada.erro)
    enviarEvento(EV_ERRO, t("Não foi possível criar a enquete. ", "Couldn't create the poll. ", "No se pudo crear la encuesta. ") & montada.erro)
    return
  let destino = resolverDestinoEnvio(e, chatNorm)
  let ret = neonizeSendRawMessage(destino, montada.msgBytes)
  if ret.erro.len > 0 or ret.id.len == 0:
    escreverLog("ENQUETE: enquete não enviada: " & ret.erro)
    enviarEvento(EV_ERRO, t("Não foi possível enviar a enquete. ", "Couldn't send the poll. ", "No se pudo enviar la encuesta. ") & ret.erro)
    return
  let pm = decodificarE2EMessage(montada.msgBytes)
  registrarEnqueteRecebida(chatNorm, ret.id, pm,
    codificarMessageInfoMinima(destino, meuJidParaEnquete(), true, ehGrupo(chatNorm), ret.id), true)
  let ts = normalizarTempoSeg(if ret.timestamp > 0: ret.timestamp else: getTime().toUnix())
  let mi = pbMsgParaMsgInfo(e, chatNorm, ret.id, "", true, ts, ACK_ENVIADA, "", pm)
  discard registrarEnviada(e, chatNorm, mi, t("Enquete enviada.", "Poll sent.", "Encuesta enviada."))

proc votosQueEsperavam(e: var Estado, msgId: string) {.gcsafe.} =
  ## A enquete acabou de ser guardada: conta os votos que chegaram antes dela.
  if e.votosEsperando.len == 0 or msgId.len == 0: return
  var prontos, resto: seq[VotoEsperando]
  for v in e.votosEsperando:
    if v.alvo == msgId: prontos.add v else: resto.add v
  e.votosEsperando = resto
  for v in prontos: tratarVotoNeonize(e, v.payload, v.nm, v.chat, v.sender)
