## Como o nome de um contato aparece em cada lugar da tela (padrão do WhatsApp): contact_display.nim.
import std/[unittest, strutils]
import contact_display
from mentions import ehNomePerfil, primeiroPerfil, perfilDoNome

let
  salvo = identidade("Ana Souza", "Aninha", "5511999999999")         ## contato salvo na agenda
  comPerfil = identidade("", "Aninha", "5511999999999")              ## não salvo, com PushName
  semPerfil = identidade("", "", "5511999999999")                    ## não salvo, sem PushName
  soPerfil = identidade("", "Aninha", "")                            ## @lid sem número / número oculto

suite "número internacional":
  test "formato do WhatsApp":
    check semPerfil.fone == "+55 11 99999-9999"
    check identidade("", "", "+55 (11) 99999 9999").fone == "+55 11 99999-9999"
    check identidade("", "", "12066813928").fone == "+1 (206) 681-3928"
  test "nome que é só número não é nome":
    check identidade("5511999999999", "+55 11 99999-9999", "5511999999999") == semPerfil

suite "uma regra só: nome salvo > ~perfil > número":
  test "contato salvo: só o nome da agenda":
    check nomeParaMostrar(salvo) == "Ana Souza"
  test "não salvo com perfil: só ~Nome, sem o número":
    check nomeParaMostrar(comPerfil) == "~Aninha"
    check nomeParaMostrar("+55 11 99999-9999 ~Aninha") == "~Aninha"
    check nomeParaMostrar("~Aninha, +55 11 99999-9999") == "~Aninha"
  test "não salvo sem perfil: só o número":
    check nomeParaMostrar(semPerfil) == "+55 11 99999-9999"
  test "sem número conhecido (@lid não resolvido, número oculto): ~perfil":
    check nomeParaMostrar(soPerfil) == "~Aninha"
  test "soNumero: ainda não há nome para mostrar":
    check soNumero("+55 11 99999-9999")
    check not soNumero("~Aninha") and not soNumero("Ana Souza") and not soNumero("")

suite "@lid resolvido para o número real":
  test "o telefone vindo do mapa LID -> PN fica guardado; no grupo aparece só ~Nome":
    # O backend troca o @lid pelo telefone (SenderAlt / GetPNFromLID) e guarda "número ~perfil".
    let guardado = nomeComposto(identidade("", "Davi", "12066813928"))
    check guardado == "+1 (206) 681-3928 ~Davi"
    check nomeParaMostrar(guardado) == "~Davi"

suite "nome que vem do backend ou do banco":
  test "todos os formatos":
    check lerNome("Ana Souza") == IdentidadeContato(salvo: "Ana Souza")
    check lerNome("+55 11 99999-9999 ~Aninha") == comPerfil
    check lerNome("~Aninha, +55 11 99999-9999") == comPerfil        # formato antigo da tela
    check lerNome("~Aninha +55 11 99999-9999") == comPerfil         # formato do grupo
    check lerNome("~Aninha") == soPerfil
    check lerNome("5511999999999") == semPerfil
    check lerNome("") == IdentidadeContato()
  test "ida e volta":
    for id in [salvo, comPerfil, semPerfil, soPerfil]:
      let r = identidade(id.salvo, id.perfil, id.fone)
      check lerNome(nomeComposto(r)).nomeComposto == nomeComposto(r)
      if id.salvo.len == 0:   # no grupo, com perfil, o número não aparece: volta só o que foi mostrado
        let lido = lerNome(nomeParaMostrar(r))
        check lido.perfil == r.perfil and (r.perfil.len > 0 or lido.fone == r.fone)
  test "nomes comuns com til ou sinal de mais ficam como estão":
    check nomeParaMostrar("Clube ~ da Leitura") == "Clube ~ da Leitura"
    check nomeParaMostrar("C++ Brasil") == "C++ Brasil"
    check nomeParaMostrar("Nome (você)") == "Nome (você)"

suite "nome de perfil: qualquer texto que a pessoa escolheu":
  test "pontuação também é nome de perfil (o WhatsApp mostra ~.)":
    for p in [".", "...", "( )", "-", "Ana", "~Ana", "João 2"]:
      check ehNomePerfil(p)
    check nomeParaMostrar(identidade("", ".", "5511999999999")) == "~."
    check nomeParaMostrar("+55 93 9152-2655 ~.") == "~."
  test "não é nome de perfil: telefone, mascarado, nome já montado com o número, vazio":
    for p in ["", "  ", "~", "5511999999999", "+55 11 99999-9999", "+55∙∙∙∙∙∙∙∙92", "+55 11 99999-9999 ~Ana"]:
      check not ehNomePerfil(p)
    check primeiroPerfil(["", "+55 11 99999-9999", "."]) == "."

suite "strings limpas para o leitor de tela":
  test "sem til duplicado, sem espaço duplo, sem separador sobrando":
    let sujo = identidade("", "  ~~Ana   Paula  ", "5511999999999")
    check nomeParaMostrar(sujo) == "~Ana Paula"
    check identidade("  Ana    Souza ", "", "").salvo == "Ana Souza"
    let s = nomeParaMostrar(sujo)
    check "  " notin s
    check "~~" notin s
  test "nada conhecido: vazio (quem chama usa o próprio reserva)":
    check nomeParaMostrar(IdentidadeContato()) == ""

suite "perfil guardado em qualquer forma (mapas de nomes do backend)":
  test "acha o perfil no nome simples, com til e no nome já montado com o número":
    check perfilDoNome("Ana") == "Ana"
    check perfilDoNome("~Ana") == "Ana"
    check perfilDoNome("+55 11 99999-9999 ~Ana") == "Ana"   # o mapa do grupo guardava assim e o perfil sumia
    check perfilDoNome("~Ana +55 11 99999-9999") == "Ana"
    check perfilDoNome(".") == "."
  test "número, mascarado e vazio não são perfil":
    for n in ["", "~", "5511999999999", "+55 11 99999-9999", "+55∙∙∙∙∙∙∙∙92"]:
      check perfilDoNome(n) == ""

suite "perfil gravado com mensagens antigas (banco do app)":
  test "só a parte ~perfil do nome gravado conta":
    check lerNome("+55 77 9986-5269 ~nay").perfil == "nay"
    check lerNome("~⊱ꕥRenataꕥ⊱ +55 93 9100-3265").perfil == "⊱ꕥRenataꕥ⊱"
    check ehNomePerfil(lerNome("~⊱ꕥRenataꕥ⊱ +55 93 9100-3265").perfil)
    check lerNome("Clube ~ da Leitura").perfil == ""   # nome salvo com til não vira perfil
