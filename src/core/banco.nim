## Banco local criptografado em repouso (SQLCipher, AES-256 de página inteira).
##
## - Tudo que vai para o arquivo litezapp.db (textos, nomes, horários, ids, caminhos) sai cifrado,
##   inclusive o log WAL e os índices. Não existe coluna em texto plano.
## - Carrega sqlcipher.dll (deve estar ao lado do .exe) por dynlib, sem depender de std/db_sqlite
##   (que mudou de lugar entre versões do Nim) e SEM nunca cair em um sqlite3.dll comum por engano.
## - Trava de segurança: se a DLL não for SQLCipher, ou se o arquivo aparecer com cabeçalho
##   "SQLite format 3", o banco NÃO abre e nada é gravado.
## - Gravação: exclusivo do thread do Neonize (conexão e estado são threadvar).
## - Leitura da interface: o thread da UI abre a SUA conexão somente leitura (abrirBancoLeitura)
##   para mostrar as últimas mensagens na hora; o WAL deixa leitor e gravador trabalharem juntos.
import std/[os, strutils, tables, dynlib, hashes, algorithm, sets, times, json, base64]
import dados, cripto, midia, i18n
from nomecontato import lerNome
import registroligacoes

const
  LIB_SQLCIPHER = "sqlcipher.dll"
  NOME_DB = "litezapp.db"
  SQLITE_ROW = 100.cint
  SQLITE_DONE = 101.cint
  ABRIR_RW_CRIAR = 6.cint            # SQLITE_OPEN_READWRITE or SQLITE_OPEN_CREATE
  ABRIR_RW = 2.cint                  # SQLITE_OPEN_READWRITE (sem CREATE): leitor da interface

  ESQUEMA = """
CREATE TABLE IF NOT EXISTS meta (k TEXT PRIMARY KEY, v TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS mensagens (
  id TEXT PRIMARY KEY, chat_id TEXT NOT NULL, remetente TEXT NOT NULL, texto TEXT NOT NULL,
  hora TEXT NOT NULL, eu INTEGER NOT NULL, eh_audio INTEGER NOT NULL, t INTEGER NOT NULL,
  ack INTEGER NOT NULL, t_ack INTEGER NOT NULL, duracao INTEGER NOT NULL, tipo TEXT NOT NULL,
  mencionados TEXT NOT NULL DEFAULT '', mencoes_nomes TEXT NOT NULL DEFAULT '',
  cit_autor TEXT NOT NULL DEFAULT '', cit_texto TEXT NOT NULL DEFAULT '',
  cit_tipo TEXT NOT NULL DEFAULT '', cit_eu INTEGER NOT NULL DEFAULT 0,
  transcricao TEXT NOT NULL DEFAULT '', reacoes TEXT NOT NULL DEFAULT '',
  rem_jid TEXT NOT NULL DEFAULT '', cit_jid TEXT NOT NULL DEFAULT '',
  cit_id TEXT NOT NULL DEFAULT '');
CREATE INDEX IF NOT EXISTS ix_msg_chat_t ON mensagens (chat_id, t);
DROP INDEX IF EXISTS ix_msg_ligacoes;
CREATE TABLE IF NOT EXISTS ligacoes (
  id TEXT PRIMARY KEY, peer TEXT NOT NULL, grupo_id TEXT NOT NULL, criador TEXT NOT NULL, pessoas TEXT NOT NULL,
  t INTEGER NOT NULL, duracao INTEGER NOT NULL, feita INTEGER NOT NULL, video INTEGER NOT NULL,
  grupo INTEGER NOT NULL, resultado INTEGER NOT NULL, daqui INTEGER NOT NULL,
  link TEXT NOT NULL DEFAULT '', aprovacao INTEGER NOT NULL DEFAULT 0);
CREATE INDEX IF NOT EXISTS ix_ligacoes_t ON ligacoes (t);
CREATE TABLE IF NOT EXISTS sync_estado (chat_id TEXT PRIMARY KEY, ultimo_t INTEGER NOT NULL);
CREATE TABLE IF NOT EXISTS midias (
  msg_id TEXT PRIMARY KEY, chat_id TEXT NOT NULL, categoria TEXT NOT NULL,
  caminho TEXT NOT NULL, bytes INTEGER NOT NULL);
CREATE TABLE IF NOT EXISTS midia_protos (
  msg_id TEXT PRIMARY KEY, chat_id TEXT NOT NULL, mime TEXT NOT NULL DEFAULT '',
  proto_b64 TEXT NOT NULL);
CREATE INDEX IF NOT EXISTS ix_midia_protos_chat ON midia_protos (chat_id);
CREATE TABLE IF NOT EXISTS hist_completo (chat_id TEXT PRIMARY KEY);
CREATE TABLE IF NOT EXISTS status_meta (
  status_id TEXT PRIMARY KEY,
  author_jid TEXT NOT NULL,
  contato TEXT NOT NULL DEFAULT '',
  timestamp INTEGER NOT NULL,
  expiration INTEGER NOT NULL,
  media_type TEXT NOT NULL DEFAULT '',
  caption TEXT NOT NULL DEFAULT '',
  horario TEXT NOT NULL DEFAULT '',
  media INTEGER NOT NULL DEFAULT 0,
  is_viewed INTEGER NOT NULL DEFAULT 0,
  cor_fundo INTEGER NOT NULL DEFAULT 0,
  cor_texto INTEGER NOT NULL DEFAULT 0,
  from_me INTEGER NOT NULL DEFAULT 0,
  view_count INTEGER NOT NULL DEFAULT 0,
  reacao_minha TEXT NOT NULL DEFAULT '',
  reacoes_json TEXT NOT NULL DEFAULT '',
  vistos_json TEXT NOT NULL DEFAULT '',
  destinatarios TEXT NOT NULL DEFAULT '');
CREATE INDEX IF NOT EXISTS ix_status_meta_ordem ON status_meta (is_viewed ASC, timestamp DESC);
CREATE INDEX IF NOT EXISTS ix_status_meta_exp ON status_meta (expiration);
CREATE TABLE IF NOT EXISTS status_vistos_pendentes (
  status_id TEXT PRIMARY KEY,
  author_jid TEXT NOT NULL,
  tentativas INTEGER NOT NULL DEFAULT 0,
  criado_em INTEGER NOT NULL,
  prox_tentativa INTEGER NOT NULL DEFAULT 0);
CREATE TABLE IF NOT EXISTS status_remocoes_pendentes (
  status_id TEXT PRIMARY KEY,
  tentativas INTEGER NOT NULL DEFAULT 0,
  criado_em INTEGER NOT NULL,
  prox_tentativa INTEGER NOT NULL DEFAULT 0);
CREATE TABLE IF NOT EXISTS enquetes (
  msg_id TEXT PRIMARY KEY, chat_id TEXT NOT NULL, pergunta TEXT NOT NULL, opcoes TEXT NOT NULL,
  maximo INTEGER NOT NULL DEFAULT 0, info_b64 TEXT NOT NULL DEFAULT '');
CREATE TABLE IF NOT EXISTS enquete_votos (
  msg_id TEXT NOT NULL, eleitor TEXT NOT NULL, nome TEXT NOT NULL DEFAULT '', opcoes TEXT NOT NULL,
  eu INTEGER NOT NULL DEFAULT 0, t INTEGER NOT NULL DEFAULT 0, PRIMARY KEY (msg_id, eleitor));
CREATE TABLE IF NOT EXISTS agendadas (
  id INTEGER PRIMARY KEY, chat_id TEXT NOT NULL, grupo INTEGER NOT NULL DEFAULT 0,
  nome TEXT NOT NULL DEFAULT '', texto TEXT NOT NULL, quando INTEGER NOT NULL,
  msg_id TEXT NOT NULL DEFAULT '', rkid TEXT NOT NULL DEFAULT '', ack INTEGER NOT NULL DEFAULT 0);
CREATE TABLE IF NOT EXISTS agendadas_recebidas (
  rkid TEXT PRIMARY KEY, evento_b64 TEXT NOT NULL DEFAULT '', chave TEXT NOT NULL DEFAULT '',
  quando INTEGER NOT NULL DEFAULT 0, criado_em INTEGER NOT NULL);
CREATE TABLE IF NOT EXISTS titulos_video (url TEXT PRIMARY KEY, titulo TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS perfis_ligacao (jid TEXT PRIMARY KEY, nome TEXT NOT NULL);
"""

type
  PDb = pointer
  PStmt = pointer

  ApiSql = object
    lib: LibHandle
    cAbrir: proc (arq: cstring, db: ptr PDb, flags: cint, vfs: cstring): cint {.cdecl, gcsafe.}
    cFechar: proc (db: PDb): cint {.cdecl, gcsafe.}
    cExec: proc (db: PDb, sql: cstring, cb: pointer, arg: pointer, err: ptr cstring): cint {.cdecl, gcsafe.}
    cPreparar: proc (db: PDb, sql: cstring, n: cint, st: ptr PStmt, resto: ptr cstring): cint {.cdecl, gcsafe.}
    cPasso: proc (st: PStmt): cint {.cdecl, gcsafe.}
    cReset: proc (st: PStmt): cint {.cdecl, gcsafe.}
    cFinalizar: proc (st: PStmt): cint {.cdecl, gcsafe.}
    cLigaTexto: proc (st: PStmt, i: cint, v: cstring, n: cint, destrutor: pointer): cint {.cdecl, gcsafe.}
    cLigaInt: proc (st: PStmt, i: cint, v: int64): cint {.cdecl, gcsafe.}
    cColTexto: proc (st: PStmt, i: cint): cstring {.cdecl, gcsafe.}
    cColInt: proc (st: PStmt, i: cint): int64 {.cdecl, gcsafe.}
    cErro: proc (db: PDb): cstring {.cdecl, gcsafe.}
    cLiberar: proc (p: pointer) {.cdecl, gcsafe.}

  LoteChat* = object
    chatId*: string
    msgs*: seq[MsgInfo]
    ultimoT*: int64

  RegMidia* = object
    msgId*, chatId*, categoria*, caminho*: string
    bytes*: int64

