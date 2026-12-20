## Status receipts and deletions that still have to reach the server.

import db_sqlcipher, db_status

proc marcarStatusVistoBanco*(statusId, authorJid: string, enfileirarRecibo = true, agora: int64 = 0) =
  if db == nil or statusId.len == 0: return
  let tAgora = agoraUnixStatus(agora)
  emTransacao:
    let stUp = preparar("UPDATE status_meta SET is_viewed = 1 WHERE status_id = ?")
    try:
      liga(stUp, 1, statusId)
      executar(stUp)
    finally:
      fim(stUp)
    if enfileirarRecibo and authorJid.len > 0:
      let stIns = preparar("""
        INSERT OR IGNORE INTO status_vistos_pendentes (status_id, author_jid, tentativas, criado_em, prox_tentativa)
        VALUES (?, ?, 0, ?, 0)
      """)
      try:
        liga(stIns, 1, statusId)
        liga(stIns, 2, authorJid)
        liga(stIns, 3, tAgora)
        executar(stIns)
      finally:
        fim(stIns)

proc confirmarReciboStatusBanco*(statusId: string) =
  if db == nil or statusId.len == 0: return
  emTransacao:
    let st = preparar("DELETE FROM status_vistos_pendentes WHERE status_id = ?")
    try:
      liga(st, 1, statusId)
      executar(st)
    finally:
      fim(st)

proc adiarReciboStatusBanco*(statusId: string, proxTentativa: int64, maxTentativas = 12) =
  if db == nil or statusId.len == 0: return
  emTransacao:
    let st = preparar("UPDATE status_vistos_pendentes SET tentativas = tentativas + 1, prox_tentativa = ? WHERE status_id = ?")
    try:
      liga(st, 1, proxTentativa)
      liga(st, 2, statusId)
      executar(st)
    finally:
      fim(st)
    let stPrune = preparar("DELETE FROM status_vistos_pendentes WHERE status_id = ? AND tentativas >= ?")
    try:
      liga(stPrune, 1, statusId)
      liga(stPrune, 2, int64(maxTentativas))
      executar(stPrune)
    finally:
      fim(stPrune)

proc listarRecibosStatusPendentesBanco*(limite = 5, agora: int64 = 0): seq[tuple[statusId, authorJid: string]] =
  if db == nil: return
  let tAgora = agoraUnixStatus(agora)
  let st = preparar("""
    SELECT status_id, author_jid FROM status_vistos_pendentes
    WHERE prox_tentativa <= ?
    ORDER BY criado_em ASC
    LIMIT ?
  """)
  try:
    liga(st, 1, tAgora)
    liga(st, 2, int64(limite))
    while passo(st) == SQLITE_ROW:
      result.add (col(st, 0), col(st, 1))
  finally:
    fim(st)

proc enfileirarRemocaoStatusBanco*(statusId: string, agora: int64 = 0) =
  ## Remove do cache local imediatamente e registra a exclusão para envio/retentativa ao servidor.
  if db == nil or statusId.len == 0: return
  let tAgora = agoraUnixStatus(agora)
  emTransacao:
    for sql in ["DELETE FROM status_meta WHERE status_id = ?", "DELETE FROM status_vistos_pendentes WHERE status_id = ?"]:
      let stDel = preparar(sql)
      try:
        liga(stDel, 1, statusId)
        executar(stDel)
      finally:
        fim(stDel)
    let stIns = preparar("""
      INSERT OR IGNORE INTO status_remocoes_pendentes (status_id, tentativas, criado_em, prox_tentativa)
      VALUES (?, 0, ?, 0)
    """)
    try:
      liga(stIns, 1, statusId)
      liga(stIns, 2, tAgora)
      executar(stIns)
    finally:
      fim(stIns)
  apagarMidiasStatusEmDisco(@[statusId])

proc confirmarRemocaoStatusBanco*(statusId: string) =
  if db == nil or statusId.len == 0: return
  emTransacao:
    let st = preparar("DELETE FROM status_remocoes_pendentes WHERE status_id = ?")
    try:
      liga(st, 1, statusId)
      executar(st)
    finally:
      fim(st)

proc adiarRemocaoStatusBanco*(statusId: string, proxTentativa: int64, maxTentativas = 120) =
  if db == nil or statusId.len == 0: return
  emTransacao:
    let st = preparar("UPDATE status_remocoes_pendentes SET tentativas = tentativas + 1, prox_tentativa = ? WHERE status_id = ?")
    try:
      liga(st, 1, proxTentativa)
      liga(st, 2, statusId)
      executar(st)
    finally:
      fim(st)
    let stPrune = preparar("DELETE FROM status_remocoes_pendentes WHERE status_id = ? AND tentativas >= ?")
    try:
      liga(stPrune, 1, statusId)
      liga(stPrune, 2, int64(maxTentativas))
      executar(stPrune)
    finally:
      fim(stPrune)

proc listarRemocoesStatusPendentesBanco*(limite = 5, agora: int64 = 0): seq[string] =
  if db == nil: return
  let tAgora = agoraUnixStatus(agora)
  let st = preparar("""
    SELECT status_id FROM status_remocoes_pendentes
    WHERE prox_tentativa <= ?
    ORDER BY criado_em ASC
    LIMIT ?
  """)
  try:
    liga(st, 1, tAgora)
    liga(st, 2, int64(limite))
    while passo(st) == SQLITE_ROW:
      result.add col(st, 0)
  finally:
    fim(st)
