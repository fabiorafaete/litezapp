# LiteZapp — Denunciar, salvar mídia, encaminhar e abrir conversa.
# Parte do wppapi.nim: é incluído por ele (include) e não compila sozinho. A ordem dos includes importa.

proc cmdDenunciar(e: var Estado, payload: string) =
  let f = campos(payload, 2)
  if f.len < 2: return
  discard chamarAcaoMsg(e, ROTA_DENUNCIAR, %* {"phone": f[0], "messageId": f[1]},
                        "Mensagem denunciada.", "Falha ao denunciar.")

proc extDeMime(mime: string): string =
  let m = mime.toLowerAscii().split(';')[0].strip()
  case m
  of "image/jpeg", "image/jpg": "jpg"
  of "image/png": "png"
  of "image/webp": "webp"
  of "image/gif": "gif"
  of "video/mp4": "mp4"
  of "audio/ogg": "ogg"
  of "audio/mpeg": "mp3"
  of "audio/mp4": "m4a"
  of "application/pdf": "pdf"
  else:
    let p = m.split('/')
    if p.len == 2 and p[1].len in 1 .. 5 and p[1].allCharsInSet(Letters + Digits): p[1] else: "bin"

proc pastaDownloads(): string = getHomeDir() / "Downloads"

proc nomeDaPasta(p: string): string =
  result = extractFilename(p)
  if result.len == 0: result = p      # raiz de unidade (ex.: D:\)

proc gravarNaPasta(pasta, nomeArq, bytes, origem: string): string =
  ## Grava (ou copia, se `origem` é um arquivo já baixado). Devolve o caminho gravado, "" se falhou.
  try:
    createDir(pasta)
    let destino = pasta / nomeArq
    if origem.len > 0: copyFile(origem, destino)
    else: writeFile(destino, bytes)
    result = destino
  except Exception:
    result = ""

proc nomeBaseMidia(msgId: string): string =
  ## Só letras e dígitos do id, no máximo os 40 últimos.
  for c in msgId:
    if c in Letters + Digits: result.add c
  if result.len > 40: result = result[result.len - 40 .. ^1]

proc baixarParaDisco(e: var Estado, msgId, pedida: string): bool =
  var pasta = pastaDownloads()
  if pedida.len > 0 and dirExists(pedida): pasta = pedida
  try: createDir(pasta)
  except Exception: return false
  let nome = nomeBaseMidia(msgId)
  let tag = upIniciar(true, msgId)
  let corpo = %* {"messageId": msgId, "dir": pasta, "base": "WhatsApp_" & nome,
                  "progressUrl": URL_PROGRESSO, "progressTag": tag}
  var r: Resp
  try:
    r = api(e, HttpPost, rotaBase(e) & "/download-media-file", $corpo, 7_200_000)
  finally:
    upEncerrar()
  if not falhou(r):
    var caminho = ""
    try: caminho = parseJson(r.corpo){"response", "path"}.getStr()
    except Exception: discard
    let rotulo = if pasta == pastaDownloads(): "Downloads" else: nomeDaPasta(pasta)
    enviarEvento(EV_ACAO_OK, "Salvo na pasta " & rotulo & (if caminho.len > 0: ": " & extractFilename(caminho) else: "."))
    return true
  if r.recebeu and r.codigo in [404, 405, 409]: return false
  logarFalhaServidor("DOWNLOAD", "/download-media-file", corpo, r)
  let msg = if r.recebeu and r.codigo == 410: "Este arquivo não está mais disponível no WhatsApp."
            else: erroFalado(r, "Falha ao baixar o arquivo.")
  enviarEvento(EV_ERRO, msg)
  true

const MODO_PREVIA_MIDIA = "\x02PREVIEW\x02"

proc cmdVisualizarMidia(e: var Estado, msgId: string) =
  ## Abre fotos e vídeos no visualizador padrão do Windows; o app só baixa o arquivo quando necessário.
  let id = msgId.strip()
  if id.len == 0: return
  var caminho = arquivoLocalDaMidia(id)
  if caminho.len > 0:
    let ext = splitFile(caminho).ext.toLowerAscii()
    if ext notin [".jpg", ".jpeg", ".png", ".webp", ".gif", ".mp4", ".3gp", ".mov", ".m4v"]:
      caminho = ""
  if caminho.len == 0:
    if offlineAgora(e): return
    let r = tentarBaixarMidia(e, id, true)
    if falhou(r):
      enviarEvento(EV_ERRO, "Não foi possível baixar esta mídia para visualizar.")
      return
    var bytes, mime: string
    if not decodificarRespostaMidia(r.corpo, bytes, mime):
      enviarEvento(EV_ERRO, "O WhatsApp não retornou uma foto ou vídeo que possa ser visualizado.")
      return
    let m = mime.toLowerAscii()
    let categoria = if m.startsWith("image/"): cmImagem
                    elif m.startsWith("video/"): cmVideo
                    else:
                      enviarEvento(EV_ERRO, "A prévia está disponível para fotos e vídeos.")
                      return
    let rel = salvarBytes(id, mime, bytes, categoria)
    if rel.len == 0:
      enviarEvento(EV_ERRO, "Não foi possível guardar a mídia temporariamente para abrir.")
      return
    registrarMidias(@[RegMidia(msgId: id, chatId: chatDeMsgId(id), categoria: nomePasta(categoria),
                               caminho: rel, bytes: int64(bytes.len))])
    caminho = caminhoAbsoluto(rel)
  enviarEvento(EV_MIDIA_ABERTA, $(%* {"status": "success", "response": {"path": caminho}}))

