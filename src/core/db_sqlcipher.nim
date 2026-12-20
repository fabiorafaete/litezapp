## SQLCipher access: loads sqlcipher.dll, runs commands and controls transactions.
## Each thread has its own connection, so the state here is threadvar. It never falls back to a common sqlite3.dll.

import std/[os, strutils, tables, dynlib, hashes, sets, times, json]
import i18n

const
  LIB_SQLCIPHER* = "sqlcipher.dll"
  SQLITE_ROW* = 100.cint
  SQLITE_DONE = 101.cint

type
  PDb* = pointer
  PStmt* = pointer

  ApiSql* = object
    lib*: LibHandle
    cAbrir*: proc (arq: cstring, db: ptr PDb, flags: cint, vfs: cstring): cint {.cdecl, gcsafe.}
    cFechar*: proc (db: PDb): cint {.cdecl, gcsafe.}
    cExec*: proc (db: PDb, sql: cstring, cb: pointer, arg: pointer, err: ptr cstring): cint {.cdecl, gcsafe.}
    cPreparar*: proc (db: PDb, sql: cstring, n: cint, st: ptr PStmt, resto: ptr cstring): cint {.cdecl, gcsafe.}
    cPasso*: proc (st: PStmt): cint {.cdecl, gcsafe.}
    cReset*: proc (st: PStmt): cint {.cdecl, gcsafe.}
    cFinalizar*: proc (st: PStmt): cint {.cdecl, gcsafe.}
    cLigaTexto*: proc (st: PStmt, i: cint, v: cstring, n: cint, destrutor: pointer): cint {.cdecl, gcsafe.}
    cLigaInt*: proc (st: PStmt, i: cint, v: int64): cint {.cdecl, gcsafe.}
    cColTexto*: proc (st: PStmt, i: cint): cstring {.cdecl, gcsafe.}
    cColInt*: proc (st: PStmt, i: cint): int64 {.cdecl, gcsafe.}
    cErro*: proc (db: PDb): cstring {.cdecl, gcsafe.}
    cLiberar*: proc (p: pointer) {.cdecl, gcsafe.}

var
  api* {.threadvar.}: ApiSql
  db* {.threadvar.}: PDb
  hashesChat* {.threadvar.}: Table[string, Hash]
  loteAberto {.threadvar.}: bool   ## há uma transação de lote aberta nesta conexão (abrirLoteBanco)

template carregarSimbolo(campo: untyped, nome: string, faltando: var string) =
  api.campo = cast[typeof(api.campo)](symAddr(api.lib, nome))
  if api.campo == nil: faltando.add nome & " "

when defined(windows):
  proc loadLibExW(lpLibFileName: WideCString, hFile: pointer, dwFlags: uint32): LibHandle
    {.stdcall, dynlib: "kernel32", importc: "LoadLibraryExW".}

