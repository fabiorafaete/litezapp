## Guia Ligações: linhas, nomes, registro do celular e junção das versões da mesma ligação no banco.
import std/[unittest, os, strutils, times]
import calls, call_log, database, config

let agora = dateTime(2026, mDec, 15, 18, 0, 0)
let t0 = dateTime(2026, mDec, 15, 14, 30, 0).toTime.toUnix

proc reg(id: string, t = t0, dur = 0, feita = false, grupo = false, res = rlAtendida, daqui = true,
         pessoas: seq[string] = @[]): RegistroLigacao =
  RegistroLigacao(id: id, peer: "a@c.us", criador: (if feita: "" else: "a@c.us"), pessoas: pessoas, t: t,
                  duracaoSeg: dur, feita: feita, grupo: grupo, resultado: res, daqui: daqui)

suite "linhas":
  test "encerradas":
    check textoRegistro(reg("1"), "João, Paulo e +2", agora) == "João, Paulo e +2 — Voz • Recebida • 14:30"
    check textoRegistro(reg("1", t = t0 - 86400, res = rlPerdida), "Maria", agora) == "Maria — Voz • Perdida • ontem às 14:30"
    check textoRegistro(reg("1", t = t0 - 86400 * 3, feita = true, res = rlNaoAtendida), "Maria", agora) ==
      "Maria — Voz • Efetuada • há 3 dias às 14:30"
    check textoQuando(t0 - 86400 * 6, agora) == "há 6 dias às 14:30"
    check textoQuando(t0 - 86400 * 7, agora) == "08/12/2026 às 14:30"

  test "dates follow the interface language":
    let before = idiomaUi
    idiomaUi = idEn.ord
    check textoQuando(t0 - 86400 * 7, agora) == "12/08/2026 at 14:30"
    idiomaUi = idEs.ord
    check textoQuando(t0 - 86400 * 7, agora) == "08/12/2026 a las 14:30"
    idiomaUi = before

  test "ativas":
    check textoLinhaAtiva(["João", "Paulo", "Ana", "Bia"], false) == "[Ativa • 4 na chamada] João, Paulo e +2 — Voz"
    check textoLinhaAtiva([], true) == "[Ativa • 0 na chamada] — Vídeo"

  test "detalhes":
    let a = detalheAtiva(@["João", "Paulo"])
    check a.acoes == @[alEntrar] and a.resumo == "Ligação em andamento • 2 pessoas na chamada"
    check a.linhas == @["João", "Paulo"]
    let e = detalheEncerrada(reg("1", grupo = true), "Ligação em grupo", @["João"], agora)
    check e.acoes == @[alLigarNovamente] and e.resumo == "Chamada encerrada • hoje às 14:30 • 1 pessoa convidada"
    check detalheEncerrada(reg("1", grupo = true), "x", @[], agora).linhas.len == 1
    let i = detalheIndividual(reg("1", dur = 65, feita = true), "Maria", "+55 11 98888-7777", agora)
    check i.acoes == @[alVoz, alVideo] and i.resumo.len == 0
    check i.linhas == @["Contato: Maria", "Número: +55 11 98888-7777", "Tipo: Voz",
                        "Efetuada hoje às 14:30", "Duração: " & duracaoPorExtenso(65)]
    check detalheIndividual(reg("1", res = rlPerdida), "Maria", "", agora).linhas ==
      @["Contato: Maria", "Tipo: Voz", "Perdida hoje às 14:30"]
    check detalheIndividual(reg("1", t = t0 - 86400, res = rlRecusada), "Maria", "", agora).linhas[2] ==
      "Recusada por você ontem às 14:30"
    check detalheIndividual(reg("1", t = t0 - 86400 * 2, feita = true, res = rlRecusada), "Maria", "", agora).linhas[2] ==
      "Recusada por Maria há 2 dias às 14:30"

  test "ligar de novo":
    check alvoParaLigarDeNovo(reg("1")) == "a@c.us"
    let g = reg("1", grupo = true, pessoas = @["a@c.us", "b@c.us"])
    check alvoParaLigarDeNovo(g) == "a@c.us,b@c.us"
    check classificarAlvo(alvoParaLigarDeNovo(g)) == alvoGrupo
    var w = g
    w.grupoId = "x@g.us"
    check alvoParaLigarDeNovo(w) == "x@g.us"

suite "nomes":
  test "salvos primeiro, pelo primeiro nome":
    check nomesCurtos([("+55 11 98888-7777", false), ("Fulano da Silva", true), ("Maria Souza", true)]) ==
      @["Fulano", "Maria", "+55 11 98888-7777"]
    check nomesCurtos([("Maria Souza", true), ("Maria Lima", true), ("Tia Ana", true)]) ==
      @["Maria Souza", "Maria Lima", "Tia Ana"]
    check resumirNomes(["Fulano"]) == "Fulano"
    check resumirNomes(["João", "Paulo"]) == "João e Paulo"
    check resumirNomes(["João", "Paulo", "Ana", "Bia", "Caio"]) == "João, Paulo e +3"

