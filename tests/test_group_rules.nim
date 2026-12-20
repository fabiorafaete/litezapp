## Grupos: ViewModels da tela "Dados do grupo", menu do membro e subtítulo do cabeçalho (group_rules.nim).
import std/[unittest, strutils]
import group_rules

proc membro(nomeSalvo = "", push = "", num = "", admin = false, voce = false, etiqueta = ""): ParticipanteGrupoUI =
  ParticipanteGrupoUI(jid: num & "@s.whatsapp.net", numero: num, nomeSalvo: nomeSalvo, nomePush: push,
                      numeroFormatado: (if num.len > 0: "+" & num else: ""), ehAdmin: admin, ehVoce: voce,
                      etiqueta: etiqueta)

proc grupo(admin, adicionar: bool, descricao = "", ps: seq[ParticipanteGrupoUI] = @[]): GrupoPerfilUI =
  novoGrupoPerfilUI("1@g.us", "Família", descricao, ps, admin, adicionar, podeEnviar = true, participa = true)

suite "visibilidade por permissão":
  test "membro comum: sem editar, sem compartilhar, sem adicionar membros":
    let g = grupo(false, false)
    check itensTopoGrupo(g) == @[itgNome, itgSubtitulo, itgStatus, itgTemporarias]
    check linhasMembros(g).len == 0
    check itensRodapeGrupo(g) == @[irgSairGrupo]

  test "membro comum vê a descrição, mas não o botão de editar":
    check itensTopoGrupo(grupo(false, false, "Regras do grupo")) == @[itgNome, itgSubtitulo, itgDescricao, itgStatus, itgTemporarias]

  test "admin: editar nome e descrição, compartilhar, adicionar membros":
    let g = grupo(true, true)
    check itensTopoGrupo(g) == @[itgNome, itgEditarNome, itgSubtitulo, itgEditarDescricao, itgStatus, itgCompartilhar,
                                 itgTemporarias, itgPermissoes, itgJoinRequests]
    check linhasMembros(g)[0].tipo == tlmAdicionarMembros

  test "flags mudam -> atualizarVisibilidadePorPermissao recalcula":
    var g = grupo(false, false)
    g.podeEditarDadosGrupo = true
    g.podeAdicionarMembros = true
    atualizarVisibilidadePorPermissao(g)
    check g.mostrarEditarNome and g.mostrarEditarDescricao and g.mostrarAdicionarMembros
    check not g.mostrarCompartilhar                # link de convite: só admin
    g.usuarioAtualEhAdmin = true
    atualizarVisibilidadePorPermissao(g)
    check g.mostrarCompartilhar and g.mostrarPermissoes

suite "membros":
  test "ordem: você, salvos A-Z, não salvos por número; etiqueta logo abaixo de você":
    let g = grupo(true, false, ps = @[membro(num = "5593900000002"), membro("Zé", num = "5593900000003"),
                                     membro(voce = true, admin = true, num = "5593900000001"),
                                     membro("Ana", num = "5593900000004")])
    check nomeDoMembro(g.participantes[0]) == "Você"
    check g.participantes[1].nomeSalvo == "Ana"
    check g.participantes[2].nomeSalvo == "Zé"
    check g.participantes[3].nomeSalvo == ""
    let l = linhasMembros(g)
    check l[0].tipo == tlmMembro and l[1].tipo == tlmEtiquetaVoce and l[2].tipo == tlmMembro

  test "ordem: você, admins, salvos, não salvos":
    let g = grupo(true, false, ps = @[membro(num = "5593900000009"), membro("Bia", num = "5593900000008"),
                                     membro(num = "5593900000007", admin = true), membro("Zé", admin = true),
                                     membro(voce = true, num = "5593900000001"), membro("Ana", admin = true)])
    check g.participantes[0].ehVoce
    check g.participantes[1].nomeSalvo == "Ana" and g.participantes[1].ehAdmin
    check g.participantes[2].nomeSalvo == "Zé" and g.participantes[2].ehAdmin
    check g.participantes[3].numero == "5593900000007" and g.participantes[3].ehAdmin
    check g.participantes[4].nomeSalvo == "Bia"
    check g.participantes[5].numero == "5593900000009"

  test "textos lidos pelo leitor de tela":
    check textoMembro(membro(voce = true, admin = true)) == "Você, Admin do grupo"
    check textoMembro(membro("Ana", admin = true), comunidade = true) == "Ana, Admin da comunidade"
    check textoMembro(membro(push = "Bia", num = "5593900000002")) == "~Bia"   # o número só aparece sem perfil
    check textoMembro(membro("Ana", admin = true, etiqueta = "Tesoureira")) == "Ana, Tesoureira, Admin do grupo"
    check textoEtiquetaVoce(membro(voce = true)) == "Adicionar etiqueta de membro"
    check textoContagemMembros(1) == "1 membro"
    check textoContagemMembros(5) == "5 membros"

  test "menu do membro: comum x admin; nunca para você":
    let comum = grupo(false, false)
    let adm = grupo(true, true)
    check acoesMembro(comum, membro("Ana")) == @[ambConversar, ambLigar, ambVideo, ambDados]
    check acoesMembro(comum, membro(num = "559")) ==
      @[ambConversar, ambLigar, ambVideo, ambDados, ambAdicionarContato]
    check acoesMembro(adm, membro("Ana")) ==
      @[ambConversar, ambLigar, ambVideo, ambDados, ambTornarAdmin, ambRemoverDoGrupo]
    check acoesMembro(adm, membro("Ana", admin = true))[^2] == ambRemoverAdmin
    check acoesMembro(adm, membro(voce = true)).len == 0

