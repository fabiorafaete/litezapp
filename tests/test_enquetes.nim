## Regras de menu das enquetes: "Abrir enquete" só em mensagem de enquete; "Criar enquete" no menu da conversa.
import std/unittest
import msgacoes, msgmenu, convregras, convmenu

suite "enquetes":
  test "mensagem de enquete tem Abrir enquete":
    let enq = MsgUi(id: "m1", remetente: "Ana", texto: "Enquete: Onde vamos?")
    check msgEhEnquete(enq)
    check amAbrirEnquete in acoesDisponiveis(@[enq], true)
    check msgEhEnquete(MsgUi(id: "m1b", texto: "Enquete"))

  test "texto comum que começa com Enquete não vira enquete":
    let txt = MsgUi(id: "m2", remetente: "Ana", texto: "Enquetes são legais")
    check not msgEhEnquete(txt)
    check amAbrirEnquete notin acoesDisponiveis(@[txt], true)

  test "envio local ainda sem id real e seleção múltipla não abrem enquete":
    check not msgEhEnquete(MsgUi(id: "", chave: "local1", texto: "Enquete: X"))
    let a = MsgUi(id: "a", texto: "Enquete: X")
    check amAbrirEnquete notin acoesDisponiveis(@[a, a], true)

  test "Criar enquete aparece em contato e grupo, não em contato bloqueado":
    check acCriarEnquete in acoesDaConversa(ConversaInfo(id: "1@c.us", nome: "Ana"))
    check acCriarEnquete in acoesDaConversa(ConversaInfo(id: "2@g.us", nome: "Família", grupo: true))
    check acCriarEnquete notin acoesDaConversa(ConversaInfo(id: "3@c.us", nome: "Bia", bloqueado: true))
