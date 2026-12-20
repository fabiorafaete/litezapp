## Actions on messages: select, reply, edit, forward, delete, react and read in full.

import winim/lean
import std/[strutils, tables, sequtils]
import accessibility, winutil, wppapi, message_status, message_tools, message_popup, mentions, poll_dialog, chat_list, list_marks, i18n
import chat_access, chat_header, chat_layout, chat_list_open, chat_list_state, chat_windows,
  community_groups_list, group_state, mention_picker, mention_state, message_history, message_rows,
  open_chat_state
from app_data import alternarReacaoMsg
from media_storage import runsWhenOpened
from question_dialog import askQuestion

proc onCommunity(payload: string) =
  ## Resposta do CMD_COMUNIDADE (chega pelo EV_FIXADAS com o prefixo "COM").
  let p = payload.split(SEP_GRUPO)
  if p.len < 4: return
  communityCache[p[1]] = payload                                   # também para a tela Comunidade, se aberta
  communityVersion[p[1]] = communityVersion.getOrDefault(p[1], 0) + 1
  if p[1] != openChatId or not chatAdminsOnly: return
  loadCommunity(payload, openChatId)
  refreshCommunityUi()
  if communityAdmin == "0": announceReadOnly()

proc onPinned*(payload: string) =
  ## EV_FIXADAS: lista real de fixadas da conversa (confirma ou corrige o estado otimista).
  if payload.startsWith("COM" & SEP_GRUPO):
    onCommunity(payload)
    return
  var chat = ""
  let lista = lerFixadas(payload, chat)
  if chat.len == 0 or chat != openChatId: return
  inc pinnedEvents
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
  refreshPinnedUi()
  for k in antes:
    if k notin depois: mudou.add k
  if mudou.len > 0: redrawMessagesById(mudou)
  # Fixada por outro aparelho (o celular) com a conversa aberta: avisa. Fixar aqui já entra na lista antes do evento.
  if pinnedEvents > 2 and novas.len > 0:
    falar(if novas.len == 1: t("Mensagem fixada. ", "Pinned message. ", "Mensaje fijado. ") & linhaFixada(novas[0])
          else: $novas.len & t(" mensagens fixadas.", " pinned messages.", " mensajes fijados."))

proc onStarred*(payload: string) =
  ## EV_FAVORITAS: only the rows that changed are written again.
  let changed = setStarred(payload)
  if changed.len > 0: redrawMessagesById(changed)

proc targetMessages*(): seq[MsgUi] =
  if selIds.len > 0:
    for m in loadedMessages:
      if marcada(m.id): result.add m
  else:
    let i = selectedMessageIndex()
    if i >= 0 and i < shownMessages.len and shownMessages[i].chave.len == 0: result.add shownMessages[i]

proc toggleSelectionMode*() =
  if openChatId.len == 0: return
  if modoSel:
    limparSel()
    redrawMarks()
    falar(t("Seleção cancelada.", "Selection canceled.", "Selección cancelada."))
  else:
    modoSel = true
    falar(t("Modo de seleção ativado. Pressione Espaço nas mensagens para selecionar.", "Selection mode on. Press Space on messages to select them.", "Modo de selección activado. Pulsa Espacio en los mensajes para seleccionar."))

proc markFocusedMessage*() =
  let i = selectedMessageIndex()
  if i < 0 or i >= shownMessages.len or shownMessages[i].id.len == 0: return
  modoSel = true
  let ficou = alternarMarca(shownMessages[i].id)
  redrawMarks(i)
  let n = selIds.len
  if n == 0: modoSel = false   # nothing marked: Space opens the message again
  falar((if ficou: t("Selecionada, ", "Selected, ", "Seleccionada, ") else: t("Desmarcada, ", "Unselected, ", "Desmarcada, ")) & $n & (if n == 1: t(" item na fila", " item in the queue", " elemento en la cola") else: t(" itens na fila", " items in the queue", " elementos en la cola")))

proc markedMessagesText(): string =
  if selIds.len == 0: t("Nenhuma mensagem selecionada.", "No messages selected.", "Ningún mensaje seleccionado.")
  elif selIds.len == 1: t("1 mensagem selecionada.", "1 message selected.", "1 mensaje seleccionado.")
  else: $selIds.len & t(" mensagens selecionadas.", " messages selected.", " mensajes seleccionados.")

