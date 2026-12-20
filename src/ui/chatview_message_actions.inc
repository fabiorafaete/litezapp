## Part of chatview.nim (`include`: same module, same variables and same order).
## What can be done with messages: select, reply, edit, react, forward, delete, and the menu. Pinned and starred
## messages and the polls that arrive too.

proc aoComunidade*(payload: string) =
  ## Resposta do CMD_COMUNIDADE (chega pelo EV_FIXADAS com o prefixo "COM").
  let p = payload.split(SEP_GRUPO)
  if p.len < 4: return
  comCache[p[1]] = payload                                   # também para a tela Comunidade, se aberta
  versaoComunidade[p[1]] = versaoComunidade.getOrDefault(p[1], 0) + 1
  if p[1] != chatAbertoId or not chatSoAdmin: return
  carregarComunidade(payload, chatAbertoId)
  atualizarComunidadeUI()
  if comAdmin == "0": avisarSomenteLeitura()

proc aoFixadas*(payload: string) =
  ## EV_FIXADAS: lista real de fixadas da conversa (confirma ou corrige o estado otimista).
  if payload.startsWith("COM" & SEP_GRUPO):
    aoComunidade(payload)
    return
  var chat = ""
  let lista = lerFixadas(payload, chat)
  if chat.len == 0 or chat != chatAbertoId: return
  inc fixadasEventos
  var antes, depois, mudou: seq[string]   # chaves (chaveMsg): o mesmo id pode vir com ou sem _out/_in
  var novas: seq[MsgFixada]
  for f in fixadasChat: antes.add chaveMsg(f.id)
  for f in lista:
    let k = chaveMsg(f.id)
    depois.add k
    if k notin antes:
      novas.add f
      mudou.add k
  fixadasChat = lista
  atualizarFixadasUI()
  for k in antes:
    if k notin depois: mudou.add k
  if mudou.len > 0: redesenharMsgsPorId(mudou)
  # Fixada por outro aparelho (o celular) com a conversa aberta: avisa. Fixar aqui já entra na lista antes do evento.
  if fixadasEventos > 2 and novas.len > 0:
    falar(if novas.len == 1: t("Mensagem fixada. ", "Pinned message. ", "Mensaje fijado. ") & linhaFixada(novas[0])
          else: $novas.len & t(" mensagens fixadas.", " pinned messages.", " mensajes fijados."))

proc aoFavoritas*(payload: string) =
  ## EV_FAVORITAS: ids que falharam; desfaz o estado otimista e atualiza as linhas.
  aplicarResultadoFavoritar(payload)
  let f = payload.split(SEP_CAMPO, 1)
  if f.len == 2: redesenharMsgsPorId(f[1].split(','))

proc alvosMsgs(): seq[MsgUi] =
  if selIds.len > 0:
    for m in todasMsgs:
      if marcada(m.id): result.add m
  else:
    let i = indiceMsgSelecionada()
    if i >= 0 and i < msgsAtuais.len and msgsAtuais[i].chave.len == 0: result.add msgsAtuais[i]

proc alternarModoSel() =
  if chatAbertoId.len == 0: return
  if modoSel:
    limparSel()
    redesenharMarcas()
    falar(t("Seleção cancelada.", "Selection canceled.", "Selección cancelada."))
  else:
    modoSel = true
    falar(t("Modo de seleção ativado. Pressione Espaço nas mensagens para selecionar.", "Selection mode on. Press Space on messages to select them.", "Modo de selección activado. Pulsa Espacio en los mensajes para seleccionar."))

proc marcarMsgFocada() =
  let i = indiceMsgSelecionada()
  if i < 0 or i >= msgsAtuais.len or msgsAtuais[i].id.len == 0: return
  modoSel = true
  let ficou = alternarMarca(msgsAtuais[i].id)
  redesenharMarcas(i)
  let n = selIds.len
  falar((if ficou: t("Selecionada, ", "Selected, ", "Seleccionada, ") else: t("Desmarcada, ", "Unselected, ", "Desmarcada, ")) & $n & (if n == 1: t(" item na fila", " item in the queue", " elemento en la cola") else: t(" itens na fila", " items in the queue", " elementos en la cola")))

