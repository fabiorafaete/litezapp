## Links do WhatsApp abertos dentro do programa: reconhecimento (linkregras.nim) e prévia (convites.nim).
import std/[unittest, strutils]
import ../src/core/linkregras, ../src/core/linkswhatsapp, ../src/core/convites, ../src/core/chamadas, ../src/core/config

proc definirIdioma(i: Idioma) = idiomaUi = i.ord

suite "reconhecer links do WhatsApp":
  test "convite de grupo":
    let g = lerLinkWhatsApp("https://chat.whatsapp.com/AbCdEf123456")
    check g.tipo == lwGrupo and g.codigo == "AbCdEf123456" and g.url == "https://chat.whatsapp.com/AbCdEf123456"
    check lerLinkWhatsApp("http://chat.whatsapp.com/invite/AbCdEf123456/?x=1").codigo == "AbCdEf123456"
    check lerLinkWhatsApp("HTTPS://CHAT.WHATSAPP.COM/AbCdEf123456#a").tipo == lwGrupo

  test "link de chamada de voz e de vídeo":
    let v = lerLinkWhatsApp("https://call.whatsapp.com/voice/Tk1234567")
    check v.tipo == lwChamada and not v.video and v.codigo == "Tk1234567"
    let w = lerLinkWhatsApp("https://call.whatsapp.com/video/Tk1234567/")
    check w.tipo == lwChamada and w.video and w.url == "https://call.whatsapp.com/video/Tk1234567"
    let antigo = lerLinkWhatsApp("https://call.whatsapp.com/audio/Tk1234567")   # gerado antes da correção
    check antigo.tipo == lwChamada and not antigo.video and antigo.url == "https://call.whatsapp.com/voice/Tk1234567"
    check urlDoLinkDeChamada("Tk1234567", false) == "https://call.whatsapp.com/voice/Tk1234567"
    check urlDoLinkDeChamada("Tk1234567", true) == "https://call.whatsapp.com/video/Tk1234567"
    check linkOficial(" https://call.whatsapp.com/audio/Tk1234567 ") == "https://call.whatsapp.com/voice/Tk1234567"
    check linkOficial("https://example.com/x") == "https://example.com/x"
    check lerLinkWhatsApp("https://call.whatsapp.com/phone/Tk1234567").tipo == lwNenhum

  test "canal":
    let c = lerLinkWhatsApp("https://www.whatsapp.com/channel/0029VaABCDEF")
    check c.tipo == lwCanal and c.codigo == "0029VaABCDEF" and c.url == "https://whatsapp.com/channel/0029VaABCDEF"

  test "protocolo do aplicativo (o site do convite entrega assim)":
    let g = lerLinkWhatsApp("whatsapp://chat/?code=AbCdEf123456&source=wa_chat_v2&utm_campaign=wa_chat_v2")
    check g.tipo == lwGrupo and g.codigo == "AbCdEf123456" and g.url == "https://chat.whatsapp.com/AbCdEf123456"
    check lerLinkWhatsApp("whatsapp://chat?code=AbCdEf123456").tipo == lwGrupo
    check lerLinkWhatsApp("whatsapp://send?phone=5511999999999").tipo == lwNenhum
    check lerLinkWhatsApp("whatsapp://chat/").tipo == lwNenhum

  test "o resto vai para o navegador":
    for u in ["https://wa.me/5511999999999", "https://chat.whatsapp.com/", "https://chat.whatsapp.com/a b",
              "https://example.com/chat.whatsapp.com/AbCdEf123456", "https://whatsapp.com/channel/", "", "chat"]:
      check lerLinkWhatsApp(u).tipo == lwNenhum

  test "rótulo da mensagem, como o cartão do WhatsApp":
    definirIdioma(idPt)
    check rotuloLinksDoTexto("entra aí https://chat.whatsapp.com/AbCdEf123456", 1) ==
          "[Convite para grupo do WhatsApp: Enter para ver]"
    check rotuloLinksDoTexto("https://call.whatsapp.com/voice/Tk1234567", 1).startsWith("[Link de chamada")
    check rotuloLinksDoTexto("https://example.com", 1) == rotuloLinks(1)
    check rotuloLinksDoTexto("https://chat.whatsapp.com/AbCdEf123456 https://example.com", 2) == rotuloLinks(2)

