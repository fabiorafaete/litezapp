## Fields that the DLL sends and that used to be thrown away.
import std/unittest
import pb_wire, protobuf_mini

proc text(field: int, value: string): string = addMsgField(result, field, value)
proc number(field: int, value: int64): string = addI64(result, field, value)

suite "events of the DLL":
  test "a message that could not be opened":
    let info = text(2, "3EB0") & text(5, "Ana") & number(6, 1_700_000_000)
    let shown = decodeUndecryptable(text(1, info) & number(3, 1))
    check shown.info.id == "3EB0"
    check shown.info.pushname == "Ana"
    check shown.info.timestamp == 1_700_000_000
    check not shown.hidden
    check not shown.viewOnce
    check decodeUndecryptable(text(1, info) & number(3, 2)).hidden
    check decodeUndecryptable(text(1, info) & number(3, 1) & number(4, 1)).viewOnce

  test "history brings reactions and stars":
    let mine = text(1, number(2, 1)) & text(2, "👍")
    let other = text(1, text(4, "5511900000001@s.whatsapp.net")) & text(2, "😂")
    let message = text(1, text(3, "A1")) & text(2, text(1, "oi")) & text(41, mine) & text(41, other) & number(17, 1)
    let conversation = text(1, "5511900000002@s.whatsapp.net") & text(2, text(1, message))
    let sync = decodificarHistorySyncEvent(text(1, text(2, conversation)))
    let m = sync.conversations[0].messages[0]
    check m.starred
    check m.reactions.len == 2
    check m.reactions[0].fromMe
    check m.reactions[0].emoji == "👍"
    check m.reactions[1].author == "5511900000001@s.whatsapp.net"

  test "who asked to join a group":
    let person = text(1, text(1, "5511900000001") & text(5, "s.whatsapp.net")) & number(2, 1_700_000_000_000_000)
    let r = decodeJoinRequests(text(1, person))
    check r.error == ""
    check r.people.len == 1
    check r.people[0].time == 1_700_000_000
    check jidParaString(r.people[0].jid) == "5511900000001@s.whatsapp.net"
    check decodeJoinRequests(text(2, "not-authorized")).error == "not-authorized"
