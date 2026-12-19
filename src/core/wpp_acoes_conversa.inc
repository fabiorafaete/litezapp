# LiteZapp — Denunciar, salvar mídia, encaminhar e abrir conversa.
# Parte do wppapi.nim: é incluído por ele (include) e não compila sozinho. A ordem dos includes importa.

proc cmdDenunciar(e: var Estado, payload: string) =
  let f = campos(payload, 2)
  if f.len < 2: return
  acaoIndisponivel(t("Denunciar mensagem", "Report message", "Denunciar mensaje"))   # Neonize: não exportado (NEONIZE_API_MAP seção 7)

proc pastaDownloads(): string = getHomeDir() / "Downloads"

proc nomeDaPasta(p: string): string =
  result = extractFilename(p)
  if result.len == 0: result = p      # raiz de unidade (ex.: D:\)

proc nomeBaseMidia(msgId: string): string =
  ## Só letras e dígitos do id, no máximo os 40 últimos.
  for c in msgId:
    if c in Letters + Digits: result.add c
  if result.len > 40: result = result[result.len - 40 .. ^1]

proc extensaoParaSalvar(mime, nomeOriginal: string): string =
  let extM = extensaoDeMime(mime).strip(chars = {'.'}, trailing = false)
  if extM.len > 0 and extM != "bin":
    return extM
  if nomeOriginal.len > 0:
    let extN = splitFile(nomeOriginal).ext.strip(chars = {'.'}, trailing = false).toLowerAscii()
    if extN.len in 1 .. 8 and extN.allCharsInSet(Letters + Digits):
      return extN
  "bin"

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
    var chatOut, mime, nomeArq, erro = ""
    let rel = baixarMidiaParaCache(e, id, chatOut, mime, nomeArq, erro, pedidoUsuario = true)
    if rel.len == 0:
      enviarEvento(EV_ERRO, (if erro.len > 0: erro else: t("Não foi possível baixar esta mídia para visualizar.",
                                                                 "Couldn't download this media to preview it.",
                                                                 "No se pudo descargar este archivo para verlo.")))
      return
    if categoriaDoMime(mime) notin {cmImagem, cmVideo}:
      enviarEvento(EV_ERRO, t("A prévia está disponível para fotos e vídeos.", "Preview is available for photos and videos.", "La vista previa está disponible para fotos y videos."))
      return
    caminho = caminhoAbsoluto(rel)
  enviarEvento(EV_MIDIA_ABERTA, $(%* {"status": "success", "response": {"path": caminho}}))

proc cmdSalvarMidia(e: var Estado, payload: string) =
  ## payload: msgId [SEP_CAMPO caminho completo escolhido na janela Salvar como]. Sem caminho (ou só uma
  ## pasta) grava com nome gerado em Downloads/na pasta. Sem cópia local, baixa direto no destino, aos
  ## pedaços e com progresso na mensagem (nada do arquivo fica inteiro na memória).
  let f = campos(payload, 2)
  let msgId = f[0].strip()
  if msgId.len == 0: return
  let pedida = if f.len > 1: f[1].strip() else: ""
  if pedida == MODO_PREVIA_MIDIA:
    cmdVisualizarMidia(e, msgId)
    return

  var destino = pedida
  let semExtensao = destino.len == 0 or dirExists(destino)
  if semExtensao:
    destino = (if destino.len > 0: destino else: pastaDownloads()) / ("WhatsApp_" & nomeBaseMidia(msgId))
  let pasta = parentDir(destino)
  let origem = arquivoLocalDaMidia(msgId)
  try:
    createDir(pasta)
    if origem.len > 0:
      if semExtensao: destino.add splitFile(origem).ext
      copyFile(origem, destino)
    else:
      var chatOut, mime, nomeOrig, erro = ""
      let tmp = destino & ".part"
      if not baixarMidiaPara(e, msgId, tmp, chatOut, mime, nomeOrig, erro, pedidoUsuario = true):
        enviarEvento(EV_ERRO, (if erro.len > 0: erro else: t("Não foi possível baixar esta mídia.",
                                                                 "Couldn't download this media.",
                                                                 "No se pudo descargar este archivo.")))
        return
      if semExtensao: destino.add "." & extensaoParaSalvar(mime, nomeOrig)
      if fileExists(destino): removeFile(destino)
      moveFile(tmp, destino)
  except Exception:
    try:
      if fileExists(destino & ".part"): removeFile(destino & ".part")
    except Exception: discard
    enviarEvento(EV_ERRO, t("Não foi possível salvar o arquivo na pasta ", "Couldn't save the file in the folder ",
                            "No se pudo guardar el archivo en la carpeta ") & nomeDaPasta(pasta) & ".")
    return
  let rotulo = if pasta == pastaDownloads(): t("Downloads", "Downloads", "Descargas") else: nomeDaPasta(pasta)
  enviarEvento(EV_ACAO_OK, t("Salvo na pasta ", "Saved in the folder ", "Guardado en la carpeta ") & rotulo & ": " & extractFilename(destino))

proc meuNome(e: var Estado): string =
  if meuNomeWpp.len == 0:
    let (okMe, dev) = neonizeGetMe()
    if okMe and dev.pushName.len > 0:
      meuNomeWpp = dev.pushName
  if meuNomeWpp.len > 0: meuNomeWpp else: "Eu"   # i18n-ok: name sent inside forwarded content

