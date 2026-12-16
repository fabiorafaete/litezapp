## Meus Status pelo Neonize: cores, fontes, privacidade, "Quem viu" e o Status de texto.
import std/[unittest, strutils]
import statusregras, protobuf_mini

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
