## Polls: question, options, the data needed to vote and the votes received.

import std/[strutils, times, base64]
import db_sqlcipher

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

const
  SEP_OPCOES = "\x1e"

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