proc cmdEncaminhar(e: var Estado, payload: string) =
  let f = campos(payload, 3)
  if f.len < 3: return
  if offlineAgora(e): return
  let itens = f[1].split(SEP_REG)
  let eu = meuNome(e)
  var total, ok, falhas = 0
  for it in itens:
    if it.len > 1 and it[0] != 'h': inc total
  # Monta cada item uma vez só (a mesma mensagem vai para todos os destinos).
  let origem = normalizarJid(f[0])
  var msgsOrigem: seq[MsgInfo]
  var carregou = false
  var pacotes: seq[string]
  for it in itens:
    if it.len < 2: continue
    let conteudo = it[1 .. ^1].replace("\x02", eu)
    if it[0] == 'm':
      let mp = carregarMidiaProto(conteudo)
      if mp.achou and mp.proto.len > 0:
        pacotes.add codificarEncaminhada(mp.proto)
      else:
        if not carregou:
          msgsOrigem = carregarCacheChat(origem)
          carregou = true
        var texto = ""
        for m in msgsOrigem:
          if m.id == conteudo:
            texto = m.texto
            break
        if texto.len == 0:
          enviarEvento(EV_ERRO, t("Não foi possível encaminhar: a mensagem não está guardada neste computador.",
                                  "Couldn't forward: the message isn't stored on this computer.",
                                  "No se pudo reenviar: el mensaje no está guardado en este equipo."))
          return
        pacotes.add codificarTextoEncaminhado(texto)
    else:
      pacotes.add codificarMensagemTexto(conteudo)
  for d in f[2].split(','):
    if d.len == 0: continue
    let destNorm = normalizarJid(d)
    let destino = resolverDestinoEnvio(e, destNorm)
    var deuErro = false
    for pacote in pacotes:
      let ret = neonizeSendRawMessage(destino, pacote)
      if ret.erro.len > 0 or ret.id.len == 0:
        escreverLog("ENCAMINHAR (" & d & "): " & ret.erro)
        deuErro = true
        break
      let em = decodificarE2EMessage(pacote)
      if em.kind in ["ptt", "audio", "image", "video", "document", "sticker", "contact"]:
        try: registrarMidiaProtos(@[RegMidiaProto(msgId: ret.id, chatId: destNorm, mime: em.mimetype, proto: pacote)])
        except Exception: discard
      let ts = normalizarTempoSeg(if ret.timestamp > 0: ret.timestamp else: getTime().toUnix())
      discard registrarEnviada(e, destNorm,
        pbMsgParaMsgInfo(e, destNorm, ret.id, "", true, ts, ACK_ENVIADA, "", em), "")
    if deuErro: inc falhas else: inc ok
  if falhas > 0:
    enviarEvento(EV_ERRO, t("Falha ao enviar para ", "Failed to send to ", "Error al enviar a ") & $falhas &
                 t(" de ", " of ", " de ") & $(ok + falhas) & t(" destinatários.", " recipients.", " destinatarios."))
  else:
    enviarEvento(EV_ENVIADO, $total & (if total == 1: t(" mensagem enviada", " message sent", " mensaje enviado")
                                       else: t(" mensagens enviadas", " messages sent", " mensajes enviados")) &
                 t(" para ", " to ", " a ") & $ok &
                 (if ok == 1: t(" destinatário.", " recipient.", " destinatario.")
                  else: t(" destinatários.", " recipients.", " destinatarios.")))
  e.ultimoMsgs = 0

const META_LIDS_CONTATOS_REMOVIDOS = "contatos_lid_removidos"

proc carregarLidsContatosRemovidos(): HashSet[string] =
  result = initHashSet[string]()
  try:
    for linha in metaLer(META_LIDS_CONTATOS_REMOVIDOS).splitLines():
      let lid = normalizarJidContato(linha)
      if lid.endsWith("@lid"): result.incl lid
  except Exception: discard

proc gravarLidsContatosRemovidos(lids: HashSet[string]) =
  var linhas: seq[string]
  for l in lids:
    if l.endsWith("@lid"): linhas.add l
  try: metaGravar(META_LIDS_CONTATOS_REMOVIDOS, linhas.join("\n"))
  except Exception: discard

proc registrarLidsContatosRemovidos(ids: openArray[string]) =
  var lids = carregarLidsContatosRemovidos()
  var mudou = false
  for raw in ids:
    let j = normalizarJidContato(raw)
    if j.endsWith("@lid") and j notin lids:
      lids.incl j
      mudou = true
  if mudou: gravarLidsContatosRemovidos(lids)

proc limparLidsContatosRemovidos(ids: openArray[string]) =
  var lids = carregarLidsContatosRemovidos()
  if lids.len == 0: return
  var mudou = false
  for raw in ids:
    let j = normalizarJidContato(raw)
    if j.endsWith("@lid") and j in lids:
      lids.excl j
      mudou = true
  if mudou: gravarLidsContatosRemovidos(lids)

var nomesVerifConsultados {.threadvar.}: HashSet[string]

proc buscarNomesComerciais(e: var Estado) =
  ## Conversas sem nome salvo: consulta GetUserInfo para obter o nome verificado
  ## de contas comerciais (ex.: "Amazon Brasil"), como o WhatsApp oficial exibe.
  if e.modo != mConectado: return
  var pend: seq[string]
  var vistos = initHashSet[string]()
  var ids: seq[string]
  for k in e.chatsHist.keys: ids.add k
  for k in e.ultimasHist.keys: ids.add k
  block coleta:
    for raw in ids:
      let j = normalizarJid(raw)
      if j.len == 0 or j in vistos or j in nomesVerifConsultados or ehGrupo(j) or
         j.endsWith("@broadcast") or j.endsWith("@newsletter") or ehMeuContato(e, j):
        continue
      vistos.incl j
      if nomeComercialDe(j).len > 0: continue
      let reg = buscarRegistroAgenda(e.contatosAgenda, j, parteUsuario(j), e.lidFone)
      if reg.nomeSalvo.len > 0: continue
      pend.add j
      if pend.len >= 300: break
  var i = 0
  while i < pend.len:
    let lote = pend[i ..< min(i + 50, pend.len)]
    for j in lote: nomesVerifConsultados.incl j
    try:
      for (jid, nome) in neonizeNomesVerificados(lote):
        registrarNomeComercial(jid, nome)
        let jn = normalizarJid(jid)
        if jn.endsWith("@lid") and e.lidFone.hasKey(jn):
          registrarNomeComercial(e.lidFone[jn], nome)
        adicionarMapaNomes(nomesJidsGlobal, jn, nome)
    except Exception: discard
    i += 50

var nomesReemitidos {.threadvar.}: string
  ## conversa + nomes novos que já foram reenviados à tela: a mesma mudança não vai duas vezes (a agenda é
  ## relida a cada PushName/ContactSync e o cache continua com o nome da época da mensagem).

