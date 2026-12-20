## Regras da tela Comunidade: leitura da resposta do servidor e o que cada um vê.
import std/unittest
import ../src/core/community_rules
from ../src/core/wppapi import SEP_GRUPO, SEP_REG, SEP_CAMPO

proc payload(admin: string, regs: seq[string], descricao = ""): string =
  var r = ""
  for i, x in regs:
    if i > 0: r.add SEP_REG
    r.add x
  "COM" & SEP_GRUPO & "avisos@g.us" & SEP_GRUPO & admin & SEP_GRUPO & r & SEP_GRUPO & "com@g.us" &
    SEP_GRUPO & "Bairro" & SEP_GRUPO & descricao

suite "comunidade":
  test "lê grupos e separa participo / para participar":
    let c = lerComunidade(payload("0", @["g1@g.us" & SEP_CAMPO & "Futebol" & SEP_CAMPO & "p",
                                         "g2@g.us" & SEP_CAMPO & "Feira" & SEP_CAMPO & "d",
                                         "g3@g.us" & SEP_CAMPO & "Obras" & SEP_CAMPO & "s"]))
    check c.carregada and c.id == "com@g.us" and c.nome == "Bairro" and c.avisos == "avisos@g.us"
    check gruposQueParticipo(c).len == 1
    check gruposParaParticipar(c).len == 2
    check textoGrupoCom(gruposParaParticipar(c)[1]) == "Obras — pedido enviado"

  test "a group the person is in shows its last message, the others do not":
    check textoGrupoCom(GrupoCom(nome: "Futebol", estado: egcParticipa)) == "Futebol"
    check textoGrupoCom(GrupoCom(nome: "Futebol", estado: egcParticipa, linha: "Futebol: Bia: Oi")) == "Futebol: Bia: Oi"
    check textoGrupoCom(GrupoCom(nome: "Feira", estado: egcDisponivel, linha: "x")) == "Feira"

  test "membro não vê opções de admin; admin vê":
    let m = lerComunidade(payload("0", @[]))
    check itensComunidade(m) == @[icNome, icAvisos]
    check itensOpcoesComunidade(m) == @[icSair]
    let a = lerComunidade(payload("1", @[], "Avisos do bairro"))
    check itensComunidade(a) == @[icNome, icDescricao, icAvisos, icEditarNome, icEditarDescricao]
    check itensOpcoesComunidade(a) == @[icConvidar, icAdicionarGrupos, icSair]

  test "parte vazia tem texto próprio":
    check textoSemGrupos(ComunidadeUI(), true) == "Carregando os grupos..."
    let c = lerComunidade(payload("0", @[]))
    check textoSemGrupos(c, true) == "Nenhum grupo além dos avisos."
    check textoSemGrupos(c, false) == "Nenhum outro grupo para participar."

  test "resposta inválida não carrega":
    check not lerComunidade("X" & SEP_GRUPO & "a").carregada
