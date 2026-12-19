## Chamada em grupo: lista "Participantes da chamada" (chamadas.nim), a partir do evento "group" da DLL.
import std/[unittest, strutils, sequtils]
import chamadas

proc ninguem(id, pn: string): bool = false

suite "lista de participantes":
  test "convite local vira a pessoa da lista do servidor (lid + telefone)":
    var v = @[ParticipanteChamada(id: "5511@s.whatsapp.net", estado: epLigando, local: true)]
    let m = aplicarListaParticipantes(v, "99@lid,5511@s.whatsapp.net,ringing", ninguem)
    check m.len == 0
    check v.len == 1 and v[0].id == "99@lid" and not v[0].local and v[0].estado == epLigando
    let m2 = aplicarListaParticipantes(v, "99@lid,5511@s.whatsapp.net,connected", ninguem)
    check m2.len == 1 and m2[0].tipo == mpAtendeu
    check v[0].estado == epConectado

  test "recusou, não atendeu e saiu":
    var v = @[ParticipanteChamada(id: "1@lid", estado: epLigando),
              ParticipanteChamada(id: "2@lid", estado: epLigando),
              ParticipanteChamada(id: "3@lid", estado: epConectado)]
    let m = aplicarListaParticipantes(v, "1@lid,,rejected;2@lid,,timeout;3@lid,,left", ninguem)
    check m.len == 3
    check m[0].tipo == mpRecusou and m[1].tipo == mpNaoAtendeu and m[2].tipo == mpSaiu
    check v.len == 0

  test "quem some da lista saiu; convite local fica até aparecer":
    var v = @[ParticipanteChamada(id: "1@lid", estado: epConectado),
              ParticipanteChamada(id: "5522@s.whatsapp.net", estado: epLigando, local: true)]
    let m = aplicarListaParticipantes(v, "", ninguem)
    check m.len == 1 and m[0].tipo == mpSaiu and m[0].p.id == "1@lid"
    check v.len == 1 and v[0].local

  test "o próprio usuário não entra":
    var v: seq[ParticipanteChamada]
    let eu = proc(id, pn: string): bool = id == "eu@lid"
    discard aplicarListaParticipantes(v, "eu@lid,,connected;1@lid,,connected", eu)
    check v.len == 1 and v[0].id == "1@lid"

  test "convite pelo número da agenda (@c.us) casa com a lista do servidor, sem duplicar":
    var v = @[ParticipanteChamada(id: "5585@c.us", estado: epLigando, local: true)]
    let m = aplicarListaParticipantes(v, "798@lid,5585@s.whatsapp.net,connected", ninguem)
    check v.len == 1 and v[0].id == "798@lid" and not v[0].local and v[0].estado == epConectado
    check m.len == 1 and m[0].tipo == mpAtendeu

  test "aparelho na lista (:n) casa com o convite":
    var v = @[ParticipanteChamada(id: "5585@s.whatsapp.net", estado: epLigando, local: true)]
    discard aplicarListaParticipantes(v, "798:19@lid,5585:19@s.whatsapp.net,connected", ninguem)
    check v.len == 1 and v[0].estado == epConectado

  test "conexão caiu: reconectando, depois volta":
    var v = @[ParticipanteChamada(id: "1@lid", estado: epConectado)]
    let m = aplicarListaParticipantes(v, "1@lid,,ringing", ninguem)
    check m.len == 1 and m[0].tipo == mpReconectando and v[0].estado == epReconectando
    check rotuloParticipante("João", v[0]) == "João — Reconectando..."
    let m2 = aplicarListaParticipantes(v, "1@lid,,connected", ninguem)
    check m2.len == 1 and m2[0].tipo == mpVoltou and v[0].estado == epConectado
    let m3 = aplicarListaParticipantes(v, "1@lid,,ringing", ninguem)
    discard m3
    let m4 = aplicarListaParticipantes(v, "", ninguem)
    check m4.len == 1 and m4[0].tipo == mpSaiu

  test "chaveJid":
    check chaveJid("5585@c.us") == "5585@s.whatsapp.net"
    check chaveJid("798:19@LID") == "798@lid"
    check chaveJid("") == ""

  test "invited = parou de tocar sem atender":
    var v = @[ParticipanteChamada(id: "1@lid", estado: epConectado),
              ParticipanteChamada(id: "2@lid", estado: epLigando)]
    let m = aplicarListaParticipantes(v, "1@lid,,connected;2@lid,,invited", ninguem)
    check m.len == 1 and m[0].tipo == mpNaoAtendeu
    check v.len == 1 and v[0].id == "1@lid"

  test "quem sai volta a invited no servidor: saiu, e entra de novo ao voltar":
    var v = @[ParticipanteChamada(id: "1@lid", estado: epConectado), ParticipanteChamada(id: "2@lid", estado: epConectado)]
    let saida = aplicarListaParticipantes(v, "1@lid,,connected;2@lid,,invited", ninguem)
    check saida.len == 1 and saida[0].tipo == mpSaiu
    let volta = aplicarListaParticipantes(v, "1@lid,,connected;2@lid,,connected", ninguem)
    check volta.len == 1 and volta[0].tipo == mpEntrou and volta[0].p.id == "2@lid"

  test "só anuncia quem entrou depois de você":
    let (ana, bia) = (ParticipanteChamada(id: "1@lid", estado: epConectado), ParticipanteChamada(id: "2@lid", estado: epConectado))
    var pr: PresencaChamada
    check not entrouAgora(pr, ana)             # primeira lista: já estava
    atualizarPresenca(pr, [ana])
    check not entrouAgora(pr, ana) and entrouAgora(pr, bia)
    atualizarPresenca(pr, [ana, bia])
    atualizarPresenca(pr, [ana])               # Bia saiu
    check entrouAgora(pr, bia)

  test "1:1 que vira grupo: a outra pessoa não é anunciada, a nova é":
    var pr: PresencaChamada
    comecarPresenca(pr, "55@s.whatsapp.net")
    check not entrouAgora(pr, ParticipanteChamada(id: "1@lid", pn: "55@s.whatsapp.net"))
    check entrouAgora(pr, ParticipanteChamada(id: "2@lid", pn: "66@s.whatsapp.net"))

  test "chamada real: quem sai, volta e entra junto com você é anunciado uma vez":
    var v: seq[ParticipanteChamada]
    var pr: PresencaChamada
    proc lista(bia: string, fase = faseEmLigacao): seq[string] =
      for m in aplicarListaParticipantes(v, "1@lid,55@s.whatsapp.net,connected;2@lid,66@s.whatsapp.net," & bia, ninguem):
        if deveAnunciar(pr, m, fase): result.add textoMudancaParticipante((if m.p.id == "1@lid": "Ana" else: "Bia"), m.tipo)
      atualizarPresenca(pr, v)
      result.keepItIf(it.len > 0)
    comecarPresenca(pr, "55@s.whatsapp.net")          # 1:1 com Ana, que convida Bia
    check lista("outgoing").len == 0
    check lista("receipt").len == 0
    check lista("connected") == @["Bia entrou na ligação."]
    check lista("connected").len == 0
    check lista("invited") == @["Bia saiu da ligação."]
    check lista("connected") == @["Bia entrou na ligação."]
    # Você sai e volta: Ana já estava; Bia entra 0,7 s depois, com a sua conexão ainda sendo feita.
    v.setLen(0)
    pr = PresencaChamada()
    check lista("invited", faseConectando).len == 0
    check lista("connected", faseConectando) == @["Bia entrou na ligação."]
    # Convite ainda tocando aqui: ninguém é anunciado.
    v.setLen(0)
    pr = PresencaChamada()
    discard lista("invited", faseRecebendo)
    check lista("connected", faseRecebendo).len == 0

  test "ligação feita: quem entra antes de 'atendeu' espera a fala que interrompe; recusa é dita na hora":
    var c = Chamada(ativa: true, direcao: dirSaida, grupo: true, fase: faseConectando)
    check anuncioEspera(c, mpAtendeu) and anuncioEspera(c, mpEntrou)
    check not anuncioEspera(c, mpRecusou) and not anuncioEspera(c, mpNaoAtendeu)
    c.fase = faseEmLigacao
    for t in TipoMudanca: check not anuncioEspera(c, t)
    c = Chamada(ativa: true, direcao: dirEntrada, fase: faseConectando)
    for t in TipoMudanca: check anuncioEspera(c, t)

  test "microfone: calado logo depois de alguém entrar, sair ou voltar; falado quando a pessoa troca depois":
    var v: seq[ParticipanteChamada]
    let (ana, bia) = ("1@lid,,connected", "2@lid,,connected")
    discard aplicarListaParticipantes(v, ana, ninguem, 100.0)
    let m = aplicarListaParticipantes(v, ana & ";" & bia, ninguem, 200.0)
    check m.len == 1 and m[0].tipo == mpEntrou
    v[1].mudo = true                                        # estado inicial da Bia, num evento separado
    check rotuloParticipante("Bia", v[1]) == "Bia — Silenciado"
    check not deveFalarMudo(v[1], 100.0, 200.0, 200.5)      # Bia acabou de entrar
    check not deveFalarMudo(v[0], 100.0, 200.0, 200.5)      # nem o da Ana, para não cobrir o anúncio
    check deveFalarMudo(v[1], 100.0, 200.0, 210.0)          # Bia já estava e trocou
    check not deveFalarMudo(v[0], 100.0, 300.0, 300.5)      # alguém acabou de sair
    check not deveFalarMudo(v[0], 0.0, 0.0, 300.0)          # você ainda não conectou
    check not deveFalarMudo(v[0], 299.0, 0.0, 300.0)        # você acabou de entrar
    discard aplicarListaParticipantes(v, ana & ";2@lid,,ringing", ninguem, 400.0)
    check not deveFalarMudo(v[1], 100.0, 200.0, 410.0)      # reconectando
    discard aplicarListaParticipantes(v, ana & ";" & bia, ninguem, 420.0)
    check not deveFalarMudo(v[1], 100.0, 200.0, 421.0) and deveFalarMudo(v[1], 100.0, 200.0, 430.0)

  test "quem sai silenciado some da lista e volta como novo":
    var v: seq[ParticipanteChamada]
    var pr: PresencaChamada
    let (ana, bia) = ("1@lid,55@s.whatsapp.net,connected", "2@lid,66@s.whatsapp.net,connected")
    discard aplicarListaParticipantes(v, ana & ";" & bia, ninguem, 100.0)
    atualizarPresenca(pr, v)
    for saida in [ana, ana & ";2@lid,66@s.whatsapp.net,invited", ana & ";2@lid,66@s.whatsapp.net,left"]:
      v[acharParticipante(v, "2@lid")].mudo = true
      let s = aplicarListaParticipantes(v, saida, ninguem, 200.0)
      check s.len == 1 and s[0].tipo == mpSaiu
      check v.len == 1 and acharParticipante(v, "2@lid", "66@s.whatsapp.net") < 0
      atualizarPresenca(pr, v)
      let e = aplicarListaParticipantes(v, ana & ";" & bia, ninguem, 300.0)
      check e.len == 1 and e[0].tipo == mpEntrou and deveAnunciar(pr, e[0], faseEmLigacao)
      check v.len == 2 and not v[1].mudo and v[1].entrouEm == 300.0
      atualizarPresenca(pr, v)

  test "vagas na ligação":
    check vagasNaChamada(31, 0) == 0 and vagasNaChamada(1, 0) == 30 and vagasNaChamada(0, 1) == 30