var
  api {.threadvar.}: ApiSql
  db {.threadvar.}: PDb
  hashesChat {.threadvar.}: Table[string, Hash]
  loteAberto {.threadvar.}: bool   ## há uma transação de lote aberta nesta conexão (abrirLoteBanco)

# ---------------------------------------------------------------- baixo nível

template carregarSimbolo(campo: untyped, nome: string, faltando: var string) =
  api.campo = cast[typeof(api.campo)](symAddr(api.lib, nome))
  if api.campo == nil: faltando.add nome & " "

when defined(windows):
  proc loadLibExW(lpLibFileName: WideCString, hFile: pointer, dwFlags: uint32): LibHandle
    {.stdcall, dynlib: "kernel32", importc: "LoadLibraryExW".}

proc carregarApi(): string =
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

proc msgErro(): string =
  if db != nil: $api.cErro(db) else: "banco fechado"

proc execSql*(sql: string) =
  if db == nil: raise newException(IOError, "O banco local não está aberto.")
  var err: cstring = nil
  if api.cExec(db, sql.cstring, nil, nil, addr err) != 0:
    let m = if err != nil: $err else: msgErro()
    if err != nil: api.cLiberar(err)
    raise newException(IOError, "SQL falhou: " & m)

proc preparar(sql: string): PStmt =
  if db == nil: raise newException(IOError, "O banco local não está aberto.")
  if api.cPreparar(db, sql.cstring, -1, addr result, nil) != 0:
    result = nil
    raise newException(IOError, "SQL inválido: " & msgErro())
  if result == nil: raise newException(IOError, "SQL vazio.")

proc liga(st: PStmt, i: int, s: string) =
  # SQLITE_TRANSIENT = -1: o SQLite copia o texto antes da chamada voltar.
  discard api.cLigaTexto(st, i.cint, s.cstring, s.len.cint, cast[pointer](-1))

proc liga(st: PStmt, i: int, v: int64) =
  discard api.cLigaInt(st, i.cint, v)

proc passo(st: PStmt): cint =
  if st == nil or api.cPasso == nil: return SQLITE_DONE
  api.cPasso(st)

proc fim(st: PStmt) =
  if st != nil and api.cFinalizar != nil: discard api.cFinalizar(st)

proc executar(st: PStmt) =
  ## Para INSERT/UPDATE/DELETE preparados e reaproveitados.
  if st == nil: raise newException(IOError, "Comando SQL inválido.")
  let r = api.cPasso(st)
  discard api.cReset(st)
  if r != SQLITE_DONE: raise newException(IOError, "Falha ao gravar: " & msgErro())

proc col(st: PStmt, i: int): string =
  let p = api.cColTexto(st, i.cint)
  if p == nil: "" else: $p

proc colI(st: PStmt, i: int): int64 = api.cColInt(st, i.cint)

proc b(x: bool): int64 = (if x: 1'i64 else: 0'i64)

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

# ---------------------------------------------------------------- abrir / fechar

proc cabecalhoEhTextoPlano(arq: string): bool =
  ## Um SQLite sem criptografia sempre começa com "SQLite format 3\0". Um cifrado nunca.
  try:
    let f = open(arq, fmRead)
    defer: f.close()
    var buf = newString(16)
    if f.readBuffer(addr buf[0], 16) < 16: return false
    result = buf == "SQLite format 3\x00"
  except Exception:
    result = false

proc fecharBanco*() =
  try: fecharLoteBanco()
  except Exception: discard
  if db != nil and api.lib != nil and api.cFechar != nil:
    discard api.cFechar(db)
  db = nil

proc descartarBanco() =
  ## Banco inutilizável (chave perdida/arquivo corrompido). É só cache: o bootstrap refaz.
  for suf in ["", "-wal", "-shm"]:
    let a = dirDados() / (NOME_DB & suf)
    try:
      if fileExists(a): removeFile(a)
    except Exception: discard
  try:
    if fileExists(arquivoChave()): removeFile(arquivoChave())
  except Exception: discard

proc abrirUmaVez(recuperavel: var bool): string =
  let err = carregarApi()
  if err.len > 0: return err
  recuperavel = false
  let arq = dirDados() / NOME_DB
  var chaveHex = ""
  try:
    chaveHex = chaveDoBanco()
  except Exception as ex:
    recuperavel = true
    return ex.msg
  if api.cAbrir(arq.cstring, addr db, ABRIR_RW_CRIAR, nil) != 0:
    let m = msgErro()
    fecharBanco()
    return t("Não consegui abrir o banco local: ", "Couldn't open the local database: ", "No se pudo abrir la base de datos local: ") & m
  execSql("PRAGMA key = \"x'" & chaveHex & "'\";")

  # 1) A DLL carregada é SQLCipher de verdade? (SQLite comum não tem cipher_version.)
  var versao = ""
  let st = preparar("PRAGMA cipher_version;")
  try:
    if passo(st) == SQLITE_ROW: versao = col(st, 0)
  finally:
    fim(st)
  if versao.len == 0:
    fecharBanco()
    return LIB_SQLCIPHER & t(" não é uma build SQLCipher. Gravação bloqueada para não salvar em texto plano.",
                            " is not a SQLCipher build. Saving is blocked so nothing is stored as plain text.",
                            " no es una compilación de SQLCipher. Se bloqueó el guardado para no almacenar texto sin cifrar.")

  # 2) A chave confere com o arquivo? (falha com "file is not a database" se não)
  try:
    execSql("SELECT count(*) FROM sqlite_master;")
  except Exception as ex:
    recuperavel = true
    fecharBanco()
    return ex.msg
  execSql("PRAGMA busy_timeout = 3000;")      # há um segundo gravador (abrirBancoEscritaAux): espera em vez de SQLITE_BUSY
  execSql("PRAGMA temp_store = MEMORY;")      # nada temporário em disco
  execSql("PRAGMA cache_size = -8192;")       # 8 MB de páginas já decifradas em memória (padrão: 2 MB)
  emTransacao:
    execSql(ESQUEMA)
    # Bancos antigos recebem as colunas de menções e citações sem perda de histórico.
    var existentes = initHashSet[string]()
    let stCol = preparar("PRAGMA table_info(mensagens);")
    try:
      while passo(stCol) == SQLITE_ROW:
        existentes.incl col(stCol, 1)
    finally:
      fim(stCol)
    for colSpec in [
      ("mencionados", "TEXT NOT NULL DEFAULT ''"),
      ("mencoes_nomes", "TEXT NOT NULL DEFAULT ''"),
      ("cit_autor", "TEXT NOT NULL DEFAULT ''"),
      ("cit_texto", "TEXT NOT NULL DEFAULT ''"),
      ("cit_tipo", "TEXT NOT NULL DEFAULT ''"),
      ("cit_eu", "INTEGER NOT NULL DEFAULT 0"),
      ("transcricao", "TEXT NOT NULL DEFAULT ''"),
      ("reacoes", "TEXT NOT NULL DEFAULT ''"),
      ("rem_jid", "TEXT NOT NULL DEFAULT ''"),
      ("cit_jid", "TEXT NOT NULL DEFAULT ''"),
      ("cit_id", "TEXT NOT NULL DEFAULT ''")
    ]:
      if colSpec[0] notin existentes:
        execSql("ALTER TABLE mensagens ADD COLUMN " & colSpec[0] & " " & colSpec[1] & ";")
    var colsStatus = initHashSet[string]()
    let stColStatus = preparar("PRAGMA table_info(status_meta);")
    try:
      while passo(stColStatus) == SQLITE_ROW:
        colsStatus.incl col(stColStatus, 1)
    finally:
      fim(stColStatus)
    for colSpec in [("cor_fundo", "INTEGER NOT NULL DEFAULT 0"),
                    ("cor_texto", "INTEGER NOT NULL DEFAULT 0"),
                    ("from_me", "INTEGER NOT NULL DEFAULT 0"),
                    ("view_count", "INTEGER NOT NULL DEFAULT 0"),
                    ("reacao_minha", "TEXT NOT NULL DEFAULT ''"),
                    ("reacoes_json", "TEXT NOT NULL DEFAULT ''"),
                    ("vistos_json", "TEXT NOT NULL DEFAULT ''"),     # quem viu os MEUS Status
                    ("destinatarios", "TEXT NOT NULL DEFAULT ''")]:  # para quem publiquei (o apagar vai igual)
      if colSpec[0] notin colsStatus:
        execSql("ALTER TABLE status_meta ADD COLUMN " & colSpec[0] & " " & colSpec[1] & ";")
    var colsAgendadas = initHashSet[string]()
    let stColAg = preparar("PRAGMA table_info(agendadas);")
    try:
      while passo(stColAg) == SQLITE_ROW:
        colsAgendadas.incl col(stColAg, 1)
    finally:
      fim(stColAg)
    for colSpec in [("msg_id", "TEXT NOT NULL DEFAULT ''"),   # agendada no servidor do WhatsApp
                    ("rkid", "TEXT NOT NULL DEFAULT ''"),
                    ("ack", "INTEGER NOT NULL DEFAULT 0")]:
      if colSpec[0] notin colsAgendadas:
        execSql("ALTER TABLE agendadas ADD COLUMN " & colSpec[0] & " " & colSpec[1] & ";")
    var colsLigacoes = initHashSet[string]()
    let stColLig = preparar("PRAGMA table_info(ligacoes);")
    try:
      while passo(stColLig) == SQLITE_ROW:
        colsLigacoes.incl col(stColLig, 1)
    finally:
      fim(stColLig)
    for colSpec in [("link", "TEXT NOT NULL DEFAULT ''"),          # link de chamada criado aqui
                    ("aprovacao", "INTEGER NOT NULL DEFAULT 0")]:  # o link exige aprovação para entrar
      if colSpec[0] notin colsLigacoes:
        execSql("ALTER TABLE ligacoes ADD COLUMN " & colSpec[0] & " " & colSpec[1] & ";")

  # 3) Cabeçalho no disco nunca pode ser o de um SQLite comum.
  if cabecalhoEhTextoPlano(arq):
    recuperavel = true
    fecharBanco()
    return t("O arquivo do banco está sem criptografia. Ele será recriado.", "The database file is not encrypted. It will be recreated.", "El archivo de la base de datos no está cifrado. Se volverá a crear.")
  execSql("PRAGMA journal_mode = WAL;")
  execSql("PRAGMA synchronous = NORMAL;")
  ""

