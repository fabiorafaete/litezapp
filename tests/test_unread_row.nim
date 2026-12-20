## The row of unread messages inside an open chat.
import std/unittest
import chat_message, config, i18n, unread_row

proc got(id: string): MsgUi = MsgUi(id: id)
proc sent(id: string): MsgUi = MsgUi(id: id, euMesmo: true)

suite "Row of unread messages":
  test "opening counts only the received messages, from the newest one":
    let chat = [got("a"), got("b"), sent("c"), got("d"), MsgUi(chave: "local:1", euMesmo: true)]
    check markerOnOpen(chat, 1) == (UnreadMarker(firstId: "d", count: 1), true)
    check markerOnOpen(chat, 2) == (UnreadMarker(firstId: "b", count: 2), true)
    check markerOnOpen(chat, 0) == (UnreadMarker(), true)

  test "with fewer messages loaded it waits above the oldest one":
    check markerOnOpen([got("a"), got("b")], 5) == (UnreadMarker(firstId: "a", count: 5), false)
    check markerOnOpen(newSeq[MsgUi](), 5) == (UnreadMarker(), false)

  test "arrival: adds to the row nobody passed, starts another after it was passed":
    let old = UnreadMarker(firstId: "a", count: 2)
    check markerOnArrival(old, [got("x"), got("y")], passed = false, away = true) == UnreadMarker(firstId: "a", count: 4)
    check markerOnArrival(old, [got("x"), got("y")], passed = true, away = true) == UnreadMarker(firstId: "x", count: 2)
    check markerOnArrival(UnreadMarker(), [got("x")], passed = false, away = true) == UnreadMarker(firstId: "x", count: 1)

  test "arrival with the window in use does not create a row":
    check markerOnArrival(UnreadMarker(), [got("x")], passed = false, away = false) == UnreadMarker()
    let old = UnreadMarker(firstId: "a", count: 2)
    check markerOnArrival(old, [got("x")], passed = true, away = false) == old

  test "a message of the person removes the row":
    let old = UnreadMarker(firstId: "a", count: 2)
    check markerOnArrival(old, [sent("x")], passed = false, away = true) == UnreadMarker()
    check markerOnArrival(old, [sent("x"), got("y")], passed = true, away = true) == UnreadMarker(firstId: "y", count: 1)

  test "text in the three languages":
    for (language, one, two) in [(idPt, "1 mensagem não lida", "2 mensagens não lidas"),
                                 (idEn, "1 unread message", "2 unread messages"),
                                 (idEs, "1 mensaje no leído", "2 mensajes no leídos")]:
      idiomaUi = language.ord
      check unreadText(1) == one and unreadText(2) == two
    idiomaUi = idPt.ord
