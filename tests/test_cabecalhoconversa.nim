## Cabeçalho da conversa aberta: itens e ordem de "Mais opções" e de "Dados do contato" (convregras.nim).
import std/unittest
import convregras, gruporegras

proc contato(nome: string, salvo: int8): ConversaInfo =
  ConversaInfo(id: "5593990000021@s.whatsapp.net", nome: nome, salvoAgenda: salvo)

let grupo = ConversaInfo(id: "123@g.us", nome: "Família", grupo: true, grupoFlags: "1")

suite "Mais opções (⋮)":
  test "contato não salvo: Adicionar aos contatos primeiro, na ordem do WhatsApp":
    check acoesMaisOpcoes(contato("~Ana", 0), false) ==
      @[amoAdicionarContato, amoPesquisar, amoSilenciar, amoTemporarias, amoLimparConversa, amoExportar, amoBloquear]

  test "contato salvo: sem Adicionar aos contatos":
    check acoesMaisOpcoes(contato("Ana Souza", 1), false) ==
      @[amoPesquisar, amoSilenciar, amoTemporarias, amoLimparConversa, amoExportar, amoBloquear]

  test "agenda ainda não sincronizada: decide pelo nome":
    check amoAdicionarContato in acoesMaisOpcoes(contato("+55 93 99000-0021", -1), false)
    check amoAdicionarContato notin acoesMaisOpcoes(contato("Ana", -1), false)

  test "conversa consigo mesmo: sem Adicionar aos contatos, Temporárias nem Bloquear":
    check acoesMaisOpcoes(contato("Eu", 0), true) == @[amoPesquisar, amoSilenciar, amoLimparConversa, amoExportar]

  test "grupo restrito (ou ainda sem informação), membro comum: só o que todos podem, na ordem do WhatsApp":
    let g = novoGrupoPerfilUI("123@g.us", "Família", "", @[], souAdmin = false, podeAdicionar = false,
                              podeEnviar = true, participa = true)
    check acoesMaisOpcoes(grupo, false, g) ==
      @[amoMidia, amoPesquisar, amoSilenciar, amoLimparConversa, amoExportar, amoDenunciar, amoSairGrupo]

  test "grupo não restrito, membro comum: também edita nome, descrição e temporárias (sem Permissões)":
    let g = novoGrupoPerfilUI("123@g.us", "Família", "", @[], souAdmin = false, podeAdicionar = false,
                              podeEnviar = true, participa = true, soAdminsEditam = false)
    check acoesMaisOpcoes(grupo, false, g) ==
      @[amoEditarNome, amoEditarDescricao, amoMidia, amoPesquisar, amoSilenciar, amoTemporarias,
        amoLimparConversa, amoExportar, amoDenunciar, amoSairGrupo]

  test "grupo, admin: todas as 13 opções, na ordem do WhatsApp":
    let g = novoGrupoPerfilUI("123@g.us", "Família", "", @[], souAdmin = true, podeAdicionar = true,
                              podeEnviar = true, participa = true)
    check acoesMaisOpcoes(grupo, false, g) ==
      @[amoAdicionarMembros, amoEditarNome, amoEditarDescricao, amoMidia, amoPesquisar,
        amoSilenciar, amoTemporarias, amoPermissoes, amoAdicionarComunidade, amoLimparConversa, amoExportar,
        amoDenunciar, amoSairGrupo]

  test "grupo do qual já saiu: sem Sair do grupo":
    let g = novoGrupoPerfilUI("123@g.us", "Família", "", @[], souAdmin = false, podeAdicionar = false,
                              podeEnviar = true, participa = false)
    check amoSairGrupo notin acoesMaisOpcoes(grupo, false, g)

suite "Dados do contato":
  test "contato: todas as linhas, na ordem da tela":
    check itensDadosContato(contato("Ana", 1), false) ==
      @[idcFoto, idcNome, idcNumero, idcRecado, idcMidia, idcTemporarias, idcTrancar, idcGruposComum,
        idcFavoritos, idcDenunciar]

  test "conversa consigo mesmo: sem grupos em comum e sem denunciar":
    let itens = itensDadosContato(contato("Eu", 1), true)
    check idcGruposComum notin itens
    check idcDenunciar notin itens

  test "nome: salvo, senão ~nome público, senão o número":
    check nomeParaDados("Ana Souza", "Aninha", "+55 93 99000-0021") == "Ana Souza"
    check nomeParaDados("", "Aninha", "+55 93 99000-0021") == "~Aninha"
    check nomeParaDados("", "~ Aninha", "+55 93 99000-0021") == "~Aninha"
    check nomeParaDados("", "", "+55 93 99000-0021") == "+55 93 99000-0021"

  test "recado e favoritos ainda não existem: leitura local vazia":
    check recadoLocal("5593990000021@s.whatsapp.net").texto.len == 0
    check not contatoFavorito("5593990000021@s.whatsapp.net")

suite "Meta IA (robô)":
  let metaIA = ConversaInfo(id: "13135550002@c.us", nome: "Meta AI", salvoAgenda: 0)
  test "Mais opções: sem Adicionar aos contatos":
    check acoesMaisOpcoes(metaIA, false) == @[amoPesquisar, amoSilenciar, amoLimparConversa, amoExportar, amoBloquear]
  test "Dados: sem grupos em comum":
    check idcGruposComum notin itensDadosContato(metaIA, false)
    check idcDenunciar in itensDadosContato(metaIA, false)
