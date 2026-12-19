## Como o nome de um contato aparece em cada lugar da tela (padrão do WhatsApp): nomecontato.nim.
import std/[unittest, strutils]
import nomecontato
from mencoes import ehNomePerfil, primeiroPerfil, perfilDoNome

proc secundario(id: IdentidadeContato): string =
  ## O que o cabeçalho mostra depois do título da conversa particular.
  secundarioCabecalho(tituloPrivado(id), id.perfil)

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

suite "contato salvo: só o nome da agenda, em todo lugar":
  test "grupo, prévia, lista e cabeçalho":
    check remetenteGrupo(salvo) == "Ana Souza"
    check autorPreviaGrupo(salvo) == "Ana Souza"
    check tituloPrivado(salvo) == "Ana Souza"
    check secundario(salvo) == ""

suite "não salvo, com PushName":
  test "mensagem em grupo: só ~Nome (o número só aparece sem perfil)":
    check remetenteGrupo(comPerfil) == "~Aninha"
  test "prévia do grupo: só ~Nome":
    check autorPreviaGrupo(comPerfil) == "~Aninha"
  test "lista de conversas: só o número":
    check tituloPrivado(comPerfil) == "+55 11 99999-9999"
  test "cabeçalho: número e ~Nome secundário":
    check tituloPrivado(comPerfil) == "+55 11 99999-9999"
    check secundario(comPerfil) == "~Aninha"
    check secundarioCabecalho("+55 11 99999-9999", "Aninha") == "~Aninha"
    check secundarioCabecalho("Ana Souza", "Aninha") == ""

suite "não salvo, sem PushName: só o número":
  test "todos os lugares":
    check remetenteGrupo(semPerfil) == "+55 11 99999-9999"
    check autorPreviaGrupo(semPerfil) == "+55 11 99999-9999"
    check tituloPrivado(semPerfil) == "+55 11 99999-9999"
    check secundario(semPerfil) == ""
    check secundarioCabecalho("+55 11 99999-9999", "") == ""

suite "sem número conhecido (@lid não resolvido, número oculto)":
  test "nunca mostra o @lid: fica o ~perfil":
    check remetenteGrupo(soPerfil) == "~Aninha"
    check autorPreviaGrupo(soPerfil) == "~Aninha"
    check tituloPrivado(soPerfil) == "~Aninha"
    check secundario(soPerfil) == ""

suite "@lid resolvido para o número real":
  test "o telefone vindo do mapa LID -> PN fica guardado; no grupo aparece só ~Nome":
    # O backend troca o @lid pelo telefone (SenderAlt / GetPNFromLID) e guarda "número ~perfil".
    let guardado = nomeComposto(identidade("", "Davi", "12066813928"))
    check guardado == "+1 (206) 681-3928 ~Davi"
    check remetenteGrupo(guardado) == "~Davi"
    check autorPreviaGrupo(guardado) == "~Davi"
    check tituloPrivado(guardado) == "+1 (206) 681-3928"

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
        let lido = lerNome(remetenteGrupo(r))
        check lido.perfil == r.perfil and (r.perfil.len > 0 or lido.fone == r.fone)
  test "nomes comuns com til ou sinal de mais ficam como estão":
    check remetenteGrupo("Clube ~ da Leitura") == "Clube ~ da Leitura"
    check tituloPrivado("C++ Brasil") == "C++ Brasil"
    check tituloPrivado("Nome (você)") == "Nome (você)"

suite "nome de perfil: qualquer texto que a pessoa escolheu":
  test "pontuação também é nome de perfil (o WhatsApp mostra ~.)":
    for p in [".", "...", "( )", "-", "Ana", "~Ana", "João 2"]:
      check ehNomePerfil(p)
    check remetenteGrupo(identidade("", ".", "5511999999999")) == "~."
    check autorPreviaGrupo("+55 93 9152-2655 ~.") == "~."
    check secundarioCabecalho("+55 93 9152-2655", ".") == "~."
  test "não é nome de perfil: telefone, mascarado, nome já montado com o número, vazio":
    for p in ["", "  ", "~", "5511999999999", "+55 11 99999-9999", "+55∙∙∙∙∙∙∙∙92", "+55 11 99999-9999 ~Ana"]:
      check not ehNomePerfil(p)
    check primeiroPerfil(["", "+55 11 99999-9999", "."]) == "."

suite "strings limpas para o leitor de tela":
  test "sem til duplicado, sem espaço duplo, sem separador sobrando":
    let sujo = identidade("", "  ~~Ana   Paula  ", "5511999999999")
    check remetenteGrupo(sujo) == "~Ana Paula"
    check autorPreviaGrupo(sujo) == "~Ana Paula"
    check secundario(sujo) == "~Ana Paula"
    check identidade("  Ana    Souza ", "", "").salvo == "Ana Souza"
    for s in [remetenteGrupo(sujo), autorPreviaGrupo(sujo), tituloPrivado(sujo), secundario(sujo)]:
      check "  " notin s
      check "~~" notin s
      check not s.endsWith(",") and not s.endsWith(" ")
  test "nada conhecido: vazio (quem chama usa o próprio reserva)":
    check remetenteGrupo(IdentidadeContato()) == ""
    check tituloPrivado(IdentidadeContato()) == ""
    check ehTituloNaoSalvo("~Ana") and ehTituloNaoSalvo("+55 11 99999-9999") and not ehTituloNaoSalvo("Ana")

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
