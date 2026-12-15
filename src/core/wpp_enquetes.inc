# LiteZapp — Enquetes pelo Neonize: guardar as que chegam, abrir os votos, votar e criar.
# Parte do wppapi.nim: é incluído por ele (include) e não compila sozinho. As funções que o wpp_sessao.inc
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
    escreverLog("ENQUETE: voto numa enquete que não está guardada: " & alvo)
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

proc jsonDaEnquete(en: EnqueteGuardada): string =
  ## O formato que a tela (ui/enquete.nim) lê: pergunta, máximo, opções (id = posição) e votos.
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
  $(%*{"msgId": en.msgId, "pergunta": en.pergunta, "maximo": (if en.maximo == 1: 1 else: 0),
       "opcoes": opcoes, "votos": votos})

proc carregarEnqueteOuAvisar(msgId: string): EnqueteGuardada =
  try: result = carregarEnquete(msgId.strip())
  except Exception: result = EnqueteGuardada()
  if result.msgId.len == 0:
    enviarEvento(EV_ERRO, "As opções desta enquete não estão guardadas. Só dá para abrir as enquetes " &
                          "que chegaram com esta versão do LiteZapp.")

proc cmdEnqueteInfo(e: var Estado, msgId: string) =
  let en = carregarEnqueteOuAvisar(msgId)
  if en.msgId.len > 0: enviarEvento(EV_ENQUETE, jsonDaEnquete(en))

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
    enviarEvento(EV_ERRO, "Sem conexão. O voto não foi enviado.")
    return
  let info = if en.info.len > 0: en.info
             else: codificarMessageInfoMinima(en.chatId, "", false, ehGrupo(en.chatId), en.msgId)
  let voto = neonizeMontarVoto(info, nomes)
  if voto.erro.len > 0 or voto.msgBytes.len == 0:
    escreverLog("ENQUETE: não montou o voto: " & voto.erro)
    enviarEvento(EV_ERRO, "Não foi possível votar nesta enquete. " & voto.erro)
    return
  let ret = neonizeSendRawMessage(resolverDestinoEnvio(e, en.chatId), voto.msgBytes)
  if ret.erro.len > 0:
    escreverLog("ENQUETE: voto não enviado: " & ret.erro)
    enviarEvento(EV_ERRO, "Não foi possível enviar o voto. " & ret.erro)
    return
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
    enviarEvento(EV_ERRO, "Sem conexão. A enquete não foi enviada.")
    return
  let montada = neonizeMontarEnquete(pergunta, opcoes, f[2] != "1")
  if montada.erro.len > 0 or montada.msgBytes.len == 0:
    escreverLog("ENQUETE: não montou a enquete: " & montada.erro)
    enviarEvento(EV_ERRO, "Não foi possível criar a enquete. " & montada.erro)
    return
  let destino = resolverDestinoEnvio(e, chatNorm)
  let ret = neonizeSendRawMessage(destino, montada.msgBytes)
  if ret.erro.len > 0 or ret.id.len == 0:
    escreverLog("ENQUETE: enquete não enviada: " & ret.erro)
    enviarEvento(EV_ERRO, "Não foi possível enviar a enquete. " & ret.erro)
    return
  let pm = decodificarE2EMessage(montada.msgBytes)
  registrarEnqueteRecebida(chatNorm, ret.id, pm,
    codificarMessageInfoMinima(destino, meuJidParaEnquete(), true, ehGrupo(chatNorm), ret.id), true)
  let ts = normalizarTempoSeg(if ret.timestamp > 0: ret.timestamp else: getTime().toUnix())
  let mi = pbMsgParaMsgInfo(e, chatNorm, ret.id, "", true, ts, ACK_ENVIADA, "", pm)
  discard registrarEnviada(e, chatNorm, mi, "Enquete enviada.")
