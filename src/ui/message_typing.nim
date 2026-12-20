## Typing in the message field: drafts, own presence and leaving reply or edit mode.

import winim/lean
import std/[strutils, tables]
import accessibility, winutil, message_tools, mentions, own_presence, i18n, separators
import composer_preview, chat_layout, chat_windows, group_state, mention_picker, mention_state, message_rows, open_chat_state

proc refreshOwnPresence*() =
  updateOwnPresence(hwndChatParent, TIMER_OWN_PRESENCE_ID, openChatId, recording = voiceState == 1,
                    hasText = getWinText(hwndEditMessage).strip().len > 0)

proc onMessageTyped*() =
  if ignoreEditChange: return
  if modoEnvio != meEditar:
    noteTyping()
    refreshOwnPresence()
  syncSendButton()
  scheduleLinkPreview()
  if modoEnvio == meEditar or openChatId.len == 0 or not isGroupId(openChatId):
    if modoEnvio != meEditar:
      sincronizarMencoesNoTexto(activeMentions, getWinText(hwndEditMessage))
    if mentionPickerOpen: closeMentionPicker(false)
    return
  let texto = getWinText(hwndEditMessage)
  sincronizarMencoesNoTexto(activeMentions, texto)
  var selIni, selFim: DWORD
  discard SendMessageW(hwndEditMessage, EM_GETSEL, cast[WPARAM](selIni.addr), cast[LPARAM](selFim.addr))
  let curByte = utf16ParaByteUtf8(texto, selFim.int)
  var iniArroba = -1
  var termo = ""
  if capturarTermoMencao(texto, curByte, iniArroba, termo):
    let jaAberto = mentionPickerOpen
    chainedMention = false
    mentionStartByte = iniArroba
    mentionCursorByte = curByte
    let cands = filtrarCandidatos(
      openGroupMembers, termo, activeMentions, myContacts, openGroupIAmAdmin
    )
    if cands.len > 0:
      mentionCandidates = cands
      if not jaAberto or mentionIndex >= mentionCandidates.len: mentionIndex = 0
      refreshMentionList(true)
      let topoNome = mentionCandidates[0].nomeExibicao
      if not jaAberto:
        # The focus stays in the field, so nothing else says that the list is there. It waits for the typed "@".
        falar(t("Sugestões de menção, ", "Mention suggestions, ", "Sugerencias de mención, ") & $cands.len & ". " & topoNome, false)
      elif topoNome != lastAnnouncedMention: falar(topoNome)
      lastAnnouncedMention = topoNome
    else:
      if jaAberto: closeMentionPicker(false)
      if jaAberto or termo.len == 0:
        falar(t("Nenhuma sugestão de menção.", "No mention suggestions.", "Ninguna sugerencia de mención."), false)
  elif mentionPickerOpen:
    if not (chainedMention and curByte == mentionStartByte):
      closeMentionPicker(false)

proc leaveSendMode*(avisar: bool = true) =
  ## Cancela "responder" ou "editar": devolve o rótulo e o texto que estava no campo.
  if modoEnvio == meNormal: return
  let eraEdicao = modoEnvio == meEditar
  cancelarModoEnvio()
  if not eraEdicao:
    replyMeta = ("", "", "", false)
    replyOriginChat = ""
  refreshMessageLabel()
  if eraEdicao:
    activeMentions = draftMentionsBeforeEdit
    draftMentionsBeforeEdit.setLen(0)
    setEditTextSilently(draftBeforeEdit)
    sincronizarMencoesNoTexto(activeMentions, draftBeforeEdit)
  if avisar: falar(if eraEdicao: t("Edição cancelada.", "Edit canceled.", "Edición cancelada.") else: t("Resposta cancelada.", "Reply canceled.", "Respuesta cancelada."))

proc takeReply*(outgoingLabel: string): string =
  ## What the next message sent must add to its command to quote the message being replied to, "" when it is not a reply.
  ## Only the first one quotes it: the reply mode ends here.
  if modoEnvio != meResponder: return
  if outgoingLabel.len > 0:          # the row shown while it is being sent
    nextOutgoingMeta.add OutgoingMeta(rotuloMatch: outgoingLabel, citAutor: replyMeta.autor, citTexto: replyMeta.texto,
                                      citTipo: replyMeta.tipo, citEu: replyMeta.eu)
  result = SEP_CAMPO & alvoEnvioId & SEP_CAMPO & replyOriginChat
  leaveSendMode(false)

proc saveDraft*() =
  ## Text and mentions not sent yet stay for the next time this chat opens. Channels have no message field.
  if openChatId.len == 0 or openChatId.endsWith("@newsletter"): return
  drafts[openChatId] = if modoEnvio == meEditar: draftBeforeEdit else: getWinText(hwndEditMessage)
  let mentioned = if modoEnvio == meEditar: draftMentionsBeforeEdit else: activeMentions
  if mentioned.len > 0: draftMentions[openChatId] = mentioned
  else: draftMentions.del(openChatId)
