## Sends what was written, pasted or attached, and the emoji and attachment pickers.

import winim/lean
import std/[strutils, tables]
import accessibility, winutil, wppapi, audio, message_tools, attachments, emoji_picker, mentions, contact_rules, new_group,
  poll_dialog, schedule_dialog, saved_contacts, i18n
import chat_access, chat_layout, chat_windows, group_state, mention_picker, mention_state, open_chat_state,
  message_typing, saved_drafts, voice_recording

proc sendText*() =
  if openChatId.len == 0: return
  if blockedByReadOnly(): return
  closeMentionPicker(false)
  let texto = getWinText(hwndEditMessage).strip()
  if voiceState == 1:
    let arq = pararGravacao(true)
    if arq.len == 0:
      voiceState = 0
      refreshVoiceBar()
      falar(t("Gravação muito curta. Descartada.", "Recording too short. Discarded.", "Grabación demasiado corta. Descartada."))
      return
    voiceFile = arq
    voiceState = 2
  if texto.len == 0 and fila.len == 0 and voiceState != 2:
    return
  if modoEnvio == meEditar:
    if texto.len > 0: enviarEdicao(openChatId, alvoEnvioId, plainBreaks(texto))
    leaveSendMode(false)
    discard SetFocus(hwndEditMessage)
    return
  if voiceState == 2: sendReviewedVoice()
  let ehGrp = isGroupId(openChatId)
  let grp = if ehGrp: "1" else: "0"

  var temAnexoLegenda = false
  for a in fila:
    if a.categoria != CATEGORY_AUDIO:
      temAnexoLegenda = true
      break

  var textoEnvio = texto
  var mencoesCsv = ""
  var mencoesEnvioJids: seq[string]
  if ehGrp and texto.len > 0 and activeMentions.len > 0 and not temAnexoLegenda:
    let prep = prepararEnvioComMencoes(
      texto, activeMentions, openGroupMembers, myContacts, openGroupIAmAdmin
    )
    textoEnvio = prep.textoEnvio
    mencoesEnvioJids = prep.jids
    if prep.jids.len > 0:
      mencoesCsv = prep.jids.join(",")
  textoEnvio = plainBreaks(textoEnvio)
  for sep in [SEP_CAMPO, SEP_REG, SEP_GRUPO, '\x1c']:
    textoEnvio = textoEnvio.replace(sep, ' ')

  var legendaUsada = false
  if fila.len > 0:
    for a in fila:
      var leg = ""
      if not legendaUsada and textoEnvio.len > 0 and a.categoria != CATEGORY_AUDIO:
        leg = textoEnvio
        legendaUsada = true
      enviarComando(CMD_ANEXO, openChatId & SEP_CAMPO & grp & SEP_CAMPO & a.caminho &
        SEP_CAMPO & a.categoria & SEP_CAMPO & leg)
    limparFila()
    if lastLayoutW > 0: layoutChatScreen(lastLayoutW, lastLayoutH)

  let rotuloSaida = textoEnvio.replace('\r', ' ').replace('\n', ' ')
  if textoEnvio.len > 0 and not legendaUsada:
    if nextOutgoingMeta.len > 32: nextOutgoingMeta.delete(0)
    if modoEnvio == meResponder:
      nextOutgoingMeta.add OutgoingMeta(
        rotuloMatch: rotuloSaida,
        mencionados: mencoesEnvioJids,
        citAutor: replyMeta.autor,
        citTexto: replyMeta.texto,
        citTipo: replyMeta.tipo,
        citEu: replyMeta.eu
      )
      enviarResposta(openChatId, alvoEnvioId, textoEnvio, mencoesCsv, replyOriginChat)
      leaveSendMode(false)
    else:
      nextOutgoingMeta.add OutgoingMeta(rotuloMatch: rotuloSaida, mencionados: mencoesEnvioJids)
      var cmdPayload = openChatId & SEP_CAMPO & grp & SEP_CAMPO & textoEnvio
      if mencoesCsv.len > 0: cmdPayload &= SEP_CAMPO & mencoesCsv
      enviarComando(CMD_ENVIAR, cmdPayload)

  # Só voz ou arquivo: vão sem a citação, então o "Respondendo a..." não pode sobrar para a próxima mensagem.
  if modoEnvio == meResponder:
    leaveSendMode(false)
    falar(t("Enviado sem citar a mensagem: só respostas de texto levam a citação.",
            "Sent without quoting the message: only text replies carry the quote.",
            "Enviado sin citar el mensaje: solo las respuestas de texto llevan la cita."), false)
  activeMentions.setLen(0)
  drafts.del(openChatId)
  draftMentions.del(openChatId)
  storeDrafts()
  setEditTextSilently("")
  discard SetFocus(hwndEditMessage)