proc cmdSalvarMidia(e: var Estado, payload: string) =
  ## payload: msgId [SEP_CAMPO pasta escolhida pelo usuário]. Sem pasta (ou pasta que não deu para
  ## usar) grava em Downloads, como sempre foi.
  let f = campos(payload, 2)
  let msgId = f[0].strip()
  if msgId.len == 0: return
  let pedida = if f.len > 1: f[1].strip() else: ""
  if pedida == MODO_PREVIA_MIDIA:
    cmdVisualizarMidia(e, msgId)
    return

  var bytes, mime: string
  var extensao = ""
  # Já baixada (voz, imagem e documento da sincronização): copia daqui, sem falar com o servidor.
  let origem = arquivoLocalDaMidia(msgId)
  if origem.len > 0:
    extensao = splitFile(origem).ext.strip(chars = {'.'}, trailing = false)
  else:
    if offlineAgora(e): return
    if baixarParaDisco(e, msgId, pedida): return
    let r = tentarBaixarMidia(e, msgId, true)
    if falhou(r):
      enviarEvento(EV_ERRO, (if msgId.startsWith("true_"):
                               "Não há cópia local desta mídia que você enviou, e o servidor não conseguiu baixá-la de volta."
                             else: "Não foi possível baixar esta mídia. O WhatsApp pode não ter mais o arquivo disponível."))
      return
    if not decodificarRespostaMidia(r.corpo, bytes, mime):
      enviarEvento(EV_ERRO, "O servidor não retornou os dados desta mídia.")
      return
    extensao = extDeMime(mime)
  if extensao.len == 0: extensao = "bin"

  let nome = nomeBaseMidia(msgId)
  let nomeArq = "WhatsApp_" & nome & "." & extensao

  var usada = pastaDownloads()
  var caminho = ""
  if pedida.len > 0 and dirExists(pedida):
    caminho = gravarNaPasta(pedida, nomeArq, bytes, origem)
    if caminho.len > 0: usada = pedida
  if caminho.len == 0:
    usada = pastaDownloads()
    caminho = gravarNaPasta(usada, nomeArq, bytes, origem)
  if caminho.len == 0:
    enviarEvento(EV_ERRO, "Não foi possível salvar o arquivo na pasta Downloads.")
    return
  let rotuloPasta = if usada == pastaDownloads(): "Downloads" else: nomeDaPasta(usada)
  enviarEvento(EV_ACAO_OK, "Salvo na pasta " & rotuloPasta & ": " & extractFilename(caminho))

var meuNomeWpp {.threadvar.}: string

proc meuNome(e: var Estado): string =
  if meuNomeWpp.len == 0:
    let r = api(e, HttpGet, rotaBase(e) & "/host-device", "", 10000)
    if not falhou(r):
      try:
        let j = parseJson(r.corpo)
        meuNomeWpp = primeiroNaoVazio(j{"response", "pushname"}.getStr(), j{"response", "wid", "pushname"}.getStr(), j{"pushname"}.getStr())
      except Exception: discard
  if meuNomeWpp.len > 0: meuNomeWpp else: "Eu"

proc cmdEncaminhar(e: var Estado, payload: string) =
  let f = campos(payload, 3)
  if f.len < 3: return
  if offlineAgora(e): return
  let itens = f[1].split(SEP_REG)
  let eu = meuNome(e)
  var total, ok, falhas = 0
  for it in itens:
    if it.len > 1 and it[0] != 'h': inc total
  for d in f[2].split(','):
    if d.len == 0: continue
    let grupo = d.endsWith("@g.us")
    var deuErro = false
    for it in itens:
      if it.len < 2: continue
      let conteudo = it[1 .. ^1].replace("\x02", eu)
      let r = if it[0] == 'm': enviarParaChat(e, rotaBase(e) & "/forward-messages", %* {"messageId": [conteudo]}, d, grupo, 30000)
              else: enviarParaChat(e, rotaBase(e) & "/send-message", %* {"message": conteudo}, d, grupo, 30000)
      if falhou(r):
        deuErro = true
        break
    if deuErro: inc falhas else: inc ok
  if falhas > 0: enviarEvento(EV_ERRO, "Falha ao enviar para " & $falhas & " de " & $(ok + falhas) & " destinatários.")
  else: enviarEvento(EV_ENVIADO, $total & (if total == 1: " mensagem enviada" else: " mensagens enviadas") & " para " & $ok & (if ok == 1: " destinatário." else: " destinatários."))
  e.ultimoMsgs = 0

