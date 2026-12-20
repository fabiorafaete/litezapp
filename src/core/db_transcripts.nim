## Transcripts of voice messages.

import db_open, db_sqlcipher, message_kinds

proc salvarTranscricaoBanco*(msgId, texto: string): bool =
  if msgId.len == 0 or texto.len == 0: return false
  if not abrirBancoEscritaAux(): return false
  try:
    emTransacao:
      let st = preparar("UPDATE mensagens SET transcricao = ? WHERE id = ?")
      try:
        liga(st, 1, texto)
        liga(st, 2, msgId)
        executar(st)
      finally:
        fim(st)
    result = true
  except Exception:
    fecharBanco()
    result = false

proc lerTranscricaoBanco*(msgId: string): string =
  if msgId.len == 0: return ""
  if not abrirBancoLeitura(): return ""
  try:
    let st = preparar("SELECT transcricao FROM mensagens WHERE id = ? LIMIT 1")
    try:
      liga(st, 1, msgId)
      if passo(st) == SQLITE_ROW: result = col(st, 0)
    finally:
      fim(st)
  except Exception:
    fecharBanco()
    result = ""

proc savePendingTranscripts*(ids: openArray[string], keepOld: bool): bool =
  ## What was not transcribed before the program closed. keepOld: the list of the last time was not resumed yet.
  ## The interface has a read-only connection open, so it is closed first: call this only when leaving.
  fecharBanco()
  if not abrirBancoEscritaAux(): return false
  try:
    emTransacao:
      if not keepOld: execSql("DELETE FROM pending_transcripts;")
      for id in ids:
        let st = preparar("INSERT OR IGNORE INTO pending_transcripts (msg_id) VALUES (?)")
        try:
          liga(st, 1, id)
          executar(st)
        finally:
          fim(st)
    result = true
  except Exception:
    result = false
  fecharBanco()

proc pendingTranscripts*(): seq[tuple[msgId, chatId: string]] =
  ## Left from the last time, oldest first. A deleted message, or one that already has its text, does not come.
  if not abrirBancoLeitura(): return
  try:
    let st = preparar("SELECT m.id, m.chat_id FROM pending_transcripts p JOIN mensagens m ON m.id = p.msg_id " &
                      "WHERE m.transcricao = '' AND m.texto <> ? ORDER BY m.t")
    try:
      liga(st, 1, DELETED_TEXT)
      while passo(st) == SQLITE_ROW: result.add (col(st, 0), col(st, 1))
    finally:
      fim(st)
  except Exception:
    fecharBanco()