proc apagarAlvos() =
  ## Delete: mostra "Apagar para mim" / "Apagar para todos" (só se todas forem suas) e executa na hora.
  let ms = alvosMsgs()
  if ms.len == 0: return
  # Conversa comigo mesmo: "para mim" já apaga de vez; "para todos" não faz sentido.
  let op = perguntarApagar(hwndPai, podeApagarParaTodos(ms) and not ehConversaPropria(chatAbertoId))
  if op == oaNenhuma:
    falar(t("Cancelado.", "Canceled.", "Cancelado."))
  elif apagarMsgs(hwndPai, chatAbertoId, ms, op == oaParaTodos):
    limparSel()
    atualizarFixadasUI()   # apagar a mensagem fixada tira a fixação (apagarMsgs já a tirou da lista)
    redesenharMarcas()
  discard SetFocus(hwndListMsg)

proc encaminharAlvos() =
  let ms = alvosMsgs()
  if ms.len > 0 and encaminharMsgs(hwndPai, hFonteChat, chatAbertoId, ms, chats.mapIt(it.id), chats.mapIt(it.name)):
    limparSel()
    redesenharMarcas()
  discard SetFocus(hwndListMsg)

proc iniciarResposta(m: MsgUi) =
  if m.id.len == 0: return
  modoEnvio = meResponder
  alvoEnvioId = m.id
  # Conversa individual: o mesmo nome da lista de conversas (número formatado se não estiver salvo).
  let autorNome = if m.euMesmo: t("Você", "You", "Tú")
                  elif not ehGrupoId(chatAbertoId) and chatAbertoNome.len > 0: chatAbertoNome
                  else: formatarSeFone(m.remetente)
  let quem = if m.euMesmo: t("você", "you", "tú") else: semNumeroOculto(autorNome)
  alvoCitMeta = (
    autor: autorNome,
    texto: limparMencoesNoTexto(m.texto, mapaNomesChatAberto, meusContatos),
    tipo: (if isVoice(m): "ptt" else: "chat"),
    eu: m.euMesmo
  )
  setWinText(hwndLblEdit, t("Respondendo a ", "Replying to ", "Respondiendo a ") & escaparTecla(quem & ": " & excerpt(m)))
  discard SetFocus(hwndEditMsg)
  falar(t("Respondendo a ", "Replying to ", "Respondiendo a ") & quem & t(". Digite a resposta e pressione Enter. Esc cancela.", ". Type the reply and press Enter. Esc cancels.", ". Escribe la respuesta y pulsa Enter. Esc cancela."))

proc iniciarEdicao(m: MsgUi) =
  if m.id.len == 0: return
  fecharSeletorMencoes(false)
  if modoEnvio != meEditar:
    rascunhoPreEdicao = getWinText(hwndEditMsg)
    rascunhoMencoesPreEdicao = mencoesAtivas
  mencoesAtivas.setLen(0)
  modoEnvio = meEditar
  alvoEnvioId = m.id
  setWinText(hwndLblEdit, t("Editando mensagem", "Editing message", "Editando mensaje"))
  definirTextoEditSilencioso(m.texto)
  discard SetFocus(hwndEditMsg)
  discard SendMessageW(hwndEditMsg, EM_SETSEL, 0, -1)
  falar(t("Editando mensagem. Altere o texto e pressione Enter. Esc cancela.", "Editing message. Change the text and press Enter. Esc cancels.", "Editando mensaje. Cambia el texto y pulsa Enter. Esc cancela."))

proc responderEmParticular(m: MsgUi) =
  ## Abre a conversa particular com o autor já respondendo à mensagem do grupo, como no celular:
  ## a resposta sai com a mensagem do grupo citada.
  let grupo = chatAbertoId
  let quem = semNumeroOculto(formatarSeFone(m.remetente))
  let meta = (autor: formatarSeFone(m.remetente),
              texto: limparMencoesNoTexto(m.texto, mapaNomesChatAberto, meusContatos),
              tipo: (if isVoice(m): "ptt" else: "chat"), eu: false)
  if not abrirConversaDoAutor(m): return
  modoEnvio = meResponder
  alvoEnvioId = m.id
  alvoOrigemChat = grupo
  alvoCitMeta = meta
  setWinText(hwndLblEdit, t("Respondendo em particular a ", "Replying privately to ", "Respondiendo en privado a ") & escaparTecla(quem & ": " & excerpt(m)))
  discard SetFocus(hwndEditMsg)
  falar(t("Respondendo em particular a ", "Replying privately to ", "Respondiendo en privado a ") & quem &
        t(". Digite a resposta e pressione Enter. Esc cancela.", ". Type the reply and press Enter. Esc cancels.", ". Escribe la respuesta y pulsa Enter. Esc cancela."))

