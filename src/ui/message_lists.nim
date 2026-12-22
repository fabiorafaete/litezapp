## Lists of messages outside their chat: the starred ones, and the media, links and documents of a chat. Enter goes to
## the message in its chat.

import winim/lean
import std/[sets, strutils, tables, times]
import accessibility, wppapi, message_tools, message_kinds, chat_list, contact_details, i18n
from db_starred import ChatFileKind
from call_texts import duracaoPorExtenso
from contact_rules import digitosTelefone
from phone_numbers import formatarFoneLimpo
import chat_list_state, chat_opening, chat_windows, open_chat_state, pinned_messages

type ListedMessage = tuple[chatId, msgId, row: string]

proc chatTitle(id: string): string =
  ## A starred message may be from a chat that left the list: then its number, when it has one.
  let i = chats.find(id)
  if i >= 0: return chats[i].name
  let number = digitosTelefone(id)
  if not isGroupId(id) and number.len >= 8: formatarFoneLimpo(number)
  else: t("conversa fora da lista", "chat not in the list", "chat fuera de la lista")

proc rowOf(found: LocalMessage, m: MsgUi, withChat: bool): string =
  ## "Ana, in Family: Hi — 12/03/2026 15:03". The chat only in the list that mixes chats.
  let chat = chatTitle(found.chatId)
  result = if m.euMesmo: t("Você", "You", "Tú") else: m.remetente
  if withChat:
    if isGroupId(found.chatId): result.add t(", em ", ", in ", ", en ") & chat
    elif m.euMesmo: result.add t(", para ", ", to ", ", a ") & chat
    else: result = chat
  result.add ": " & displayText(m.tipo, m.texto).splitWhitespace().join(" ")
  if m.duracao > 0: result.add ", " & duracaoPorExtenso(m.duracao)
  if found.time > 0:
    let sentAt = fromUnix(found.time).local
    result.add " — " & shortDate(sentAt) & " " & sentAt.format("HH:mm")

proc listed(found: seq[LocalMessage], withChat: bool): seq[ListedMessage] =
  var names: Table[string, string]
  for one in found:
    let i = chats.find(one.chatId)
    if i >= 0 and chats[i].locked and not lockedMode and one.chatId != openChatId: continue   # a locked chat stays hidden
    for m in parseMessages(one.payload, names):
      if not ehApagada(m): result.add (one.chatId, m.id, rowOf(one, m, withChat))

proc rows(messages: seq[ListedMessage]): seq[string] =
  for m in messages: result.add m.row

proc goTo(target: ListedMessage) =
  if target.chatId != openChatId:
    if not openChat(target.chatId, chatTitle(target.chatId)): return
    loadLocalHistory()
  goToMessage(target.msgId)

proc openStarredMessages*() =
  let messages = listed(starredLocal(), withChat = true)
  if messages.len == 0:
    falar(if favoritas.len > 0: t("As suas mensagens favoritas não estão neste computador.",
                                  "Your starred messages are not on this computer.",
                                  "Tus mensajes destacados no están en este ordenador.")
          else: t("Nenhuma mensagem favorita. Para favoritar, use a tecla Aplicação na mensagem.",
                  "No starred messages. To star one, press the Applications key on the message.",
                  "Ningún mensaje destacado. Para destacar uno, usa la tecla Aplicaciones en el mensaje."))
    return
  # The phone may have older ones that were never downloaded here: the title says how many are shown.
  let count = if messages.len < favoritas.len: $messages.len & t(" de ", " of ", " de ") & $favoritas.len
              else: $messages.len
  var chosen = -1
  mostrarListaAcionavel(hwndChatParent, t("Mensagens favoritas", "Starred messages", "Mensajes destacados") & " (" & count & ")",
    rows(messages), proc (dlg: HWND, i: int): tuple[fechar: bool, novoTexto: string] =
      chosen = i
      (true, ""))
  if chosen >= 0: goTo(messages[chosen])

proc pickChatFile*(parent: HWND, chatId, chatName: string): proc () =
  ## Media, links and documents of a chat, one list each. Returns how to go to the message chosen (nil = none), for the
  ## caller to run after closing its own window.
  var lists: seq[seq[ListedMessage]]
  var sections: seq[SecaoLista]
  for (kind, name) in [(cfMedia, t("Fotos e vídeos", "Photos and videos", "Fotos y vídeos")),
                       (cfLinks, t("Links", "Links", "Enlaces")),
                       (cfDocuments, t("Documentos", "Documents", "Documentos"))]:
    let messages = listed(chatFilesLocal(chatId, kind), withChat = false)
    if messages.len == 0: continue
    lists.add messages
    sections.add SecaoLista(nome: name & " (" & $messages.len & ")", textos: rows(messages))
  if sections.len == 0:
    falar(t("Nenhuma mídia, link ou documento desta conversa neste computador.",
            "No media, links or documents of this chat on this computer.",
            "Ningún archivo, enlace o documento de este chat en este ordenador."))
    return nil
  var chosen: ListedMessage
  mostrarSecoesAcionaveis(parent, t("Mídia, links e documentos", "Media, links and documents", "Multimedia, enlaces y documentos") &
                          ": " & chatName, sections,
    proc (dlg: HWND, section, i: int): tuple[fechar: bool, novoTexto: string] =
      chosen = lists[section][i]
      (true, ""))
  if chosen.msgId.len > 0: result = proc () = goTo(chosen)
