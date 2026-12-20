## Typing in the message field: drafts, own presence and leaving reply or edit mode.

import winim/lean
import std/[strutils, tables]
import accessibility, winutil, message_tools, mentions, own_presence, i18n
import chat_layout, chat_windows, group_state, mention_picker, mention_state, message_rows, open_chat_state

proc refreshOwnPresence*() =
  updateOwnPresence(hwndChatParent, TIMER_OWN_PRESENCE_ID, openChatId, recording = voiceState == 1,
                    hasText = getWinText(hwndEditMessage).strip().len > 0)

proc onMessageTyped*() =
  if ignoreEditChange: return
  if modoEnvio != meEditar:
    noteTyping()
    refreshOwnPresence()
  syncSendButton()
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
      if not jaAberto or topoNome != lastAnnouncedMention:
        lastAnnouncedMention = topoNome
        falar(topoNome)
    elif jaAberto:
      closeMentionPicker(false)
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
  setWinText(hwndLblMessage, messageFieldLabel())
  if eraEdicao:
    activeMentions = draftMentionsBeforeEdit
    draftMentionsBeforeEdit.setLen(0)
    setEditTextSilently(draftBeforeEdit)
    sincronizarMencoesNoTexto(activeMentions, draftBeforeEdit)
  if avisar: falar(if eraEdicao: t("Edição cancelada.", "Edit canceled.", "Edición cancelada.") else: t("Resposta cancelada.", "Reply canceled.", "Respuesta cancelada."))

proc saveDraft*() =
  ## Text and mentions not sent yet stay for the next time this chat opens. Channels have no message field.
  if openChatId.len == 0 or openChatId.endsWith("@newsletter"): return
  drafts[openChatId] = if modoEnvio == meEditar: draftBeforeEdit else: getWinText(hwndEditMessage)
  let mentioned = if modoEnvio == meEditar: draftMentionsBeforeEdit else: activeMentions
  if mentioned.len > 0: draftMentions[openChatId] = mentioned
  else: draftMentions.del(openChatId)
