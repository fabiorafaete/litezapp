## Sync progress of each chat, and which chats had their old history requested.

import std/[tables, hashes]
import db_sqlcipher

proc histCarregar*(): seq[string] =
  ## Conversas cujo histórico já foi baixado até o começo.
  let st = preparar("SELECT chat_id FROM hist_completo")
  try:
    while passo(st) == SQLITE_ROW: result.add col(st, 0)
  finally:
    fim(st)

proc histMarcar*(chatId: string) =
  emTransacao:
    let st = preparar("INSERT OR REPLACE INTO hist_completo (chat_id) VALUES (?)")
    try:
      liga(st, 1, chatId)
      executar(st)
    finally:
      fim(st)

proc syncCarregar*(): Table[string, int64] =
  result = initTable[string, int64]()
  let st = preparar("SELECT chat_id, ultimo_t FROM sync_estado")
  try:
    while passo(st) == SQLITE_ROW: result[col(st, 0)] = colI(st, 1)
  finally:
    fim(st)

proc syncSalvar*(t: Table[string, int64]) =
  emTransacao:
    let st = preparar("INSERT OR REPLACE INTO sync_estado (chat_id, ultimo_t) VALUES (?, ?)")
    try:
      for id, v in t:
        liga(st, 1, id)
        liga(st, 2, v)
        executar(st)
    finally:
      fim(st)

proc syncLimpar*() =
  emTransacao:
    execSql("DELETE FROM sync_estado; DELETE FROM hist_completo; DELETE FROM meta WHERE k = 'lista_chats';")
