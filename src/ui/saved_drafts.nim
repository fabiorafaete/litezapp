## Drafts kept in the encrypted database, so closing the program does not lose what was not sent.

import std/[json, tables]
import mentions, wppapi
import mention_state, open_chat_state

var
  loaded = false
  lastSaved = ""

proc asJson(): string =
  var all = newJObject()
  for chatId, text in drafts:
    if text.len == 0: continue
    var mentioned = newJArray()
    for m in draftMentions.getOrDefault(chatId): mentioned.add %*[m.jid, m.numero, m.rotulo]
    all[chatId] = %*{"text": text, "mentions": mentioned}
  if all.len > 0: $all else: ""

proc loadDrafts*() =
  ## Once, when the first chat opens. What was typed in this session wins.
  if loaded: return
  let (ok, saved) = savedDraftsLocal()
  if not ok: return           # try again in the next chat; storing now would erase the saved ones
  loaded = true
  if saved.len == 0: return
  try:
    for chatId, draft in parseJson(saved):
      if drafts.getOrDefault(chatId).len > 0: continue   # an empty one only says that the chat was opened
      drafts[chatId] = draft["text"].getStr
      var mentioned: seq[MencaoAtiva]
      for m in draft["mentions"]: mentioned.add MencaoAtiva(jid: m[0].getStr, numero: m[1].getStr, rotulo: m[2].getStr)
      if mentioned.len > 0: draftMentions[chatId] = mentioned
    lastSaved = asJson()
  except CatchableError: registrarExcecao("Could not read the drafts")

proc storeDrafts*() =
  if not loaded: return       # nothing was typed, and the saved ones are still there
  let now = asJson()
  if now == lastSaved: return
  lastSaved = now
  enviarComando(CMD_SAVE_DRAFTS, now)

proc forgetDrafts*() =
  ## The session ended. The same account finds its drafts in the database again; another account, an empty one.
  drafts.clear()
  draftMentions.clear()
  loaded = false
  lastSaved = ""