proc reemitirChatComOculto(e: var Estado) =
  ## Contatos ou participantes chegaram depois de a conversa aberta ir para a tela (ela abre com as mensagens
  ## gravadas, antes de conectar): se ela mostrava algum número mascarado, ou se agora se conhece o nome salvo
  ## ou o nome de perfil (novo ou trocado) ou o telefone de quem enviou, vai de novo com os nomes de agora.
  if e.chatId.len == 0: return
  let msgs = carregarCacheChat(e.chatId)
  var memo = initTable[string, string]()
  var mudou = false
  for m in msgs:
    if (not m.euMesmo and ehNumeroOculto(m.remetente)) or (not m.citEu and ehNumeroOculto(m.citAutor)):
      emitirListaMsgsParaGui(e.chatId, msgs)
      return
    if m.euMesmo or m.remJid.len == 0 or memo.hasKey(m.remJid): continue
    memo[m.remJid] = nomeAtualDoJid(m.remJid)
    let agora = lerNome(memo[m.remJid])
    let gravado = lerNome(m.remetente)
    if agora.salvo != gravado.salvo and agora.salvo.len > 0 or
       agora.salvo.len == 0 and (agora.perfil.len > 0 and agora.perfil != gravado.perfil or
                                 agora.fone.len > 0 and gravado.fone.len == 0):
      mudou = true
  if not mudou: return
  var assinatura = e.chatId
  for jid, nome in memo: assinatura.add "\x1c" & jid & "=" & nome
  if assinatura == nomesReemitidos: return
  nomesReemitidos = assinatura
  emitirListaMsgsParaGui(e.chatId, msgs)

const META_COPIA_AGENDA = "agenda_copia_pedida_2"
  ## no banco: some ao desconectar o aparelho (limparTudoLocal). "_2": a marca antiga foi gravada quando a cópia
  ## ainda era descartada pelo whatsmeow (versão igual à da base); vale pedir mais uma vez.

var
  agendaPedidaEm {.threadvar.}: float    ## última vez que a agenda foi pedida ao celular
  agendaPedidas {.threadvar.}: int       ## quantas vezes nesta sessão

proc copiaAgendaJaPedida(): bool =
  try: metaLer(META_COPIA_AGENDA) == "1"
  except Exception: true   # sem banco não há onde marcar: não arrisca pedir em toda conexão

proc pedirAgendaAoCelular(e: Estado, totalContatos, salvos: int) =
  ## A agenda (FullName/FirstName) vem no pacote de AppState "critical_unblock_low", que muitas vezes chega
  ## incompleto (visto: 195 nomes salvos, contra 926 da cópia completa) ou é recusado na verificação
  ## ("mismatching LTHash"). Pede ao celular a cópia completa (recuperação, como o WhatsApp Web); o whatsmeow
  ## a aplica (mesmo na versão igual à da base: whatsmeow-lz) e o evento 56 relê a agenda. Só depois da
  ## sincronização inicial: durante ela a agenda ainda está vazia por natureza, e o pedido disputava com os
  ## pacotes que o celular manda logo após o pareamento (Status, nomes de perfil, histórico recente). Pede:
  ##  - uma vez por pareamento;
  ##  - sem nenhum nome salvo: no máximo a cada 2 min e 5 vezes por sessão.
  if totalContatos == 0 or agendaPedidas >= 5 or e.modo != mConectado or e.syncPrimeira: return
  let agora = epochTime()
  if agendaPedidaEm > 0.0 and agora - agendaPedidaEm < 120.0: return
  if salvos > 0 and copiaAgendaJaPedida(): return
  agendaPedidaEm = agora
  inc agendaPedidas
  let err = neonizePedirRecuperacaoAppState("critical_unblock_low", int64(agora))
  if err.len > 0:
    try: escreverLog("Agenda: falha ao pedir a cópia completa ao celular: " & err)
    except Exception: discard
    return
  try: escreverLog("Agenda com " & $salvos & " nomes salvos: cópia completa pedida ao celular.")
  except Exception: discard
  try: metaGravar(META_COPIA_AGENDA, "1")
  except Exception: discard

proc esquecerNomesDaConta() =
  ## Desconectar o aparelho: sai da memória tudo o que se sabia de nomes e números da conta (o banco é apagado
  ## à parte). Sem isso, o novo pareamento herdava caches antigos (nomes comerciais, mascarados, perfis
  ## gravados) e o limite de pedidos da agenda já gasto.
  nomesJidsGlobal.clear()
  contatosAgendaGlobal.clear()
  meuNomeWpp = ""
  lidFoneGlobal.clear()
  lidDoFoneGlobal.clear()
  lidFoneIndexados = 0
  lidFalhou.clear()
  ocultoDoLid.clear()
  lidsDoOculto.clear()
  lidsNoGrupo.clear()
  ocultoNoGrupo.clear()
  nomesCelularGlobal.clear()
  nomesComerciais.clear()
  nomesComerciaisLidos = false
  perfisGravados.clear()
  perfisGravadosLidos = false
  nomesVerifConsultados.clear()
  nomesReemitidos = ""
  agendaPedidas = 0
  agendaPedidaEm = 0.0

