## Only what changed in a chat is saved and sent to the window.
import std/unittest
import app_data, message_changes

proc msg(id: string, t: int64, ack = 0): MsgInfo = MsgInfo(id: id, texto: "x" & id, t: t, ack: ack, euMesmo: true)

suite "changes between two versions of a chat":
  let before = @[msg("a", 1), msg("b", 2), msg("c", 3)]

  test "nothing changed":
    let c = compareMessages(before, before)
    check c.changed.len == 0 and c.removed.len == 0 and c.first == 3

  test "a new message at the end":
    let c = compareMessages(before, before & msg("d", 4))
    check c.changed.len == 1 and c.changed[0].id == "d" and c.removed.len == 0 and c.first == 3

  test "a chat at the limit loses the oldest one: still only the end goes to the window":
    let c = compareMessages(before, before[1 .. ^1] & msg("d", 4))
    check c.changed.len == 1 and c.removed.len == 1 and c.removed[0].id == "a" and c.first == 2

  test "a receipt in the middle":
    let c = compareMessages(before, @[before[0], msg("b", 2, ack = 2), before[2]])
    check c.changed.len == 1 and c.first == 1

  test "a message deleted in the middle: the window receives the whole chat":
    let c = compareMessages(before, @[before[0], before[2]])
    check c.removed.len == 1 and c.removed[0].id == "b" and c.first == 0

  test "a message that comes back with a later time: the window also receives its old place":
    let c = compareMessages(before, @[before[0], before[2], msg("b", 4)])
    check c.changed.len == 1 and c.removed.len == 0 and c.first == 1

  test "a receipt in a chat that also lost its oldest message":
    let c = compareMessages(before, @[msg("b", 2), msg("c", 3, ack = 2), msg("d", 4)])
    check c.removed.len == 1 and c.first == 1
