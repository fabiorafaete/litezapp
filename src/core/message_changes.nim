## What changed between two versions of the messages of a chat, so that only that is saved and shown.

import std/tables
import app_data

proc chaveDaMsg*(m: MsgInfo): string =
  if m.id.len > 0: m.id
  else: $m.t & "_" & m.remetente & "_" & m.texto

proc msgIgual*(a, b: MsgInfo): bool =
  a.texto == b.texto and a.ack == b.ack and a.tAck == b.tAck and a.t == b.t and
  a.duracao == b.duracao and a.ehAudio == b.ehAudio and a.tipo == b.tipo and
  a.hora == b.hora and a.remetente == b.remetente and a.euMesmo == b.euMesmo and
  a.mencionados == b.mencionados and a.mencoesNomes == b.mencoesNomes and
  a.citAutor == b.citAutor and a.citTexto == b.citTexto and
  a.citTipo == b.citTipo and a.citEu == b.citEu and
  a.transcricao == b.transcricao and a.reacoes == b.reacoes and a.remJid == b.remJid and a.citJid == b.citJid and a.citId == b.citId

type
  ChatChange* = object      ## what changed between two versions of a chat
    changed*, removed*: seq[MsgInfo]
    first*: int            ## position, in the new version, of the first message the window has to receive again

proc compareMessages*(before, after: seq[MsgInfo]): ChatChange =
  ## Dropping only the oldest ones (limit of messages per chat) does not count for `first`: the window may keep
  ## showing them. Any other message that left makes it 0, the whole chat.
  result.first = after.len
  var position = initTable[string, int]()
  for i, m in before: position[chaveDaMsg(m)] = i
  var kept = newSeq[bool](before.len)
  var oldest = before.len          # old position of the first message that changed: it may have moved to a later one
  for i, m in after:
    let old = position.getOrDefault(chaveDaMsg(m), -1)
    if old >= 0: kept[old] = true
    if old < 0 or not msgIgual(before[old], m):
      result.changed.add m
      result.first = min(result.first, i)
      if old >= 0: oldest = min(oldest, old)
  for i, m in before:
    if kept[i]: continue
    if i != result.removed.len: result.first = 0
    result.removed.add m
  if oldest < before.len: result.first = clamp(oldest - result.removed.len, 0, result.first)