suite "cabeçalho":
  test "botão dos dados: nome, quantidade de membros e status":
    check textoBotaoDados("Família", 23, "") == "Família, 23 membros"
    check textoBotaoDados("Família", 23, "3 online") == "Família, 23 membros (3 online)"
    check textoBotaoDados("Família", 0, "") == "Família"
    check textoBotaoDados("Ana", 0, "online") == "Ana (online)"

  test "subtítulo com reticências quando passa do limite":
    check subtituloCabecalhoGrupo(@["João", "Maria", "Você"]) == "João, Maria, Você"
    check subtituloCabecalhoGrupo(@["João", "Maria", "+55 93 99123-4567", "Você"], 20) == "João, Maria..."

suite "lista e partes da tela":
  test "topo, título dos membros, membros e rodapé, nessa ordem":
    let g = grupo(true, true, ps = @[membro(voce = true, admin = true, num = "1"), membro("Ana", num = "2")])
    var tipos: seq[TipoLinhaDadosGrupo]
    for l in linhasDadosGrupo(g): tipos.add l.tipo
    check tipos == @[ldgTopo, ldgTopo, ldgTopo, ldgTopo, ldgTopo, ldgTopo, ldgTopo, ldgTopo, ldgTopo, ldgTituloMembros,
                     ldgMembro, ldgMembro, ldgMembro, ldgMembro, ldgRodape]
    let l = linhasDadosGrupo(g)
    check l[^1].rodape == irgSairGrupo
    check l[10].membro.tipo == tlmAdicionarMembros

  test "na tela: o que se lê nas listas, o que se faz nos botões, sem as opções que ainda não funcionam":
    let g = grupo(true, true, ps = @[membro(voce = true, admin = true, num = "1"), membro("Ana", num = "2")])
    var porParte: array[SecaoDadosGrupo, seq[LinhaDadosGrupo]]
    for l in linhasDadosGrupo(g):
      if linhaNaTela(l): porParte[secaoDaLinha(l)].add l
    check porParte[sdgGrupo].len == 1 and porParte[sdgGrupo][0].topo == itgNome
    check porParte[sdgMembros].len == 2
    for l in porParte[sdgMembros]: check l.membro.tipo == tlmMembro
    var topo: seq[ItemTopoGrupo]
    for l in porParte[sdgOpcoes]:
      if l.tipo == ldgTopo: topo.add l.topo
    check topo == @[itgEditarNome, itgEditarDescricao, itgCompartilhar, itgTemporarias, itgPermissoes, itgJoinRequests]
    check porParte[sdgOpcoes][^2].membro.tipo == tlmAdicionarMembros
    check porParte[sdgOpcoes][^1].rodape == irgSairGrupo

suite "correções da revisão":
  test "subtítulo corta por caractere, nunca no meio de um acento":
    let s = subtituloCabecalhoGrupo(@["Conceição"], 6)
    check s == "Concei..."
    check subtituloCabecalhoGrupo(@["ÁÉÍÓÚ", "Zé"], 5) == "ÁÉÍÓÚ..."

  test "permissões: sem dados do servidor ficam marcadas como não conhecidas":
    let g = grupo(true, true)
    check not g.permissoes.conhecidas
    check not g.permissoes.membrosEnviamMensagens   # padrão, não o que o admin pode fazer

  test "descrição: rótulo de editar só vira 'adicionar' quando a descrição real foi carregada":
    check not grupo(true, true).descricaoCarregada

