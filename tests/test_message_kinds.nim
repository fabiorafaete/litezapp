## Message kinds: stored labels are recognized without mistaking what people type, and translated for display.
import std/unittest
import message_kinds, config

template inLanguage(language: Idioma, body: untyped) =
  let before = idiomaUi
  idiomaUi = language.ord
  try: body
  finally: idiomaUi = before

suite "message kind":
  test "the protocol kind wins over the text":
    check messageKind("image", "Imagem: praia") == "image"
    check messageKind("ptv", "Vídeo") == "video"
  test "old messages without a kind use the stored label":
    check messageKind("", "Vídeo: praia") == "video"
    check messageKind("", "Figurinha de áudio") == "audio_sticker"
    check messageKind("", "Documento report.pdf (2 MB)") == "document"
    check messageKind("chat", "Áudio") == "audio"
  test "typed text that starts like a label is still text":
    for text in ["Imagem bonita essa", "Mensagem de voz não abre aqui", "Mensagem importante", "Vídeos novos"]:
      check messageKind("chat", text) == "chat"
      check messageKind("", text) == "chat"
      check isPlainText(messageKind("chat", text))
    check messageKind("chat", "Documento assinado") == "chat"

suite "forwarding without the original data":
  test "the label of a file never goes in place of the file":
    for (kind, text) in [("ptt", "Mensagem de voz"), ("audio", "Áudio"), ("image", "Imagem: praia"), ("", "Vídeo"),
                         ("document", "Documento report.pdf (2 MB)"), ("contact", "Contato compartilhado: Ana")]:
      check not canForwardAsText(kind, text)
    check not canForwardAsText("chat", "Mensagem apagada")
    check not canForwardAsText("chat", "")
  test "text and what can be read still go":
    check canForwardAsText("chat", "Mensagem de voz não abre aqui")
    check canForwardAsText("location", "Localização: Rua A")
    check canForwardAsText("poll", "Enquete: Pizza?. Opções: Sim, Não")

suite "display text":
  test "Portuguese shows what is stored":
    inLanguage(idPt):
      check displayText("image", "Imagem: praia") == "Imagem: praia"
      check displayText("chat", "Mensagem apagada") == "Mensagem apagada"
  test "only the label changes":
    inLanguage(idEn):
      check displayText("image", "Imagem: Imagem do mar") == "Image: Imagem do mar"
      check displayText("poll", "Enquete: Pizza?. Opções: Sim, Não") == "Poll: Pizza?. Options: Sim, Não"
      check displayText("chat", "Imagem bonita") == "Imagem bonita"
      check displayText("image", "Foto") == "Photo"
      check displayText("chat", "Mensagem apagada") == "Deleted message"
      check displayPreview("Mensagem de voz") == "Voice message"
      check displayPreview("Mensagem de voz não abre") == "Mensagem de voz não abre"
    inLanguage(idEs):
      check displayText("sticker", "Figurinha") == "Sticker"
      check displayPreview("Documento informe.pdf") == "Documento informe.pdf"
