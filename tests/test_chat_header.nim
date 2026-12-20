## Cabeçalho da conversa aberta: itens e ordem de "Mais opções" e de "Dados do contato" (chat_menu_actions.nim).
import std/unittest
import chat_menu_actions, group_rules

proc contato(nome: string, salvo: int8): ConversaInfo =
  ConversaInfo(id: "5593990000021@s.whatsapp.net", nome: nome, salvoAgenda: salvo)

let grupo = ConversaInfo(id: "123@g.us", nome: "Família", grupo: true, grupoFlags: "1")

suite "Mais opções (⋮)":
  test "contato não salvo: Adicionar aos contatos primeiro, na ordem do WhatsApp":
    check acoesMaisOpcoes(contato("~Ana", 0), false) ==
      @[amoAdicionarContato, amoMidia, amoPesquisar, amoSilenciar, amoTemporarias, amoLimparConversa, amoExportar, amoBloquear]

  test "contato salvo: sem Adicionar aos contatos":
    check acoesMaisOpcoes(contato("Ana Souza", 1), false) ==
      @[amoMidia, amoPesquisar, amoSilenciar, amoTemporarias, amoLimparConversa, amoExportar, amoBloquear]

  test "agenda ainda não sincronizada: decide pelo nome":
    check amoAdicionarContato in acoesMaisOpcoes(contato("+55 93 99000-0021", -1), false)
    check amoAdicionarContato notin acoesMaisOpcoes(contato("Ana", -1), false)

  test "conversa consigo mesmo: sem Adicionar aos contatos, Temporárias nem Bloquear":
    check acoesMaisOpcoes(contato("Eu", 0), true) == @[amoMidia, amoPesquisar, amoSilenciar, amoLimparConversa, amoExportar]

  test "grupo restrito (ou ainda sem informação), membro comum: só o que todos podem, na ordem do WhatsApp":
    let g = novoGrupoPerfilUI("123@g.us", "Família", "", @[], souAdmin = false, podeAdicionar = false,
                              podeEnviar = true, participa = true)
    check acoesMaisOpcoes(grupo, false, g) ==
      @[amoMidia, amoPesquisar, amoSilenciar, amoLimparConversa, amoExportar, amoSairGrupo]

  test "grupo não restrito, membro comum: também edita nome, descrição e temporárias (sem Permissões)":
    let g = novoGrupoPerfilUI("123@g.us", "Família", "", @[], souAdmin = false, podeAdicionar = false,
                              podeEnviar = true, participa = true, soAdminsEditam = false)
    check acoesMaisOpcoes(grupo, false, g) ==
      @[amoEditarNome, amoEditarDescricao, amoMidia, amoPesquisar, amoSilenciar, amoTemporarias,
        amoLimparConversa, amoExportar, amoSairGrupo]

  test "grupo, admin: todas as 12 opções, na ordem do WhatsApp":
    let g = novoGrupoPerfilUI("123@g.us", "Família", "", @[], souAdmin = true, podeAdicionar = true,
                              podeEnviar = true, participa = true)
    check acoesMaisOpcoes(grupo, false, g) ==
      @[amoAdicionarMembros, amoEditarNome, amoEditarDescricao, amoMidia, amoPesquisar,
        amoSilenciar, amoTemporarias, amoPermissoes, amoAdicionarComunidade, amoLimparConversa, amoExportar,
        amoSairGrupo]

  test "a group that is already in a community cannot be added to another":
    let g = novoGrupoPerfilUI("123@g.us", "Família", "", @[], souAdmin = true, podeAdicionar = true,
                              podeEnviar = true, participa = true)
    var inside = grupo
    inside.inCommunity = true
    check amoAdicionarComunidade notin acoesMaisOpcoes(inside, false, g)

  test "grupo do qual já saiu: sem Sair do grupo":
    let g = novoGrupoPerfilUI("123@g.us", "Família", "", @[], souAdmin = false, podeAdicionar = false,
                              podeEnviar = true, participa = false)
    check amoSairGrupo notin acoesMaisOpcoes(grupo, false, g)

suite "Dados do contato":
  test "contato: todas as linhas, na ordem da tela":
    check itensDadosContato(contato("Ana", 1), false) ==
      @[idcFoto, idcNome, idcNumero, idcRecado, idcMidia, idcTemporarias, idcTrancar, idcGruposComum,
        idcFavoritos]

  test "conversa consigo mesmo: sem grupos em comum":
    let itens = itensDadosContato(contato("Eu", 1), true)
    check idcGruposComum notin itens

  test "na tela só entra o que funciona":
    check itensNaTelaDadosContato(contato("Ana", 1), false) ==
      @[idcFoto, idcNome, idcNumero, idcRecado, idcMidia, idcTemporarias, idcTrancar, idcGruposComum]

  test "recado e favoritos ainda não existem: leitura local vazia":
    check recadoLocal("5593990000021@s.whatsapp.net").texto.len == 0
    check not contatoFavorito("5593990000021@s.whatsapp.net")

suite "Meta IA (robô)":
  let metaIA = ConversaInfo(id: "13135550002@c.us", nome: "Meta AI", salvoAgenda: 0)
  test "Mais opções: sem Adicionar aos contatos":
    check acoesMaisOpcoes(metaIA, false) == @[amoMidia, amoPesquisar, amoSilenciar, amoLimparConversa, amoExportar, amoBloquear]
  test "Dados: sem grupos em comum":
    check idcGruposComum notin itensDadosContato(metaIA, false)