proc abrirBancoLeitura*(): bool =
  ## Conexão SOMENTE LEITURA para o thread da INTERFACE. `api` e `db` são threadvar: cada thread
  ## tem a sua conexão, e o WAL permite leitor e gravador ao mesmo tempo sem bloqueio. Nunca cria
  ## banco nem chave (isso é do thread do Neonize). false = ainda não existe / indisponível;
  ## quem chama usa o caminho antigo (via thread do Neonize).
  if db != nil: return true
  let arq = dirDados() / NOME_DB
  if not fileExists(arq) or not fileExists(arquivoChave()): return false
  try:
    if carregarApi().len > 0: return false
    let chaveHex = chaveDoBanco()
    if api.cAbrir(arq.cstring, addr db, ABRIR_RW, nil) != 0:
      fecharBanco()
      return false
    execSql("PRAGMA key = \"x'" & chaveHex & "'\";")
    execSql("PRAGMA busy_timeout = 400;")
    execSql("PRAGMA temp_store = MEMORY;")
    execSql("PRAGMA cache_size = -4096;")
    execSql("SELECT count(*) FROM sqlite_master;")   # falha se a chave não confere
    execSql("PRAGMA query_only = ON;")               # este leitor nunca grava
    var temSchemaAtual = false
    let stCol = preparar("PRAGMA table_info(mensagens);")
    try:
      while passo(stCol) == SQLITE_ROW:
        if col(stCol, 1) == "cit_id":   # coluna mais nova: sem ela o gravador ainda não migrou
          temSchemaAtual = true
          break
    finally:
      fim(stCol)
    if temSchemaAtual:
      temSchemaAtual = false
      let stColSt = preparar("PRAGMA table_info(status_meta);")
      try:
        while passo(stColSt) == SQLITE_ROW:
          if col(stColSt, 1) == "reacoes_json":
            temSchemaAtual = true
            break
      finally:
        fim(stColSt)
    if temSchemaAtual:
      temSchemaAtual = false
      let stColRem = preparar("PRAGMA table_info(status_remocoes_pendentes);")
      try:
        while passo(stColRem) == SQLITE_ROW:
          temSchemaAtual = true
          break
      finally:
        fim(stColRem)
    if not temSchemaAtual:
      fecharBanco()
      return false
    result = true
  except Exception:
    fecharBanco()
    result = false

proc migrarLegado() =
  ## Versões antigas guardavam JSON em TEXTO PLANO em chats_cache\. Apaga (o bootstrap refaz)
  ## e aproveita os áudios já baixados de media_cache\ movendo-os para media\voice\.
  let antigo = dirDados() / "chats_cache"
  if dirExists(antigo):
    try: removeDir(antigo)
    except Exception: discard
  let midiasAntigas = dirDados() / "media_cache"
  if dirExists(midiasAntigas):
    let destino = pastaCategoria(cmVoz)
    try:
      for tipo, p in walkDir(midiasAntigas):
        if tipo == pcFile:
          try: moveFile(p, destino / extractFilename(p))
          except Exception: discard
      removeDir(midiasAntigas)
    except Exception: discard

proc abrirBanco*(): string =
  ## "" = pronto. Qualquer outro texto é o motivo para mostrar ao usuário; nesse caso o
  ## aplicativo NÃO deve gravar nada em disco (falha fechada).
  hashesChat = initTable[string, Hash]()
  for tentativa in 1 .. 2:
    var recuperavel = false
    var erro = ""
    try:
      erro = abrirUmaVez(recuperavel)
    except Exception as ex:
      erro = ex.msg
      fecharBanco()
    if erro.len == 0:
      migrarLegado()
      return ""
    if tentativa == 1 and recuperavel:
      descartarBanco()
      continue
    return erro
  t("Falha desconhecida ao abrir o banco local.", "Unknown failure opening the local database.", "Error desconocido al abrir la base de datos local.")

# ---------------------------------------------------------------- meta / bootstrap

proc lerMeta(k: string): string =
  let st = preparar("SELECT v FROM meta WHERE k = ?")
  try:
    liga(st, 1, k)
    if passo(st) == SQLITE_ROW: result = col(st, 0)
  finally:
    fim(st)

proc gravarMeta(k, v: string) =
  let st = preparar("INSERT OR REPLACE INTO meta (k, v) VALUES (?, ?)")
  try:
    liga(st, 1, k)
    liga(st, 2, v)
    executar(st)
  finally:
    fim(st)

proc bancoPrecisaBootstrap*(): bool = lerMeta("bootstrap_ok") != "1"

# Pequenos valores de texto guardados pelo restante do programa (ex.: conversas arquivadas e silenciadas).
proc metaLer*(k: string): string = lerMeta(k)
proc metaGravar*(k, v: string) = gravarMeta(k, v)

# Mensagens fixadas da conversa, como o wppapi gravou (sobrevivem a fechar a conversa e o programa).
proc fixadasLerLocal*(chatId: string): string = lerMeta("fixadas:" & chatId)

proc fixadasGravarLocal*(chatId, dados: string) = gravarMeta("fixadas:" & chatId, dados)

proc migrarHistorico*() =
  ## Versão 2: os nomes/números de quem fala em grupo eram gravados errados (ids "@lid"). Marca os
  ## históricos como não concluídos uma única vez, para o download em segundo plano regravar tudo.
  ## Versão 3: conversas eram dadas como "histórico completo" quando o celular não respondia (sem
  ## internet ou app fechado antes da resposta). Libera todas uma vez para o download continuar.
  if lerMeta("hist_v") != "3":
    emTransacao:
      execSql("DELETE FROM hist_completo;")
      gravarMeta("hist_v", "3")
  if lerMeta("jid_norm_v1") != "1":
    emTransacao:
      for sql in [
        "UPDATE OR IGNORE mensagens SET chat_id = REPLACE(chat_id, '@s.whatsapp.net', '@c.us') WHERE chat_id LIKE '%@s.whatsapp.net';",
        "DELETE FROM mensagens WHERE chat_id LIKE '%@s.whatsapp.net';",
        "UPDATE OR IGNORE midias SET chat_id = REPLACE(chat_id, '@s.whatsapp.net', '@c.us') WHERE chat_id LIKE '%@s.whatsapp.net';",
        "DELETE FROM midias WHERE chat_id LIKE '%@s.whatsapp.net';",
        "UPDATE OR IGNORE sync_estado SET chat_id = REPLACE(chat_id, '@s.whatsapp.net', '@c.us') WHERE chat_id LIKE '%@s.whatsapp.net';",
        "DELETE FROM sync_estado WHERE chat_id LIKE '%@s.whatsapp.net';",
        "UPDATE OR IGNORE hist_completo SET chat_id = REPLACE(chat_id, '@s.whatsapp.net', '@c.us') WHERE chat_id LIKE '%@s.whatsapp.net';",
        "DELETE FROM hist_completo WHERE chat_id LIKE '%@s.whatsapp.net';"
      ]:
        execSql(sql)
      gravarMeta("jid_norm_v1", "1")

proc marcarBootstrapConcluido*() =
  emTransacao:
    gravarMeta("bootstrap_ok", "1")

proc listaChatsSalva*(): string = lerMeta("lista_chats")

proc guardarListaChats*(payload: string) =
  emTransacao:
    gravarMeta("lista_chats", payload)

# ---------------------------------------------------------------- mensagens

proc idParaBanco(chatId: string, m: MsgInfo): string =
  if m.id.len > 0: m.id
  else: "sint:" & chatId & ":" & $m.t & ":" & $hash(m.remetente & "\x1f" & m.texto)

proc serializarMencionados(m: MsgInfo): string =
  if m.mencionados.len > 0: m.mencionados.join(",") else: ""

proc deserializarMencionados(s: string): seq[string] =
  if s.len == 0: return
  for item in s.split(','):
    let t = item.strip()
    if t.len > 0: result.add t

proc ligarMsg(st: PStmt, chatId: string, m: MsgInfo) =
  liga(st, 1, idParaBanco(chatId, m))
  liga(st, 2, chatId)
  liga(st, 3, m.remetente)
  liga(st, 4, m.texto)
  liga(st, 5, m.hora)
  liga(st, 6, b(m.euMesmo))
  liga(st, 7, b(m.ehAudio))
  liga(st, 8, m.t)
  liga(st, 9, int64(m.ack))
  liga(st, 10, m.tAck)
  liga(st, 11, int64(m.duracao))
  liga(st, 12, m.tipo)
  liga(st, 13, serializarMencionados(m))
  liga(st, 14, m.mencoesNomes)
  liga(st, 15, m.citAutor)
  liga(st, 16, m.citTexto)
  liga(st, 17, m.citTipo)
  liga(st, 18, b(m.citEu))
  liga(st, 19, m.transcricao)
  liga(st, 20, m.reacoes)
  liga(st, 21, m.remJid)
  liga(st, 22, m.citJid)
  liga(st, 23, m.citId)

proc inserirMsgs(chatId: string, msgs: seq[MsgInfo]) =
  ## Sem transação própria: quem chama é que abre o BEGIN/COMMIT.
  let st = preparar("INSERT OR REPLACE INTO mensagens " &
    "(id, chat_id, remetente, texto, hora, eu, eh_audio, t, ack, t_ack, duracao, tipo, " &
    "mencionados, mencoes_nomes, cit_autor, cit_texto, cit_tipo, cit_eu, transcricao, reacoes, rem_jid, cit_jid, cit_id) " &
    "VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)")
  try:
    for m in msgs:
      ligarMsg(st, chatId, m)
      executar(st)
  finally:
    fim(st)