proc pasteClipboardIntoField*(): bool =
  let arqs = arquivosDaAreaDeTransferencia()
  if arqs.len == 0:
    if pastasIgnoradas > 0:
      falar(t("Pastas não podem ser enviadas. Compacte em um arquivo zip.", "Folders can't be sent. Zip them into one file.", "No se pueden enviar carpetas. Comprímelas en un archivo zip."))
      return true
    return false
  if openChatId.len == 0: return true
  var adicionados = 0
  var motivos: seq[string]
  for arq in arqs:
    let res = adicionarAnexo(arq)
    if res.len == 0: inc adicionados
    elif res notin motivos: motivos.add res
  if adicionados > 0:
    reconstruirControles(hwndChatParent, hChatFont, messagePanelOpen)
    syncSendButton()
  var fala = ""
  if adicionados == 1: fala = fila[^1].nome & t(" adicionado.", " added.", " añadido.")
  elif adicionados > 1: fala = $adicionados & t(" arquivos adicionados.", " files added.", " archivos añadidos.")
  if adicionados > 0: fala &= " " & $fila.len & t(" na fila.", " in the queue.", " en la cola.")
  for m in motivos: fala &= " " & m
  falar(fala.strip())
  true

proc openChatEmojiPicker*() =
  if openChatId.len == 0:
    falar(t("Abra uma conversa primeiro.", "Open a chat first.", "Abre un chat primero."))
    return
  if blockedByReadOnly(): return
  abrirSeletorEmojisParaEdit(hwndChatParent, hChatFont, hwndEditMessage)

proc sendContacts() =
  ## Anexar > Contato: marca um ou mais contatos salvos (o mesmo seletor do Novo grupo) e envia à conversa aberta.
  if addressBook.len == 0: enviarComando(CMD_LISTAR_CONTATOS)
  let destino = openChatId
  var itens: seq[ItemMarcavel]
  var nomes = initTable[string, string]()
  for c in prepararContatosSalvos(addressBook):
    var dig = c.item.digitos
    if dig.len < 8: dig = lidPhones.getOrDefault(normalizarJidContato(c.item.jid))
    if dig.len < 8 or nomes.hasKey(dig): continue      # sem telefone não há vCard
    nomes[dig] = c.item.nomeCompleto
    itens.add itemMarcavel(dig, c.item.nomeCompleto, dig)
  if itens.len == 0:
    falar(t("Nenhum contato salvo carregado ainda. Tente de novo em instantes.",
            "No saved contacts loaded yet. Try again in a moment.",
            "Todavía no hay contactos guardados. Inténtalo de nuevo en un momento."))
    return
  let marcados = escolherVarios(hwndChatParent, t("Enviar contatos", "Send contacts", "Enviar contactos"),
    t("Contatos", "Contacts", "Contactos"), t("Enviar", "Send", "Enviar"), itens,
    proc (n: int): string =
      if n <= 0: t("Selecione pelo menos 1 contato.", "Select at least 1 contact.", "Selecciona al menos 1 contacto.")
      else: "")
  if marcados.len == 0: return
  var regs: seq[string]
  for dig in marcados:
    regs.add dig & "=" & nomes[dig].multiReplace(($SEP_REG, " "), ($SEP_CAMPO, " "))
  enviarComando(CMD_CONTATOS_ENVIAR, destino & SEP_CAMPO & regs.join($SEP_REG))
  falar(if marcados.len == 1: t("Enviando contato.", "Sending contact.", "Enviando contacto.")
        else: t("Enviando ", "Sending ", "Enviando ") & $marcados.len & t(" contatos.", " contacts.", " contactos."), false)