suite "chamada ativa (aba Ligações)":
  test "joinable entra no topo, atualiza e sai":
    var v: seq[ChamadaAtiva]
    check aplicarEventoChamadaAtiva(v, EventoNeonizeCh(nome: "joinable", id: "A", detalhe: "1@lid,,connected"))
    check aplicarEventoChamadaAtiva(v, EventoNeonizeCh(nome: "joinable", id: "B", detalhe: "2@lid,,connected"))
    check v.len == 2 and v[0].id == "B"
    check not aplicarEventoChamadaAtiva(v, EventoNeonizeCh(nome: "joinable", id: "B", detalhe: "2@lid,,connected"))
    check aplicarEventoChamadaAtiva(v, EventoNeonizeCh(nome: "joinable", id: "B",
                                                       detalhe: "2@lid,,connected;3@lid,,connected"))
    check v.len == 2 and v[0].lista == "2@lid,,connected;3@lid,,connected"
    check aplicarEventoChamadaAtiva(v, EventoNeonizeCh(nome: "joinable_end", id: "A"))
    check v.len == 1 and v[0].id == "B"
    check not aplicarEventoChamadaAtiva(v, EventoNeonizeCh(nome: "joinable_end", id: "A"))
    check not aplicarEventoChamadaAtiva(v, EventoNeonizeCh(nome: "group", id: "B"))

  test "só quem está conectado, sem repetir":
    let p = pessoasDaChamadaAtiva("1@lid,55@s.whatsapp.net,connected;2@lid,,invited;1@lid,,connected;3@lid,,connected")
    check p.len == 2 and p[0].id == "1@lid" and p[1].id == "3@lid"

  test "textos":
    check textoFalhaEntrar("meowcaller: call is no longer active") == "Essa ligação já terminou."
    check textoFalhaEntrar("x") == "Não foi possível entrar na ligação."

