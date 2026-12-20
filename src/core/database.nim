## Local database, encrypted at rest (SQLCipher, full page AES-256).
##
## - Everything in litezapp.db (texts, names, times, ids, paths) is encrypted, including the WAL log and the indexes.
## - Safety lock: if the DLL is not SQLCipher, or the file has the "SQLite format 3" header, the database does NOT
##   open and nothing is written.
## - Writing belongs to the Neonize thread. The interface thread opens its own read-only connection
##   (abrirBancoLeitura) to show the last messages at once. WAL lets both work together.
##
## Each subject has its own db_ module. This one gathers them for who needs several.

import db_calls, db_media, db_messages, db_meta, db_my_status, db_open, db_polls, db_reactions,
  db_scheduled, db_session_import, db_sqlcipher, db_starred, db_status, db_status_queue, db_sync,
  db_transcripts

export db_messages, db_sync, db_my_status, db_session_import, db_polls, db_scheduled,
  db_open, db_media, db_calls, db_transcripts, db_status_queue, db_starred, db_reactions
export db_meta except lerMeta, gravarMeta
export db_status except agoraUnixStatus
export execSql, emTransacao, loteBancoAberto, abrirLoteBanco, fecharLoteBanco