suite "prévia do convite":
  const S = "\x1f"
  test "grupo: campos, botão e linhas":
    definirIdioma(idPt)
    let g = lerPreviaGrupo(["120@g.us", "Turma", "Avisos da turma", "42", "", "5511@s.whatsapp.net", "1", "0", "",
                            "0"].join(S))
    check g.jid == "120@g.us" and g.membros == 42 and g.aprovacao and not g.comunidade
    check acaoDoGrupo(g, false) == acvPedirEntrada
    check acaoDoGrupo(g, true) == acvAbrirConversa
    check rotuloAcao(acvPedirEntrada) == "Pedir para entrar"
    check rotuloAcao(acvEntrarGrupo, comunidade = true) == "Entrar na comunidade"
    let l = linhasPreviaGrupo(g, "Ana", false)
    check l == @["Convite para o grupo Turma.", "42 membros.", "Criado por Ana.", "Descrição: Avisos da turma",
                 "Um admin precisa aprovar sua entrada."]
    check linhasPreviaGrupo(g, "", true)[^1] == "Você já participa deste grupo."

  test "chamada: criador, host e aprovação":
    definirIdioma(idPt)
    let c = lerPreviaChamada(["1", "1", "0", "9@lid", "5511@s.whatsapp.net"].join(S))
    check c.video and c.aprovacao and not c.host and c.criadorPn == "5511@s.whatsapp.net"
    check linhasPreviaChamada(c, "Bia") == @["Link de chamada de vídeo do WhatsApp.", "Criado por Bia.",
                                            "O criador precisa aprovar sua entrada."]
    let h = lerPreviaChamada(["0", "1", "1", "", ""].join(S))
    check linhasPreviaChamada(h, "") == @["Link de chamada de voz do WhatsApp.", "Você criou este link."]

  test "canal":
    definirIdioma(idPt)
    let c = lerPreviaCanal(["1@newsletter", "Notícias", "", "1500", "1", "0"].join(S))
    check c.seguidores == 1500 and c.verificado and not c.seguindo
    check linhasPreviaCanal(c) == @["Canal Notícias, verificado.", "1500 seguidores."]
    check lerPreviaCanal(["1@newsletter", "N", "", "0", "0", "1"].join(S)).seguindo

  test "erros com a frase do WhatsApp oficial, e a confirmação, nos três idiomas":
    definirIdioma(idPt)
    check textoFalhaLinkWhatsApp(lwChamada, "meowcaller: preview call link: server error 404") == "Este link de ligação não funciona."
    check textoFalhaLinkWhatsApp(lwGrupo, "that group invite link has been revoked") == "Link de convite inválido"
    check textoFalhaLinkWhatsApp(lwGrupo, "that group invite link is not valid") == "Link de convite inválido"
    check textoFalhaLinkWhatsApp(lwGrupo, "group is full") == "Este grupo está cheio."
    check textoFalhaLinkWhatsApp(lwChamada, "context deadline exceeded") == "O WhatsApp não respondeu. Verifique a internet."
    check textoFalhaLinkWhatsApp(lwGrupo, "dll").startsWith("Esta versão da DLL")
    check textoFalhaCriarLink("x") == "Não foi possível criar o link de chamada."
    check textoEntrouNoGrupo("Turma", false) == "Você entrou no grupo Turma."
    check textoEntrouNoGrupo("Turma", true).startsWith("Pedido enviado.")
    definirIdioma(idEn)
    check textoFalhaLinkWhatsApp(lwChamada, "x") == "This call link doesn't work."
    check textoEntrouNoGrupo("Class", false) == "You joined the group Class."
    check rotuloAcao(acvEntrarChamada) == "Join call"
    definirIdioma(idEs)
    check textoFalhaLinkWhatsApp(lwGrupo, "x") == "Enlace de invitación no válido"
    check rotuloAcao(acvSeguirCanal) == "Seguir canal"
    definirIdioma(idPt)

suite "convidado na sala de espera":
  test "a DLL diz quando VOCÊ aguarda o criador":
    var admin, euNaEspera = false
    check lerSalaEspera("0,1", admin, euNaEspera).len == 0
    check not admin and euNaEspera
    discard lerSalaEspera("1,0;1@lid,,pending", admin, euNaEspera)
    check admin and not euNaEspera
    discard lerSalaEspera("1", admin, euNaEspera)          # DLL antiga
    check admin and not euNaEspera
