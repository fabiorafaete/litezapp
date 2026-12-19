## Chamada por link: registro do link (registroligacoes.nim), mão levantada, sala de espera e eventos da DLL
## (chamadas.nim).
import std/[unittest, strutils, times, os]
import ../src/core/chamadas, ../src/core/registroligacoes, ../src/core/config, ../src/core/banco

proc definirIdioma(i: Idioma) = idiomaUi = i.ord

proc ninguem(id, pn: string): bool = false

suite "registro do link de chamada":
  test "o link de voz é sempre o oficial (.../voice/), mesmo o .../audio/ antigo":
    check registroDoLink("https://call.whatsapp.com/audio/AbC1234", false, false, 1).link ==
          "https://call.whatsapp.com/voice/AbC1234"
    check registroDoLink("https://call.whatsapp.com/audio/AbC1234", false, false, 1).id == PREFIXO_ID_LINK & "AbC1234"
    var lido: RegistroLigacao
    var velho = registroDoLink("https://call.whatsapp.com/voice/AbC1234", false, true, 1)
    velho.link = "https://call.whatsapp.com/audio/AbC1234"   # como ficou guardado antes da correção
    check decodificar(codificar(velho), lido) and lido.link == "https://call.whatsapp.com/voice/AbC1234"
    check registroDoLink("https://chat.whatsapp.com/AbC1234", false, false, 1).id == ""

  test "registro do link: id pelo token, voz ou vídeo e aprovação":
    let r = registroDoLink("https://call.whatsapp.com/video/T0k123", true, true, 1_700_000_000)
    check r.id == PREFIXO_ID_LINK & "T0k123"
    check ehLink(r) and r.video and r.aprovacao and r.grupo and r.feita and r.daqui
    check registroDoLink("qualquer coisa", false, false, 1).id == ""

  test "codificar e decodificar mantêm o link; registros antigos (12 campos) continuam válidos":
    let r = registroDoLink("https://call.whatsapp.com/voice/abc123", false, true, 1_700_000_000)
    var lido: RegistroLigacao
    check decodificar(codificar(r), lido)
    check lido == r
    let antigo = ["id1", "5511@c.us", "", "", "", "1700000000", "30", "1", "0", "0", "0", "1"].join($SEP_CH)
    var velho: RegistroLigacao
    check decodificar(antigo, velho)
    check velho.id == "id1" and velho.link == "" and not velho.aprovacao and not ehLink(velho)

  test "banco: o link fica com a URL e a aprovação, e sai com Remover do registro":
    let dir = getTempDir() / "litezapp_test_linkchamada"
    removeDir(dir)
    createDir(dir)
    let antes = getEnv("LOCALAPPDATA")
    putEnv("LOCALAPPDATA", dir)
    fecharBanco()
    try:
      require abrirBanco() == ""
      let link = registroDoLink("https://call.whatsapp.com/video/abc123", true, true, 1_700_000_100)
      let ligacao = RegistroLigacao(id: "call1", peer: "5511@c.us", t: 1_700_000_000, feita: true,
                                    resultado: rlAtendida, daqui: true)
      gravarLigacoesBanco([link, ligacao])
      gravarLigacoesBanco([link])                    # gravar de novo não duplica nem apaga o link
      var l = listarLigacoesBanco()
      check l.len == 2
      check l[0] == link and l[1].id == "call1" and l[1].link == ""
      removerLigacaoBanco(link.id)
      l = listarLigacoesBanco()
      check l.len == 1 and l[0].id == "call1"
    finally:
      fecharBanco()
      putEnv("LOCALAPPDATA", antes)
      removeDir(dir)

  test "linha da aba Ligações":
    definirIdioma(idPt)
    let agora = now()
    let r = registroDoLink("https://call.whatsapp.com/voice/abc123", false, false, agora.toTime.toUnix)
    check textoLinhaLink(r, agora).startsWith("Link de chamada (Voz) — hoje às ")
    var v = r
    v.video = true
    check textoLinhaLink(v, agora).startsWith("Link de chamada (Vídeo) — ")

