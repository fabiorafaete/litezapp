## Deleted chats: what arrives late about them does not bring them back to the list.
import std/[tables, unittest]
import chat_removals

const DELETED = 1_700_000_000'i64

suite "a deleted private chat":
  var r: RemovedChats
  r.remember("ana@c.us", DELETED, leftGroup = false)

  test "stays out with what was sent up to the deletion":
    check r.hides("ana@c.us", DELETED - 3600)
    check r.hides("ana@c.us", DELETED)
    check r.hides("ana@c.us", 0)

  test "comes back with a newer message, as in WhatsApp":
    check not r.hides("ana@c.us", DELETED + 1)

  test "other chats are not touched":
    check not r.hides("bia@c.us", 0)

suite "a deleted group you left":
  test "stays out even when the notice that you left carries a later time":
    var r: RemovedChats
    r.remember("g@g.us", DELETED, leftGroup = true)
    check r.hides("g@g.us", DELETED + 5)
    check r.hides("g@g.us", DELETED + 30 * 24 * 3600)

  test "the list of your groups right after leaving is not a new join":
    var r: RemovedChats
    r.remember("g@g.us", DELETED, leftGroup = true)
    check not r.joinedAgain("g@g.us", DELETED + 5, confirmed = false)
    check r.hides("g@g.us", DELETED + 5)

  test "comes back when you join it again":
    var r: RemovedChats
    r.remember("g@g.us", DELETED, leftGroup = true)
    check r.joinedAgain("g@g.us", DELETED + 5, confirmed = true)
    check not r.hides("g@g.us", 0)
    r.remember("g@g.us", DELETED, leftGroup = true)
    check r.joinedAgain("g@g.us", DELETED + REJOIN_GRACE_SECONDS, confirmed = false)
    check not r.hasKey("g@g.us")

  test "a group never deleted is always welcome":
    var r: RemovedChats
    check r.joinedAgain("g@g.us", DELETED, confirmed = false)

suite "remembering":
  test "the latest deletion counts, and a group you left stays so":
    var r: RemovedChats
    r.remember("g@g.us", DELETED, leftGroup = true)
    r.remember("g@g.us", DELETED - 10, leftGroup = false)
    check r["g@g.us"].at == DELETED
    check r["g@g.us"].leftGroup
    r.remember("", DELETED, leftGroup = false)
    check r.len == 1

  test "old private chats are forgotten, groups you left are not":
    var r: RemovedChats
    r.remember("ana@c.us", DELETED, leftGroup = false)
    r.remember("g@g.us", DELETED, leftGroup = true)
    r.remember("bia@c.us", DELETED + KEEP_PRIVATE_SECONDS, leftGroup = false)
    r.prune(DELETED + KEEP_PRIVATE_SECONDS + 1)
    check not r.hasKey("ana@c.us")
    check r.hasKey("g@g.us")
    check r.hasKey("bia@c.us")

  test "it is saved and read back the same":
    var r: RemovedChats
    r.remember("ana@c.us", DELETED, leftGroup = false)
    r.remember("123@lid", DELETED, leftGroup = false)
    r.remember("g@g.us", DELETED + 1, leftGroup = true)
    check decodeRemovedChats(r.encode()) == r
    check decodeRemovedChats("").len == 0
    check decodeRemovedChats("broken\nx\tnot a number\t0\n\t1\t1").len == 0
