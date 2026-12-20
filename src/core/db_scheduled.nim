## Scheduled messages, mine and from other people.
## With rkid, the WhatsApp server keeps the message and releases it on time (here only the list).
## Without rkid, it is kept here and LiteZapp itself sends it.

import std/[strutils, times]
import db_sqlcipher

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

const
  AGENDADA_RECEBIDA_VALIDADE = 30 * 24 * 60 * 60   # como no WhatsApp Web; a cancelada por quem enviou nunca abre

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
