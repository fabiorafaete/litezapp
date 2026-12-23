## The same action on several chats: which ones change, the limits, the parts sent and what is said.
import std/[strutils, sequtils, unittest]
import chat_batches, chat_list, config, protobuf_mini

const NOW = 1_700_000_000'i64

let ana = Chat(id: "ana@c.us", unread: 2)
let old = Chat(id: "old@c.us", archived: true, mutedUntil: -1)
let group = Chat(id: "g@g.us", pinned: true, groupFlags: "2", mutedUntil: NOW - 1)
let left = Chat(id: "left@g.us", groupFlags: "0", locked: true, mutedUntil: NOW + 60)
let all = @[ana, old, group, left]

suite "which chats change":
  test "only the ones that are not like that yet":
    check targetsOf(caArchive, all, NOW) == @["ana@c.us", "g@g.us", "left@g.us"]
    check targetsOf(caUnarchive, all, NOW) == @["old@c.us"]
    check targetsOf(caMute, all, NOW) == @["ana@c.us", "g@g.us"]        # a mute that ended counts as not muted
    check targetsOf(caUnmute, all, NOW) == @["old@c.us", "left@g.us"]
    check targetsOf(caRead, all, NOW) == @["ana@c.us"]
    check targetsOf(caLock, all, NOW) == @["ana@c.us", "old@c.us", "g@g.us"]
    check targetsOf(caClear, all, NOW).len == 4

  test "no archived chat is pinned, and no group you are in is deleted":
    check targetsOf(caPin, all, NOW) == @["ana@c.us", "left@g.us"]
    check targetsOf(caDelete, all, NOW) == @["ana@c.us", "old@c.us", "left@g.us"]

  test "the menu has only what does something, and always deleting":
    check actionsFor([ana], NOW) == @[caArchive, caPin, caMute, caRead, caLock, caClear, caDelete]
    check caDelete in actionsFor([group], NOW) and targetsOf(caDelete, [group], NOW).len == 0
    check actionsFor([], NOW).len == 0

  test "three pinned chats at most":
    check pinProblem(0, 3) == "" and pinProblem(2, 1) == ""
    check pinProblem(3, 1).len > 0
    check "2" in pinProblem(2, 2)

suite "sending":
  test "ids of a command":
    check chatIdsOf("a@c.us") == @["a@c.us"]
    check chatIdsOf("a,b,,a") == @["a", "b"]
    check chatIdsOf("").len == 0

  test "parts of 50":
    var sizes {.threadvar.}: seq[int]
    sizes = @[]
    let ok = sendInParts(toSeq(1 .. 120), proc (part: seq[int]): string {.gcsafe.} = sizes.add part.len)
    check sizes == @[50, 50, 20] and ok.len == 120 and ok.allIt(it)

  test "a refused part goes one by one, and only the bad chat fails":
    let ok = sendInParts(toSeq(1 .. 60), proc (part: seq[int]): string {.gcsafe.} = (if 7 in part: "refused" else: ""))
    check ok.count(false) == 1 and not ok[6]

  test "without a connection it gives up soon":
    var calls {.threadvar.}: int
    calls = 0
    let ok = sendInParts(toSeq(1 .. 200), proc (part: seq[int]): string {.gcsafe.} =
      inc calls
      "timeout")
    check calls == 1 + MAX_REFUSALS and true notin ok and ok.len == 200

  test "one change for each chat, in the same patch":
    let jids = ["1@lid", "2@g.us"]
    check encodeMutePatch(jids, -1, NOW * 1000).count("mute") == 2
    check encodePinPatch(jids, true, NOW * 1000).count("pin_v1") == 2
    check encodeLockPatch(jids, true, NOW * 1000).count("lock") == 2
    let archive = encodeArchivePatch(jids, true, NOW * 1000)
    check archive.count("archive") == 2 and archive.count("pin_v1") == 2      # archiving unpins
    check "pin_v1" notin encodeArchivePatch(jids, false, NOW * 1000)

  test "archive and unarchive: an empty range, with no time and no message, or the phone ignores them":
    for (archive, flag) in [(true, "\x01"), (false, "\x00")]:
      let action = "\x8A\x01\x04\x08" & flag & "\x12\x00"     # archiveChatAction (17) { archived (1), messageRange (2) {} }
      check encodeArchivePatch(["1@lid"], archive, NOW * 1000).count(action) == 1

suite "what is said":
  test "one, several, and what stayed on this computer":
    idiomaUi = idPt.ord
    check doneText(caArchive, 1) & whereText([true]) == "Conversa arquivada."
    check doneText(caArchive, 3) & whereText([true, true, true]) == "3 conversas arquivadas."
    check doneText(caPin, 2) & whereText([false, false]) == "2 conversas fixadas neste computador."
    check doneText(caRead, 3) & whereText([true, false, true]) == "3 conversas marcadas como lidas; 1 só neste computador."
