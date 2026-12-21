## Chats deleted here or on another device. What arrives late about them (a message sent before the deletion, a block of
## history from the phone, the notice that you left a group, its new data) must not bring them back to the list.
##
## A private chat comes back only with a message newer than the deletion, as in WhatsApp. A group you left stays out
## until you join it again: nothing new is sent to it, and the notice that you left may carry a time later than the
## deletion when the clock of this computer is behind the server's.

import std/[strutils, tables]

const
  KEEP_PRIVATE_SECONDS* = 90'i64 * 24 * 3600   ## then old history no longer arrives by itself
  REJOIN_GRACE_SECONDS* = 60'i64
    ## right after leaving, the list of groups you are in may still have the group: it is not a new join

type
  Removal* = object
    at*: int64        ## when it was deleted, in seconds
    leftGroup*: bool  ## a group you are no longer in
  RemovedChats* = Table[string, Removal]

proc remember*(r: var RemovedChats, chat: string, at: int64, leftGroup: bool) =
  ## The latest deletion counts. A chat deleted again keeps saying it is a group you left.
  if chat.len == 0: return
  var cur = r.getOrDefault(chat)
  cur.at = max(cur.at, at)
  cur.leftGroup = cur.leftGroup or leftGroup
  r[chat] = cur

proc hides*(r: RemovedChats, chat: string, lastActivity: int64): bool =
  ## true: the chat stays out of the list and what arrives for it with this time is ignored.
  if not r.hasKey(chat): return false
  let x = r[chat]
  x.leftGroup or lastActivity <= x.at

proc joinedAgain*(r: var RemovedChats, group: string, now: int64, confirmed: bool): bool =
  ## You are in the group again. `confirmed`: the server said you joined or were added; otherwise it is only in the
  ## list of your groups, which right after leaving may still have it. true = it can return to the list.
  if not r.hasKey(group): return true
  if not confirmed and now - r[group].at < REJOIN_GRACE_SECONDS: return false
  r.del group
  true

proc prune*(r: var RemovedChats, now: int64) =
  ## Forgets private chats deleted long ago. Groups you left stay until you join them again.
  var old: seq[string]
  for chat, x in r:
    if not x.leftGroup and now - x.at > KEEP_PRIVATE_SECONDS: old.add chat
  for chat in old: r.del chat

proc encode*(r: RemovedChats): string =
  ## One chat per line: id, time, 1 for a group you left.
  var lines: seq[string]
  for chat, x in r: lines.add chat & "\t" & $x.at & "\t" & (if x.leftGroup: "1" else: "0")
  lines.join("\n")

proc decodeRemovedChats*(text: string): RemovedChats =
  for line in text.splitLines():
    let p = line.split('\t')
    if p.len < 3 or p[0].len == 0: continue
    try: result.remember(p[0], parseBiggestInt(p[1]), p[2] == "1")
    except ValueError: discard
