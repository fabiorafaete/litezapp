## Replies with voice messages and files: the quote goes inside the media, and the rest of it does not change.
import std/unittest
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
