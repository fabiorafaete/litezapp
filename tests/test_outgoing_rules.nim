## Order of the messages waiting to be sent.
import std/unittest
import outgoing_rules

proc item(chat: string, kind: OutgoingKind, uploading = false): OutgoingItem =
  OutgoingItem(chat: chat, kind: kind, uploading: uploading)

suite "next message to send":
  test "nothing waiting":
    check nextToSend([]) == -1
    check nextToSend([item("a", okFile, true)]) == -1

  test "texts go in order":
    check nextToSend([item("a", okText), item("a", okText)]) == 0

  test "a text does not wait for a file":
    check nextToSend([item("a", okFile, true), item("a", okText)]) == 1

  test "files go one at a time, in order":
    check nextToSend([item("a", okFile, true), item("b", okFile)]) == -1
    check nextToSend([item("a", okFile), item("a", okFile)]) == 0

  test "a voice message does not wait for a file":
    check nextToSend([item("a", okFile, true), item("a", okVoice)]) == 1

  test "in the same chat, what comes after a voice message waits for it":
    check nextToSend([item("a", okVoice, true), item("a", okText)]) == -1
    check nextToSend([item("a", okVoice, true), item("b", okText)]) == 1
    check nextToSend([item("a", okFile, true), item("b", okFile), item("a", okVoice, true), item("a", okText),
                      item("c", okText)]) == 4