proc atualizarAgendaContatos(e: var Estado, forcar: bool = false) {.gcsafe.} =
  ## Sincroniza contatos via Neonize GetAllContacts() + inline/pushnames de HistorySyncEv,
  ## garantindo prioridade de nome salvo na agenda > perfil > número.
  if e.modo != mConectado: return
  let agora = epochTime()
  if not forcar and e.agendaAtualizadaEm > 0.0 and agora - e.agendaAtualizadaEm < 300.0:
    return
  e.agendaRecarregarEm = 0.0   # esta releitura já cobre a que estava marcada
  e.perfisTelaEm = 0.0         # e também leva os perfis novos para a tela
  let ignorarLids = carregarLidsContatosRemovidos()
  var novos = initTable[string, RegistroContato]()
  var foneToLid = initTable[string, string]()
  for lidKey, pnVal in e.lidFone:
    let pNorm = normalizarJid(pnVal)
    if pNorm.len > 0 and lidKey.endsWith("@lid"):
      foneToLid[pNorm] = lidKey

  let ret = neonizeGetAllContacts()
  var novosOcultos: Table[string, string]
  var novosLidsDoOculto: Table[string, seq[string]]
  for c in ret.contacts:
    if c.jid.user.len == 0: continue
    let sv = c.jid.server.toLowerAscii()
    if sv in ["g.us", "broadcast", "newsletter"]: continue
    let rawJid = if sv.len > 0: c.jid.user & "@" & sv else: c.jid.user & "@c.us"
    let jidNorm = normalizarJid(rawJid)
    if jidNorm.len == 0 or ehGrupo(jidNorm) or jidNorm == "status@broadcast" or
       jidNorm.endsWith("@newsletter") or jidNorm in ignorarLids:
      continue
    var jidReg = jidNorm
    var altLid = ""
    var num = ""
    if jidNorm.endsWith("@lid"):
      altLid = jidNorm
      let red = c.info.redactedPhone.strip(chars = Whitespace + {'~'})
      if ehNumeroOculto(red):
        novosOcultos[jidNorm] = red
        novosLidsDoOculto.mgetOrPut(red, @[]).add jidNorm
      let pn = foneDoLid(e, jidNorm)   # mapa do projeto ou base local do whatsmeow (lid_map)
      if pn.len > 0:
        e.lidFone[jidNorm] = pn
        jidReg = pn
        num = extrairNumeroJid(jidReg)
    else:
      num = extrairNumeroJid(jidNorm)
      if foneToLid.hasKey(jidNorm): altLid = foneToLid[jidNorm]
    let candSalvo = primeiroNaoNumerico([c.info.fullName, c.info.firstName])
    let candPerfil = primeiroPerfil([c.info.businessName, c.info.pushName])
    let reg = RegistroContato(
      nomeSalvo: candSalvo,
      nomePerfil: candPerfil,
      numero: num
    )
    registrarContatoAgenda(novos, jidReg, altLid, reg)

  for k, ic in e.histContatos:
    let pn = normalizarJid(ic.pnJid)
    let lid = normalizarJid(ic.lidJid)
    let jidNorm = if pn.len > 0: pn else: lid
    if jidNorm.len == 0 or ehGrupo(jidNorm) or jidNorm in ignorarLids: continue
    let candSalvo = primeiroNaoNumerico([ic.fullName, ic.firstName])
    let reg = RegistroContato(
      nomeSalvo: candSalvo,
      numero: (if not jidNorm.endsWith("@lid"): extrairNumeroJid(jidNorm) else: "")
    )
    registrarContatoAgenda(novos, jidNorm, lid, reg)

  var salvos = 0
  for reg in novos.values:
    if reg.nomeSalvo.len > 0: inc salvos
  pedirAgendaAoCelular(e, ret.contacts.len, salvos)
  if novos.len > 0:
    e.agendaAtualizadaEm = agora
  e.contatosAgenda = novos
  contatosAgendaGlobal = novos
  if ret.contacts.len > 0:
    ocultoDoLid = novosOcultos
    lidsDoOculto = novosLidsDoOculto
  for k, v in e.lidFone:
    lidFoneGlobal[k] = v
  if ret.contacts.len > 0 or e.histContatos.len > 0: reemitirChatComOculto(e)
  var regsContatos: seq[string]
  var vistosChave, vistosNomesSalvos = initHashSet[string]()
  var ordens = newSeq[string]()
  for k in novos.keys:
    if k.endsWith("@c.us"): ordens.add k
  for k in novos.keys:
    if k.endsWith("@lid"): ordens.add k
  for k in ordens:
    let reg = novos[k]
    let melhor = escolherMelhorNome(reg.nomeSalvo, reg.nomePerfil, reg.numero, "")
    if melhor.len == 0 or (pareceTelefone(melhor) and not ehNomePerfil(melhor)): continue   # só o número
    adicionarMapaNomes(nomesJidsGlobal, k, melhor)
    var jidCanon = k
    if k.endsWith("@lid"):
      if e.lidFone.hasKey(k): jidCanon = e.lidFone[k]
      elif reg.numero.len >= 8: jidCanon = reg.numero & "@c.us"
    elif reg.numero.len >= 8:
      jidCanon = reg.numero & "@c.us"
    if ehGrupo(jidCanon) or jidCanon == "status@broadcast" or ehMeuContato(e, jidCanon): continue
    let chave = chaveCanonicaContato(jidCanon)
    if chave.len == 0 or chave in vistosChave: continue
    let tipo = if reg.nomeSalvo.len > 0 and not pareceTelefone(reg.nomeSalvo): "s" else: "p"
    let nmEnviar = if tipo == "s": reg.nomeSalvo else: melhor
    let nmNorm = normalizarTextoBusca(nmEnviar)
    if tipo == "s" and nmNorm in vistosNomesSalvos: continue
    vistosChave.incl chave
    if tipo == "s": vistosNomesSalvos.incl nmNorm
    regsContatos.add(limpar(jidCanon) & SEP_CAMPO & limpar(nmEnviar) & SEP_CAMPO & tipo)
  if regsContatos.len > 0:
    enviarEvento(EV_CONTATOS_SALVOS, regsContatos.join($SEP_REG))
  try: buscarNomesComerciais(e)
  except Exception: discard
  atualizarNomesParticipantes(e, initHashSet[string]())
  e.perfisNovos.clear()
  if e.modo == mConectado:
    # A conversa aberta (ex.: grupo) foi para a tela antes de os nomes chegarem (PUSH_NAME, agenda):
    # vai de novo com os nomes de agora. Só reenvia quando algum remetente mudou.
    reemitirChatComOculto(e)
    atualizarChats(e)
    statusSinalizar()   # nomes novos também na lista de Status, sem esperar a revisão periódica
  else:
    reenviarListaChats(e)

proc emitirResultadoContato(ok: bool, acao, jid, nome, msg: string) =
  enviarEvento(EV_CONTATO_RESULTADO,
    (if ok: "1" else: "0") & SEP_CAMPO & limpar(acao) & SEP_CAMPO & limpar(jid) &
    SEP_CAMPO & limpar(nome) & SEP_CAMPO & limpar(msg))

proc lidDoNumero(e: var Estado, jid: string): string =
  for lid, pn in e.lidFone:
    if normalizarJid(pn) == jid: return lid
  ""

proc esquecerContatoLocal(e: var Estado, jid: string) =
  ## Tira o nome salvo da base local (número e @lid) e do que veio no histórico.
  let lid = if jid.endsWith("@lid"): jid else: lidDoNumero(e, jid)
  let pn = if jid.endsWith("@lid"): normalizarJid(e.lidFone.getOrDefault(jid, "")) else: jid
  for j in [pn, lid]:
    if j.len == 0: continue
    let err = neonizePutContactName(j, "", "")
    if err.len > 0: escreverLog("CONTATO_REMOVER local (" & j & "): " & err)
  var apagar: seq[string]
  for k, ic in e.histContatos:
    let a = normalizarJid(ic.pnJid)
    let b = normalizarJid(ic.lidJid)
    if (a.len > 0 and a in [pn, lid]) or (b.len > 0 and b in [pn, lid]): apagar.add k
  for k in apagar: e.histContatos.del(k)
  if lid.len > 0: registrarLidsContatosRemovidos([lid])
  # O nome salvo também veio na própria conversa (HistorySync: displayName/name) e no mapa de nomes:
  # sem limpar, a lista de conversas continuava com o nome antigo até reiniciar.
  var chavesConv: seq[string]
  for k in e.chatsHist.keys:
    let kn = normalizarJid(k)
    if kn == pn or (lid.len > 0 and kn == lid): chavesConv.add k
  for k in chavesConv:
    e.chatsHist[k].displayName = ""
    e.chatsHist[k].name = ""
  for j in [pn, lid]:
    if j.len == 0: continue
    nomesJidsGlobal.del(j)
    nomesJidsGlobal.del(parteUsuario(j))