proc apagarMsgsDoChat(chatId: string) =
  let st = preparar("DELETE FROM mensagens WHERE chat_id = ?")
  try:
    liga(st, 1, chatId)
    executar(st)
  finally:
    fim(st)

const COLUNAS_MSG = "id, remetente, texto, hora, eu, eh_audio, t, ack, t_ack, duracao, tipo, " &
                    "mencionados, mencoes_nomes, cit_autor, cit_texto, cit_tipo, cit_eu, transcricao, reacoes, rem_jid, cit_jid, cit_id, " &
                    # MIME do documento (áudio/vídeo tocam na conversa): já gravado em midia_protos, sem coluna nova.
                    "CASE WHEN tipo = 'document' THEN " &
                    "COALESCE((SELECT p.mime FROM midia_protos p WHERE p.msg_id = mensagens.id), '') ELSE '' END"

proc msgDaLinha(st: PStmt): MsgInfo =
  result = MsgInfo(id: col(st, 0), remetente: col(st, 1), texto: col(st, 2), hora: col(st, 3),
                   euMesmo: colI(st, 4) != 0, ehAudio: colI(st, 5) != 0, t: colI(st, 6),
                   ack: int(colI(st, 7)), tAck: colI(st, 8), duracao: int(colI(st, 9)),
                   tipo: col(st, 10), mencionados: deserializarMencionados(col(st, 11)),
                   mencoesNomes: col(st, 12), citAutor: col(st, 13), citTexto: col(st, 14),
                   citTipo: col(st, 15), citEu: colI(st, 16) != 0, transcricao: col(st, 17),
                   reacoes: col(st, 18), remJid: col(st, 19), citJid: col(st, 20), citId: col(st, 21),
                   mime: col(st, 22))
  if result.id.startsWith("sint:"): result.id = ""    # mensagem que veio sem id do servidor

proc carregarMsgs*(chatId: string): seq[MsgInfo] =
  let st = preparar("SELECT " & COLUNAS_MSG & " FROM mensagens WHERE chat_id = ? ORDER BY t, rowid")
  try:
    liga(st, 1, chatId)
    while passo(st) == SQLITE_ROW: result.add msgDaLinha(st)
  finally:
    fim(st)

proc carregarMsgsRecentes*(chatId: string, limite: int, antesDeId: string = ""): seq[MsgInfo] =
  ## Página do histórico, em ordem cronológica. Sem `antesDeId`: as `limite` mensagens MAIS NOVAS
  ## do chat. Com `antesDeId`: as `limite` imediatamente anteriores a essa mensagem (inclui as de
  ## mesmo horário; quem chama descarta as repetidas). Usa o índice (chat_id, t): só lê e decifra
  ## as linhas da página, nunca o chat inteiro.
  let filtro = if antesDeId.len > 0: " AND t <= (SELECT t FROM mensagens WHERE id = ?)" else: ""
  let st = preparar("SELECT " & COLUNAS_MSG & " FROM mensagens WHERE chat_id = ?" & filtro &
                    " ORDER BY t DESC, rowid DESC LIMIT ?")
  try:
    var i = 1
    liga(st, i, chatId); inc i
    if antesDeId.len > 0:
      liga(st, i, antesDeId); inc i
    liga(st, i, int64(limite))
    while passo(st) == SQLITE_ROW: result.add msgDaLinha(st)
  finally:
    fim(st)
  result.reverse()

proc hashMsgs(msgs: seq[MsgInfo]): Hash =
  var h: Hash = 0
  for m in msgs:
    h = h !& hash(m.id) !& hash(m.texto) !& m.ack !& int(m.t) !& int(m.tAck) !&
        m.duracao !& ord(m.ehAudio) !& hash(m.mencoesNomes) !& hash(m.citTexto) !&
        hash(m.citAutor) !& hash(m.citTipo) !& ord(m.citEu) !& hash(m.transcricao) !& hash(m.reacoes) !& hash(m.remJid) !& hash(m.citJid) !& hash(m.citId) !& m.mencionados.len
    for j in m.mencionados:
      h = h !& hash(j)
  !$h

proc manterPerfil*(novo, antigo: string): string =
  ## Nome gravado ao vivo com o perfil ("+55 11 99999-0000 ~Ana") não volta a ser só o número quando a mesma
  ## mensagem chega de novo pelo histórico, que vem sem o PushName. Qualquer outro nome novo vale.
  let n = lerNome(novo)
  if n.salvo.len > 0 or n.perfil.len > 0 or n.fone.len == 0: return novo
  let a = lerNome(antigo)
  if a.salvo.len == 0 and a.perfil.len > 0 and a.fone == n.fone: antigo else: novo

proc mesclarDadosExistentes(chatId: string, msgs: seq[MsgInfo]): seq[MsgInfo] =
  ## Preserva o que já está salvo no SQLite e a versão nova não traz, mesmo se outro thread sincronizar o
  ## chat: a transcrição e o "~perfil" de quem enviou e de quem foi citado (ver manterPerfil).
  result = msgs
  var salvas = initTable[string, tuple[transcricao, remetente, citAutor: string]]()
  # Poucas mensagens (o caso das que chegam ao vivo): busca cada uma pelo id, sem percorrer a conversa inteira.
  let porId = msgs.len <= 50
  let st = preparar("SELECT id, transcricao, remetente, cit_autor FROM mensagens WHERE chat_id = ? AND " &
                    (if porId: "id = ? AND " else: "") &
                    "(transcricao <> '' OR instr(remetente, '~') > 0 OR instr(cit_autor, '~') > 0)")
  try:
    for i in 0 ..< (if porId: msgs.len else: 1):
      liga(st, 1, chatId)
      if porId: liga(st, 2, msgs[i].id)
      while passo(st) == SQLITE_ROW:
        salvas[col(st, 0)] = (col(st, 1), col(st, 2), col(st, 3))
      discard api.cReset(st)
  finally:
    fim(st)
  if salvas.len == 0: return
  for i in 0 ..< result.len:
    if result[i].id.len == 0 or not salvas.hasKey(result[i].id): continue
    let s = salvas[result[i].id]
    if result[i].transcricao.len == 0: result[i].transcricao = s.transcricao
    result[i].remetente = manterPerfil(result[i].remetente, s.remetente)
    result[i].citAutor = manterPerfil(result[i].citAutor, s.citAutor)

proc substituirMsgs*(chatId: string, msgs: seq[MsgInfo]) =
  ## Troca TODAS as mensagens do chat pelas informadas (uma transação). Não grava se nada mudou
  ## desde a última gravação (o chat aberto é regravado a cada 3,5 s pelo laço de sincronização).
  if msgs.len == 0: return
  let h = hashMsgs(msgs)
  if hashesChat.hasKey(chatId) and hashesChat[chatId] == h: return
  emTransacao:
    let preservadas = mesclarDadosExistentes(chatId, msgs)
    apagarMsgsDoChat(chatId)
    inserirMsgs(chatId, preservadas)
  hashesChat[chatId] = h

proc apagarConversaLocal*(chatId: string) =
  ## A conversa foi apagada ou esvaziada no WhatsApp: some também daqui (mensagens, marcas de sincronização,
  ## registros de mídia e fixadas). Os arquivos de mídia em disco não são tocados.
  if chatId.len == 0: return
  emTransacao:
    apagarMsgsDoChat(chatId)
    for sql in ["DELETE FROM sync_estado WHERE chat_id = ?",
                "DELETE FROM hist_completo WHERE chat_id = ?",
                "DELETE FROM midias WHERE chat_id = ?",
                "DELETE FROM midia_protos WHERE chat_id = ?",
                "DELETE FROM meta WHERE k = 'fixadas:' || ?"]:
      let st = preparar(sql)
      try:
        liga(st, 1, chatId)
        executar(st)
      finally:
        fim(st)
  hashesChat.del(chatId)

proc idsChatsLocais*(): seq[string] =
  ## Conversas que têm mensagens guardadas neste computador.
  let st = preparar("SELECT DISTINCT chat_id FROM mensagens")
  try:
    while passo(st) == SQLITE_ROW: result.add col(st, 0)
  finally:
    fim(st)

proc msgMaisAntiga*(chatId: string): tuple[achou: bool, id: string, euMesmo: bool, t: int64] =
  ## Retorna a mensagem real (com id do servidor) mais antiga salva para `chatId`.
  if chatId.len == 0: return
  let st = preparar("SELECT id, eu, t FROM mensagens WHERE chat_id = ? AND id NOT LIKE 'sint:%' AND t > 0 ORDER BY t ASC, rowid ASC LIMIT 1")
  try:
    liga(st, 1, chatId)
    if passo(st) == SQLITE_ROW:
      result.achou = true
      result.id = col(st, 0)
      result.euMesmo = colI(st, 1) != 0
      result.t = colI(st, 2)
  finally:
    fim(st)

proc migrarChatIdBanco*(origemChatId, destinoChatId: string) =
  ## Unifica mensagens e estado salvos sob um `@lid` antigo para o JID canônico (`@c.us`).
  if origemChatId.len == 0 or destinoChatId.len == 0 or origemChatId == destinoChatId: return
  let temMsg = preparar("SELECT 1 FROM mensagens WHERE chat_id = ? LIMIT 1")
  var existe = false
  try:
    liga(temMsg, 1, origemChatId)
    existe = passo(temMsg) == SQLITE_ROW
  finally:
    fim(temMsg)
  if not existe: return
  emTransacao:
    for sql in ["UPDATE OR IGNORE mensagens SET chat_id = ? WHERE chat_id = ?",
                "DELETE FROM mensagens WHERE chat_id = ?",
                "UPDATE OR IGNORE midias SET chat_id = ? WHERE chat_id = ?",
                "DELETE FROM midias WHERE chat_id = ?",
                "UPDATE OR IGNORE midia_protos SET chat_id = ? WHERE chat_id = ?",
                "DELETE FROM midia_protos WHERE chat_id = ?",
                "UPDATE OR IGNORE sync_estado SET chat_id = ? WHERE chat_id = ?",
                "DELETE FROM sync_estado WHERE chat_id = ?",
                "UPDATE OR IGNORE hist_completo SET chat_id = ? WHERE chat_id = ?",
                "DELETE FROM hist_completo WHERE chat_id = ?"]:
      let st = preparar(sql)
      try:
        if "SET " in sql:
          liga(st, 1, destinoChatId)
          liga(st, 2, origemChatId)
        else:
          liga(st, 1, origemChatId)
        executar(st)
      finally:
        fim(st)
  hashesChat.del(origemChatId)
  hashesChat.del(destinoChatId)

