## Places, events, invites, products and orders: what they say reaches the person, with a translated label.
import std/[strutils, unittest]
import config, message_kinds, pb_shared_content, pb_wire, protobuf_mini

idiomaUi = idPt.ord

proc double(field: int, value: float64): string =
  addTag(result, field, 1)
  var bytes = newString(8)
  var v = value
  copyMem(addr bytes[0], addr v, 8)
  result.add bytes

proc text(field: int, value: string): string = addMsgField(result, field, value)
proc number(field: int, value: int64): string = addI64(result, field, value)

suite "shared content":
  test "a location has the name, the address and a map":
    let m = decodificarE2EMessage(text(5, double(1, -23.55052) & double(2, -46.633308) & text(3, "Praça da Sé") & text(4, "Centro")))
    check m.kind == "location"
    check m.text == "Praça da Sé\nCentro\nhttps://www.google.com/maps?q=-23.550520,-46.633308"

  test "a live location is another kind, and its numbers are not texts":
    let m = decodificarE2EMessage(text(18, double(1, 1.5) & double(2, 2.5) & number(3, 10) & text(6, "chegando")))
    check m.kind == "live_location"
    check m.text == "chegando\nhttps://www.google.com/maps?q=1.500000,2.500000"

  test "an event says when and where":
    let m = decodificarE2EMessage(text(75, text(3, "Reunião") & text(4, "Traga o projeto") & number(7, 1_800_000_000) &
                                          text(5, text(3, "Escritório"))))
    check m.kind == "event"
    check m.text.startsWith("Reunião\nInício: ")
    check m.text.endsWith("Escritório\nTraga o projeto")

  test "a canceled event says so first":
    check eventContent(number(2, 1) & text(3, "Festa")).text == "Cancelado\nFesta"

  test "a product has its price":
    let m = decodificarE2EMessage(text(30, text(1, text(3, "Bengala") & text(5, "BRL") & number(6, 89_900)) & text(5, "Oferta")))
    check m.kind == "product"
    check m.text == "Bengala\nBRL 89.90\nOferta"

  test "an order counts the items":
    check orderContent(text(7, "Loja") & number(3, 2)).text == "Loja\n2 itens"

  test "an invite keeps the group and the caption":
    let m = decodificarE2EMessage(text(28, text(4, "Família") & text(6, "Entra aí")))
    check m.kind == "invite"
    check m.text == "Família\nEntra aí"

  test "a message inside another one is read":
    for wrapper in [40, 85, 93, 99, 106]:
      check decodificarE2EMessage(text(wrapper, text(1, text(1, "oi")))).text == "oi"

  test "what nobody here can show says so":
    check decodificarE2EMessage(text(129, text(1, "x"))).kind == "unsupported"
    check decodificarE2EMessage("").kind != "unsupported"

suite "labels of shared content":
  test "a person can type the name of a label":
    for typed in ["Evento", "Pedido", "Produto", "Evento: amanhã"]:
      check displayPreview(typed).len > 0
    check messageKind("event", "Evento: Festa") == "event"

  test "saved with the label, shown in the language of the person":
    let stored = storedText("event", "Festa")
    check stored == "Evento: Festa"
    idiomaUi = idEn.ord
    check displayText("event", stored) == "Event: Festa"
    idiomaUi = idPt.ord

  test "an edited caption keeps the label":
    check editedText("image", "Imagem: praia", "mar") == "Imagem: mar"
    check editedText("image", "Imagem: praia", "") == "Imagem"
    check editedText("document", "Documento a.pdf (2 MB): velho", "novo") == "Documento a.pdf (2 MB): novo"
    check editedText("chat", "oi", "olá") == "olá"