suite "registro":
  test "ida e volta":
    var r: RegistroLigacao
    let g = reg("x", dur = 5, grupo = true, pessoas = @["a@c.us", "b@c.us"])
    check decodificar(codificar(g), r) and r == g
    check not decodificar("lixo", r)

  test "do celular":
    var r: RegistroLigacao
    let ev = EventoNeonizeCh(nome: "calllog", id: "C", peer: "a@c.us",
                             detalhe: "1765000000,65,1,MISSED,,a@c.us;a@c.us;b@c.us")
    check registroDoCelular(ev, r)
    check r.resultado == rlPerdida and r.grupo and not r.feita and r.duracaoSeg == 65 and not r.daqui
    check not registroDoCelular(EventoNeonizeCh(nome: "calllog", id: "C", detalhe: "x"), r)
    check registroDoCelular(EventoNeonizeCh(nome: "calllog", id: "G", detalhe: "1765000000,0,1,ONGOING,1-2@g.us,a@c.us;a@c.us"), r)
    check r.grupo and r.resultado == rlSemFim and alvoParaLigarDeNovo(r) == "1-2@g.us"

  test "resultado visto pela janela":
    check resultadoLocal(dirEntrada, false, false, "missed") == rlPerdida
    check resultadoLocal(dirEntrada, false, true, "") == rlRecusada
    check resultadoLocal(dirSaida, false, true, "") == rlCancelada
    check resultadoLocal(dirSaida, true, true, "") == rlAtendida

  test "banco: uma linha por ligação, da mais recente para a mais antiga":
    let dir = getTempDir() / "litezapp_test_ligacoes"
    removeDir(dir)
    createDir(dir)
    let antes = getEnv("LOCALAPPDATA")
    putEnv("LOCALAPPDATA", dir)
    fecharBanco()
    try:
      require abrirBanco() == ""
      gravarLigacoesBanco([reg("velha", t = t0 - 100), reg("g", res = rlPerdida, daqui = false, grupo = true,
                                                           pessoas = @["a@c.us", "b@c.us"])])
      gravarLigacoesBanco([reg("g", t = t0 + 50, dur = 60)])              # atendeu aqui
      gravarLigacoesBanco([reg("g", t = t0 + 200, dur = 30)])             # saiu e voltou: soma
      gravarLigacoesBanco([reg("g", t = t0, dur = 800, daqui = false)])    # versão do celular: vale a medida aqui
      let l = listarLigacoesBanco()
      require l.len == 2
      check l[0].id == "g" and l[1].id == "velha"
      check l[0].duracaoSeg == 90 and l[0].t == t0 and l[0].resultado == rlAtendida
      check l[0].grupo and l[0].pessoas.len == 2
      # Removida do registro: some daqui, e a sincronização pode trazer de volta, como antes.
      removerLigacaoBanco("g")
      check listarLigacoesBanco().len == 1
      gravarLigacoesBanco([reg("g", t = t0, dur = 800, daqui = false)])
      check listarLigacoesBanco().len == 2
      limparLigacoesBanco()
      check listarLigacoesBanco().len == 0
      gravarLigacoesBanco([reg("velha", t = t0 - 100)])
      check listarLigacoesBanco().len == 1
    finally:
      fecharBanco()
      putEnv("LOCALAPPDATA", antes)
      removeDir(dir)

suite "idiomas":
  test "a linha e os detalhes seguem o idioma escolhido":
    let agora = dateTime(2026, mDec, 15, 18, 0, 0)
    let r = RegistroLigacao(id: "x", t: agora.toTime.toUnix - 600, video: true, resultado: rlPerdida)
    let antes = idiomaUi
    for (idioma, linha) in [(idPt, "Ana — Vídeo • Perdida • 17:50"), (idEn, "Ana — Video • Missed • 17:50"),
                            (idEs, "Ana — Video • Perdida • 17:50")]:
      idiomaUi = idioma.ord
      check textoRegistro(r, "Ana", agora) == linha
    idiomaUi = antes

suite "remover do registro":
  test "what is asked and said":
    let before = idiomaUi
    idiomaUi = idPt.ord
    check "celular" in perguntaRemover(RegistroLigacao(id: "A1"))
    check "link" in perguntaRemover(RegistroLigacao(id: PREFIXO_ID_LINK & "tok", link: "https://call.whatsapp.com/voice/tok"))
    check "celular" in perguntaLimpar()
    check textoRemovida(["A1"]) == "Ligação removida."
    check textoRemovida([PREFIXO_ID_LINK & "tok"]) == "Link removido."
    check textoRemovida([TODAS_LIGACOES]) == "Registro de ligações limpo."
    idiomaUi = before