suite "mão levantada":
  test "quem levanta sobe para o topo, por ordem de chegada; ao abaixar volta ao lugar":
    var v = @[ParticipanteChamada(id: "a@lid", estado: epConectado),
              ParticipanteChamada(id: "b@lid", estado: epConectado),
              ParticipanteChamada(id: "c@lid", estado: epConectado)]
    check ordemExibicao(v) == @[0, 1, 2]
    check marcarMao(v, 2, true)
    check marcarMao(v, 1, true)
    check ordemExibicao(v) == @[2, 1, 0]
    check not marcarMao(v, 1, true)          # já estava levantada
    check marcarMao(v, 2, false)
    check v[2].ordemMao == 0
    check ordemExibicao(v) == @[1, 0, 2]
    check marcarMao(v, 1, false)
    check ordemExibicao(v) == @[0, 1, 2]

  test "a lista do servidor traz a mão no 4º campo":
    var v: seq[ParticipanteChamada]
    discard aplicarListaParticipantes(v, "a@lid,,connected;b@lid,,connected,1", ninguem)
    check v.len == 2 and not v[0].maoLevantada and v[1].maoLevantada and v[1].ordemMao == 1
    discard aplicarListaParticipantes(v, "a@lid,,connected,1;b@lid,,connected,1", ninguem)
    check v[0].maoLevantada and v[0].ordemMao == 2
    check ordemExibicao(v) == @[1, 0]
    discard aplicarListaParticipantes(v, "a@lid,,connected;b@lid,,connected,1", ninguem)
    check not v[0].maoLevantada and v[0].ordemMao == 0

  test "texto do item e falas":
    definirIdioma(idPt)
    var p = ParticipanteChamada(id: "a@lid", estado: epConectado, maoLevantada: true, ordemMao: 1)
    check rotuloParticipante("João", p) == "João com a mão levantada, microfone ativado"
    p.mudo = true
    check rotuloParticipante("João", p) == "João com a mão levantada, silenciado"
    p.maoLevantada = false
    check rotuloParticipante("João", p) == "João — Silenciado"
    check textoMao("João", true) == "João levantou a mão."
    check textoMao("João", false) == "João abaixou a mão."
    check textoMinhaMao(true) == "Você levantou a mão."
    check textoMinhaMao(false) == "Você abaixou a mão."

suite "sala de espera":
  test "só quem ainda aguarda, sem repetir":
    var admin = false
    let v = lerSalaEspera("1;1@lid,5511@s.whatsapp.net,waiting_room_joined;2@lid,,pending;" &
                          "3@lid,,admitted;4@lid,,denied;1@lid,,pending", admin)
    check admin
    check v.len == 2 and v[0].id == "1@lid" and v[0].pn == "5511@s.whatsapp.net" and v[1].id == "2@lid"
    check lerSalaEspera("0", admin).len == 0 and not admin

  test "quem chegou desde a última lista":
    let antes = @[PessoaEspera(id: "1@lid")]
    let agora = @[PessoaEspera(id: "1@lid"), PessoaEspera(id: "2@lid"), PessoaEspera(id: "3@lid")]
    let novos = novasNaEspera(antes, agora)
    check novos.len == 2 and novos[0].id == "2@lid"
    check novasNaEspera(agora, antes).len == 0

  test "falas de quem pede para entrar e da aprovação":
    definirIdioma(idPt)
    check textoPedidosEntrada(["João"], 1) == "João pediu para entrar na chamada."
    check textoPedidosEntrada(["Ana", "Bia", "Caio"], 3) == "3 pessoas aguardando aprovação."
    check textoPedidosEntrada(["João"], 2).startsWith("João pediu para entrar na chamada. 2 pessoas")
    check textoPedidosEntrada([], 0) == ""
    check textoAprovouTodos(3, 0) == "3 pessoas aprovadas."
    check textoAprovouTodos(1, 2) == "1 pessoa aprovada. A chamada está cheia: 2 continuam aguardando."

  test "três idiomas":
    definirIdioma(idEn)
    check textoPedidosEntrada(["John"], 1) == "John asked to join the call."
    check textoMao("John", true) == "John raised their hand."
    definirIdioma(idEs)
    check textoPedidosEntrada(["Juan"], 1) == "Juan pidió entrar en la llamada."
    check textoMinhaMao(false) == "Bajaste la mano."
    definirIdioma(idPt)