proc markableMessages(): seq[string] =
  ## Id of the message of each row; empty in the row of the unread messages and in what is still being sent.
  for i in messageOfRow:
    result.add(if i in 0 ..< shownMessages.len: shownMessages[i].id else: "")

proc markAllMessages*() =
  ## The messages on the list now; the older ones that were not loaded stay out.
  let rows = markableMessages()
  if rows.len == 0: return
  selRange = MarkRange()
  modoSel = selIds.markAll(rows)
  redrawMarks()
  falar(markedMessagesText())

proc extendMessageMarks*(target: int) =
  ## Shift with an arrow, Home or End: goes to the row and marks everything from where it started.
  let rows = markableMessages()
  let row = SendMessageW(hwndMessageList, LB_GETCURSEL, 0, 0).int
  let goal = max(0, min(target, rows.high))
  if row notin 0 .. rows.high or goal == row: return
  selIds.extendMarks(selRange, rows, row, goal)
  modoSel = selIds.len > 0
  redrawMarks(goTo = goal)
  releaseHeldRows()
  falar(markedMessagesText(), false)

proc deleteTargets*() =
  ## Delete: mostra "Apagar para mim" / "Apagar para todos" (só se todas forem suas) e executa na hora.
  let ms = targetMessages()
  if ms.len == 0: return
  # Conversa comigo mesmo: "para mim" já apaga de vez; "para todos" não faz sentido.
  let op = perguntarApagar(hwndChatParent, podeApagarParaTodos(ms) and not isOwnChat(openChatId))
  if op == oaNenhuma:
    falar(t("Cancelado.", "Canceled.", "Cancelado."))
  elif apagarMsgs(hwndChatParent, openChatId, ms, op == oaParaTodos):
    limparSel()
    refreshPinnedUi()   # apagar a mensagem fixada tira a fixação (apagarMsgs já a tirou da lista)
    redrawMarks()
  discard SetFocus(hwndMessageList)

proc forwardTargets*() =
  let ms = targetMessages()
  if ms.len > 0 and encaminharMsgs(hwndChatParent, hChatFont, openChatId, ms, chats.mapIt(it.id), chats.mapIt(it.name)):
    limparSel()
    redrawMarks()
  discard SetFocus(hwndMessageList)

proc startReply*(m: MsgUi) =
  if m.id.len == 0: return
  modoEnvio = meResponder
  alvoEnvioId = m.id
  # Conversa individual: o mesmo nome da lista de conversas (número formatado se não estiver salvo).
  let autorNome = if m.euMesmo: t("Você", "You", "Tú")
                  elif not isGroupId(openChatId) and openChatName.len > 0: openChatName
                  else: formatarSeFone(m.remetente)
  let quem = if m.euMesmo: t("você", "you", "tú") else: semNumeroOculto(autorNome)
  replyMeta = (
    autor: autorNome,
    texto: limparMencoesNoTexto(m.texto, openChatNames, myContacts),
    tipo: (if isVoice(m): "ptt" else: "chat"),
    eu: m.euMesmo
  )
  setWinText(hwndLblMessage, t("Respondendo a ", "Replying to ", "Respondiendo a ") & escaparTecla(quem & ": " & excerpt(m)))
  discard SetFocus(hwndEditMessage)
  falar(t("Respondendo a ", "Replying to ", "Respondiendo a ") & quem & t(". Digite a resposta e pressione Enter. Esc cancela.", ". Type the reply and press Enter. Esc cancels.", ". Escribe la respuesta y pulsa Enter. Esc cancela."))

proc startEdit*(m: MsgUi) =
  if m.id.len == 0: return
  closeMentionPicker(false)
  if modoEnvio != meEditar:
    draftBeforeEdit = getWinText(hwndEditMessage)
    draftMentionsBeforeEdit = activeMentions
  activeMentions.setLen(0)
  modoEnvio = meEditar
  alvoEnvioId = m.id
  setWinText(hwndLblMessage, t("Editando mensagem", "Editing message", "Editando mensaje"))
  setEditTextSilently(m.texto)
  discard SetFocus(hwndEditMessage)
  discard SendMessageW(hwndEditMessage, EM_SETSEL, 0, -1)
  falar(t("Editando mensagem. Altere o texto e pressione Enter. Esc cancela.", "Editing message. Change the text and press Enter. Esc cancels.", "Editando mensaje. Cambia el texto y pulsa Enter. Esc cancela."))