proc removerContatoNoServidor(e: var Estado, jid: string): string =
  ## Exclui da agenda do WhatsApp (some também do celular). O mesmo contato pode estar gravado pelo número, pelo
  ## número com/sem o 9º dígito ou pelo @lid. "" = excluído; senão o erro.
  let pn = if jid.endsWith("@lid"): normalizarJid(e.lidFone.getOrDefault(jid, "")) else: jid
  var formas = @[jid, pn, (if jid.endsWith("@lid"): "" else: lidDoNumero(e, jid))]
  let alt = chaveBrAlternativa(digitosTelefone(pn))
  if alt.len > 0: formas.add alt & "@c.us"
  neonizeRemoverContato(formas)

proc cmdSalvarContato(e: var Estado, payload: string) {.gcsafe.} =
  ## idAnterior SEP_CAMPO numeroOuJid SEP_CAMPO nome SEP_CAMPO sobrenome SEP_CAMPO modo(a/e)
  ## Vai para a agenda do celular (app state "contact") e para a base local na hora.
  let f = campos(payload, 5)
  if f.len < 5: return
  let idAnterior = normalizarJid(f[0].strip())
  let contatoAlvo = normalizarJid(f[1].strip())
  let nome = f[2].strip()
  let sobrenome = f[3].strip()
  let modo = if f[4].strip() == "e": "e" else: "a"
  let completo = if sobrenome.len > 0: nome & " " & sobrenome else: nome
  if e.modo != mConectado:
    emitirResultadoContato(false, modo, contatoAlvo, completo,
      t("Sem conexão com o WhatsApp. Conecte-se para sincronizar o contato.",
        "No connection to WhatsApp. Connect to sync the contact.",
        "Sin conexión con WhatsApp. Conéctate para sincronizar el contacto."))
    return
  {.cast(gcsafe).}:
    let lid = if contatoAlvo.endsWith("@lid"): "" else: lidDoNumero(e, contatoAlvo)
    let err = neonizeSendAppState(codificarPatchContato(contatoAlvo, completo, nome,
                                    (if lid.len > 0: jidParaWhatsAppString(lid) else: ""),
                                    int64(epochTime() * 1000.0)))
    if err.len > 0:
      escreverLog((if modo == "e": "CONTATO_EDITAR (" else: "CONTATO_ADICIONAR (") & contatoAlvo & "): " & err)
      emitirResultadoContato(false, modo, contatoAlvo, completo,
        if modo == "e": t("Não foi possível editar o contato.", "Couldn't edit the contact.", "No se pudo editar el contacto.")
        else: t("Não foi possível adicionar o contato.", "Couldn't add the contact.", "No se pudo añadir el contacto."))
      return
    for j in [contatoAlvo, lid]:
      if j.len > 0:
        let errLocal = neonizePutContactName(j, completo, nome)
        if errLocal.len > 0: escreverLog("CONTATO local (" & j & "): " & errLocal)
    # Editou e trocou o número: o número antigo deixa de ser este contato aqui.
    if modo == "e" and idAnterior.len > 0 and idAnterior != contatoAlvo and idAnterior != lid:
      let errAnt = removerContatoNoServidor(e, idAnterior)
      if errAnt.len > 0: escreverLog("CONTATO_EDITAR: o número antigo não saiu da agenda: " & errAnt)
      esquecerContatoLocal(e, idAnterior)
    limparLidsContatosRemovidos([idAnterior, contatoAlvo, lid])
    e.ultimoChats = 0
    atualizarAgendaContatos(e, forcar = true)
    emitirResultadoContato(true, modo, contatoAlvo, completo, "")

proc cmdRemoverContato(e: var Estado, payload: string) {.gcsafe.} =
  ## Exclui no servidor do WhatsApp (e, com isso, no celular) e só então esquece aqui. Se o servidor não
  ## aceitar, a tela recebe o nome de volta para repor o contato na lista.
  let jid = normalizarJid(payload.strip())
  if jid.len == 0: return
  {.cast(gcsafe).}:
    let nome = buscarRegistroAgenda(e.contatosAgenda, jid, parteUsuario(jid), e.lidFone).nomeSalvo
    if e.modo != mConectado:
      emitirResultadoContato(false, "r", jid, nome,
        t("Sem conexão com o WhatsApp. O contato não foi removido.", "No connection to WhatsApp. The contact wasn't removed.", "Sin conexión con WhatsApp. El contacto no se quitó."))
      return
    let err = removerContatoNoServidor(e, jid)
    if err.len > 0:
      escreverLog("CONTATO_REMOVER: o servidor não excluiu: " & err)
      emitirResultadoContato(false, "r", jid, nome,
        t("Não foi possível remover o contato no WhatsApp. Tente de novo.", "Couldn't remove the contact on WhatsApp. Try again.", "No se pudo quitar el contacto en WhatsApp. Inténtalo de nuevo."))
      return
    escreverLog("CONTATO_REMOVER: excluído no servidor.")
    esquecerContatoLocal(e, jid)
    e.ultimoChats = 0
    atualizarAgendaContatos(e, forcar = true)
    emitirResultadoContato(true, "r", jid, "", "")

proc limparTextoLongo(s: string): string =
  ## Como limpar(), mas mantém as quebras de linha (descrição do grupo).
  result = s.replace("\r\n", "\n")
  for c in [SEP_REG, SEP_CAMPO, SEP_GRUPO, '\r']:
    result = result.replace(c, ' ')

