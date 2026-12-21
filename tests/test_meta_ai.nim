## Testes da conversa com a Meta IA: robô, conversa certa, pedaços da resposta e richResponseMessage.
import std/[unittest, strutils]
import meta_ai_rules, protobuf_mini

proc varint(v: int): string =
  var x = v
  while x >= 0x80:
    result.add char((x and 0x7f) or 0x80)
    x = x shr 7
  result.add char(x)

proc campo(n: int, dados: string): string = varint(n shl 3 or 2) & varint(dados.len) & dados

suite "Meta IA: identificação":
  test "robôs do WhatsApp, como no whatsmeow":
    check ehRoboWhatsApp("13135550002@c.us")
    check ehRoboWhatsApp("13135550002@s.whatsapp.net")
    check ehRoboWhatsApp("13165550012@c.us")
    check ehRoboWhatsApp("867051314767696@bot")
    check not ehRoboWhatsApp("5593991234567@c.us")
    check not ehRoboWhatsApp("1313555000@c.us")        # um dígito a menos
    check not ehRoboWhatsApp("13135550002@g.us")

  test "resposta pelo JID de robô vai para a conversa da Meta IA":
    check chatDaMetaIA("867051314767696@bot") == META_IA_CHAT
    check chatDaMetaIA("1807055946647697@bot") == "1807055946647697@bot"   # outro robô fica na dele
    check chatDaMetaIA("5593991234567@c.us") == "5593991234567@c.us"

suite "Meta IA: envio":
  test "o número antigo envia pelo JID de robô (não tem LID)":
    check destinoEnvioMetaIA("13135550002@c.us") == META_IA_ROBO
    check destinoEnvioMetaIA("13135550002@s.whatsapp.net") == META_IA_ROBO
    check destinoEnvioMetaIA("5593991234567@c.us") == "5593991234567@c.us"
    check destinoEnvioMetaIA("13135550002@g.us") == "13135550002@g.us"

suite "Meta IA: pedaços da resposta":
  test "pedaço com mais texto substitui o anterior":
    check continuaRespostaIA("O artigo 194", "O artigo 194 da Constituição trata", 3)
  test "resposta diferente, antiga ou vazia vira outra mensagem":
    check not continuaRespostaIA("Olá!", "Outra coisa", 3)
    check not continuaRespostaIA("O artigo", "O artigo 194", JANELA_PEDACOS_IA + 1)
    check not continuaRespostaIA("", "Texto", 1)
    check not continuaRespostaIA("Texto maior", "Texto", 1)

suite "Meta IA: richResponseMessage":
  test "texto, código e tabela viram texto simples, na ordem":
    let texto = campo(3, "Art. 194 da Constituição:")
    let codigo = campo(5, campo(2, campo(2, "x = 1")))
    let tabela = campo(6, campo(2, "Resumo") & campo(1, campo(1, "Saúde") & campo(1, "Sim")))
    let rich = campo(2, texto) & campo(2, codigo) & campo(2, tabela)
    check textoRespostaIA(rich) == "Art. 194 da Constituição:\nx = 1\nResumo\nSaúde | Sim"
    let m = decodificarE2EMessage(campo(97, rich))
    check m.kind == "chat"
    check m.text.startsWith("Art. 194")

  test "resposta encaminhada pelo robô (botForwardedMessage) é lida":
    let m = decodificarE2EMessage(campo(104, campo(1, campo(1, "Oi, sou a Meta IA"))))
    check m.kind == "chat"
    check m.text == "Oi, sou a Meta IA"

suite "Muse: bot and WhatsApp support button":
  test "identifies Muse JID and WhatsApp support chat":
    check isMuseBot("1807055946647697@bot")
    check isMuseBot("1807055946647697@BOT")
    check not isMuseBot("867051314767696@bot")
    check isWhatsAppSupportChat("0@c.us")
    check isWhatsAppSupportChat("0@s.whatsapp.net")
    check not isWhatsAppSupportChat("5511999990000@c.us")

  test "detects Muse mention as standalone word":
    check messageMentionsMuse("O Muse já está disponível para você!")
    check messageMentionsMuse("Try Muse now.")
    check not messageMentionsMuse("Fomos ao museu ontem.")
    check not messageMentionsMuse("Mensagem comum sem o nome.")

  test "shows Muse button only when enabled, in WhatsApp support chat, on Muse message":
    check shouldShowMuseButton("0@c.us", "Muse está disponível para você!", true)
    check shouldShowMuseButton("0@s.whatsapp.net", "Muse is available", true)
    check not shouldShowMuseButton("0@c.us", "Muse está disponível para você!", false)
    check not shouldShowMuseButton("5511999990000@c.us", "Muse está disponível para você!", true)
    check not shouldShowMuseButton("0@c.us", "Atualização de segurança.", true)

  test "decodes GetBotListV2 and GetBotProfiles protobuf payloads":
    let jidBytes = campo(1, "1807055946647697") & campo(5, "bot")
    let botInfo = campo(1, jidBytes) & campo(2, "1807055946647697$1")
    let listRet = decodificarBotListV2Ret(campo(1, botInfo))
    check listRet.erro == ""
    check listRet.bots.len == 1
    check jidParaString(listRet.bots[0].jid) == "1807055946647697@bot"
    check listRet.bots[0].personaId == "1807055946647697$1"

    let reqArr = codificarBotListInfoArray(listRet.bots)
    check reqArr.len > 0

    let profInfo = campo(1, jidBytes) & campo(2, "Muse") & campo(4, "Assistant") & campo(8, "1807055946647697$1")
    let profRet = decodificarBotProfilesRet(campo(1, profInfo))
    check profRet.erro == ""
    check profRet.profiles.len == 1
    check profRet.profiles[0].name == "Muse"
    check jidParaString(profRet.profiles[0].jid) == "1807055946647697@bot"