suite "textos":
  test "rótulos da lista":
    check rotuloParticipante("João", ParticipanteChamada(estado: epLigando)) == "João — Ligando..."
    check rotuloParticipante("João", ParticipanteChamada(estado: epConectado)) == "João — Microfone ativado"
    check rotuloParticipante("João", ParticipanteChamada(estado: epConectado, mudo: true)) == "João — Silenciado"
  test "anúncios":
    check textoMudancaParticipante("João", mpAtendeu) == "João entrou na ligação."
    check textoMudancaParticipante("João", mpEntrou) == "João entrou na ligação."
    check textoMudancaParticipante("João", mpEntrouLigando) == ""
    check textoMudancaParticipante("João", mpReconectando) == "João está reconectando."
    check textoMudancaParticipante("João", mpVoltou) == "João voltou à ligação."
    check textoMudoParticipante("João", true) == "João silenciado."
    check textoMudoParticipante("João", false) == "João ativou o microfone."
  test "falha ao adicionar":
    check textoFalhaAdicionar("João", "meowcaller: participant is already connected") == "João já está na ligação."
    check textoFalhaAdicionar("João", "meowcaller: call is not connected") ==
      "Não foi possível adicionar João à ligação."
    check textoFalhaAdicionar("João", "") == "Não foi possível adicionar João à ligação."
    check textoFalhaAdicionar("João", "call is full") == "A ligação já está no limite de 32 pessoas."
    check textoFalhaAdicionar("João", "meowcaller: usync returned no LID for 55 (peer unreachable or not on WhatsApp)") ==
      "João não usa o WhatsApp ou não pôde ser alcançado."
  test "título":
    check tituloChamadaGrupo(["Ana"]) == "Ligação em grupo com Ana"
    check tituloChamadaGrupo(["Ana", "Bia"]) == "Ligação em grupo com Ana e Bia"
    check tituloChamadaGrupo(["Ana", "Bia", "Caio"]) == "Ligação em grupo com Ana, Bia e Caio"
  test "seleção de vídeo em grupo e aviso de codec (G3, QL1)":
    check rotuloParticipante("Ana", ParticipanteChamada(estado: epConectado), vendoVideo = true) ==
      "Ana — Microfone ativado, vendo vídeo"
    check rotuloVerVideoDe("Ana") == "Ver vídeo de Ana"
    check textoVerVideoDe("Ana") == "Ver vídeo de Ana."
    let c = Chamada(ativa: true, id: "C1", direcao: dirEntrada, fase: faseEmLigacao, grupo: true)
    let evVid = traduzirEventoNeonize(EventoNeonizeCh(nome: "video_peer", id: "C1", peer: "99@lid", video: true), c, 10.0)
    check evVid.len == 1 and evVid[0].acao == aeVideoParticipante and evVid[0].peer == "99@lid"
    let evCod = traduzirEventoNeonize(EventoNeonizeCh(nome: "codec_warn", id: "C1", detalhe: "opus"), c, 10.0)
    check evCod.len == 1 and evCod[0].acao == aeAvisoCodec and "opus" in evCod[0].texto