proc gravarLote*(lote: seq[LoteChat]) =
  ## GRAVAÇÃO EM BLOCO: todas as conversas do lote (mensagens + marca de sincronização) entram
  ## em UMA transação. Ou grava tudo, ou nada.
  if lote.len == 0: return
  emTransacao:
    var sy: PStmt = nil
    try:
      sy = preparar("INSERT OR REPLACE INTO sync_estado (chat_id, ultimo_t) VALUES (?, ?)")
      for c in lote:
        let preservadas = mesclarDadosExistentes(c.chatId, c.msgs)
        apagarMsgsDoChat(c.chatId)
        inserirMsgs(c.chatId, preservadas)
        liga(sy, 1, c.chatId)
        liga(sy, 2, c.ultimoT)
        executar(sy)
    finally:
      if sy != nil: fim(sy)
  for c in lote: hashesChat.del(c.chatId)

const SQL_UPSERT_MSG = "INSERT INTO mensagens " &
  "(id, chat_id, remetente, texto, hora, eu, eh_audio, t, ack, t_ack, duracao, tipo, " &
  "mencionados, mencoes_nomes, cit_autor, cit_texto, cit_tipo, cit_eu, transcricao, reacoes, rem_jid, cit_jid, cit_id) " &
  "VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?) " &
  "ON CONFLICT(id) DO UPDATE SET chat_id=excluded.chat_id, remetente=excluded.remetente, " &
  "texto=excluded.texto, hora=excluded.hora, eu=excluded.eu, eh_audio=excluded.eh_audio, " &
  "t=excluded.t, ack=excluded.ack, t_ack=excluded.t_ack, duracao=excluded.duracao, tipo=excluded.tipo, " &
  "mencionados=excluded.mencionados, mencoes_nomes=excluded.mencoes_nomes, " &
  "cit_autor=excluded.cit_autor, cit_texto=excluded.cit_texto, " &
  "cit_tipo=excluded.cit_tipo, cit_eu=excluded.cit_eu, " &
  "transcricao=CASE WHEN excluded.transcricao <> '' THEN excluded.transcricao ELSE mensagens.transcricao END, " &
  "reacoes=CASE WHEN excluded.reacoes <> '' THEN excluded.reacoes ELSE mensagens.reacoes END, " &
  "rem_jid=CASE WHEN excluded.rem_jid <> '' THEN excluded.rem_jid ELSE mensagens.rem_jid END, " &
  "cit_jid=CASE WHEN excluded.cit_jid <> '' THEN excluded.cit_jid ELSE mensagens.cit_jid END, " &
  "cit_id=CASE WHEN excluded.cit_id <> '' THEN excluded.cit_id ELSE mensagens.cit_id END"

proc gravarMsgsAlteradas*(chatId: string, msgs: seq[MsgInfo]) =
  ## Grava SOMENTE estas mensagens (novas ou alteradas) do chat, numa transação (UPSERT).
  if msgs.len == 0: return
  emTransacao:
    let st = preparar(SQL_UPSERT_MSG)
    try:
      for m in mesclarDadosExistentes(chatId, msgs):
        ligarMsg(st, chatId, m)
        executar(st)
    finally:
      fim(st)
  hashesChat.del(chatId)

proc gravarLoteUpsert*(lote: seq[LoteChat]) =
  ## Grava várias conversas de HistorySyncEv numa ÚNICA transação SQLite via UPSERT,
  ## preservando mensagens ao vivo e transcrições já salvas. Blocos de histórico chegam fora de
  ## ordem: o recibo (ack) já recebido ao vivo e a marca de sincronização nunca regridem.
  if lote.len == 0: return
  emTransacao:
    let st = preparar(SQL_UPSERT_MSG.replace("ack=excluded.ack, t_ack=excluded.t_ack",
      "ack=max(mensagens.ack, excluded.ack), t_ack=max(mensagens.t_ack, excluded.t_ack)"))
    let sy = preparar("INSERT INTO sync_estado (chat_id, ultimo_t) VALUES (?, ?) " &
                      "ON CONFLICT(chat_id) DO UPDATE SET ultimo_t = max(ultimo_t, excluded.ultimo_t)")
    try:
      for c in lote:
        for m in mesclarDadosExistentes(c.chatId, c.msgs):
          ligarMsg(st, c.chatId, m)
          executar(st)
        liga(sy, 1, c.chatId)
        liga(sy, 2, c.ultimoT)
        executar(sy)
    finally:
      fim(st)
      fim(sy)
  for c in lote: hashesChat.del(c.chatId)

proc apagarMensagemPorId*(chatId, msgId: string) =
  if chatId.len == 0 or msgId.len == 0: return
  emTransacao:
    for sql in ["DELETE FROM mensagens WHERE chat_id = ? AND id = ?",
                "DELETE FROM midia_protos WHERE msg_id = ?"]:
      let st = preparar(sql)
      try:
        if "chat_id = ?" in sql:
          liga(st, 1, chatId)
          liga(st, 2, msgId)
        else:
          liga(st, 1, msgId)
        executar(st)
      finally:
        fim(st)
  hashesChat.del(chatId)

proc chatsComTexto*(q: string, normalizar: proc (s: string): string {.nimcall, gcsafe.}): HashSet[string] =
  ## Conversas com ao menos uma mensagem cujo texto (normalizado) contém `q` (já normalizado).
  ## UMA varredura sequencial da tabela, sem montar MsgInfo e sem uma consulta por conversa
  ## (antes: carregava todas as mensagens de todas as conversas, uma conversa por vez).
  result = initHashSet[string]()
  if q.len == 0: return
  let st = preparar("SELECT chat_id, texto FROM mensagens")
  try:
    while passo(st) == SQLITE_ROW:
      let cid = col(st, 0)
      if cid in result: continue
      if q in normalizar(col(st, 1)): result.incl cid
  finally:
    fim(st)

proc perfisGravadosBanco*(): seq[tuple[jid, nome: string]] =
  ## Nomes gravados com "~" (o nome de perfil que veio com a mensagem) e o jid da pessoa, das mensagens mais
  ## antigas às mais novas: quem enviou e quem foi citado numa resposta. O WhatsApp manda o PushName junto
  ## com a mensagem e nem sempre de novo depois; gravado aqui, ele continua valendo nas próximas sessões.
  let st = preparar("""
    SELECT CASE WHEN rem_jid <> '' THEN rem_jid ELSE chat_id END, remetente, t FROM mensagens
     WHERE eu = 0 AND instr(remetente, '~') > 0
    UNION ALL
    SELECT cit_jid, cit_autor, t FROM mensagens
     WHERE cit_eu = 0 AND cit_jid <> '' AND instr(cit_autor, '~') > 0
    ORDER BY 3""")
  try:
    while passo(st) == SQLITE_ROW:
      result.add (col(st, 0), col(st, 1))
  finally:
    fim(st)

proc chatTemMensagens*(chatId: string): bool =
  let st = preparar("SELECT 1 FROM mensagens WHERE chat_id = ? LIMIT 1")
  try:
    liga(st, 1, chatId)
    result = passo(st) == SQLITE_ROW
  finally:
    fim(st)

proc msgIdExiste*(msgId: string): bool =
  ## Consulta pela chave primária: não lê nem decifra a conversa.
  let st = preparar("SELECT 1 FROM mensagens WHERE id = ? LIMIT 1")
  try:
    liga(st, 1, msgId)
    result = passo(st) == SQLITE_ROW
  finally:
    fim(st)

proc atualizarAckMsgs*(chatId: string, ids: seq[string], ack: int, tAck: int64) =
  ## Recibo de conversa que não está aberta: sobe só o ack das mensagens citadas (nunca desce).
  if ids.len == 0: return
  emTransacao:
    let st = preparar("UPDATE mensagens SET ack = ?, t_ack = ? WHERE id = ? AND chat_id = ? AND eu = 1 AND ack < ?")
    try:
      for id in ids:
        liga(st, 1, int64(ack))
        liga(st, 2, tAck)
        liga(st, 3, id)
        liga(st, 4, chatId)
        liga(st, 5, int64(ack))
        executar(st)
    finally:
      fim(st)
  hashesChat.del(chatId)

proc contarMsgsChat*(chatId: string): int =
  ## Quantas mensagens deste chat já estão guardadas.
  let st = preparar("SELECT count(*) FROM mensagens WHERE chat_id = ?")
  try:
    liga(st, 1, chatId)
    if passo(st) == SQLITE_ROW: result = int(colI(st, 0))
  finally:
    fim(st)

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

# ---------------------------------------------------------------- estado de sincronização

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

# ---------------------------------------------------------------- mídias (só o caminho relativo)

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

