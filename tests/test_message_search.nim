## Search in all messages, in a thread of its own, with the real (encrypted) database.
import std/[unittest, os, times, strutils, locks]
import database, app_data, message_search

var
  resultLock: Lock
  answers: seq[(string, seq[string])]
initLock(resultLock)

proc keep(query: string, found: seq[string]) {.nimcall, gcsafe.} =
  {.cast(gcsafe).}:
    withLock resultLock: answers.add (query, found)

proc lower(s: string): string {.nimcall, gcsafe.} = s.toLowerAscii()

proc waitFor(query: string): seq[string] =
  let limit = epochTime() + 10.0
  while epochTime() < limit:
    withLock resultLock:
      for (q, found) in answers:
        if q == query: return found
    sleep(5)
  checkpoint("no answer for " & query)
  fail()

proc msg(id, text: string): MsgInfo =
  MsgInfo(id: id, remetente: "Ana", texto: text, hora: "10:00", t: 1, ack: -1, tipo: "chat")

suite "message search":
  let dir = getTempDir() / "litezapp_search_" & $getCurrentProcessId()
  createDir(dir)
  putEnv("LOCALAPPDATA", dir)
  check abrirBanco() == ""
  gravarMsgsAlteradas("a@c.us", @[msg("a1", "Bom dia"), msg("a2", "Tudo BEM?")])
  gravarMsgsAlteradas("b@c.us", @[msg("b1", "Boa noite")])
  gravarMsgsAlteradas("c@c.us", @[msg("c1", "bem cedo")])

  test "finds the chats, in the order of the list, while the other connection stays open":
    startSearch("bem", "bem", @["c@c.us", "b@c.us", "a@c.us"], lower, keep)
    check waitFor("bem") == @["c@c.us", "a@c.us"]

  test "nothing found also answers":
    startSearch("xyz", "xyz", @["a@c.us"], lower, keep)
    check waitFor("xyz").len == 0

  test "only the last of several searches needs to answer":
    for i in 1 .. 20: startSearch("old" & $i, "old", @["a@c.us"], lower, keep)
    startSearch("noite", "noite", @["a@c.us", "b@c.us"], lower, keep)
    check waitFor("noite") == @["b@c.us"]

  test "after stopping, the files of the database can be deleted":
    startSearch("dia", "dia", @["a@c.us"], lower, keep)
    stopSearch()
    limparTudoLocal()
    check idsChatsLocais().len == 0

  fecharBanco()
  removeDir(dir)