proc metaDoGrupo(e: var Estado, groupId: string): string =
  ## 4ª parte do EV_PARTICIPANTES_GRUPO: conhecido(1/0), descrição, id da descrição, só admins editam (1/0),
  ## só admins enviam (1/0), temporárias (segundos), descrição conhecida (1/0). Sem o grupo no cache: "0".
  if not e.gruposMeta.hasKey(groupId): return "0"
  let g = e.gruposMeta[groupId]
  "1" & SEP_CAMPO & limparTextoLongo(g.topic) & SEP_CAMPO & limpar(g.topicId) & SEP_CAMPO &
    (if g.isLocked: "1" else: "0") & SEP_CAMPO & (if g.isAnnounce: "1" else: "0") & SEP_CAMPO &
    $g.ephemeralTimer & SEP_CAMPO & (if g.temTopico: "1" else: "0")

proc renovarParticipante(e: var Estado, p: var ParticipanteGrupo): bool {.gcsafe.}

proc emitirParticipantesGrupo(e: var Estado, groupId: string) =
  ## EV_PARTICIPANTES_GRUPO: groupId SEP_GRUPO souAdmin SEP_GRUPO regs SEP_GRUPO meta (metaDoGrupo).
  ## Vai sempre com os nomes de agora: o grupo pode ter sido lido antes de a agenda e os perfis chegarem.
  if e.grupoParticipantes.hasKey(groupId):
    for p in e.grupoParticipantes[groupId].mitems: discard renovarParticipante(e, p)
  var regs: seq[string]
  for p in e.grupoParticipantes.getOrDefault(groupId, @[]):
    regs.add(
      limpar(p.jid) & SEP_CAMPO &
      limpar(p.numero) & SEP_CAMPO &
      limpar(p.nome) & SEP_CAMPO &
      limpar(p.pushname) & SEP_CAMPO &
      limpar(p.nomeExibicao) & SEP_CAMPO &
      (if p.ehAdmin: "1" else: "0")
    )
  enviarEvento(EV_PARTICIPANTES_GRUPO,
    groupId & SEP_GRUPO & (if e.grupoSouAdmin.getOrDefault(groupId, false): "1" else: "0") & SEP_GRUPO &
    regs.join($SEP_REG) & SEP_GRUPO & metaDoGrupo(e, groupId))

proc exibicaoParticipante(salvo, push, num, oculto: string, soLid: bool): string =
  ## Nome do participante na lista do grupo: salvo > "telefone ~perfil" > "~perfil" > mascarado > número.
  ## Telefone só quando é telefone mesmo (participante só com @lid não tem número conhecido).
  let foneFmt = if soLid or num.len < 8: "" else: formatarFone(num)
  primeiroNaoVazio(salvo,
                   (if foneFmt.len > 0: comPerfil(foneFmt, push) else: ""),
                   (if push.len > 0: comPerfil("", push) else: ""),
                   (if oculto.len > 0: numeroOcultoLegivel(oculto)
                    elif soLid: NOME_LID_DESCONHECIDO else: num))

proc renovarParticipante(e: var Estado, p: var ParticipanteGrupo): bool {.gcsafe.} =
  ## Participante já guardado com o que se sabe agora: nome salvo, perfil e o telefone de quem só tinha @lid.
  ## Nunca perde o perfil já conhecido (pode ter vindo só com o grupo). true se algo mudou.
  var jid = p.jid
  var numero = p.numero
  if jid.endsWith("@lid"):
    let fone = foneDoLid(e, jid)
    if fone.len > 0 and not fone.endsWith("@lid"):
      jid = fone
      numero = parteUsuario(fone)
  var nome = p.nome
  if e.contatosAgenda.len > 0: nome = buscarRegistroAgenda(e.contatosAgenda, jid, numero, e.lidFone).nomeSalvo
  let push = primeiroNaoVazio(perfilDe(e, jidsDaPessoa(jid)), p.pushname)
  if jid == p.jid and numero == p.numero and nome == p.nome and push == p.pushname: return false
  p.jid = jid
  p.numero = numero
  p.nome = nome
  p.pushname = push
  p.nomeExibicao = exibicaoParticipante(nome, push, numero, "", jid.endsWith("@lid"))
  registrarParticipanteNoMapa(nomesJidsGlobal, p)
  true

proc atualizarNomesParticipantes(e: var Estado, apenas: HashSet[string]) {.gcsafe.} =
  ## A agenda foi relida (PushName, contatos ou nome comercial que chegaram depois): os participantes já
  ## guardados ganham o que se sabe agora. Sem isso, ficavam só com o número até o grupo ser consultado de novo.
  ## No grupo aberto, todos (perfil trocado, contato salvo, telefone descoberto), e a tela recebe a lista nova. Nos
  ## outros, só quem está sem nome: o resto se renova ao ir para a tela (emitirParticipantesGrupo).
  ## `apenas`: só estas pessoas (perfil novo); vazio = todas.
  for gId, parts in e.grupoParticipantes.mpairs:
    var mudou = false
    for p in parts.mitems:
      if gId != e.chatId and (p.nome.len > 0 or p.pushname.len > 0): continue
      if apenas.len > 0 and normalizarJid(p.jid) notin apenas: continue
      if renovarParticipante(e, p): mudou = true
    if mudou and gId == e.chatId:
      emitirParticipantesGrupo(e, gId)

proc atualizarPerfisNaTela(e: var Estado) {.gcsafe.} =
  ## Chegaram nomes de perfil que o app ainda não conhecia (mensagens do histórico ou ao vivo): os participantes
  ## sem nome e a conversa aberta passam a mostrá-los já, sem esperar a próxima releitura da agenda.
  e.perfisTelaEm = 0.0
  var pessoas = initHashSet[string]()
  for j in e.perfisNovos:
    for outro in jidsDaPessoa(j): pessoas.incl outro   # no grupo, a pessoa pode estar pelo telefone ou pelo @lid
  e.perfisNovos.clear()
  if e.modo != mConectado or pessoas.len == 0: return
  atualizarNomesParticipantes(e, pessoas)
  reemitirChatComOculto(e)
  statusSinalizar()   # a lista de Status refaz os nomes (só vai à tela se algum mudou)

