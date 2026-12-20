## What the Status player says about one Status, without opening any window.
import std/[unittest, strutils]
import status_media

proc status(kind = "image", text = ""): ItemPlayerStatus =
  ItemPlayerStatus(contato: "Ana", tipo: kind, texto: text, horario: "10:30", indice: 2, total: 3)

suite "kinds":
  test "voice and audio, video and GIF, picture and sticker":
    check ehStatusDeAudioTipo("PTT") and ehStatusDeAudioTipo("audio")
    check ehStatusDeVideoTipo("video") and ehStatusDeVideoTipo("gif")
    check ehStatusGifTipo("gif") and not ehStatusGifTipo("video")
    check ehStatusDeImagemTipo("image") and ehStatusDeImagemTipo("sticker")
    check not ehStatusDeImagemTipo("video")

suite "text shown":
  test "raw media data never reaches the screen reader":
    check textoSeguroExibicao("  hello  ") == "hello"
    check textoSeguroExibicao(repeat('A', 300)) != repeat('A', 300)
    check textoSeguroExibicao(repeat('A', 100)) == repeat('A', 100)

suite "what is read":
  test "Status of a contact: name, position, time and caption":
    let s = statusReadingText(status(text = "my caption"))
    check s.startsWith("Ana")
    check "2" in s and "3" in s and "10:30" in s
    check s.endsWith("my caption")
  test "only a heart counts as liked":
    var s = status()
    let plain = statusReadingText(s)
    s.reacaoMinha = "😂"
    check statusReadingText(s) == plain
    s.reacaoMinha = "💚"
    check statusReadingText(s) != plain
  test "mine: views and likes, without my name":
    var s = status()
    s.fromMe = true
    s.viewCount = 1
    let one = statusReadingText(s)
    s.viewCount = 5
    let five = statusReadingText(s)
    check "Ana" notin five
    check one != five and "5" in five
    check "❤️" notin five
    s.curtidasCount = 2
    check "❤️" in statusReadingText(s)