proc abrirLinkDaMensagem(m: MsgUi, forcarPergunta: bool = false) =
  ## Enter, duplo clique ou menu: abre o link da mensagem no navegador padrão do Windows. A lista de mensagens é
  ## a mesma em qualquer conversa (particular, grupo, comunidade, avisos), então isto vale para todas.
  ## Regras em linkregras.nim; aviso, botões e escolha entre vários links em msgmenu.abrirLinksDaMensagem.
  if linkCount(m) == 0: return
  discard abrirLinksDaMensagem(hwndPai, m.texto, forcarPergunta)
  discard SetFocus(hwndListMsg)   # o diálogo devolve o foco à janela; a lista de mensagens segue de onde estava

proc visualizarMidia(m: MsgUi) =
  if not isPicture(m) or m.id.len == 0: return
  falar(t("Preparando a prévia da mídia.", "Preparing the media preview.", "Preparando la vista previa del archivo."), false)
  enviarComando(CMD_SALVAR_MIDIA, m.id & SEP_CAMPO & "\x02PREVIEW\x02")

proc atualizarReacaoNaListaUi(msgId, reacoesNovas: string, anunciarLista: bool = false) =
  for m in todasMsgs.mitems:
    if m.id == msgId:
      m.reacoes = reacoesNovas
      break
  for i in 0 ..< msgsAtuais.len:
    if msgsAtuais[i].id != msgId: continue
    if msgsAtuais[i].reacoes == reacoesNovas: return
    msgsAtuais[i].reacoes = reacoesNovas
    let r = linhaDaMsg(i)
    if r >= 0:
      substituirLinha(r, formatarLinhaCompleta(msgsAtuais[i]))
      if anunciarLista and GetFocus() == hwndListMsg and indiceMsgSelecionada() == i:
        notifyWinEvent(EVENT_OBJECT_NAMECHANGE, hwndListMsg, OBJID_CLIENT, int32(r + 1))
    break

proc aoReacaoMsgAtualizada*(payload: string) =
  let f = payload.split(SEP_CAMPO, 2)
  if f.len < 3 or f[0] != chatAbertoId or f[1].len == 0: return
  atualizarReacaoNaListaUi(f[1], f[2], anunciarLista = true)

proc reagirMsgSelecionadaCom(emoji: string) =
  let idx = indiceMsgSelecionada()
  if idx < 0 or idx >= msgsAtuais.len:
    falar(t("Selecione uma mensagem para reagir.", "Select a message to react.", "Selecciona un mensaje para reaccionar."))
    return
  let m = msgsAtuais[idx]
  if ehApagada(m) or m.id.startsWith("lzstreact_"):
    falar(t("Não é possível reagir a esta mensagem.", "You can't react to this message.", "No puedes reaccionar a este mensaje."))
    return
  if m.id.len == 0:
    falar(t("Aguarde o envio da mensagem antes de reagir.", "Wait until the message is sent before reacting.", "Espera a que se envíe el mensaje antes de reaccionar."))
    return
  let alt = alternarReacaoMsg(m.reacoes, emoji)
  atualizarReacaoNaListaUi(m.id, alt.nova, anunciarLista = false)
  reagirMsg(chatAbertoId, m.id, alt.emojiFinal, anunciarPadrao = false)
  falar(if alt.removida: t("Reação removida.", "Reaction removed.", "Reacción quitada.") else: alt.emojiFinal)

proc lerTextoCompleto(m: MsgUi) =
  ## Enter numa mensagem de texto (ou "Ler texto completo" no menu): abre o texto só de leitura para ler
  ## com calma, selecionar e copiar. Na mensagem de voz transcrita, abre a transcrição.
  let texto = textoCopiavel(m)
  if texto.len == 0: return
  let autor = if m.euMesmo: t("Você", "You", "Tú") elif m.remetente.len > 0: m.remetente else: chatAbertoNome
  let tipo = if isVoice(m): t("Transcrição da mensagem de ", "Transcript of the message from ", "Transcripción del mensaje de ")
             else: t("Mensagem de ", "Message from ", "Mensaje de ")
  mostrarTextoMensagem(hwndPai, tipo & autor & (if m.hora.len > 0: ", " & m.hora else: ""), texto)
  discard SetFocus(hwndListMsg)

proc conversarComContatoDaMsg(m: MsgUi): bool   # chatview_contact_info.inc
proc adicionarContatoDaMsg(m: MsgUi)            # chatview_contact_info.inc
proc contatosDaMsgSalvos(m: MsgUi): bool        # chatview_contact_info.inc
proc irParaMsgRespondida(m: MsgUi)              # chatview_pinned.inc