proc registrarGrupoNeonize(e: var Estado, g: PbGroupInfo, agora: float) {.gcsafe.} =
  ## Um grupo vindo do Neonize (GetJoinedGroups ou GetGroupInfo): metadados, participantes, admins e vínculos.
  let gId = normalizarJid(jidParaString(g.jid))
  if gId.len == 0 or not ehGrupo(gId): return
  e.gruposMeta[gId] = g
  let parentId = normalizarJid(jidParaString(g.linkedParentJid))
  var parts: seq[ParticipanteGrupo]
  var souAdmin = false
  var ocultos: Table[string, string]
  var lidsGrupo: HashSet[string]
  for gp in g.participants:
    let jStr = normalizarJid(jidParaString(gp.jid))
    let lStr = normalizarJid(jidParaString(gp.lid))
    var pnStr = normalizarJid(jidParaString(gp.phoneNumber))
    if lStr.endsWith("@lid") and (pnStr.len == 0 or pnStr.endsWith("@lid")) and
       (jStr.len == 0 or jStr.endsWith("@lid")):
      pnStr = foneDoLid(e, lStr)   # grupo sem o telefone do participante: base local do whatsmeow
    if lStr.endsWith("@lid") and pnStr.len > 0 and not pnStr.endsWith("@lid"):
      e.lidFone[lStr] = pnStr
      lidFoneGlobal[lStr] = pnStr
    elif lStr.endsWith("@lid") and jStr.len > 0 and not jStr.endsWith("@lid"):
      e.lidFone[lStr] = jStr
      lidFoneGlobal[lStr] = jStr
    let jidPref = if pnStr.len > 0 and not pnStr.endsWith("@lid"): pnStr
                  elif jStr.len > 0 and not jStr.endsWith("@lid"): jStr
                  elif lStr.len > 0: lStr
                  else: jStr
    if jidPref.len == 0: continue
    if (ehMeuContato(e, jidPref) or (jStr.len > 0 and ehMeuContato(e, jStr)) or
        (lStr.len > 0 and ehMeuContato(e, lStr)) or (pnStr.len > 0 and ehMeuContato(e, pnStr))) and
       (gp.isAdmin or gp.isSuperAdmin):
      souAdmin = true
    let num = if not jidPref.endsWith("@lid"): parteUsuario(jidPref)
              elif pnStr.len > 0: parteUsuario(pnStr)
              else: parteUsuario(jidPref)
    let reg = buscarRegistroAgenda(e.contatosAgenda, jidPref, num, e.lidFone)
    # Quem esconde o telefone vem com DisplayName = número mascarado ("+55∙∙∙∙∙∙∙∙92"): isso não é nome.
    # Como no WhatsApp: salvo > telefone real > nome público > mascarado (só quando não há mais nada).
    # Grupo em modo @lid traz o lid em `jid` (e `lid` vazio); outros trazem o telefone. Guarda tudo o que
    # identifica o participante, para achar quem é o dono de um número mascarado neste grupo.
    for x in [jStr, lStr, pnStr]:
      if x.len > 0: lidsGrupo.incl x
    let disp = gp.displayName.strip()
    let oculto = if ehNumeroOculto(disp): disp.strip(chars = Whitespace + {'~'}) else: ""
    # Perfil: o DisplayName do grupo; senão o conhecido por qualquer jid da pessoa (grupo em modo @lid traz
    # o lid em `jid` e o PushName costuma estar guardado só nele).
    var candsPerfil = jidsDaPessoa(jidPref)
    for x in [jStr, lStr]:
      if x.len > 0 and x notin candsPerfil: candsPerfil.add x
    var push = if oculto.len == 0: perfilDoNome(disp) else: ""
    if push.len == 0: push = perfilDe(e, candsPerfil)
    let foneFmt = if jidPref.endsWith("@lid") or num.len < 8: "" else: formatarFone(num)
    let exib = exibicaoParticipante(reg.nomeSalvo, push, num, oculto, jidPref.endsWith("@lid"))
    if oculto.len > 0:
      ocultos[oculto] = (if ocultos.hasKey(oculto): "" else: exib)   # dois iguais no grupo: não adivinha
    let pObj = ParticipanteGrupo(
      jid: jidPref,
      numero: num,
      nome: reg.nomeSalvo,
      pushname: push,
      nomeExibicao: exib,
      ehAdmin: gp.isAdmin or gp.isSuperAdmin
    )
    parts.add pObj
    registrarParticipanteNoMapa(nomesJidsGlobal, pObj)
    if lStr.len > 0 and exib.len > 0 and not pareceNumero(exib):
      adicionarMapaNomes(nomesJidsGlobal, lStr, exib)
    elif lStr.len > 0 and foneFmt.len > 0 and not nomesJidsGlobal.hasKey(lStr):
      # Menção "@<lid>" de quem não está salvo: mostra o telefone formatado, não os dígitos do @lid.
      adicionarMapaNomes(nomesJidsGlobal, lStr, foneFmt)
  e.grupoParticipantes[gId] = parts
  ocultoNoGrupo[gId] = ocultos
  lidsNoGrupo[gId] = lidsGrupo
  e.grupoSouAdmin[gId] = souAdmin
  e.grupoPartConsulta[gId] = agora
  if g.isParent:
    var cur = e.chatsHist.getOrDefault(gId, PbConversation(id: gId))
    if g.name.len > 0: cur.name = g.name
    cur.isParentGroup = true
    e.chatsHist[gId] = cur
  else:
    var cur = e.chatsHist.getOrDefault(gId, PbConversation(id: gId))
    if cur.name.len == 0 and g.name.len > 0: cur.name = g.name
    if cur.displayName.len == 0 and g.name.len > 0: cur.displayName = g.name
    cur.isDefaultSubgroup = cur.isDefaultSubgroup or g.isDefaultSubGroup
    cur.locked = cur.locked or g.isLocked
    if parentId.len > 0 and cur.parentGroupId.len == 0:
      cur.parentGroupId = parentId
    e.chatsHist[gId] = cur

proc atualizarGruposNeonize(e: var Estado, forcar: bool = false) {.gcsafe.} =
  ## Sincroniza grupos e comunidades via Neonize GetJoinedGroups() (nomes, participantes, admins e vínculos).
  if e.modo != mConectado: return
  let agora = epochTime()
  if not forcar and e.gruposAtualizadosEm > 0.0 and agora - e.gruposAtualizadosEm < 45.0:
    return
  e.gruposAtualizadosEm = agora
  let res = neonizeGetJoinedGroups()
  if res.erro.len > 0 or res.groups.len == 0: return
  for g in res.groups: registrarGrupoNeonize(e, g, agora)
  reemitirChatComOculto(e)
  let gasto = epochTime() - agora
  if gasto >= 1.0:
    try: escreverLog("ABERTURA: " & $res.groups.len & " grupos lidos em " & formatFloat(gasto, ffDecimal, 1) & " s.")
    except Exception: discard

