## Menu of a message.

import winim/lean
import std/strutils
import accessibility, message_tools, message_popup, poll_dialog, i18n, meta_ai_rules
import message_buttons, chat_layout, chat_list_open, chat_opening, chat_windows, contact_info, group_state, message_actions, message_rows,
  open_chat_state, pinned_messages, voice_transcripts
from link_rules import definirConfirmarAbertura
from app_data import minhaReacaoNaMsg, formatarReacoesMsg
from db_reactions import Reaction
from wppapi import reactionsLocal, enviarComando, CMD_PREPARE_MUSE

proc reactionLines(m: MsgUi): seq[string] =
  ## Who reacted: "👍 Ana". What was only counted, before the names were saved, has no name.
  if m.reacoes.len == 0: return
  result.add t("Reações:", "Reactions:", "Reacciones:")
  for r in reactionsLocal(m.id):
    result.add r.emoji & " " & (if r.author.len == 0: t("Você", "You", "Tú")
                                elif r.name.len > 0: r.name else: t("sem nome guardado", "name not saved", "sin nombre guardado"))
  if result.len == 1: result.add formatarReacoesMsg(m.reacoes)

proc showMessage*(m: MsgUi) =
  ## Enter on a text message, Alt+Enter or the menu: the text to read and copy, and the info of the message.
  mostrarMensagem(hwndChatParent, messageTitle(m), m, isGroupId(openChatId), myContacts, openChatNames, reactionLines(m))
  discard SetFocus(hwndMessageList)

proc runMessageAction(acao: AcaoMsg, alvos: seq[MsgUi], emoji = "") =
  let grupo = isGroupId(openChatId)
  case acao
  of amDados: showMessage(alvos[0])
  of amResponder: startReply(alvos[0])
  of amResponderPrivado: replyPrivately(alvos[0])
  of amIrRespondida:
    discard SetFocus(hwndMessageList)
    goToRepliedMessage(alvos[0])
  of amAbrirConversa: discard openAuthorChat(alvos[0])
  of amAbrirLink: openMessageLink(alvos[0])
  of amConfirmarLinks:
    discard definirConfirmarAbertura(true)
    falar(t("Vou voltar a perguntar antes de abrir links.", "I'll ask again before opening links.", "Volveré a preguntar antes de abrir enlaces."))
  of amCopiar:
    if copiarMsgs(hwndChatParent, alvos) and selIds.len > 0:
      limparSel()
      redrawMarks()
  of amReagir:
    if emoji.len == 0:
      let cur = minhaReacaoNaMsg(alvos[0].reacoes)
      if cur.len > 0: reactToSelectedWith("")
      else: reagirMsg(openChatId, alvos[0].id, "")
    else:
      reactToSelectedWith(emoji)
  of amEncaminhar: forwardTargets()
  of amFixar:
    fixarMsg(hwndChatParent, openChatId, alvos[0])
    refreshPinnedUi()
    redrawMessagesById(@[alvos[0].id])
  of amFavoritar:
    favoritarMsgs(openChatId, alvos)
    if selIds.len > 0:
      limparSel()
      redrawMarks()
    else:
      redrawMessagesById(@[alvos[0].id])
  of amEditar: startEdit(alvos[0])
  of amVisualizar: viewMedia(alvos[0])
  of amOpenDocument: openDocument(alvos[0])
  of amConversarContato:
    if not chatWithMessageContact(alvos[0]): discard SetFocus(hwndMessageList)
  of amAdicionarContato: addMessageContact(alvos[0])
  of amAbrirEnquete: abrirEnquete(alvos[0].id, openChatId)
  of amOpenMuse:
    enviarComando(CMD_PREPARE_MUSE)
    falar(t("Verificando o Muse...", "Checking Muse...", "Comprobando Muse..."))
  of amTranscrever: transcribeSelectedMessage()
  of amSalvar: salvarMidia(alvos[0])
  of amApagar: deleteTargets()
  of amTentarNovamente: retryFailedMessage(alvos[0])
  of amNenhuma: discard