proc tentarReenviarFalha(m: MsgUi) =
  ## "Tentar novamente": refaz o envio que falhou de vez (chave local, ack ACK_FALHA).
  var k = -1
  for i in 0 ..< saidas.len:
    if saidas[i].chave == m.chave:
      k = i
      break
  if k < 0 or saidas[k].ack != ACK_FALHA: return
  let cmd = saidas[k].cmd
  let payload = saidas[k].payload
  saidas.delete(k)
  refrescarLocais()
  enviarComando(cmd, payload)

proc abrirMenuMensagem() =
  ## Tecla Aplicação: opções iguais ao WhatsApp (regras em msgmenu.acoesDisponiveis).
  let alvos = alvosMsgs()
  if alvos.len == 0: return
  let grupo = ehGrupoId(chatAbertoId)
  var emoji = ""
  soAcoesDeCanal = chatAbertoId.endsWith("@newsletter")
  let acao = escolherAcaoMsg(hwndPai, alvos, grupo, emoji,
                             contatoSalvo = alvos.len == 1 and msgEhContato(alvos[0]) and contatosDaMsgSalvos(alvos[0]))
  case acao
  of amDados: mostrarDadosMsg(hwndPai, alvos[0], grupo, meusContatos, mapaNomesChatAberto)
  of amResponder: iniciarResposta(alvos[0])
  of amResponderPrivado: responderEmParticular(alvos[0])
  of amIrRespondida:
    discard SetFocus(hwndListMsg)
    irParaMsgRespondida(alvos[0])
  of amAbrirConversa: discard abrirConversaDoAutor(alvos[0])
  of amAbrirLink: abrirLinkDaMensagem(alvos[0])
  of amConfirmarLinks:
    discard definirConfirmarAbertura(true)
    falar(t("Vou voltar a perguntar antes de abrir links.", "I'll ask again before opening links.", "Volveré a preguntar antes de abrir enlaces."))
  of amLerTexto: lerTextoCompleto(alvos[0])
  of amCopiar:
    if copiarMsgs(hwndPai, alvos) and selIds.len > 0:
      limparSel()
      redesenharMarcas()
  of amReagir:
    if emoji.len == 0:
      let cur = minhaReacaoNaMsg(alvos[0].reacoes)
      if cur.len > 0: reagirMsgSelecionadaCom("")
      else: reagirMsg(chatAbertoId, alvos[0].id, "")
    else:
      reagirMsgSelecionadaCom(emoji)
  of amEncaminhar: encaminharAlvos()
  of amFixar:
    fixarMsg(hwndPai, chatAbertoId, alvos[0])
    atualizarFixadasUI()
    redesenharMsgsPorId(@[alvos[0].id])
  of amFavoritar:
    favoritarMsgs(chatAbertoId, alvos)
    if selIds.len > 0:
      limparSel()
      redesenharMarcas()
    else:
      redesenharMsgsPorId(@[alvos[0].id])
  of amEditar: iniciarEdicao(alvos[0])
  of amVisualizar: visualizarMidia(alvos[0])
  of amConversarContato:
    if not conversarComContatoDaMsg(alvos[0]): discard SetFocus(hwndListMsg)
  of amAdicionarContato: adicionarContatoDaMsg(alvos[0])
  of amAbrirEnquete: abrirEnquete(alvos[0].id, chatAbertoId)
  of amTranscrever: transcreverMensagemSelecionada()
  of amSalvar: salvarMidia(alvos[0])
  of amDenunciar: discard denunciarMsg(hwndPai, chatAbertoId, alvos[0])
  of amApagar: apagarAlvos()
  of amTentarNovamente: tentarReenviarFalha(alvos[0])
  of amNenhuma: discard
  if acao in {amAdicionarContato, amDados, amConfirmarLinks, amCopiar, amLerTexto, amReagir, amFixar, amFavoritar, amVisualizar, amTranscrever, amSalvar, amDenunciar, amNenhuma}:
    discard SetFocus(hwndListMsg)

# --- Enquetes: a janela fica em ui/enquete.nim; aqui só se liga aos eventos do núcleo ---------------

proc aoEnquete*(json: string) =
  ## EV_ENQUETE: abre a janela pedida ou atualiza a que está aberta (falando o que mudou).
  receberEnquete(hwndPai, json)

proc aoVotoEnquete*(msgId: string) =
  ## EV_ENQUETE_VOTO: chegou um voto; só a enquete aberta na janela pede os dados de novo.
  votoNaEnquete(msgId)
