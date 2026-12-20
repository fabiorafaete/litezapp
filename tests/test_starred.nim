## Starred messages: the change sent to WhatsApp, the event received, the local list, and the lists of a chat.
import std/[sets, strutils, unittest, os]
import app_data, database, protobuf_mini

proc varint(v: uint64): string =
  var x = v
  while x >= 0x80:
    result.add char((x and 0x7F) or 0x80)
    x = x shr 7
  result.add char(x)

proc bytes(n: int, s: string): string = varint(uint64(n shl 3 or 2)) & varint(uint64(s.len)) & s
proc number(n: int, v: uint64): string = varint(uint64(n shl 3)) & varint(v)

const NOW = 1_765_000_000_000'i64

suite "changes sent to WhatsApp":
  test "star: collection, time in nanoseconds and the index of each message":
    let patch = encodeStarPatch("120363@g.us", [("AAA", false, "5511999990000@c.us"), ("BBB", true, "")], true, NOW)
    check patch.startsWith(number(1, uint64(NOW) * 1_000_000) & number(2, 4))
    check bytes(1, "star") & bytes(1, "120363@g.us") & bytes(1, "AAA") & bytes(1, "0") &
          bytes(1, "5511999990000@s.whatsapp.net") & number(2, 2) in patch
    check bytes(1, "BBB") & bytes(1, "1") & bytes(1, "0") in patch
    check bytes(2, number(1, 1)) in patch

  test "mark as read: the chat and its last message":
    let patch = encodeReadPatch([("77@lid", "CCC", true, "", 1_765_000_000'i64)], true, NOW)
    check patch.startsWith(number(1, uint64(NOW) * 1_000_000) & number(2, 3))
    check bytes(1, "markChatAsRead") & bytes(1, "77@lid") & number(2, 3) in patch
    check bytes(3, "CCC") in patch

suite "events received":
  test "star and unstar":
    let jid = bytes(1, "120363") & bytes(5, "g.us")
    let on = decodeStarEvent(bytes(1, jid) & bytes(4, "AAA") & number(5, 9) & bytes(6, number(1, 1)) & number(7, 1))
    check on.msgId == "AAA" and on.starred
    check jidParaString(on.chatJid) == "120363@g.us"
    check not decodeStarEvent(bytes(1, jid) & bytes(4, "AAA") & bytes(6, number(1, 0))).starred

  test "history read again is told apart from something done now":
    let jid = bytes(1, "120363") & bytes(5, "g.us")
    check isFromFullSync(bytes(1, jid) & number(4, 1), 4)
    check not isFromFullSync(bytes(1, jid) & number(4, 0), 4)
    check not isFromFullSync(bytes(1, jid), 4)
    check isFromFullSync(bytes(1, jid) & bytes(4, "id") & number(7, 1), 7)

suite "on this computer":
  let dir = getTempDir() / "litezapp_test_starred"
  if dirExists(dir): removeDir(dir)
  createDir(dir)
  putEnv("LOCALAPPDATA", dir)
  fecharBanco()
  check abrirBanco() == ""
  const ana = "5511999990000@c.us"
  const family = "120363@g.us"
  gravarMsgsAlteradas(ana, @[MsgInfo(id: "a1", t: 10, texto: "oi", tipo: "chat"),
                             MsgInfo(id: "a2", t: 20, texto: "veja https://example.com", tipo: "chat"),
                             MsgInfo(id: "a3", t: 30, texto: "Imagem", tipo: "image"),
                             MsgInfo(id: "a4", t: 40, texto: "Documento notas.pdf", tipo: "document")])
  gravarMsgsAlteradas(family, @[MsgInfo(id: "f1", t: 15, texto: "Vídeo", tipo: "video", remJid: "77@lid")])

  test "starred: of every chat, the newest first, also the ones not stored here":
    saveStarred("a1", ana, true)
    saveStarred("f1", family, true)
    saveStarred("a1", ana, true)
    saveStarred("old", ana, true)
    check starredIds() == ["a1", "f1", "old"].toHashSet
    var ids: seq[string]
    for m in starredMessages(): ids.add m.chatId & "/" & m.msg.id
    check ids == @[family & "/f1", ana & "/a1"]
    saveStarred("a1", ana, false)
    check starredIds() == ["f1", "old"].toHashSet

  test "media, links and documents of one chat only":
    proc ids(kind: ChatFileKind): seq[string] =
      for m in chatFiles(ana, kind): result.add m.msg.id
    check ids(cfMedia) == @["a3"]
    check ids(cfLinks) == @["a2"]
    check ids(cfDocuments) == @["a4"]

  test "the copy asked to the phone is told apart from an ordinary sync":
    check syncedCollection(bytes(1, "regular_high") & number(3, 1)) == ("regular_high", true)
    check syncedCollection(bytes(1, "regular_high") & number(2, 9) & number(3, 0)) == ("regular_high", false)

  test "a deleted message or chat leaves no star and no reaction behind":
    const work = "551100000009@c.us"
    gravarMsgsAlteradas(work, @[MsgInfo(id: "w1", t: 1, texto: "a", tipo: "chat"), MsgInfo(id: "w2", t: 2, texto: "b", tipo: "chat")])
    for id in ["w1", "w2"]:
      saveStarred(id, work, true)
      discard react(id, "", Reaction(author: "x", emoji: "👍"))
    apagarMensagemPorId(work, "w1")
    check "w1" notin starredIds() and "w2" in starredIds()
    check reactionsOf("w1").len == 0 and reactionsOf("w2").len == 1
    apagarConversaLocal(work)
    check "w2" notin starredIds() and "f1" in starredIds()
    check reactionsOf("w2").len == 0

  test "who sent a group message is still known after a restart":
    fecharBanco()
    check abrirBanco() == ""
    check messagesWhere("id = ?", "f1", 1)[0].msg.remJid == "77@lid"
    fecharBanco()
