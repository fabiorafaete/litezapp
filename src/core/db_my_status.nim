## My Status: who saw it, who reacted and who it was sent to.

import std/[strutils, json]
import db_sqlcipher

proc registrarReacaoMeuStatusBanco*(statusId, jid, nome, emoji: string, t: int64) =
  if db == nil or statusId.len == 0 or jid.len == 0: return
  var atualStr = ""
  let stSel = preparar("SELECT reacoes_json FROM status_meta WHERE status_id = ?")
  try:
    liga(stSel, 1, statusId)
    if passo(stSel) == SQLITE_ROW: atualStr = col(stSel, 0)
  finally:
    fim(stSel)
  var arr = newJArray()
  if atualStr.len > 0:
    try:
      let j = parseJson(atualStr)
      if j.kind == JArray: arr = j
    except Exception: discard
  let jidLow = jid.strip().toLowerAscii()
  var nova = newJArray()
  for it in arr:
    if it.kind == JObject and it{"jid"}.getStr("").strip().toLowerAscii() == jidLow:
      continue
    nova.add it
  if emoji.len > 0:
    nova.add(%* {"jid": jid, "name": nome, "emoji": emoji, "t": t})
  emTransacao:
    let stUp = preparar("UPDATE status_meta SET reacoes_json = ? WHERE status_id = ?")
    try:
      liga(stUp, 1, $nova)
      liga(stUp, 2, statusId)
      executar(stUp)
    finally:
      fim(stUp)

proc registrarVistoMeuStatusBanco*(statusId, jid, nome: string, t: int64): int =
  ## Quem viu um Status MEU (recibo de leitura). Uma entrada por pessoa (a primeira vez vale); o contador
  ## de visualizações acompanha a lista. Devolve o total, ou -1 se o Status não é meu / não existe.
  result = -1
  if db == nil or statusId.len == 0 or jid.len == 0: return
  var atualStr = ""
  var meu = false
  let stSel = preparar("SELECT vistos_json, from_me FROM status_meta WHERE status_id = ?")
  try:
    liga(stSel, 1, statusId)
    if passo(stSel) == SQLITE_ROW:
      atualStr = col(stSel, 0)
      meu = colI(stSel, 1) != 0
  finally:
    fim(stSel)
  if not meu: return
  var arr = newJArray()
  if atualStr.len > 0:
    try:
      let j = parseJson(atualStr)
      if j.kind == JArray: arr = j
    except Exception: discard
  let jidLow = jid.strip().toLowerAscii()
  for it in arr:
    if it.kind == JObject and it{"jid"}.getStr("").strip().toLowerAscii() == jidLow:
      return arr.len   # já registrado
  arr.add(%* {"jid": jid, "name": nome, "t": t})
  emTransacao:
    let stUp = preparar("UPDATE status_meta SET vistos_json = ?, view_count = ? WHERE status_id = ?")
    try:
      liga(stUp, 1, $arr)
      liga(stUp, 2, int64(arr.len))
      liga(stUp, 3, statusId)
      executar(stUp)
    finally:
      fim(stUp)
  result = arr.len

proc vistosMeuStatusBanco*(statusId: string): tuple[vistos, reacoes: string] =
  ## Listas JSON de quem viu e de quem curtiu um Status meu.
  if db == nil or statusId.len == 0: return
  let st = preparar("SELECT vistos_json, reacoes_json FROM status_meta WHERE status_id = ?")
  try:
    liga(st, 1, statusId)
    if passo(st) == SQLITE_ROW: result = (col(st, 0), col(st, 1))
  finally:
    fim(st)

proc gravarDestinatariosStatusBanco*(statusId: string, destinatarios: seq[string]) =
  if db == nil or statusId.len == 0: return
  emTransacao:
    let st = preparar("UPDATE status_meta SET destinatarios = ? WHERE status_id = ?")
    try:
      liga(st, 1, destinatarios.join(","))
      liga(st, 2, statusId)
      executar(st)
    finally:
      fim(st)

proc destinatariosStatusBanco*(statusId: string): seq[string] =
  ## Para quem o Status foi publicado (vazio = a privacidade do servidor na hora).
  if db == nil or statusId.len == 0: return
  let st = preparar("SELECT destinatarios FROM status_meta WHERE status_id = ?")
  try:
    liga(st, 1, statusId)
    if passo(st) == SQLITE_ROW:
      for d in col(st, 0).split(','):
        if d.strip().len > 0: result.add d.strip()
  finally:
    fim(st)
