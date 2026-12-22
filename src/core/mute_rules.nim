## Which chats are muted. `chosen` is what is saved here: a choice made in LiteZapp, or one that arrived from the phone
## for a chat not loaded yet. `server` is what the last chat list knew. The values are 0 = not muted, -1 = always,
## otherwise until when (Unix seconds).
import std/tables

type MuteTable* = Table[string, int64]

proc isMuted*(until, now: int64): bool = until == -1 or until > now

proc chosenKeys(chosen: MuteTable, phoneOf: Table[string, string], id: string): seq[string] =
  ## The choice may have been saved with the @lid, before the number was known.
  if chosen.hasKey(id): result.add id
  for other in chosen.keys:
    if other != id and phoneOf.getOrDefault(other) == id: result.add other

proc mutedUntil*(chosen, server: MuteTable, phoneOf: Table[string, string], id: string, now: int64): int64 =
  ## A mute that is over counts as 0.
  let keys = chosenKeys(chosen, phoneOf, id)
  result = if keys.len > 0: chosen[keys[0]] else: server.getOrDefault(id, 0)
  if not isMuted(result, now): result = 0

proc noteServerMute*(chosen, server: var MuteTable, phoneOf: Table[string, string], id: string, until: int64,
                     loaded: bool): bool =
  ## Muted or not on another device: it replaces the choice made here. A chat that is not `loaded` has nowhere else to
  ## keep it, so it goes to the saved choices. true = the saved choices changed.
  for key in chosenKeys(chosen, phoneOf, id):
    chosen.del key
    result = true
  if until == 0: server.del id else: server[id] = until
  if not loaded and until != 0:
    chosen[id] = until
    result = true

proc confirmedByServer*(chosen, server: MuteTable, phoneOf: Table[string, string], now: int64): seq[string] =
  ## Choices that the server already has: from then on, the server counts.
  for id, until in chosen:
    let known = server.getOrDefault(id, server.getOrDefault(phoneOf.getOrDefault(id), 0))
    if isMuted(until, now) == isMuted(known, now): result.add id