proc recarregarGrupo(e: var Estado, groupId: string) {.gcsafe.} =
  ## Relê só este grupo (GetGroupInfo, leve) e manda à tela. Sem a função na DLL (ou com erro), relê todos.
  if e.modo != mConectado: return
  let r = neonizeGetGroupInfo(groupId)
  if r.erro.len == 0 and r.info.jid.user.len > 0:
    registrarGrupoNeonize(e, r.info, epochTime())
    reemitirChatComOculto(e)
  else:
    if r.erro.len > 0: escreverLog("GRUPO (" & groupId & "): GetGroupInfo: " & r.erro)
    atualizarGruposNeonize(e, forcar = true)
  if e.grupoParticipantes.hasKey(groupId): emitirParticipantesGrupo(e, groupId)

proc cmdParticipantesGrupo(e: var Estado, payload: string) {.gcsafe.} =
  let groupId = payload.strip()
  if groupId.len == 0 or not ehGrupo(groupId): return
  garantirMeusIdsWpp(e)
  atualizarAgendaContatos(e)
  if e.grupoParticipantes.hasKey(groupId):
    emitirParticipantesGrupo(e, groupId)
    if epochTime() - e.grupoPartConsulta.getOrDefault(groupId, 0.0) < 30.0:
      return
  if e.modo != mConectado: return
  recarregarGrupo(e, groupId)

proc nomeRealDeLidGravado(e: var Estado, nome: string, memo: var Table[string, string]): string =
  ## Nome gravado que é só número: se esses dígitos forem de um @lid (não telefone), devolve o nome salvo
  ## ou o telefone real formatado; senão "" (fica como está).
  if nome.len == 0 or not pareceNumero(nome): return ""
  var dig = ""
  for c in nome:
    if c in Digits: dig.add c
  if dig.len < 8: return ""
  if memo.hasKey(dig): return memo[dig]
  let lid = dig & "@lid"
  result = if foneDoLid(e, lid).len > 0: resolverNomeContatoMsg(e, lid, "") else: ""
  if result == NOME_LID_DESCONHECIDO: result = ""
  memo[dig] = result

proc repararNomesLidGravados(e: var Estado, chatId: string, msgs: var seq[MsgInfo]) =
  ## Respostas e remetentes de grupo gravados antes desta versão guardaram os dígitos do @lid como nome.
  ## Corrige ao abrir a conversa e regrava só as mensagens alteradas.
  if not ehGrupo(chatId): return
  var memo = initTable[string, string]()
  var alteradas: seq[MsgInfo]
  for m in msgs.mitems:
    var mudou = false
    if not m.euMesmo:
      let r = nomeRealDeLidGravado(e, m.remetente, memo)
      if r.len > 0 and r != m.remetente: m.remetente = r; mudou = true
    if not m.citEu and m.citTipo.len > 0:
      let c = nomeRealDeLidGravado(e, m.citAutor, memo)
      if c.len > 0 and c != m.citAutor: m.citAutor = c; mudou = true
    if mudou: alteradas.add m
  if alteradas.len > 0:
    try: gravarMsgsAlteradas(chatId, alteradas)
    except CatchableError: discard
    if chatId == chatEmMemoria: esquecerMemoriaChat()

proc emitirFonesDosLidsMencionados(e: var Estado, msgs: seq[MsgInfo]) =
  ## Mensagens já gravadas sem o nome dos mencionados: a tela recebe o telefone de cada @lid citado
  ## (base local do whatsmeow, sem rede) e mostra o nome salvo ou o número formatado.
  var pares: seq[string]
  var vistos: HashSet[string]
  for m in msgs:
    for mj in m.mencionados:
      let lid = normalizarJid(mj)
      if not lid.endsWith("@lid") or lid in vistos: continue
      vistos.incl lid
      let fone = resolverFoneDeLid(e, lid)
      if fone.len > 0: pares.add lid & SEP_CAMPO & normalizarJid(fone)
  if pares.len > 0: enviarEvento(EV_LID_FONES, pares.join($SEP_REG))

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
    let tc = textoDoCache(idsDaPessoaPres(e, e.chatId), epochTime())
    if tc.len > 0: enviarEvento(EV_PRESENCA, e.chatId & SEP_CAMPO & tc)

  migrarAliasesLid(e, e.chatId)

  var emCache = carregarMsgsRecentes(e.chatId, 300)
  repararNomesLidGravados(e, e.chatId, emCache)
  if emCache.len > 0:
    e.primeiroIdMsgs = emCache[0].id
  emitirListaMsgsParaGui(e.chatId, emCache)
  emitirFonesDosLidsMencionados(e, emCache)

  if ehGrupo(e.chatId):
    # Membros (cabeçalho, menções, Dados do grupo): o que já está em memória vai na hora; relê do servidor só
    # se a consulta tiver mais de 30 s (cmdParticipantesGrupo).
    cmdParticipantesGrupo(e, e.chatId)

  if e.modo != mConectado: return

  garantirMeusIdsWpp(e)
  if not e.chatGrupo:
    if ehMeuContato(e, e.chatId):
      registrarMeuId(e, e.chatId)
      emitirMeusIdsSeMudou(e)
  let chatNorm = normalizarJid(e.chatId)
  let tinhaNaoLidas = e.naoLidas.getOrDefault(e.chatId, 0) > 0 or
                      (e.chatsHist.hasKey(chatNorm) and e.chatsHist[chatNorm].unreadCount > 0'u32)
  if tinhaNaoLidas:
    var idsLidos: seq[string]
    var i = emCache.high
    let limite = max(0, emCache.len - 25)
    while i >= limite and idsLidos.len < 10:
      if not emCache[i].euMesmo and emCache[i].id.len > 0:
        idsLidos.add emCache[i].id
      dec i
    if idsLidos.len > 0:
      enviarReciboLeituraChat(e, e.chatId, idsLidos, played = false)
  e.naoLidas[e.chatId] = 0
  if e.chatsHist.hasKey(chatNorm) and (e.chatsHist[chatNorm].unreadCount > 0'u32 or e.chatsHist[chatNorm].markedAsUnread):
    var c = e.chatsHist[chatNorm]
    c.unreadCount = 0'u32
    c.markedAsUnread = false
    e.chatsHist[chatNorm] = c
    atualizarChats(e)