suite "integração com o servidor (metadados do grupo)":
  const SEP = '\x1f'
  proc metaTexto(locked, announce: bool, desc = "Regras", temporaria = "0"): string =
    "1" & SEP & desc & SEP & "T1" & SEP & (if locked: "1" else: "0") & SEP & (if announce: "1" else: "0") & SEP &
      temporaria & SEP & "1"

  test "meta: descrição, só admins editam/enviam e temporárias":
    let m = parsearMetaGrupo(metaTexto(true, false, "Linha 1\nLinha 2", "604800"))
    check m.conhecida and m.descricaoConhecida
    check m.descricao == "Linha 1\nLinha 2"
    check m.descricaoId == "T1"
    check m.soAdminsEditam and not m.soAdminsEnviam
    check duracaoDeSegundos(m.temporariaSeg) == dt7Dias
    let old = permissoesDaMeta(parsearMetaGrupo(metaTexto(true, false)))
    check not old.extrasConhecidas
    let extras = permissoesDaMeta(parsearMetaGrupo(metaTexto(true, false) & SEP & "1" & SEP & "1" & SEP & "1"))
    check extras.extrasConhecidas
    check not extras.membrosAdicionam
    check extras.aprovarNovos
    check not parsearMetaGrupo("0").conhecida
    check not parsearMetaGrupo("").conhecida

  test "grupo não restrito: membro comum também edita (como no WhatsApp)":
    let livre = grupoPerfilDaMeta("1@g.us", "G", @[], parsearMetaGrupo(metaTexto(false, false)),
                                  souAdmin = false, podeAdicionar = false, podeEnviar = true, participa = true)
    check livre.podeEditarDadosGrupo and livre.mostrarEditarNome
    check not livre.mostrarPermissoes              # permissões continuam só para admin
    check livre.descricao == "Regras" and livre.descricaoCarregada
    let restrito = grupoPerfilDaMeta("1@g.us", "G", @[], parsearMetaGrupo(metaTexto(true, false)),
                                     souAdmin = false, podeAdicionar = false, podeEnviar = true, participa = true)
    check not restrito.podeEditarDadosGrupo and not restrito.mostrarEditarNome
    let semMeta = grupoPerfilDaMeta("1@g.us", "G", @[], MetaGrupoUI(),
                                    souAdmin = false, podeAdicionar = false, podeEnviar = true, participa = true)
    check not semMeta.podeEditarDadosGrupo         # sem informação: o caso mais restritivo
    let saiu = grupoPerfilDaMeta("1@g.us", "G", @[], parsearMetaGrupo(metaTexto(false, false)),
                                 souAdmin = true, podeAdicionar = false, podeEnviar = false, participa = false)
    check not saiu.podeEditarDadosGrupo and not saiu.mostrarPermissoes
    check itgTemporarias notin itensTopoGrupo(saiu)

  test "permissões: só o que mudou vai ao servidor":
    let antes = permissoesDaMeta(parsearMetaGrupo(metaTexto(true, false)))
    check antes.conhecidas and not antes.extrasConhecidas
    check not antes.membrosEditamConfig and antes.membrosEnviamMensagens
    var depois = antes
    check mudancasPermissoes(antes, depois).len == 0
    depois.membrosEnviamMensagens = false
    depois.aprovarNovos = true
    check mudancasPermissoes(antes, depois) == @[(ajuste: apSoAdminsEnviam, ligar: true),
                                                 (ajuste: apAprovarNovos, ligar: true)]

  test "temporárias: segundos do WhatsApp nos dois sentidos":
    for d in [dtDesativadas, dt24Horas, dt7Dias, dt90Dias]:
      check duracaoDeSegundos(segundosDaDuracao(d)) == d
    check segundosDaDuracao(dtNenhuma) < 0
    check duracaoDeSegundos(12345) == dtNenhuma

  test "cabeçalho: no máximo LIMITE_NOMES_CABECALHO nomes, sem pesar":
    var nomes: seq[string]
    for i in 1 .. 15: nomes.add "N" & $i
    let s = subtituloCabecalhoGrupo(nomes, 1000)
    check s.endsWith("...")
    check s.count(',') == LIMITE_NOMES_CABECALHO - 1
    check subtituloCabecalhoGrupo(@["A", "B"], 1000, 2) == "A, B"

suite "novo grupo e nova comunidade":
  test "membros: pelo menos 1 e no máximo o limite":
    check erroMembrosNovoGrupo(0).len > 0
    check erroMembrosNovoGrupo(1) == ""
    check erroMembrosNovoGrupo(LIMITE_MEMBROS_NOVO_GRUPO) == ""
    check erroMembrosNovoGrupo(LIMITE_MEMBROS_NOVO_GRUPO + 1).len > 0

  test "nome obrigatório":
    check erroNomeNovo("  ", "Digite o nome do grupo.") == "Digite o nome do grupo."
    check erroNomeNovo("Família", "Digite o nome do grupo.") == ""

  test "contagem de selecionados":
    check textoSelecionados(0) == "Nenhum selecionado"
    check textoSelecionados(1) == "1 selecionado"
    check textoSelecionados(3) == "3 selecionados"

  test "grupos que entram na comunidade: só admin e fora de comunidade":
    check podeEntrarNaComunidade("1", "")
    check not podeEntrarNaComunidade("2", "")
    check not podeEntrarNaComunidade("1", "S")
    check not podeEntrarNaComunidade("1", "C")