proc carregarApi*(): string =
  ## "" = ok; senão, mensagem de erro.
  if api.lib != nil: return ""
  let appDir = getAppDir()
  let cands = [
    appDir / "bin" / LIB_SQLCIPHER,
    appDir / LIB_SQLCIPHER,
    parentDir(appDir) / "bin" / LIB_SQLCIPHER,
    LIB_SQLCIPHER
  ]
  for caminho in cands:
    when defined(windows):
      if isAbsolute(caminho) and fileExists(caminho):
        api.lib = loadLibExW(newWideCString(caminho), nil, 0x00000008'u32)
    if api.lib == nil:
      api.lib = loadLib(caminho)
    if api.lib != nil: break
  if api.lib == nil:
    return t("Falta o arquivo ", "The file ", "Falta el archivo ") & LIB_SQLCIPHER &
           t(" na pasta bin/ ou ao lado do programa. Ele é necessário para guardar suas conversas com criptografia.",
             " is missing from the bin/ folder or next to the program. It is needed to store your chats with encryption.",
             " en la carpeta bin/ o junto al programa. Es necesario para guardar tus chats con cifrado.")
  var faltando = ""
  carregarSimbolo(cAbrir, "sqlite3_open_v2", faltando)
  carregarSimbolo(cFechar, "sqlite3_close_v2", faltando)
  carregarSimbolo(cExec, "sqlite3_exec", faltando)
  carregarSimbolo(cPreparar, "sqlite3_prepare_v2", faltando)
  carregarSimbolo(cPasso, "sqlite3_step", faltando)
  carregarSimbolo(cReset, "sqlite3_reset", faltando)
  carregarSimbolo(cFinalizar, "sqlite3_finalize", faltando)
  carregarSimbolo(cLigaTexto, "sqlite3_bind_text", faltando)
  carregarSimbolo(cLigaInt, "sqlite3_bind_int64", faltando)
  carregarSimbolo(cColTexto, "sqlite3_column_text", faltando)
  carregarSimbolo(cColInt, "sqlite3_column_int64", faltando)
  carregarSimbolo(cErro, "sqlite3_errmsg", faltando)
  carregarSimbolo(cLiberar, "sqlite3_free", faltando)
  if faltando.len > 0:
    unloadLib(api.lib)
    api.lib = nil
    return LIB_SQLCIPHER & " incompatível (faltam: " & faltando.strip() & ")."
  ""

proc msgErro*(): string =
  if db != nil: $api.cErro(db) else: "banco fechado"

proc execSql*(sql: string) =
  if db == nil: raise newException(IOError, "O banco local não está aberto.")
  var err: cstring = nil
  if api.cExec(db, sql.cstring, nil, nil, addr err) != 0:
    let m = if err != nil: $err else: msgErro()
    if err != nil: api.cLiberar(err)
    raise newException(IOError, "SQL falhou: " & m)

proc preparar*(sql: string): PStmt =
  if db == nil: raise newException(IOError, "O banco local não está aberto.")
  if api.cPreparar(db, sql.cstring, -1, addr result, nil) != 0:
    result = nil
    raise newException(IOError, "SQL inválido: " & msgErro())
  if result == nil: raise newException(IOError, "SQL vazio.")

proc liga*(st: PStmt, i: int, s: string) =
  # SQLITE_TRANSIENT = -1: o SQLite copia o texto antes da chamada voltar.
  discard api.cLigaTexto(st, i.cint, s.cstring, s.len.cint, cast[pointer](-1))

proc liga*(st: PStmt, i: int, v: int64) =
  discard api.cLigaInt(st, i.cint, v)

proc passo*(st: PStmt): cint =
  if st == nil or api.cPasso == nil: return SQLITE_DONE
  api.cPasso(st)

proc fim*(st: PStmt) =
  if st != nil and api.cFinalizar != nil: discard api.cFinalizar(st)

proc executar*(st: PStmt) =
  ## Para INSERT/UPDATE/DELETE preparados e reaproveitados.
  if st == nil: raise newException(IOError, "Comando SQL inválido.")
  let r = api.cPasso(st)
  discard api.cReset(st)
  if r != SQLITE_DONE: raise newException(IOError, "Falha ao gravar: " & msgErro())

proc col*(st: PStmt, i: int): string =
  let p = api.cColTexto(st, i.cint)
  if p == nil: "" else: $p

proc colI*(st: PStmt, i: int): int64 = api.cColInt(st, i.cint)

proc b*(x: bool): int64 = (if x: 1'i64 else: 0'i64)

template emTransacao*(corpo: untyped) =
  ## BEGIN IMMEDIATE ... COMMIT; qualquer exceção desfaz tudo (ROLLBACK) e é repassada.
  ## Dentro de um lote (abrirLoteBanco) vira um SAVEPOINT: a falha desfaz só esta parte, não o lote.
  let emLote = loteAberto
  execSql(if emLote: "SAVEPOINT parte" else: "BEGIN IMMEDIATE")
  try:
    corpo
    execSql(if emLote: "RELEASE parte" else: "COMMIT")
  except Exception:
    try: execSql(if emLote: "ROLLBACK TO parte; RELEASE parte" else: "ROLLBACK")
    except Exception: discard
    raise

proc loteBancoAberto*(): bool = loteAberto

proc abrirLoteBanco*() =
  ## Várias gravações seguidas numa transação só (mensagens acumuladas ao reabrir o app). Deve durar pouco:
  ## os outros gravadores esperam, e a tela só enxerga o que foi gravado depois de fecharLoteBanco.
  if loteAberto: return
  execSql("BEGIN IMMEDIATE")
  loteAberto = true

proc fecharLoteBanco*() =
  ## Grava o lote aberto neste thread. Sem lote, não faz nada.
  if not loteAberto: return
  loteAberto = false
  try: execSql("COMMIT")
  except Exception:
    try: execSql("ROLLBACK")
    except Exception: discard
    raise
