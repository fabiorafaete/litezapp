## Reads chats and contacts from session.db (whatsmeow) when the local database has none yet.

import std/[os, strutils, tables, hashes, sets, times, json]
import db_sqlcipher

type
  SessaoChatMeta* = object
    jid*: string
    t*: int64
    arquivada*: bool
    fixada*: bool
    silenciadaAte*: int64

  SessaoContatoMeta* = object
    jid*: string
    nomeSalvo*: string
    nomePerfil*: string

proc lerDadosSessaoDb*(dbSessaoPath: string): tuple[
    lidMap: seq[(string, string)],
    chats: seq[SessaoChatMeta],
    contatos: seq[SessaoContatoMeta]] =
  ## Lê em modo somente leitura tabelas existentes em `session.db` (whatsmeow) caso `litezapp.db`
  ## ainda não possua conversas gravadas (ex.: sessão já pareada antes da persistência de chats).
  if dbSessaoPath.len == 0 or not fileExists(dbSessaoPath): return
  if api.lib == nil and carregarApi().len > 0: return
  var dbS: PDb = nil
  if api.cAbrir(dbSessaoPath.cstring, addr dbS, 1'i32, nil) != 0 or dbS == nil:
    if dbS != nil: discard api.cFechar(dbS)
    return
  defer: discard api.cFechar(dbS)
  var errExec: cstring = nil
  discard api.cExec(dbS, "PRAGMA busy_timeout = 400;", nil, nil, addr errExec)
  if errExec != nil: api.cLiberar(errExec)

  template comConsulta(sqlTxt: string, corpo: untyped) =
    block:
      var st {.inject.}: PStmt = nil
      if api.cPreparar(dbS, sqlTxt.cstring, -1'i32, addr st, nil) == 0 and st != nil:
        try:
          while api.cPasso(st) == SQLITE_ROW:
            corpo
        finally:
          discard api.cFinalizar(st)

  comConsulta("SELECT lid, pn FROM whatsmeow_lid_map"):
    let l = $api.cColTexto(st, 0)
    let p = $api.cColTexto(st, 1)
    if l.len > 0 and p.len > 0: result.lidMap.add((l, p))

  var porJid = initTable[string, SessaoChatMeta]()
  comConsulta("SELECT their_jid, MAX(timestamp, COALESCE(sender_timestamp, 0)) FROM whatsmeow_privacy_tokens"):
    let j = $api.cColTexto(st, 0)
    let ts = api.cColInt(st, 1)
    if j.len > 0:
      var cm = porJid.getOrDefault(j, SessaoChatMeta(jid: j))
      if ts > cm.t: cm.t = ts
      porJid[j] = cm

  comConsulta("SELECT chat_jid, archived, pinned, muted_until FROM whatsmeow_chat_settings"):
    let j = $api.cColTexto(st, 0)
    if j.len > 0:
      var cm = porJid.getOrDefault(j, SessaoChatMeta(jid: j))
      cm.arquivada = api.cColInt(st, 1) != 0
      cm.fixada = api.cColInt(st, 2) != 0
      cm.silenciadaAte = api.cColInt(st, 3)
      porJid[j] = cm

  comConsulta("SELECT DISTINCT chat_jid FROM whatsmeow_message_secrets"):
    let j = $api.cColTexto(st, 0)
    if j.len > 0 and not porJid.hasKey(j):
      porJid[j] = SessaoChatMeta(jid: j)

  for _, cm in porJid:
    result.chats.add cm

  comConsulta("SELECT their_jid, COALESCE(full_name,''), COALESCE(first_name,''), COALESCE(push_name,''), COALESCE(business_name,'') FROM whatsmeow_contacts"):
    let j = $api.cColTexto(st, 0)
    let full = $api.cColTexto(st, 1)
    let first = $api.cColTexto(st, 2)
    let push = $api.cColTexto(st, 3)
    let biz = $api.cColTexto(st, 4)
    if j.len > 0:
      let salvo = if full.strip().len > 0: full.strip() else: first.strip()
      let perf = if biz.strip().len > 0: biz.strip() else: push.strip()
      result.contatos.add SessaoContatoMeta(jid: j, nomeSalvo: salvo, nomePerfil: perf)