proc atualizarAgendaContatos(e: var Estado, forcar: bool = false) {.gcsafe.} =
  ## Sincroniza `/all-contacts` em memória (com cache de 5 min) garantindo prioridade
  ## estrita de contato salvo na agenda > perfil > número em menções e citações.
  if e.modo != mConectado: return
  let agora = epochTime()
  if not forcar and e.agendaAtualizadaEm > 0.0 and agora - e.agendaAtualizadaEm < 300.0:
    return
  let res = carregarContatosAgenda(e.cfg, e.lidFone)
  if not res.ok: return
  e.agendaAtualizadaEm = agora
  e.contatosAgenda = res.contatos
  contatosAgendaGlobal = res.contatos
  for k, v in e.lidFone:
    lidFoneGlobal[k] = v
  for k, reg in res.contatos:
    let melhor = escolherMelhorNome(reg.nomeSalvo, reg.nomePerfil, reg.numero, "")
    if melhor.len > 0 and not pareceTelefone(melhor):
      adicionarMapaNomes(nomesJidsGlobal, k, melhor)

proc emitirParticipantesGrupo(groupId: string, souAdmin: bool,
                                participantes: seq[ParticipanteGrupo]) =
  var regs: seq[string]
  for p in participantes:
    regs.add(
      limpar(p.jid) & SEP_CAMPO &
      limpar(p.numero) & SEP_CAMPO &
      limpar(p.nome) & SEP_CAMPO &
      limpar(p.pushname) & SEP_CAMPO &
      limpar(p.nomeExibicao) & SEP_CAMPO &
      (if p.ehAdmin: "1" else: "0")
    )
  enviarEvento(EV_PARTICIPANTES_GRUPO,
    groupId & SEP_GRUPO & (if souAdmin: "1" else: "0") & SEP_GRUPO & regs.join($SEP_REG))

proc cmdParticipantesGrupo(e: var Estado, payload: string) {.gcsafe.} =
  let groupId = payload.strip()
  if groupId.len == 0 or not ehGrupo(groupId): return
  garantirMeusIdsWpp(e)
  atualizarAgendaContatos(e)
  if e.grupoParticipantes.hasKey(groupId):
    emitirParticipantesGrupo(groupId, e.grupoSouAdmin.getOrDefault(groupId, false),
                             e.grupoParticipantes[groupId])
    if epochTime() - e.grupoPartConsulta.getOrDefault(groupId, 0.0) < 30.0:
      return
  if e.modo != mConectado: return
  let res = buscarParticipantesGrupo(e.cfg, groupId, e.meusIds, e.lidFone, e.contatosAgenda)
  if not res.ok: return
  for k, v in e.lidFone:
    lidFoneGlobal[k] = v
  e.grupoPartConsulta[groupId] = epochTime()
  e.grupoParticipantes[groupId] = res.participantes
  e.grupoSouAdmin[groupId] = res.souAdmin
  for p in res.participantes:
    registrarParticipanteNoMapa(nomesJidsGlobal, p)
  emitirParticipantesGrupo(groupId, res.souAdmin, res.participantes)

proc cmdAbrir(e: var Estado, payload: string) =
  let f = campos(payload, 3)
  if f.len < 3: return
  e.chatId = f[0]
  e.chatGrupo = f[1] == "1"
  e.chatNome = f[2]
  e.contagemMsgs = 50
  e.primeiroIdMsgs = ""
  e.emitirMsgsPendente = true          # a tela recebe a lista completa na 1ª sincronização
  e.ultimoMsgs = epochTime() + 1.5

  if e.histIniciado and not e.histConcluidos.hasKey(e.chatId):
    var nova: seq[string] = @[e.chatId]
    for x in e.histFila:
      if x != e.chatId: nova.add x
    e.histFila = nova
    e.histPassadas.del(e.chatId)

  e.presencaProx = 0
  e.ultimaAssinatura = 0
  e.ultimoTextoPres = ""

  if not ehGrupo(e.chatId):
    var idsC = @[e.chatId]
    if e.lidFone.hasKey(e.chatId): idsC.add e.lidFone[e.chatId]
    let tc = textoDoCache(idsC, epochTime())
    if tc.len > 0: enviarEvento(EV_PRESENCA, e.chatId & SEP_CAMPO & tc)

  let emCache = carregarMsgsRecentes(e.chatId, 300)

  if emCache.len > 0:
    emitirListaMsgsParaGui(e.chatId, emCache)

  if e.modo != mConectado: return

  cmdPresenca(e, e.chatId)
  garantirMeusIdsWpp(e)
  if not e.chatGrupo:
    if ehMeuContato(e, e.chatId):
      registrarMeuId(e, e.chatId)
      emitirMeusIdsSeMudou(e)
  else:
    cmdParticipantesGrupo(e, e.chatId)
  if ehCanal(e.chatId): marcarCanalLido(e, e.chatId)
  else: discard api(e, HttpPost, rotaBase(e) & "/send-seen", $(%* {"phone": e.chatId, "isGroup": e.chatGrupo}), 10000)
  e.naoLidas[e.chatId] = 0