proc replyPrivately*(m: MsgUi) =
  ## Abre a conversa particular com o autor já respondendo à mensagem do grupo, como no celular:
  ## a resposta sai com a mensagem do grupo citada.
  let grupo = openChatId
  let quem = semNumeroOculto(formatarSeFone(m.remetente))
  let meta = (autor: formatarSeFone(m.remetente),
              texto: limparMencoesNoTexto(m.texto, openChatNames, myContacts),
              tipo: (if isVoice(m): "ptt" else: "chat"), eu: false)
  if not openAuthorChat(m): return
  modoEnvio = meResponder
  alvoEnvioId = m.id
  replyOriginChat = grupo
  replyMeta = meta
  setWinText(hwndLblMessage, t("Respondendo em particular a ", "Replying privately to ", "Respondiendo en privado a ") & escaparTecla(quem & ": " & excerpt(m)))
  discard SetFocus(hwndEditMessage)
  falar(t("Respondendo em particular a ", "Replying privately to ", "Respondiendo en privado a ") & quem &
        t(". Digite a resposta e pressione Enter. Esc cancela.", ". Type the reply and press Enter. Esc cancels.", ". Escribe la respuesta y pulsa Enter. Esc cancela."))

proc openMessageLink*(m: MsgUi, forcarPergunta: bool = false) =
  ## Enter, duplo clique ou menu: abre o link da mensagem no navegador padrão do Windows. A lista de mensagens é
  ## a mesma em qualquer conversa (particular, grupo, comunidade, avisos), então isto vale para todas.
  ## Regras em link_rules.nim; aviso, botões e escolha entre vários links em message_popup.abrirLinksDaMensagem.
  if linkCount(m) == 0: return
  discard abrirLinksDaMensagem(hwndChatParent, m.texto, forcarPergunta)
  discard SetFocus(hwndMessageList)   # o diálogo devolve o foco à janela; a lista de mensagens segue de onde estava

proc viewMedia*(m: MsgUi) =
  if not isPicture(m) or m.id.len == 0: return
  falar(t("Preparando a prévia da mídia.", "Preparing the media preview.", "Preparando la vista previa del archivo."), false)
  enviarComando(CMD_SALVAR_MIDIA, m.id & SEP_CAMPO & "\x02PREVIEW\x02")

proc openDocument*(m: MsgUi) =
  ## Any type opens. A program, a script or a shortcut only after a warning.
  if m.id.len == 0: return
  let name = nomeSugeridoMidia(m.id)
  let isProgram = runsWhenOpened(name)
  if isProgram and not askQuestion(hwndChatParent, t("Abrir arquivo", "Open file", "Abrir archivo"),
      t("Este arquivo pode executar um programa no seu computador. Abrir mesmo assim?",
        "This file can run a program on your computer. Open it anyway?",
        "Este archivo puede ejecutar un programa en tu equipo. ¿Abrirlo de todos modos?"),
      t("Arquivo: ", "File: ", "Archivo: ") & name & "\n" &
      t("Um programa pode instalar vírus ou roubar os seus dados.\nAbra só se você esperava este arquivo e confia em quem enviou. A conta de um amigo também pode ter sido invadida.",
        "A program can install a virus or steal your data.\nOpen it only if you expected this file and trust who sent it. The account of a friend may also have been hacked.",
        "Un programa puede instalar un virus o robar tus datos.\nÁbrelo solo si esperabas este archivo y confías en quien lo envió. La cuenta de un amigo también puede haber sido hackeada."),
      t("Abrir mesmo assim", "Open anyway", "Abrir de todos modos"), t("Cancelar", "Cancel", "Cancelar")):
    falar(t("Cancelado.", "Cancelled.", "Cancelado."))
    return
  falar(t("Abrindo documento.", "Opening document.", "Abriendo documento."), false)
  enviarComando(CMD_SALVAR_MIDIA, m.id & SEP_CAMPO & (if isProgram: "\x02OPENPROGRAM\x02" else: "\x02OPEN\x02"))