proc saveTargetMedia*() =
  ## Ctrl+S: the file of the selected message, one at a time.
  let targets = targetMessages()
  if targets.len > 1:
    falar(t("Salve um arquivo por vez.", "Save one file at a time.", "Guarda un archivo a la vez."))
  elif targets.len == 0 or amSalvar notin acoesDisponiveis(targets, isGroupId(openChatId)):
    falar(t("Esta mensagem não tem arquivo para salvar.", "This message has no file to save.",
            "Este mensaje no tiene archivo para guardar."))
  else:
    salvarMidia(targets[0], hwndChatParent)
    discard SetFocus(hwndMessageList)

proc pressMessageButton*(action: AcaoMsg) =
  ## A button of the focused message. The focus stays in it when the action does not take it to another place.
  let m = focusedMessage()
  let button = GetFocus()
  if action notin messageButtons(m, isGroupId(openChatId), openChatId.endsWith("@newsletter"),
                               openMuse = shouldShowMuseButton(openChatId, m.texto, museAvailable)): return
  runMessageAction(action, @[m])
  refreshMessageButtons()
  if action in {amAdicionarContato, amAbrirLink, amVisualizar, amOpenDocument, amSalvar, amTentarNovamente}:
    discard SetFocus(if button in visibleMessageButtons(): button else: hwndMessageList)

proc openMessageMenu*() =
  ## Tecla Aplicação: opções iguais ao WhatsApp (regras em message_popup.acoesDisponiveis).
  let alvos = targetMessages()
  if alvos.len == 0: return
  let grupo = isGroupId(openChatId)
  var emoji = ""
  soAcoesDeCanal = openChatId.endsWith("@newsletter")
  let acao = escolherAcaoMsg(hwndChatParent, alvos, grupo, emoji,
                             contatoSalvo = alvos.len == 1 and msgEhContato(alvos[0]) and messageContactsSaved(alvos[0]),
                             openMuse = alvos.len == 1 and shouldShowMuseButton(openChatId, alvos[0].texto, museAvailable))
  runMessageAction(acao, alvos, emoji)
  if acao in {amAdicionarContato, amDados, amConfirmarLinks, amCopiar, amReagir, amFixar, amFavoritar, amVisualizar, amOpenDocument, amTranscrever, amSalvar, amNenhuma}:
    discard SetFocus(hwndMessageList)

proc onMusePrepared*(ready: bool) =
  if ready:
    openChat(MUSE_BOT_JID, "Muse")
    falar(t("Conversa com Muse.", "Chat with Muse.", "Chat con Muse."))
  else:
    let msg = t(
      "O Muse ainda não foi configurado nesta conta.\n\n" &
      "No WhatsApp oficial (celular ou WhatsApp Web), abra a mensagem do WhatsApp e toque em \"Começar\" para concluir a configuração inicial da conta e do e-mail.\n\n" &
      "Depois de concluir lá, o Muse funcionará normalmente aqui no LiteZapp.",
      "Muse is not set up on this account yet.\n\n" &
      "In the official WhatsApp app (phone or WhatsApp Web), open the WhatsApp message and tap \"Get started\" to complete the initial account and email setup.\n\n" &
      "Once completed there, Muse will work normally here in LiteZapp.",
      "Muse aún no está configurado en esta cuenta.\n\n" &
      "En WhatsApp oficial (teléfono o WhatsApp Web), abre el mensaje de WhatsApp y pulsa \"Comenzar\" para completar la configuración inicial de la cuenta y el correo.\n\n" &
      "Una vez completado allí, Muse funcionará normalmente aquí en LiteZapp.")
    discard MessageBoxW(hwndChatParent, msg, "Muse", MB_OK or MB_ICONINFORMATION)
    if hwndMessageList != 0: discard SetFocus(hwndMessageList)

contactsAreSaved = messageContactsSaved
