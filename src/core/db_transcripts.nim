## Transcripts of voice messages.

import db_open, db_sqlcipher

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