proc refreshReactionInList(msgId, reacoesNovas: string, anunciarLista: bool = false) =
  for m in loadedMessages.mitems:
    if m.id == msgId:
      m.reacoes = reacoesNovas
      break
  for i in 0 ..< shownMessages.len:
    if shownMessages[i].id != msgId: continue
    if shownMessages[i].reacoes == reacoesNovas: return
    shownMessages[i].reacoes = reacoesNovas
    let r = rowOfMessage(i)
    if r >= 0:
      replaceRow(r, fullRowText(shownMessages[i]))
      if anunciarLista and GetFocus() == hwndMessageList and selectedMessageIndex() == i:
        notifyWinEvent(EVENT_OBJECT_NAMECHANGE, hwndMessageList, OBJID_CLIENT, int32(r + 1))
    break

proc onMessageReaction*(payload: string) =
  let f = payload.split(SEP_CAMPO, 2)
  if f.len < 3 or f[0] != openChatId or f[1].len == 0: return
  refreshReactionInList(f[1], f[2], anunciarLista = true)

proc reactToSelectedWith*(emoji: string) =
  let idx = selectedMessageIndex()
  if idx < 0 or idx >= shownMessages.len:
    falar(t("Selecione uma mensagem para reagir.", "Select a message to react.", "Selecciona un mensaje para reaccionar."))
    return
  let m = shownMessages[idx]
  if ehApagada(m) or m.id.startsWith("lzstreact_"):
    falar(t("Não é possível reagir a esta mensagem.", "You can't react to this message.", "No puedes reaccionar a este mensaje."))
    return
  if m.id.len == 0:
    falar(t("Aguarde o envio da mensagem antes de reagir.", "Wait until the message is sent before reacting.", "Espera a que se envíe el mensaje antes de reaccionar."))
    return
  let alt = alternarReacaoMsg(m.reacoes, emoji)
  refreshReactionInList(m.id, alt.nova, anunciarLista = false)
  reagirMsg(openChatId, m.id, alt.emojiFinal, anunciarPadrao = false)
  falar(if alt.removida: t("Reação removida.", "Reaction removed.", "Reacción quitada.") else: alt.emojiFinal)

proc readFullText*(m: MsgUi) =
  ## Enter numa mensagem de texto (ou "Ler texto completo" no menu): abre o texto só de leitura para ler
  ## com calma, selecionar e copiar. Na mensagem de voz ou áudio transcrito, abre a transcrição.
  let texto = textoCopiavel(m)
  if texto.len == 0: return
  let autor = if m.euMesmo: t("Você", "You", "Tú") elif m.remetente.len > 0: m.remetente else: openChatName
  let tipo = if canHaveTranscript(m): t("Transcrição da mensagem de ", "Transcript of the message from ", "Transcripción del mensaje de ")
             else: t("Mensagem de ", "Message from ", "Mensaje de ")
  mostrarTextoMensagem(hwndChatParent, tipo & autor & (if m.hora.len > 0: ", " & m.hora else: ""), texto)
  discard SetFocus(hwndMessageList)

proc retryFailedMessage*(m: MsgUi) =
  ## "Tentar novamente": refaz o envio que falhou de vez (chave local, ack ACK_FALHA).
  var k = -1
  for i in 0 ..< outgoingRows.len:
    if outgoingRows[i].chave == m.chave:
      k = i
      break
  if k < 0 or outgoingRows[k].ack != ACK_FALHA: return
  let cmd = outgoingRows[k].cmd
  let payload = outgoingRows[k].payload
  outgoingRows.delete(k)
  refreshLocalMessages()
  enviarComando(cmd, payload)

proc onPoll*(json: string) =
  ## EV_ENQUETE: abre a janela pedida ou atualiza a que está aberta (falando o que mudou).
  receberEnquete(hwndChatParent, json)

proc onPollVote*(msgId: string) =
  ## EV_ENQUETE_VOTO: chegou um voto; só a enquete aberta na janela pede os dados de novo.
  votoNaEnquete(msgId)