suite "limite e eventos da DLL":
  test "vagas pelo limite do servidor":
    check vagasNaChamada(3, 0) == LIMITE_CHAMADA_GRUPO - 4
    check vagasNaChamada(3, 0, 8) == 4
    check vagasNaChamada(10, 0, 8) == 0
    check limiteDaChamada(Chamada()) == LIMITE_CHAMADA_GRUPO
    check limiteDaChamada(Chamada(limite: 8)) == 8

  test "waiting, hand e limit viram eventos da janela":
    let c = Chamada(ativa: true, id: "C1", direcao: dirSaida, grupo: true, porLink: true, fase: faseEmLigacao)
    var n: EventoNeonizeCh
    check lerEventoNeonizeCh("waiting|C1||0|0|1;1@lid,,pending", n)
    let e1 = traduzirEventoNeonize(n, c, 0.0)
    check e1.len == 1 and e1[0].acao == aeSalaEspera and e1[0].texto == "1;1@lid,,pending"
    check lerEventoNeonizeCh("hand|C1|9@lid|0|0|1,0", n)
    let e2 = traduzirEventoNeonize(n, c, 0.0)
    check e2.len == 1 and e2[0].acao == aeMao and e2[0].peer == "9@lid" and e2[0].texto == "1,0"
    check lerEventoNeonizeCh("limit|C1||0|0|32", n)
    let e3 = traduzirEventoNeonize(n, c, 0.0)
    check e3.len == 1 and e3[0].acao == aeLimite and e3[0].texto == "32"
    check lerEventoNeonizeCh("hand|OUTRA|9@lid|0|0|1,0", n)
    check traduzirEventoNeonize(n, c, 0.0).len == 0

suite "nomes de quem entra pelo link":
  test "nome definido pela pessoa na lista e na sala de espera":
    var v: seq[ParticipanteChamada]
    discard aplicarListaParticipantes(v, "111@lid,5511988887777@s.whatsapp.net,connected,0,Ana;222@lid,,connected,1,Visitante", nil, 1.0)
    check v.len == 2 and v[0].perfil == "Ana" and v[1].perfil == "Visitante" and v[1].maoLevantada
    discard aplicarListaParticipantes(v, "111@lid,,connected,0,", nil, 2.0)
    check v[0].perfil == "Ana"                       # lista sem nome não apaga o que já se sabia
    discard aplicarListaParticipantes(v, "333@lid,,connected", nil, 3.0)   # DLL antiga
    check v[^1].perfil == ""
    var admin, euNaEspera: bool
    let e = lerSalaEspera("1,0;444@lid,,waiting,Carla;555@lid,,waiting", admin, euNaEspera)
    check e.len == 2 and e[0].perfil == "Carla" and e[1].perfil == ""

  test "padrão do WhatsApp para quem não está salvo":
    check nomePeloPerfil("Ana", "5511988887777@s.whatsapp.net") == "~Ana"   # o número só aparece sem perfil
    check nomePeloPerfil("Visitante", "") == "~Visitante"
    check nomePeloPerfil("Visitante", "999@lid") == "~Visitante"
    check nomePeloPerfil("", "") == ""

  test "botão da mão nos três idiomas":
    definirIdioma(idPt)
    check rotuloBotaoMao(false) == "Levantar a mão" and rotuloBotaoMao(true) == "Abaixar a mão"
    definirIdioma(idEn)
    check rotuloBotaoMao(false) == "Raise hand"
    definirIdioma(idEs)
    check rotuloBotaoMao(true) == "Bajar la mano"
    definirIdioma(idPt)