proc chooseAttachmentFromMenu*() =
  if openChatId.len == 0:
    falar(t("Abra uma conversa primeiro.", "Open a chat first.", "Abre un chat primero."))
    return
  if blockedByReadOnly(): return

  let hMenu = CreatePopupMenu()
  AppendMenuW(hMenu, MF_STRING, 2001, t("&Foto ou vídeo", "&Photo or video", "&Foto o video"))
  AppendMenuW(hMenu, MF_STRING, 2002, t("&Documento", "&Document", "&Documento"))
  AppendMenuW(hMenu, MF_STRING, 2003, t("Á&udio", "&Audio", "&Audio"))
  AppendMenuW(hMenu, MF_STRING, 2004, t("&Qualquer arquivo", "&Any file", "&Cualquier archivo"))
  AppendMenuW(hMenu, MF_STRING, 2008, t("&Contato", "&Contact", "Co&ntacto"))
  AppendMenuW(hMenu, MF_STRING, 2005, t("&Enquete", "P&oll", "&Encuesta"))
  AppendMenuW(hMenu, MF_STRING, 2006, t("A&gendar mensagem", "&Schedule message", "Pro&gramar mensaje"))
  let comAgendadas = temAgendadas()
  if comAgendadas:                         # só existe enquanto houver alguma pendente
    AppendMenuW(hMenu, MF_STRING, 2007, t("&Mensagens agendadas", "Scheduled &messages", "&Mensajes programados"))

  var rc: RECT
  GetWindowRect(hwndBtnAttach, rc.addr)
  falar(t("Anexar. Foto ou vídeo, documento, áudio, qualquer arquivo, contato, enquete ou agendar mensagem.", "Attach. Photo or video, document, audio, any file, contact, poll, or schedule message.", "Adjuntar. Foto o video, documento, audio, cualquier archivo, contacto, encuesta o programar mensaje.") &
        (if comAgendadas: t(" Há mensagens agendadas.", " There are scheduled messages.", " Hay mensajes programados.") else: ""))
  let cmd = TrackPopupMenu(hMenu, 0x0020 or 0x0100 or 0x0080, rc.left, rc.top, 0, hwndChatParent, nil)
  DestroyMenu(hMenu)

  var tipo = ""
  case cmd
  of 2001: tipo = "Midia"
  of 2002: tipo = CATEGORY_DOCUMENT
  of 2003: tipo = CATEGORY_AUDIO
  of 2004: tipo = "Todos"
  of 2005:
    criarEnquete(hwndChatParent, openChatId, openChatId.endsWith("@g.us"), openChatName)
    discard SetFocus(hwndEditMessage)
    return
  of 2008:
    sendContacts()
    discard SetFocus(hwndEditMessage)
    return
  of 2006:
    # O que já estava escrito vira o texto da agendada; se agendou, o campo fica limpo.
    if agendarMensagem(hwndChatParent, openChatId, openChatId.endsWith("@g.us"), openChatName, getWinText(hwndEditMessage)):
      drafts.del(openChatId)
      setEditTextSilently("")
    discard SetFocus(hwndEditMessage)
    return
  of 2007:
    listarAgendadas(hwndChatParent)
    discard SetFocus(hwndEditMessage)
    return
  else:
    discard SetFocus(hwndBtnAttach)
    return

  let escolhidos = escolherArquivos(hwndChatParent, tipo)
  if escolhidos.len == 0:
    discard SetFocus(hwndBtnAttach)
    return
  let forcada = if tipo == CATEGORY_DOCUMENT: CATEGORY_DOCUMENT else: ""
  var adicionados = 0
  var motivos: seq[string]
  for arq in escolhidos:
    let res = adicionarAnexo(arq, forcada)
    if res.len == 0: inc adicionados
    elif res notin motivos: motivos.add res
  if adicionados > 0:
    reconstruirControles(hwndChatParent, hChatFont, messagePanelOpen)
    syncSendButton()
  var fala = ""
  if adicionados == 1: fala = fila[^1].nome & t(" adicionado.", " added.", " añadido.")
  elif adicionados > 1: fala = $adicionados & t(" arquivos adicionados.", " files added.", " archivos añadidos.")
  for m in motivos: fala &= " " & m
  falar(fala.strip())
  discard SetFocus(hwndEditMessage)
