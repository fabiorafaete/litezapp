## Status updates received in the last 24 hours.

import std/[os, strutils, sets, times]
import app_data, media_storage, db_open, db_sqlcipher

const
  DURACAO_STATUS_SEG* = 86400'i64

proc agoraUnixStatus*(agora: int64): int64 {.inline.} =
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
