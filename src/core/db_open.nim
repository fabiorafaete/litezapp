## Opens, updates, closes and clears the encrypted local database.

import std/[os, strutils, tables, hashes, sets, json, times]
import app_data, app_log, db_key, media_storage, i18n, db_meta, db_sqlcipher

const
  NOME_DB = "litezapp.db"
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
CREATE TABLE IF NOT EXISTS pending_transcripts (msg_id TEXT PRIMARY KEY);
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
CREATE TABLE IF NOT EXISTS favoritas (msg_id TEXT PRIMARY KEY, chat_id TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS reacoes_autores (
  msg_id TEXT NOT NULL, autor TEXT NOT NULL, nome TEXT NOT NULL DEFAULT '', emoji TEXT NOT NULL,
  ordem INTEGER NOT NULL DEFAULT 0, PRIMARY KEY (msg_id, autor));
CREATE TABLE IF NOT EXISTS perfis_ligacao (jid TEXT PRIMARY KEY, nome TEXT NOT NULL);
"""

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

var databaseSetAside* = false   ## the saved chats could not be opened, and a new database was created

proc databaseFiles(): seq[string] =
  for suf in ["", "-wal", "-shm"]: result.add dirDados() / (NOME_DB & suf)
  result.add arquivoChave()

proc descartarBanco(): bool =
  ## Sair da conta: nada dela fica no computador, nem o que foi posto de lado por setDatabaseAside.
  ## false = the database is in use by another program. Its key stays too, so that it can be opened and emptied.
  let main = dirDados() / NOME_DB
  if fileExists(main) and not tryRemoveFile(main): return false
  result = true
  var files = databaseFiles()
  for kind, path in walkDir(dirDados()):
    if kind == pcFile and path.endsWith(".bad"): files.add path
  for path in files:
    try:
      if fileExists(path): removeFile(path)
    except Exception: discard

proc setDatabaseAside(): bool =
  ## A database that cannot be opened is renamed, never deleted: its key may still be recovered.
  let suffix = "." & now().format("yyyyMMddHHmmss") & ".bad"
  var moved: seq[string]
  for path in databaseFiles():
    if not fileExists(path): continue
    try:
      moveFile(path, path & suffix)
      moved.add path
    except Exception:
      # In use by another program: everything goes back, because the key and the file only work together.
      for done in moved:
        try: moveFile(done & suffix, done)
        except Exception: discard
      return false
  databaseSetAside = moved.len > 0
  true

proc unreadableDatabase(error: string): bool =
  ## The file itself is the problem. Anything else (busy, disk, memory) can work in the next try.
  "not a database" in error or "malformed" in error

proc abrirUmaVez(recuperavel: var bool): string =
  let err = carregarApi()
  if err.len > 0: return err
  recuperavel = false
  let arq = dirDados() / NOME_DB
  var chaveHex = ""
  try:
    chaveHex = chaveDoBanco()
  except UnreadableKey as ex:
    recuperavel = true
    return ex.msg
  if api.cAbrir(arq.cstring, addr db, ABRIR_RW_CRIAR, nil) != 0:
    let m = msgErro()
    fecharBanco()
    return t("Não consegui abrir o banco local: ", "Couldn't open the local database: ", "No se pudo abrir la base de datos local: ") & m
  execSql("PRAGMA key = \"x'" & chaveHex & "'\";")
  execSql("PRAGMA busy_timeout = 3000;")      # há um segundo gravador (abrirBancoEscritaAux): espera em vez de SQLITE_BUSY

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
    recuperavel = unreadableDatabase(ex.msg)
    fecharBanco()
    return ex.msg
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
  const TRIES = 4
  for tentativa in 1 .. TRIES:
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
    if tentativa == TRIES: return erro
    if recuperavel:
      if databaseSetAside or not setDatabaseAside(): return erro
    else: sleep(400)   # an antivirus or a backup can hold the file for a moment
  t("Falha desconhecida ao abrir o banco local.", "Unknown failure opening the local database.", "Error desconocido al abrir la base de datos local.")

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

proc clearLocalData*() =
  ## Another account connected: every table is emptied. The file stays, because the window may be reading it.
  hashesChat = initTable[string, Hash]()
  var tables: seq[string]
  let st = preparar("SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%'")
  try:
    while passo(st) == SQLITE_ROW: tables.add col(st, 0)
  finally:
    fim(st)
  emTransacao:
    for table in tables: execSql("DELETE FROM \"" & table & "\";")
  try:
    if dirExists(pastaMidia()): removeDir(pastaMidia())
  except Exception: discard

proc limparTudoLocal*(): bool {.discardable.} =
  ## true = the chats are gone, even if the new database did not open.
  ## Sair da conta: apaga banco, chave e mídias. A próxima conta recebe banco e chave novos
  ## e passa pelo bootstrap do zero.
  fecharBanco()
  result = descartarBanco()
  try:
    if dirExists(pastaMidia()): removeDir(pastaMidia())
  except Exception: discard
  let erro = abrirBanco()
  if erro.len > 0:
    escreverLog("BANCO: " & erro)
    return
  if not result:
    clearLocalData()
    result = true
