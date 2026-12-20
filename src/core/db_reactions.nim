## Who reacted to each message, and with what. The message itself keeps only the summary that its row shows.

import std/tables
import app_data, db_sqlcipher

type
  Reaction* = object
    author*: string    ## chat id of the person, "" = me
    name*: string      ## as it was shown when the reaction arrived
    emoji*: string

const UNKNOWN_AUTHOR = "?"   ## reactions counted before this table existed: "?1", "?2"...

proc isUnknown(r: Reaction): bool = r.author.len > 0 and r.author[0] == UNKNOWN_AUTHOR[0]

proc reactionsFromSummary*(summary: string): seq[Reaction] =
  ## The old count, as reactions of nobody in particular.
  var n = 0
  for r in parsearReacoesMsg(summary):
    for i in 0 ..< r.count:
      if i == 0 and r.porMim: result.add Reaction(emoji: r.emoji)
      else:
        inc n
        result.add Reaction(author: UNKNOWN_AUTHOR & $n, emoji: r.emoji)

proc withReaction*(reactions: seq[Reaction], one: Reaction): seq[Reaction] =
  ## Each person has one reaction in a message: the new one takes the place of the other. Empty emoji = removed.
  var found = false
  for r in reactions:
    if r.author != one.author: result.add r
    else:
      found = true
      if one.emoji.len > 0: result.add one
  if found: return
  if one.emoji.len > 0: result.add one
  elif one.author.len > 0:
    for i in countdown(result.high, 0):   # taken back by somebody whose reaction was only counted
      if result[i].isUnknown:
        result.delete(i)
        break

proc reactionSummary*(reactions: seq[Reaction]): string =
  var list: seq[ReacaoMsg]
  var at: Table[string, int]
  for r in reactions:
    if r.emoji.len == 0: continue
    if not at.hasKey(r.emoji):
      at[r.emoji] = list.len
      list.add ReacaoMsg(emoji: r.emoji)
    inc list[at[r.emoji]].count
    if r.author.len == 0: list[at[r.emoji]].porMim = true
  serializarReacoesMsg(list)

proc reactionsOf*(msgId: string): seq[Reaction] =
  let st = preparar("SELECT autor, nome, emoji FROM reacoes_autores WHERE msg_id = ? ORDER BY ordem")
  try:
    liga(st, 1, msgId)
    while passo(st) == SQLITE_ROW: result.add Reaction(author: col(st, 0), name: col(st, 1), emoji: col(st, 2))
  finally:
    fim(st)

proc saveReactions*(messages: openArray[tuple[msgId: string, all: seq[Reaction]]]) =
  ## Every reaction of each message: the ones saved before are replaced.
  if messages.len == 0: return
  emTransacao:
    for (msgId, all) in messages:
      let del = preparar("DELETE FROM reacoes_autores WHERE msg_id = ?")
      try:
        liga(del, 1, msgId)
        executar(del)
      finally:
        fim(del)
      for i, r in all:
        let st = preparar("INSERT OR REPLACE INTO reacoes_autores (msg_id, autor, nome, emoji, ordem) VALUES (?, ?, ?, ?, ?)")
        try:
          liga(st, 1, msgId)
          liga(st, 2, r.author)
          liga(st, 3, r.name)
          liga(st, 4, r.emoji)
          liga(st, 5, int64(i))
          executar(st)
        finally:
          fim(st)

proc react*(msgId, summary: string, one: Reaction): string =
  ## Saves the reaction of one person (empty emoji = took it back) and returns the new summary. `summary` is the one
  ## that the message has now, for messages that only had the count.
  var reactions = reactionsOf(msgId)
  if reactions.len == 0: reactions = reactionsFromSummary(summary)
  reactions = withReaction(reactions, one)
  saveReactions([(msgId, reactions)])
  reactionSummary(reactions)
