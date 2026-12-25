## Replies with voice messages and files: the quote goes inside the media, and the rest of it does not change.
import std/[strutils, unittest]
import pb_message, pb_replies, pb_send

suite "reply with media":
  let up = PbUploadRet(url: "https://x/y", directPath: "/y", mediaKey: "k", fileSha256: "a", fileEncSha256: "b", fileLength: 10)
  let quote = quoteContext("ABC", "Oi", "5593111111111@c.us", "", "")

  test "voice, photo, video, audio and document, with and without caption":
    for raw in [codificarMensagemVoz(up, 3, "", 1), codificarMensagemMidia(up, 0, "image/jpeg", "", "Foto", 1),
                codificarMensagemMidia(up, 1, "video/mp4", "", "", 1), codificarMensagemMidia(up, 2, "audio/mpeg", "", "", 1),
                codificarMensagemMidia(up, 3, "application/pdf", "a.pdf", "", 1),
                codificarMensagemMidia(up, 3, "application/pdf", "a.pdf", "Leia", 1)]:
      let plain = decodificarE2EMessage(raw)
      let reply = decodificarE2EMessage(withQuote(raw, quote))
      checkpoint plain.kind
      check plain.ctx.stanzaId == "" and reply.ctx.stanzaId == "ABC"
      check reply.kind == plain.kind and reply.text == plain.text
      check midiaTemEndereco(withQuote(raw, quote))
      check withQuote(raw, "") == raw
      check mensagemParaCitacao(withQuote(raw, quote)) == raw      # quoting it later does not carry the old quote

  test "replying privately says the group of the message":
    let reply = quoteContext("ABC", "Oi", "5593111111111@c.us", "123@g.us", "")
    check reply.len > quote.len and quoteContext("", "Oi", "", "", "") == ""

  test "forwarding an old document gives it the MIME of its name, with and without caption":
    for caption in ["", "Ouça"]:
      let old = codificarMensagemMidia(up, 3, "application/octet-stream", "música.wav", caption, 1)
      let sent = decodificarE2EMessage(codificarEncaminhada(old))
      check sent.mimetype == "audio/wav" and sent.kind == "document" and sent.filename == "música.wav" and sent.text ==
            decodificarE2EMessage(old).text
      check midiaTemEndereco(codificarEncaminhada(old))
    for (mime, name) in [("application/pdf", "a.wav"), ("application/octet-stream", "a.rpp"), ("application/octet-stream", "")]:
      check decodificarE2EMessage(codificarEncaminhada(codificarMensagemMidia(up, 3, mime, name, "", 1))).mimetype == mime

  test "an audio of an older version, without the mark of voice message, is recognized":
    let audio = codificarMensagemMidia(up, 2, "audio/ogg", "", "", 1)
    let mark = "\x30\x00"                       # field 6 = false
    let at = audio.find(mark)
    check at > 0 and not isIncompleteAudio(audio) and not isIncompleteAudio(codificarMensagemVoz(up, 3, "", 1))
    var old = audio[0 ..< at] & audio[at + 2 .. ^1]
    old[1] = char(ord(old[1]) - 2)              # length of the audio inside the message
    check isIncompleteAudio(old) and isIncompleteAudio(withQuote(old, quote)) and decodificarE2EMessage(old).kind == "audio"
    check not isIncompleteAudio(codificarMensagemMidia(up, 0, "image/jpeg", "", "", 1)) and not isIncompleteAudio("")