proc gravarLigacoesBanco*(regs: openArray[RegistroLigacao]) =
  ## A mesma ligação pode vir daqui e do celular, ou ter mais de uma parte (você saiu e voltou): fica uma linha só.
  ## Duas partes vistas aqui somam a duração; senão vale a medida aqui ou, sem ela, a do celular.
  if regs.len == 0: return
  emTransacao:
    let st = preparar("""INSERT INTO ligacoes (id, peer, grupo_id, criador, pessoas, t, duracao, feita, video, grupo,
      resultado, daqui, link, aprovacao) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT(id) DO UPDATE SET
        link = CASE WHEN excluded.link <> '' THEN excluded.link ELSE link END,
        aprovacao = CASE WHEN excluded.link <> '' THEN excluded.aprovacao ELSE aprovacao END,
        peer = CASE WHEN peer = '' THEN excluded.peer ELSE peer END,
        grupo_id = CASE WHEN grupo_id = '' THEN excluded.grupo_id ELSE grupo_id END,
        criador = CASE WHEN criador = '' THEN excluded.criador ELSE criador END,
        pessoas = CASE WHEN length(excluded.pessoas) > length(pessoas) THEN excluded.pessoas ELSE pessoas END,
        feita = max(feita, excluded.feita), t = min(t, excluded.t),
        duracao = CASE WHEN daqui = 1 AND excluded.daqui = 1 THEN duracao + excluded.duracao
                       WHEN daqui = 1 AND duracao > 0 THEN duracao
                       WHEN excluded.daqui = 1 AND excluded.duracao > 0 THEN excluded.duracao
                       ELSE max(duracao, excluded.duracao) END,
        video = max(video, excluded.video), grupo = max(grupo, excluded.grupo),
        resultado = min(resultado, excluded.resultado), daqui = max(daqui, excluded.daqui)""")
    try:
      for r in regs:
        for i, campo in [r.id, r.peer, r.grupoId, r.criador, r.pessoas.join(",")]: liga(st, i + 1, campo)
        for i, n in [r.t, int64(r.duracaoSeg), b(r.feita), b(r.video), b(r.grupo), int64(ord(r.resultado)), b(r.daqui)]:
          liga(st, i + 6, n)
        liga(st, 13, r.link)
        liga(st, 14, b(r.aprovacao))
        executar(st)
    finally:
      fim(st)

proc listarLigacoesBanco*(limite = 500): seq[RegistroLigacao] =
  ## Da mais recente para a mais antiga.
  let st = preparar("""SELECT id, peer, grupo_id, criador, pessoas, t, duracao, feita, video, grupo, resultado, daqui,
    link, aprovacao FROM ligacoes ORDER BY t DESC, id LIMIT ?""")
  try:
    liga(st, 1, int64(limite))
    while passo(st) == SQLITE_ROW:
      var campos: seq[string]
      for i in 0 .. 13: campos.add col(st, i)
      var r: RegistroLigacao
      if decodificar(campos.join("\x1f"), r): result.add r
  finally:
    fim(st)

proc removerLigacaoBanco*(id: string) =
  ## "Remover do registro" (aba Ligações): por ora, só usado no link de chamada.
  let st = preparar("DELETE FROM ligacoes WHERE id = ?")
  try:
    liga(st, 1, id)
    executar(st)
  finally:
    fim(st)

proc abrirBancoEscritaAux*(): bool =
  ## Conexão RW leve para threads auxiliares (ex.: worker de transcrição). Não executa migrações.
  if db != nil: return true
  let arq = dirDados() / NOME_DB
  if not fileExists(arq) or not fileExists(arquivoChave()): return false
  try:
    if carregarApi().len > 0: return false
    let chaveHex = chaveDoBanco()
    if api.cAbrir(arq.cstring, addr db, ABRIR_RW, nil) != 0:
      fecharBanco()
      return false
    execSql("PRAGMA key = \"x'" & chaveHex & "'\";")
    execSql("PRAGMA busy_timeout = 2000;")
    execSql("PRAGMA temp_store = MEMORY;")
    execSql("PRAGMA cache_size = -2048;")
    var temCol = false
    let stCol = preparar("PRAGMA table_info(mensagens);")
    try:
      while passo(stCol) == SQLITE_ROW:
        if col(stCol, 1) == "transcricao":
          temCol = true
          break
    finally:
      fim(stCol)
    if not temCol:
      fecharBanco()
      return false
    result = true
  except Exception:
    fecharBanco()
    result = false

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

# ---------------------------------------------------------------- títulos dos vídeos de link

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

# ---------------------------------------------------------------- nomes de quem esteve numa ligação

proc guardarPerfilLigacao*(jid, nome: string) =
  ## O nome que a pessoa definiu (perfil, ou o digitado por quem entra pelo navegador, sem conta), para o
  ## registro das ligações mostrar quem era depois de reabrir o programa (chamadas.lembrarPerfil).
  if jid.len == 0 or nome.len == 0: return
  let st = preparar("INSERT OR REPLACE INTO perfis_ligacao (jid, nome) VALUES (?, ?)")
  try:
    liga(st, 1, jid)
    liga(st, 2, nome)
    executar(st)
  finally:
    fim(st)

proc lerPerfisLigacao*(): seq[(string, string)] =
  ## Para a thread da interface: todos os nomes guardados (jid, nome).
  if not abrirBancoLeitura(): return
  try:
    let st = preparar("SELECT jid, nome FROM perfis_ligacao")
    try:
      while passo(st) == SQLITE_ROW: result.add (col(st, 0), col(st, 1))
    finally:
      fim(st)
  except Exception:
    fecharBanco()

# ---------------------------------------------------------------- status (metadados 24h e recibos)

const DURACAO_STATUS_SEG* = 86400'i64

proc agoraUnixStatus(agora: int64): int64 {.inline.} =
  if agora > 0: agora else: int64(epochTime())

proc apagarMidiasStatusEmDisco*(ids: seq[string], pastaCacheExtra = "") =
  ## Remove do cache local as mídias de Status expirados ou apagados.
  if ids.len == 0: return
  var pastas: seq[string]
  var vistas = initHashSet[string]()
  proc addPasta(p: string) =
    if p.len == 0: return
    let norm = p.toLowerAscii()
    if norm notin vistas:
      vistas.incl norm
      if dirExists(p): pastas.add p
  addPasta(pastaCacheExtra)
  addPasta(getTempDir() / "LiteZapp" / "Status")
  addPasta(dirDados() / "cache")
  let localApp = getEnv("LOCALAPPDATA")
  if localApp.len > 0: addPasta(localApp / "cache")
  if pastas.len == 0: return

  var prefixos: seq[string]
  var prefVistos = initHashSet[string]()
  for sid in ids:
    if sid.len == 0: continue
    for cand in [nomeArquivoSeguro(sid), sid]:
      if cand.len > 0 and cand notin prefVistos:
        prefVistos.incl cand
        prefixos.add cand

  for pasta in pastas:
    for pref in prefixos:
      try:
        for arq in walkFiles(pasta / (pref & ".*")):
          try: removeFile(arq)
          except CatchableError: discard
      except CatchableError: discard

proc normalizarJanelaStatus*(ts, exp, agora: int64): tuple[ts, exp: int64] =
  let base = agoraUnixStatus(agora)
  let t = if ts > 0: ts else: base
  let e = if exp > 0: exp else: t + DURACAO_STATUS_SEG
  (t, e)

proc limparStatusExpiradosSql(agora: int64) =
  let tAgora = agoraUnixStatus(agora)
  let corte24h = tAgora - DURACAO_STATUS_SEG
  var expIds: seq[string]
  let stSel = preparar("SELECT status_id FROM status_meta WHERE expiration <= ? OR timestamp < ?")
  try:
    liga(stSel, 1, tAgora)
    liga(stSel, 2, corte24h)
    while passo(stSel) == SQLITE_ROW:
      let sid = col(stSel, 0)
      if sid.len > 0: expIds.add sid
  finally:
    fim(stSel)

  let stDel = preparar("DELETE FROM status_meta WHERE expiration <= ? OR timestamp < ?")
  try:
    liga(stDel, 1, tAgora)
    liga(stDel, 2, corte24h)
    executar(stDel)
  finally:
    fim(stDel)

  let stPend = preparar("DELETE FROM status_vistos_pendentes WHERE criado_em < ? OR status_id NOT IN (SELECT status_id FROM status_meta)")
  try:
    liga(stPend, 1, corte24h)
    executar(stPend)
  finally:
    fim(stPend)

  let stRemExp = preparar("DELETE FROM status_remocoes_pendentes WHERE criado_em < ?")
  try:
    liga(stRemExp, 1, corte24h)
    executar(stRemExp)
  finally:
    fim(stRemExp)

  if expIds.len > 0:
    apagarMidiasStatusEmDisco(expIds)

  let pastaStatusTmp = getTempDir() / "LiteZapp" / "Status"
  if dirExists(pastaStatusTmp):
    var ativosPref = initHashSet[string]()
    let stAtivos = preparar("SELECT status_id FROM status_meta")
    try:
      while passo(stAtivos) == SQLITE_ROW:
        let sid = col(stAtivos, 0)
        if sid.len > 0:
          ativosPref.incl nomeArquivoSeguro(sid)
          ativosPref.incl sid
    finally:
      fim(stAtivos)
    try:
      for arq in walkFiles(pastaStatusTmp / "*"):
        let baixo = arq.toLowerAscii()
        if baixo.endsWith(".part") or baixo.endsWith(".tmp"): continue
        let base = splitFile(arq).name
        if base notin ativosPref:
          try: removeFile(arq)
          except CatchableError: discard
    except CatchableError: discard

proc limparStatusExpiradosBanco*(agora: int64 = 0) =
  if db == nil: return
  emTransacao:
    limparStatusExpiradosSql(agora)

