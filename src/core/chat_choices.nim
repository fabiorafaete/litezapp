## Yes or no kept for each chat: archived, pinned. It is a choice made in LiteZapp, or what WhatsApp told last, also for
## a chat that is not loaded yet. It counts more than the history and the session database, which may be older.
import std/[options, strutils, tables]

type ChoiceTable* = Table[string, bool]

proc otherKeys(choices: ChoiceTable, phoneOf: Table[string, string], id: string): seq[string] =
  ## It may have been kept with the @lid, before the number was known.
  for other in choices.keys:
    if other != id and other.endsWith("@lid") and phoneOf.getOrDefault(other) == id: result.add other

proc choiceOf*(choices: ChoiceTable, phoneOf: Table[string, string], id: string): Option[bool] =
  if choices.hasKey(id): return some(choices[id])
  let others = otherKeys(choices, phoneOf, id)
  if others.len > 0: result = some(choices[others[0]])

proc noteServerChoice*(choices: var ChoiceTable, phoneOf: Table[string, string], id: string, value: bool): bool =
  ## Changed here or on another device: WhatsApp counts more than what was kept. true = the table changed.
  for other in otherKeys(choices, phoneOf, id):
    choices.del other
    result = true
  if choices.getOrDefault(id, not value) != value:
    choices[id] = value
    result = true

proc forgetChoice*(choices: var ChoiceTable, ids: openArray[string]): bool =
  ## The chat was deleted. true = the table changed.
  for id in ids:
    if choices.hasKey(id):
      choices.del id
      result = true
