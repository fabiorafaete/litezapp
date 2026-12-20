## Messages: reading, saving, merging, searching and deleting.

import std/[strutils, tables, hashes, algorithm, sets]
import app_data, db_sqlcipher
from contact_display import lerNome

type
  LoteChat* = object
    chatId*: string
    msgs*: seq[MsgInfo]
    ultimoT*: int64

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

const
  COLUNAS_MSG = "id, remetente, texto, hora, eu, eh_audio, t, ack, t_ack, duracao, tipo, " &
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

proc messagesWhere*(condition, chatId: string, limit: int): seq[tuple[chatId: string, msg: MsgInfo]] =
  ## Messages of any chat that match a condition written in the code (never typed text), the newest first.
  ## `chatId` fills the only `?` of the condition ("" = it has none).
  let st = preparar("SELECT " & COLUNAS_MSG & ", chat_id FROM mensagens WHERE " & condition &
                    " ORDER BY t DESC, rowid DESC LIMIT " & $limit)
  try:
    if chatId.len > 0: liga(st, 1, chatId)
    while passo(st) == SQLITE_ROW: result.add (col(st, 23), msgDaLinha(st))
  finally:
    fim(st)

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
    for sql in ["DELETE FROM reacoes_autores WHERE msg_id IN (SELECT id FROM mensagens WHERE chat_id = ?)",
                "DELETE FROM favoritas WHERE msg_id IN (SELECT id FROM mensagens WHERE chat_id = ?)"]:
      let st = preparar(sql)
      try:
        liga(st, 1, chatId)
        executar(st)
      finally:
        fim(st)
    apagarMsgsDoChat(chatId)
    for sql in ["DELETE FROM favoritas WHERE chat_id = ?",
                "DELETE FROM sync_estado WHERE chat_id = ?",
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
  ## Jumps from one chat to the next in the index: DISTINCT would read the entry of every message.
  let st = preparar("WITH RECURSIVE c(id) AS (SELECT min(chat_id) FROM mensagens UNION ALL " &
                    "SELECT (SELECT min(chat_id) FROM mensagens WHERE chat_id > c.id) FROM c WHERE c.id IS NOT NULL) " &
                    "SELECT id FROM c WHERE id IS NOT NULL")
  try:
    while passo(st) == SQLITE_ROW: result.add col(st, 0)
  finally:
    fim(st)

proc hasSavedMessages*(): bool =
  let st = preparar("SELECT 1 FROM mensagens LIMIT 1")
  try: result = passo(st) == SQLITE_ROW
  finally: fim(st)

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
                "DELETE FROM hist_completo WHERE chat_id = ?",
                "UPDATE favoritas SET chat_id = ? WHERE chat_id = ?"]:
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


const
  SQL_UPSERT_MSG = "INSERT INTO mensagens " &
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

proc gravarMsgsAlteradas*(chatId: string, msgs: seq[MsgInfo], removed: seq[MsgInfo] = @[]) =
  ## Grava SOMENTE estas mensagens (novas ou alteradas) do chat, numa transação (UPSERT).
  ## `removed` leave the chat in the same transaction, one by one: the other rows are not written again.
  if msgs.len == 0 and removed.len == 0: return
  emTransacao:
    if removed.len > 0:
      let del = preparar("DELETE FROM mensagens WHERE id = ? AND chat_id = ?")
      try:
        for m in removed:
          liga(del, 1, idParaBanco(chatId, m))
          liga(del, 2, chatId)
          executar(del)
      finally:
        fim(del)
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
                "DELETE FROM reacoes_autores WHERE msg_id = ?",
                "DELETE FROM favoritas WHERE msg_id = ?",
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

proc chatsComTexto*(q: string, normalizar: proc (s: string): string {.nimcall, gcsafe.},
                   stop: proc (): bool = nil): HashSet[string] =
  ## Conversas com ao menos uma mensagem cujo texto (normalizado) contém `q` (já normalizado).
  ## `stop`, asked from time to time, ends the reading early.
  ## UMA varredura sequencial da tabela, sem montar MsgInfo e sem uma consulta por conversa
  ## (antes: carregava todas as mensagens de todas as conversas, uma conversa por vez).
  result = initHashSet[string]()
  if q.len == 0: return
  let st = preparar("SELECT chat_id, texto FROM mensagens")
  try:
    var read = 0
    while passo(st) == SQLITE_ROW:
      inc read
      if stop != nil and (read and 1023) == 0 and stop(): return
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

proc unreadAfter*(chatId: string, readIds: seq[string]): int =
  ## Messages of other people newer than the last one of `readIds`. -1 when none of them is stored.
  var last = -1'i64
  for id in readIds:
    let st = preparar("SELECT t FROM mensagens WHERE id = ?")
    try:
      liga(st, 1, id)
      if passo(st) == SQLITE_ROW: last = max(last, colI(st, 0))
    finally:
      fim(st)
  if last < 0: return -1
  let st = preparar("SELECT count(*) FROM mensagens WHERE chat_id = ? AND eu = 0 AND t > ?")
  try:
    liga(st, 1, chatId)
    liga(st, 2, last)
    if passo(st) == SQLITE_ROW: result = int(colI(st, 0))
  finally:
    fim(st)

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