proc salvarStatusMetasBanco*(itens: seq[StatusMetaInfo], reconciliarAusentes = false, agora: int64 = 0) =
  ## Persiste metadados de Status (sem mídias pesadas) e remove registros expirados (> 24h).
  if db == nil: return
  let tAgora = agoraUnixStatus(agora)
  let corte24h = tAgora - DURACAO_STATUS_SEG
  var idsAtivos = initHashSet[string]()
  var remocoesPend = initHashSet[string]()
  let stRemPend = preparar("SELECT status_id FROM status_remocoes_pendentes")
  try:
    while passo(stRemPend) == SQLITE_ROW:
      remocoesPend.incl col(stRemPend, 0)
  finally:
    fim(stRemPend)

  emTransacao:
    let st = preparar("""
      INSERT INTO status_meta
        (status_id, author_jid, contato, timestamp, expiration, media_type, caption, horario, media, is_viewed, cor_fundo, cor_texto, from_me, view_count, reacao_minha, reacoes_json)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT(status_id) DO UPDATE SET
        author_jid   = CASE WHEN excluded.author_jid <> '' THEN excluded.author_jid ELSE status_meta.author_jid END,
        contato      = CASE WHEN excluded.contato <> '' THEN excluded.contato ELSE status_meta.contato END,
        timestamp    = CASE WHEN excluded.timestamp > 0 THEN excluded.timestamp ELSE status_meta.timestamp END,
        expiration   = CASE WHEN excluded.expiration > 0 THEN excluded.expiration ELSE status_meta.expiration END,
        media_type   = CASE WHEN excluded.media_type <> '' THEN excluded.media_type ELSE status_meta.media_type END,
        caption      = CASE WHEN excluded.caption <> '' THEN excluded.caption ELSE status_meta.caption END,
        horario      = CASE WHEN excluded.horario <> '' THEN excluded.horario ELSE status_meta.horario END,
        media        = MAX(status_meta.media, excluded.media),
        is_viewed    = MAX(status_meta.is_viewed, excluded.is_viewed),
        cor_fundo    = CASE WHEN excluded.cor_fundo <> 0 THEN excluded.cor_fundo ELSE status_meta.cor_fundo END,
        cor_texto    = CASE WHEN excluded.cor_texto <> 0 THEN excluded.cor_texto ELSE status_meta.cor_texto END,
        from_me      = MAX(status_meta.from_me, excluded.from_me),
        view_count   = CASE WHEN excluded.view_count > status_meta.view_count THEN excluded.view_count ELSE status_meta.view_count END,
        reacao_minha = CASE WHEN excluded.reacao_minha <> '' THEN excluded.reacao_minha ELSE status_meta.reacao_minha END,
        reacoes_json = CASE WHEN excluded.reacoes_json <> '' THEN excluded.reacoes_json ELSE status_meta.reacoes_json END
    """)
    var expiradosEntrada: seq[string]
    try:
      for it in itens:
        if it.statusId.len == 0 or it.statusId in remocoesPend: continue
        let (ts, exp) = normalizarJanelaStatus(it.timestamp, it.expiration, tAgora)
        if exp <= tAgora or ts < corte24h:
          expiradosEntrada.add it.statusId
          continue
        idsAtivos.incl it.statusId
        liga(st, 1, it.statusId)
        liga(st, 2, it.authorJid)
        liga(st, 3, it.contato)
        liga(st, 4, ts)
        liga(st, 5, exp)
        liga(st, 6, it.mediaType)
        liga(st, 7, it.caption)
        liga(st, 8, it.horario)
        liga(st, 9, b(it.media))
        liga(st, 10, b(it.isViewed))
        liga(st, 11, int64(it.corFundo))
        liga(st, 12, int64(it.corTexto))
        liga(st, 13, b(it.fromMe))
        liga(st, 14, int64(it.viewCount))
        liga(st, 15, it.reacaoMinha)
        liga(st, 16, it.reacoesJson)
        executar(st)
    finally:
      fim(st)
    if expiradosEntrada.len > 0:
      apagarMidiasStatusEmDisco(expiradosEntrada)

    if reconciliarAusentes:
      # Remove Status que o autor apagou antes das 24h (mesmo recém-postados) ao receber snapshot completo.
      var obsoletos: seq[string]
      let stIds = preparar("SELECT status_id FROM status_meta")
      try:
        while passo(stIds) == SQLITE_ROW:
          let sid = col(stIds, 0)
          if sid notin idsAtivos:
            obsoletos.add sid
      finally:
        fim(stIds)
      if obsoletos.len > 0:
        let stRm = preparar("DELETE FROM status_meta WHERE status_id = ?")
        try:
          for sid in obsoletos:
            liga(stRm, 1, sid)
            executar(stRm)
        finally:
          fim(stRm)
        apagarMidiasStatusEmDisco(obsoletos)

    limparStatusExpiradosSql(tAgora)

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

proc removerStatusBanco*(statusId: string) =
  if db == nil or statusId.len == 0: return
  emTransacao:
    let st = preparar("DELETE FROM status_meta WHERE status_id = ?")
    try:
      liga(st, 1, statusId)
      executar(st)
    finally:
      fim(st)
  apagarMidiasStatusEmDisco(@[statusId])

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

