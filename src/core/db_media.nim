## Downloaded media (only the relative path), media still to download and titles of link videos.

import std/[os, base64]
import media_storage, db_open, db_sqlcipher

type
  RegMidia* = object
    msgId*, chatId*, categoria*, caminho*: string
    bytes*: int64

proc registrarMidias*(regs: seq[RegMidia]) =
  if regs.len == 0: return
  emTransacao:
    let st = preparar("INSERT OR REPLACE INTO midias (msg_id, chat_id, categoria, caminho, bytes) " &
                      "VALUES (?, ?, ?, ?, ?)")
    try:
      for r in regs:
        liga(st, 1, r.msgId)
        liga(st, 2, r.chatId)
        liga(st, 3, r.categoria)
        liga(st, 4, r.caminho)
        liga(st, 5, r.bytes)
        executar(st)
    finally:
      fim(st)

proc caminhoMidia*(msgId: string): string =
  ## Caminho relativo registrado para a mensagem ("" se não houver).
  let st = preparar("SELECT caminho FROM midias WHERE msg_id = ?")
  try:
    liga(st, 1, msgId)
    if passo(st) == SQLITE_ROW: result = col(st, 0)
  finally:
    fim(st)

type
  RegMidiaProto* = object
    msgId*: string
    chatId*: string
    mime*: string
    proto*: string

proc registrarMidiaProtos*(regs: seq[RegMidiaProto]) =
  if regs.len == 0: return
  emTransacao:
    let st = preparar("INSERT OR REPLACE INTO midia_protos (msg_id, chat_id, mime, proto_b64) " &
                      "VALUES (?, ?, ?, ?)")
    try:
      for r in regs:
        if r.msgId.len == 0 or r.proto.len == 0: continue
        liga(st, 1, r.msgId)
        liga(st, 2, r.chatId)
        liga(st, 3, r.mime)
        liga(st, 4, encode(r.proto))
        executar(st)
    finally:
      fim(st)

proc carregarMidiaProto*(msgId: string): tuple[achou: bool, chatId, mime, proto: string] =
  if msgId.len == 0: return
  let st = preparar("SELECT chat_id, mime, proto_b64 FROM midia_protos WHERE msg_id = ?")
  try:
    liga(st, 1, msgId)
    if passo(st) == SQLITE_ROW:
      let b64 = col(st, 2)
      if b64.len > 0:
        try:
          result.proto = decode(b64)
          result.chatId = col(st, 0)
          result.mime = col(st, 1)
          result.achou = result.proto.len > 0
        except CatchableError:
          discard
  finally:
    fim(st)

proc apagarMidiasDoChat*(chatId: string): int =
  ## Apaga do disco os arquivos de mídia da conversa e os registros deles. Devolve quantos arquivos saíram.
  var caminhos: seq[string]
  let st = preparar("SELECT caminho FROM midias WHERE chat_id = ?")
  try:
    liga(st, 1, chatId)
    while passo(st) == SQLITE_ROW: caminhos.add col(st, 0)
  finally:
    fim(st)
  for c in caminhos:
    try:
      let arq = pastaMidia() / c
      if fileExists(arq):
        removeFile(arq)
        inc result
    except Exception: discard
  emTransacao:
    let st2 = preparar("DELETE FROM midias WHERE chat_id = ?")
    try:
      liga(st2, 1, chatId)
      executar(st2)
    finally:
      fim(st2)

proc guardarTituloVideo*(url, titulo: string) =
  ## Só o endereço e o título: o vídeo nunca é guardado.
  if url.len == 0 or titulo.len == 0: return
  let st = preparar("INSERT OR REPLACE INTO titulos_video (url, titulo) VALUES (?, ?)")
  try:
    liga(st, 1, url)
    liga(st, 2, titulo)
    executar(st)
  finally:
    fim(st)

proc lerTitulosVideo*(urls: seq[string]): seq[(string, string)] =
  ## Para a thread da interface: os títulos já conhecidos desses endereços.
  if urls.len == 0 or not abrirBancoLeitura(): return
  try:
    let st = preparar("SELECT titulo FROM titulos_video WHERE url = ?")
    try:
      for u in urls:
        liga(st, 1, u)
        if passo(st) == SQLITE_ROW: result.add (u, col(st, 0))
        discard api.cReset(st)
    finally:
      fim(st)
  except Exception:
    fecharBanco()
