## Meus Status pelo Neonize: cores, fontes, privacidade, "Quem viu" e o Status de texto.
import std/[unittest, strutils, tables, sets]
import status_rules, protobuf_mini, pb_wire, chat_message, mentions

suite "publicar: cores e fontes":
  test "cor da tela vira ARGB opaco do WhatsApp":
    check argbDeHex("#075E54") == 0xFF075E54'u32
    check argbDeHex("1F4E79") == 0xFF1F4E79'u32
    check argbDeHex("lixo") == 0xFF075E54'u32
  test "fontes da tela mapeiam para o FontType atual":
    check fonteWhatsApp(0) == 0
    check fonteWhatsApp(2) == 2
    check fonteWhatsApp(5) == 9
    check fonteWhatsApp(99) == 0

suite "publicar: privacidade":
  let contatos = @["5593111111111@c.us", "5593222222222@c.us"]
  test "Meus contatos e Exceto usam a lista já filtrada pela tela":
    check destinatariosPrivacidade("contacts", contatos, @[]) == contatos
    check destinatariosPrivacidade("except", @["5593111111111@c.us"], @[]) == @["5593111111111@c.us"]
  test "Somente com usa só os escolhidos, sem repetir":
    check destinatariosPrivacidade("only", contatos, @["5593333333333@c.us", "5593333333333@c.us"]) ==
      @["5593333333333@c.us"]
  test "sem lista: vale a privacidade do servidor":
    check destinatariosPrivacidade("", @[], @[]).len == 0

suite "Quem viu":
  test "cada pessoa uma vez, ❤️ de quem curtiu, curtir conta como visto, mais recente primeiro":
    let vistos = """[{"jid":"a@c.us","name":"Ana","t":10},{"jid":"b@c.us","name":"Geovana","t":20}]"""
    let reacoes = """[{"jid":"b@c.us","name":"Geovana","emoji":"❤️","t":21},
                      {"jid":"c@c.us","name":"Caio","emoji":"❤️","t":30},
                      {"jid":"a@c.us","name":"Ana","emoji":"","t":40}]"""
    let v = mesclarVisualizadores(vistos, reacoes)
    check v.len == 3
    check v[0].nome == "Caio" and v[0].reacao == "❤️"
    check v[1].nome == "Geovana" and v[1].reacao == "❤️"
    check v[2].nome == "Ana" and v[2].reacao == ""
  test "listas vazias ou inválidas":
    check mesclarVisualizadores("", "").len == 0
    check mesclarVisualizadores("lixo", "[]").len == 0

suite "Status de texto":
  test "texto, cores e fonte no extendedTextMessage":
    let bytes = codificarStatusTexto("Bom dia!", argbDeHex("#5E35B1"), COR_TEXTO_STATUS_ARGB, fonteWhatsApp(2))
    let m = decodificarE2EMessage(bytes)
    check m.kind == "chat"
    check m.text == "Bom dia!"
    check bytes[0] == char((6 shl 3) or 2)                    # campo 6 = extendedTextMessage
    check "\x45\xB1\x35\x5E\xFF" in bytes                     # backgroundArgb (fixed32, campo 8)
    check "\x3D\xFF\xFF\xFF\xFF" in bytes                     # textArgb branco (fixed32, campo 7)

suite "forward to my status":
  proc clean(s: string): string {.gcsafe.} = s.replace("@5593111111111", "Ana")
  let up = PbUploadRet(url: "https://x/y", directPath: "/y", mediaKey: "k", fileSha256: "a", fileEncSha256: "b", fileLength: 9)

  test "a photo keeps the file and the caption is cleaned":
    let m = decodificarE2EMessage(statusFromMedia(codificarEncaminhada(
      codificarMensagemMidia(up, 0, "image/jpeg", "", "Oi @5593111111111", 1)), 0xFF075E54'u32, clean))
    check m.kind == "image" and m.caption == "Oi Ana" and m.fileLength == 9 and m.mimetype == "image/jpeg"

  test "the context of the chat does not go along":
    let plain = codificarMensagemMidia(up, 0, "image/jpeg", "", "", 1)
    check codificarEncaminhada(plain) != plain
    check statusFromMedia(codificarEncaminhada(plain), 0'u32, clean) == statusFromMedia(plain, 0'u32, clean)

  test "a voice message gets the background color":
    let color = 0xFF075E54'u32
    let status = statusFromMedia(codificarMensagemVoz(up, 3, "", 1), color, clean)
    check decodificarE2EMessage(status).kind == "ptt"
    check status == codificarMensagemVoz(up, 3, "", 1, color)

  test "view once media and other kinds are refused":
    var image = ""
    addStr(image, 1, "https://x/y")
    addBool(image, 25, true)
    var raw = ""
    addMsgField(raw, 3, image)
    check statusFromMedia(raw, 0'u32, clean) == ""
    check statusFromMedia(codificarMensagemMidia(up, 3, "application/pdf", "a.pdf", "", 1), 0'u32, clean) == ""
    check statusFromMedia(codificarMensagemTexto("oi"), 0'u32, clean) == ""

  test "which messages show the option":
    check canGoToStatus(MsgUi(id: "1", texto: "oi", tipo: "chat"))
    check canGoToStatus(MsgUi(id: "1", texto: "Mensagem de voz", tipo: "ptt", ehAudio: true))
    check canGoToStatus(MsgUi(id: "1", texto: "Imagem", tipo: "image"))
    check not canGoToStatus(MsgUi(id: "1", texto: "Documento a.pdf", tipo: "document"))
    check not canGoToStatus(MsgUi(id: "1", texto: "Mensagem apagada", tipo: "chat"))
    check not canGoToStatus(MsgUi(id: "1", chave: "local:1", texto: "oi", tipo: "chat"))

  test "a phone number without a name is not shown to others":
    let none = initTable[string, string]()
    let me = initHashSet[string]()
    check "5593" notin limparMencoesNoTexto("Oi @5593111111111!", none, me, hidePhones = true)
