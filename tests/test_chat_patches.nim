## Clear and delete chat patches (pb_app_state): a deletion goes as the phone writes it.
import std/[unittest, strutils]
import pb_app_state

const
  emptyDeleteAction = "\xB2\x01\x02\x0A\x00"   # deleteChatAction (22) { messageRange (1) {} }
  agoraMs = 1_766_000_000_000'i64

proc chat(delete: bool): ConversaParaLimpar =
  ("123@g.us", "MSGID", false, "9@lid", 1_765_000_000'i64, delete, "123@g.us")

suite "delete and clear chats":
  test "delete: an empty range, with no time and no message, as the phone sends it":
    let p = codificarPatchConversasN([chat(true)], deleteMedia = false, agoraMs)
    check emptyDeleteAction in p
    check "deleteChat" in p and "MSGID" notin p

  test "clear: the range ends at the last message":
    let p = codificarPatchConversasN([chat(false)], deleteMedia = false, agoraMs)
    check "clearChat" in p and "MSGID" in p
    check emptyDeleteAction notin p

  test "several chats go in the same patch":
    var other = chat(true)
    other.wireJid = "456@g.us"
    let p = codificarPatchConversasN([chat(true), other], deleteMedia = true, agoraMs)
    check p.count("deleteChat") == 2

  test "delete all: deleted chats and cleared ones (groups you are in) in the same patch":
    var group = chat(false)
    group.wireJid = "789@g.us"
    let p = codificarPatchConversasN([chat(true), group], deleteMedia = false, agoraMs)
    check p.count(emptyDeleteAction) == 1
    check "deleteChat" in p and "clearChat" in p