suite "nomes guardados para o registro das ligações":
  test "a chamada ativa ensina o nome, e o aviso grava uma vez só":
    var gravados {.global.}: seq[string]
    gravados = @[]
    aoNovoPerfil = proc(chave, nome: string) {.nimcall.} = gravados.add chave & "=" & nome
    let p = pessoasDaChamadaAtiva("777@lid,,connected,0,Visitante;888@lid,,waiting,0,Bia")
    check p.len == 1 and p[0].id == "777@lid"
    check perfilConhecido("777@LID", "") == "Visitante"     # a mesma pessoa, escrita diferente
    check perfilConhecido("888@lid", "") == "Bia"          # quem esperava também fica com o nome
    discard pessoasDaChamadaAtiva("777@lid,,connected,0,Visitante")
    check gravados == @["777@lid=Visitante", "888@lid=Bia"]
    carregarPerfis([("999@lid", "Caio"), ("777@lid", "Outro")])
    check perfilConhecido("999@lid", "") == "Caio" and perfilConhecido("777@lid", "") == "Visitante"
    check gravados.len == 2                                # carregar do banco não grava de novo
    aoNovoPerfil = nil

  test "banco: o nome volta ao reabrir":
    let dir = getTempDir() / "litezapp_test_perfis"
    removeDir(dir)
    createDir(dir)
    let antes = getEnv("LOCALAPPDATA")
    putEnv("LOCALAPPDATA", dir)
    fecharBanco()
    try:
      require abrirBanco() == ""
      guardarPerfilLigacao("777@lid", "Visitante")
      guardarPerfilLigacao("777@lid", "Visitante Novo")
      fecharBanco()
      check lerPerfisLigacao() == @[("777@lid", "Visitante Novo")]
    finally:
      fecharBanco()
      putEnv("LOCALAPPDATA", antes)
      removeDir(dir)

suite "câmera na chamada em grupo de voz":
  test "não oferece a câmera; voz de duas pessoas e grupo de vídeo, sim":
    var c = Chamada(ativa: true, fase: faseEmLigacao, porLink: true, video: false)
    check grupoSoDeVoz(c) and not podeCamera(c)
    c.porLink = false
    c.grupo = true
    check not podeCamera(c)
    c.video = true
    check podeCamera(c)
    c = Chamada(ativa: true, fase: faseEmLigacao)        # duas pessoas, voz: pode passar a vídeo
    check not grupoSoDeVoz(c) and podeCamera(c)
    check TEXTO_CAMERA_GRUPO_VOZ.startsWith("Esta chamada em grupo é só de voz")

suite "convidado do navegador":
  test "a lista marca quem entrou sem conta":
    var v: seq[ParticipanteChamada]
    discard aplicarListaParticipantes(v, "501@lid,,connected,0,Visitante,1;502@lid,5511977776666@s.whatsapp.net,connected,0,Ana,0", nil, 1.0)
    check v.len == 2 and v[0].convidado and not v[1].convidado
    discard aplicarListaParticipantes(v, "501@lid,,connected,0,Visitante;502@lid,,connected", nil, 2.0)
    check v[0].convidado                               # lista sem o campo não apaga

suite "recusa confirmada pelo servidor":
  test "waiting_room_terminated tira a pessoa da espera (log de 19/12)":
    var admin, eu: bool
    check lerSalaEspera("1,0;601@lid,,waiting_room_terminated,Visitante", admin, eu).len == 0
    check lerSalaEspera("1,0;601@lid,,waiting_room_joined,Visitante", admin, eu).len == 1

suite "silenciar e remover da chamada":
  test "textos nos três idiomas":
    check rotuloSilenciar("Ana") == "Silenciar Ana"
    check rotuloRemover("Ana") == "Remover Ana"
    check textoModeracaoFalhou("remove", "Ana").startsWith("Não foi possível remover Ana.")
    check textoModeracaoFalhou("mute", "") == "Não foi possível silenciar."
    check textoRemovidoDaChamada("Ana") == "Ana foi removido da chamada."
  test "evento da DLL vira aeModeracao":
    let c = Chamada(ativa: true, id: "CID", grupo: true)
    let ok = traduzirEventoNeonize(EventoNeonizeCh(nome: "moderation_ok", id: "CID", peer: "111@lid", detalhe: "remove"), c, 0.0)
    check ok.len == 1 and ok[0].acao == aeModeracao and ok[0].conectou and ok[0].texto == "remove" and ok[0].peer == "111@lid"
    let falhou = traduzirEventoNeonize(EventoNeonizeCh(nome: "moderation_failed", id: "CID", peer: "111@lid", detalhe: "mute"), c, 0.0)
    check falhou.len == 1 and not falhou[0].conectou and falhou[0].texto == "mute"