proc listarStatusLocal*(agora: int64 = 0): seq[StatusMetaInfo] =
  ## Lê metadados de Status ativos no SQLite ordenados por `is_viewed ASC, timestamp DESC`.
  if not abrirBancoLeitura(): return
  let tAgora = agoraUnixStatus(agora)
  let corte24h = tAgora - DURACAO_STATUS_SEG
  try:
    let st = preparar("""
      SELECT status_id, author_jid, contato, timestamp, expiration, media_type, caption, horario, media, is_viewed, cor_fundo, cor_texto, from_me, view_count, reacao_minha, reacoes_json
      FROM status_meta
      WHERE expiration > ? AND timestamp >= ?
        AND status_id NOT IN (SELECT status_id FROM status_remocoes_pendentes)
      ORDER BY from_me DESC, is_viewed ASC, timestamp DESC
    """)
    try:
      liga(st, 1, tAgora)
      liga(st, 2, corte24h)
      while passo(st) == SQLITE_ROW:
        result.add StatusMetaInfo(
          statusId: col(st, 0),
          authorJid: col(st, 1),
          contato: col(st, 2),
          timestamp: colI(st, 3),
          expiration: colI(st, 4),
          mediaType: col(st, 5),
          caption: col(st, 6),
          horario: col(st, 7),
          media: colI(st, 8) != 0,
          isViewed: colI(st, 9) != 0,
          corFundo: uint32(colI(st, 10) and 0xFFFFFFFF'i64),
          corTexto: uint32(colI(st, 11) and 0xFFFFFFFF'i64),
          fromMe: colI(st, 12) != 0,
          viewCount: int(colI(st, 13)),
          reacaoMinha: col(st, 14),
          reacoesJson: col(st, 15)
        )
    finally:
      fim(st)
  except Exception:
    fecharBanco()
    result.setLen(0)

proc atualizarReacaoMsgBanco*(chatId, msgId, reacoes: string) =
  if db == nil or msgId.len == 0: return
  emTransacao:
    let st = preparar("UPDATE mensagens SET reacoes = ? WHERE id = ?")
    try:
      liga(st, 1, reacoes)
      liga(st, 2, msgId)
      executar(st)
    finally:
      fim(st)
  if chatId.len > 0: hashesChat.del(chatId)

proc atualizarReacaoStatusBanco*(statusId, reacaoMinha: string) =
  if db == nil or statusId.len == 0: return
  emTransacao:
    let st = preparar("UPDATE status_meta SET reacao_minha = ? WHERE status_id = ?")
    try:
      liga(st, 1, reacaoMinha)
      liga(st, 2, statusId)
      executar(st)
    finally:
      fim(st)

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

proc lerStatusMetaPorIdBanco*(statusId: string): StatusMetaInfo =
  if db == nil or statusId.len == 0: return
  let st = preparar("SELECT status_id, author_jid, contato, timestamp, expiration, media_type, caption, horario, media, is_viewed, cor_fundo, cor_texto, from_me, view_count, reacao_minha, reacoes_json FROM status_meta WHERE status_id = ? LIMIT 1")
  try:
    liga(st, 1, statusId)
    if passo(st) == SQLITE_ROW:
      result = StatusMetaInfo(
        statusId: col(st, 0), authorJid: col(st, 1), contato: col(st, 2),
        timestamp: colI(st, 3), expiration: colI(st, 4), mediaType: col(st, 5),
        caption: col(st, 6), horario: col(st, 7), media: colI(st, 8) != 0,
        isViewed: colI(st, 9) != 0, corFundo: uint32(colI(st, 10) and 0xFFFFFFFF'i64),
        corTexto: uint32(colI(st, 11) and 0xFFFFFFFF'i64), fromMe: colI(st, 12) != 0,
        viewCount: int(colI(st, 13)), reacaoMinha: col(st, 14), reacoesJson: col(st, 15)
      )
  finally:
    fim(st)

proc salvarOuRemoverReacaoStatusDmBanco*(idReg, chatId, remetente, texto, hora: string,
                                         euMesmo: bool, t: int64, citAutor, citTexto: string, citEu: bool) =
  ## Persiste ou remove na conversa privada o registro vinculado à reação ao status.
  if db == nil or idReg.len == 0 or chatId.len == 0: return
  emTransacao:
    if texto.len == 0:
      let stDel = preparar("DELETE FROM mensagens WHERE id = ?")
      try:
        liga(stDel, 1, idReg)
        executar(stDel)
      finally:
        fim(stDel)
    else:
      let m = MsgInfo(
        id: idReg, remetente: remetente, texto: texto, hora: hora,
        euMesmo: euMesmo, ehAudio: false, t: t, ack: (if euMesmo: 2 else: -1),
        tAck: t, duracao: 0, tipo: "status_reacao",
        citAutor: citAutor, citTexto: citTexto, citTipo: "status_reacao", citEu: citEu
      )
      let st = preparar("INSERT OR REPLACE INTO mensagens " &
        "(id, chat_id, remetente, texto, hora, eu, eh_audio, t, ack, t_ack, duracao, tipo, " &
        "mencionados, mencoes_nomes, cit_autor, cit_texto, cit_tipo, cit_eu, transcricao, reacoes, rem_jid, cit_jid, cit_id) " &
        "VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)")
      try:
        ligarMsg(st, chatId, m)
        executar(st)
      finally:
        fim(st)
  hashesChat.del(chatId)

# ---------------------------------------------------------------- logout

proc limparTudoLocal*() =
  ## Sair da conta: apaga banco, chave e mídias. A próxima conta recebe banco e chave novos
  ## e passa pelo bootstrap do zero.
  fecharBanco()
  descartarBanco()
  try:
    if dirExists(pastaMidia()): removeDir(pastaMidia())
  except Exception: discard
  let erro = abrirBanco()
  if erro.len > 0: raise newException(IOError, erro)

# ---------------------------------------------------------------- leitura auxiliar de sessao.db (whatsmeow)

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
  ## Lê em modo somente leitura tabelas existentes em `sessao.db` (whatsmeow) caso `litezapp.db`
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

# --- Enquetes: pergunta, opções e o MessageInfo para votar; e os votos que chegaram (já decifrados) ---

type
  EnqueteGuardada* = object
    msgId*, chatId*, pergunta*: string
    opcoes*: seq[string]
    maximo*: int                 ## 1 = uma resposta; 0 = várias
    info*: string                ## MessageInfo (protobuf) da enquete, para montar o voto

  VotoGuardado* = object
    eleitor*, nome*: string      ## eleitor "eu" = eu mesmo (deste ou de outro aparelho)
    opcoes*: seq[string]         ## nomes das opções escolhidas
    eu*: bool

const SEP_OPCOES = "\x1e"

proc registrarEnquete*(en: EnqueteGuardada, substituir: bool) =
  ## substituir = false: não troca uma enquete já guardada (o histórico não apaga o MessageInfo original).
  if en.msgId.len == 0: return
  let st = preparar((if substituir: "INSERT OR REPLACE" else: "INSERT OR IGNORE") &
                    " INTO enquetes (msg_id, chat_id, pergunta, opcoes, maximo, info_b64) VALUES (?, ?, ?, ?, ?, ?)")
  try:
    liga(st, 1, en.msgId)
    liga(st, 2, en.chatId)
    liga(st, 3, en.pergunta)
    liga(st, 4, en.opcoes.join(SEP_OPCOES))
    liga(st, 5, int64(en.maximo))
    liga(st, 6, encode(en.info))
    executar(st)
  finally:
    fim(st)

proc carregarEnquete*(msgId: string): EnqueteGuardada =
  ## msgId vazio no resultado = não está guardada.
  if msgId.len == 0: return
  let st = preparar("SELECT chat_id, pergunta, opcoes, maximo, info_b64 FROM enquetes WHERE msg_id = ?")
  try:
    liga(st, 1, msgId)
    if passo(st) == SQLITE_ROW:
      result.msgId = msgId
      result.chatId = col(st, 0)
      result.pergunta = col(st, 1)
      result.opcoes = col(st, 2).split(SEP_OPCOES)
      result.maximo = (try: parseInt(col(st, 3)) except ValueError: 0)
      try: result.info = decode(col(st, 4))
      except CatchableError: result.info = ""
  finally:
    fim(st)

proc registrarVotoEnquete*(msgId: string, v: VotoGuardado, substituir = true) =
  ## O voto novo substitui o anterior da mesma pessoa; sem opções, a pessoa tirou o voto.
  ## substituir = false (histórico): não troca um voto que já chegou ao vivo.
  if msgId.len == 0 or v.eleitor.len == 0: return
  if v.opcoes.len == 0:
    if not substituir: return
    let st = preparar("DELETE FROM enquete_votos WHERE msg_id = ? AND eleitor = ?")
    try:
      liga(st, 1, msgId)
      liga(st, 2, v.eleitor)
      executar(st)
    finally:
      fim(st)
    return
  let st = preparar((if substituir: "INSERT OR REPLACE" else: "INSERT OR IGNORE") &
                    " INTO enquete_votos (msg_id, eleitor, nome, opcoes, eu, t) VALUES (?, ?, ?, ?, ?, ?)")
  try:
    liga(st, 1, msgId)
    liga(st, 2, v.eleitor)
    liga(st, 3, v.nome)
    liga(st, 4, v.opcoes.join(SEP_OPCOES))
    liga(st, 5, int64(if v.eu: 1 else: 0))
    liga(st, 6, getTime().toUnix())
    executar(st)
  finally:
    fim(st)

proc carregarVotosEnquete*(msgId: string): seq[VotoGuardado] =
  if msgId.len == 0: return
  let st = preparar("SELECT eleitor, nome, opcoes, eu FROM enquete_votos WHERE msg_id = ? ORDER BY t")
  try:
    liga(st, 1, msgId)
    while passo(st) == SQLITE_ROW:
      result.add VotoGuardado(eleitor: col(st, 0), nome: col(st, 1), opcoes: col(st, 2).split(SEP_OPCOES),
                              eu: col(st, 3) == "1")
  finally:
    fim(st)

# --- Mensagens agendadas. Com rkid: o servidor do WhatsApp guarda e libera na hora (aqui só a lista).
# Sem rkid: guardadas aqui e enviadas pelo próprio LiteZapp na hora marcada. ---

type
  Agendada* = object
    id*: int64
    chatId*, nome*, texto*: string
    grupo*: bool
    quando*: int64               ## hora de enviar (Unix, segundos)
    msgId*, rkid*: string        ## preenchidos quando o servidor do WhatsApp é quem envia
    ack*: int                    ## recibo que chegou antes de ela entrar na conversa; ACK_FALHA = o WhatsApp recusou

proc registrarAgendada*(a: Agendada) =
  if a.chatId.len == 0 or a.texto.len == 0: return
  let st = preparar("INSERT INTO agendadas (chat_id, grupo, nome, texto, quando, msg_id, rkid) VALUES (?, ?, ?, ?, ?, ?, ?)")
  try:
    liga(st, 1, a.chatId)
    liga(st, 2, int64(if a.grupo: 1 else: 0))
    liga(st, 3, a.nome)
    liga(st, 4, a.texto)
    liga(st, 5, a.quando)
    liga(st, 6, a.msgId)
    liga(st, 7, a.rkid)
    executar(st)
  finally:
    fim(st)

proc removerAgendada*(id: int64) =
  let st = preparar("DELETE FROM agendadas WHERE id = ?")
  try:
    liga(st, 1, id)
    executar(st)
  finally:
    fim(st)

type
  AgendadaRecebida* = object     ## agendada por outra pessoa: chega trancada, e a chave vem na hora marcada
    rkid*: string
    eventoB64*: string           ## evento de mensagem, como veio da DLL
    chave*: string               ## base64
    quando*: int64

const AGENDADA_RECEBIDA_VALIDADE = 30 * 24 * 60 * 60   # como no WhatsApp Web; a cancelada por quem enviou nunca abre

proc guardarAgendadaRecebida*(a: AgendadaRecebida): AgendadaRecebida =
  ## Junta o que chegou (a mensagem ou a chave, em qualquer ordem) com o que já havia e devolve o resultado.
  let agora = getTime().toUnix()
  let stVelhas = preparar("DELETE FROM agendadas_recebidas WHERE criado_em < ?")
  try:
    liga(stVelhas, 1, agora - AGENDADA_RECEBIDA_VALIDADE)
    executar(stVelhas)
  finally:
    fim(stVelhas)
  let st = preparar("INSERT INTO agendadas_recebidas (rkid, evento_b64, chave, quando, criado_em) VALUES (?, ?, ?, ?, ?) " &
                    "ON CONFLICT(rkid) DO UPDATE SET " &
                    "evento_b64 = CASE WHEN excluded.evento_b64 <> '' THEN excluded.evento_b64 ELSE evento_b64 END, " &
                    "chave = CASE WHEN excluded.chave <> '' THEN excluded.chave ELSE chave END, " &
                    "quando = CASE WHEN excluded.quando > 0 THEN excluded.quando ELSE quando END")
  try:
    liga(st, 1, a.rkid)
    liga(st, 2, a.eventoB64)
    liga(st, 3, a.chave)
    liga(st, 4, a.quando)
    liga(st, 5, agora)
    executar(st)
  finally:
    fim(st)
  result.rkid = a.rkid
  let stLer = preparar("SELECT evento_b64, chave, quando FROM agendadas_recebidas WHERE rkid = ?")
  try:
    liga(stLer, 1, a.rkid)
    if passo(stLer) == SQLITE_ROW:
      result.eventoB64 = col(stLer, 0)
      result.chave = col(stLer, 1)
      result.quando = (try: parseBiggestInt(col(stLer, 2)).int64 except ValueError: 0'i64)
  finally:
    fim(stLer)

proc removerAgendadaRecebida*(rkid: string) =
  let st = preparar("DELETE FROM agendadas_recebidas WHERE rkid = ?")
  try:
    liga(st, 1, rkid)
    executar(st)
  finally:
    fim(st)

proc anotarAckAgendada*(msgIds: seq[string], ack: int) =
  ## O recibo de entrega chega ao agendar, e o de leitura pode chegar antes do aviso de que ela saiu.
  ## ACK_FALHA vale sempre; os outros só avançam.
  for id in msgIds:
    if id.len == 0: continue
    let st = preparar("UPDATE agendadas SET ack = ?1 WHERE msg_id = ?2 AND (?1 < 0 OR (ack >= 0 AND ack < ?1))")
    try:
      liga(st, 1, int64(ack))
      liga(st, 2, id)
      executar(st)
    finally:
      fim(st)

proc carregarAgendadas*(ate: int64 = high(int64)): seq[Agendada] =
  ## Em ordem de horário. ate = só as que já deviam ter saído até esse momento.
  ## Na interface, abra antes a conexão de leitura (abrirBancoLeitura).
  let st = preparar("SELECT id, chat_id, grupo, nome, texto, quando, msg_id, rkid, ack FROM agendadas WHERE quando <= ? ORDER BY quando, id")
  try:
    liga(st, 1, ate)
    while passo(st) == SQLITE_ROW:
      result.add Agendada(id: (try: parseBiggestInt(col(st, 0)).int64 except ValueError: 0'i64),
                          chatId: col(st, 1), grupo: col(st, 2) == "1", nome: col(st, 3), texto: col(st, 4),
                          quando: (try: parseBiggestInt(col(st, 5)).int64 except ValueError: 0'i64),
                          msgId: col(st, 6), rkid: col(st, 7),
                          ack: (try: parseInt(col(st, 8)) except ValueError: 0))
  finally:
    fim(st)
