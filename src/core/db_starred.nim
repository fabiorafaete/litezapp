## Starred messages: which ones they are (the messages themselves stay in their own table), and the lists that show
## starred messages and the media, links and documents of a chat.

import std/sets
import app_data, db_messages, db_sqlcipher

type
  StoredMessage* = tuple[chatId: string, msg: MsgInfo]
  ChatFileKind* = enum cfMedia, cfLinks, cfDocuments

const LIST_LIMIT = 500     ## rows of each list, the newest first

proc saveStarred*(msgId, chatId: string, starred: bool) =
  if msgId.len == 0: return
  let st = preparar(if starred: "INSERT OR REPLACE INTO favoritas (msg_id, chat_id) VALUES (?, ?)"
                    else: "DELETE FROM favoritas WHERE msg_id = ?")
  try:
    liga(st, 1, msgId)
    if starred: liga(st, 2, chatId)
    executar(st)
  finally:
    fim(st)

proc starredIds*(): HashSet[string] =
  let st = preparar("SELECT msg_id FROM favoritas")
  try:
    while passo(st) == SQLITE_ROW: result.incl col(st, 0)
  finally:
    fim(st)

proc starredMessages*(): seq[StoredMessage] =
  ## The ones this computer has, the newest first. Older ones may exist only on the phone.
  messagesWhere("id IN (SELECT msg_id FROM favoritas)", "", LIST_LIMIT)

proc chatFiles*(chatId: string, kind: ChatFileKind): seq[StoredMessage] =
  ## Photos and videos, messages with a link, or documents of a chat, the newest first.
  messagesWhere("chat_id = ? AND " & (case kind
    of cfMedia: "(tipo IN ('image', 'video', 'ptv', 'gif') OR (tipo IN ('', 'chat') AND texto IN ('Imagem', 'Vídeo')))"
    of cfLinks: "(instr(texto, 'http://') > 0 OR instr(texto, 'https://') > 0 OR instr(texto, 'www.') > 0)"
    of cfDocuments: "tipo = 'document'"), chatId, LIST_LIMIT)
