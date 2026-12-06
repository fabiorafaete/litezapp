# LiteZapp — Ligações de voz e vídeo, parte 2: o que roda no laço do WPP (usa Estado e as rotas do servidor).
# Parte do wppapi.nim: é incluído por ele (include) e não compila sozinho. A ordem dos includes importa.

# ==============================================================================
# Ligações de voz e vídeo, parte 2: o que roda no laço do WPP (usa o Estado e as rotas do servidor).
# Rotas: call-offer, call-accept, call-end, call-mute, call-state (patchchamadas.nim) e reject-call (já existia).
# Regras, textos e acompanhamento (Monitor): chamadas.nim.
# ==============================================================================
proc emitirChamada(m: Monitor, acao: AcaoEv, texto: string = "") =
  var ev = eventoBase(m, acao)
  ev.texto = texto
  enviarEventoChamada(ev)

proc acaoChamada(e: var Estado, rota: string, corpo: JsonNode, timeoutMs: int): tuple[r: Resp, a: RespostaAcao] =
  result.r = api(e, HttpPost, rotaBase(e) & "/" & rota, $corpo, timeoutMs)
  if result.r.recebeu and result.r.codigo < 400:
    result.a = lerRespostaAcao(result.r.corpo)

proc textoFalhaPedido(r: Resp, a: RespostaAcao, atender: bool): string =
  if not r.recebeu: return "Sem resposta do servidor do WhatsApp. Tente novamente."
  if r.codigo == 404: return textoNegativa("SEM_VOIP", "")
  if r.codigo >= 400:
    let det = detalheServidor(r)
    return "O servidor recusou o pedido da ligação. Erro " & $r.codigo & "." & (if det.len > 0: " " & det else: "")
  if atender: textoFalhaAtender(a.codigo, a.detalhe) else: textoNegativa(a.codigo, a.detalhe, a.participantes)

proc logarFalhaLigacao(rota: string, r: Resp, a: RespostaAcao) =
  escreverLog("LIGACAO: " & rota & " falhou -> " &
    (if r.recebeu: $r.codigo & " " & r.corpo[0 ..< min(600, r.corpo.len)] else: r.erro) &
    (if a.lida: " [codigo=" & a.codigo & " detalhe=" & a.detalhe & "]" else: ""))

proc negarLigacao(texto: string, direcao: Direcao = dirSaida, video: bool = false) =
  ## Pedido da ligação em curso que não foi cumprido (atender, encerrar, microfone): a ligação continua.
  enviarEventoChamada(EventoChamada(acao: aeNegada, direcao: direcao, video: video, texto: texto))

proc naoIniciouLigacao(texto: string, video: bool) =
  ## O pedido de ligar não foi aceito: a janela (já aberta em "Chamando...") fecha e fala o motivo.
  enviarEventoChamada(EventoChamada(acao: aeNaoIniciou, direcao: dirSaida, video: video, texto: texto))

proc finalizarChamadaForcada(e: var Estado, texto: string) =
  ## Encerra o acompanhamento sem resposta do servidor (sessão caiu, desconectou...).
  if e.chamada.ativo:
    var ev = eventoBase(e.chamada, aeFim)
    ev.texto = texto
    ev.conectou = e.chamada.conectouEm > 0.0
    if ev.conectou: ev.duracaoSeg = int(epochTime() - e.chamada.conectouEm)
    ev.porMim = e.chamada.porMimPedido
    enviarEventoChamada(ev)
  e.chamada = Monitor()
  liberarChamada()

proc cmdLigar(e: var Estado, payload: string) =
  ## payload = chatId SEP_CAMPO video(1/0). A janela já está aberta ("Chamando...") e a vaga da ligação já foi
  ## reservada (reservarLigacaoSaida). Aqui valida e pede ao servidor, que só confirma com a chamada no CallStore.
  let f = campos(payload, 2)
  if f.len < 2:
    liberarChamada()
    return
  let alvo = f[0]
  let video = f[1] == "1"
  if not ehGrupo(alvo) and e.modo in {mConectado, mReconectando}:
    garantirMeusIdsWpp(e)
    if alvo.endsWith("@lid") and not ehMeuContato(e, alvo) and not e.lidFone.hasKey(alvo):
      discard resolverFoneDeLid(e, alvo)
    if ehMeuContato(e, alvo):
      registrarMeuId(e, alvo)
      emitirMeusIdsSeMudou(e)
  let perm = validarInicio(ContextoInicio(alvo: alvo, proprio: ehMeuContato(e, alvo),
                                          conectado: e.modo in {mConectado, mReconectando},
                                          reconectando: e.modo == mReconectando, emChamada: false))
  if not perm.permitido:
    liberarChamada()
    naoIniciouLigacao(perm.motivo, video)
    return
  e.chamada = iniciarMonitorSaida(alvo, video, epochTime())
  let (r, a) = acaoChamada(e, "call-offer", dadosParaServidor(alvo, video, suportaCompartilharAudio()), TEMPO_PEDIDO_HTTP_MS)
  if falhou(r) or not a.ok:
    e.chamada = Monitor()
    liberarChamada()
    logarFalhaLigacao("call-offer", r, a)
    naoIniciouLigacao(textoFalhaPedido(r, a, false), video)
    return
  if a.id.len > 0:
    e.chamada.id = a.id
    revelarIdChamada(a.id)
  e.chamada.proxConsulta = 0.0
  emitirChamada(e.chamada, aeFase)

proc cmdChamadaEntrada(e: var Estado, payload: string) =
  ## O webhook já avisou a janela; aqui começa o acompanhamento no servidor.
  var ev: EventoChamada
  if not decodificar(payload, ev):
    liberarChamada()
    return
  if e.chamada.ativo: return
  e.chamada = iniciarMonitorEntrada(ev, epochTime())
  if e.chamada.peer.endsWith("@lid") and e.lidFone.hasKey(e.chamada.peer):   # só do que já se sabe: nada de rede aqui
    e.chamada.peer = e.lidFone[e.chamada.peer]
    emitirChamada(e.chamada, aeFase)

proc cmdChamadaAtender(e: var Estado) =
  if not e.chamada.ativo or e.chamada.direcao != dirEntrada or e.chamada.fase != faseRecebendo: return
  let (r, a) = acaoChamada(e, "call-accept", dadosAtender(e.chamada.id, e.chamada.video, suportaCompartilharAudio()), 30000)
  if falhou(r) or not a.ok:
    logarFalhaLigacao("call-accept", r, a)
    negarLigacao(textoFalhaPedido(r, a, true), dirEntrada, e.chamada.video)   # a ligação continua tocando
    return
  e.chamada.atendendo = true
  e.chamada.fase = faseConectando
  emitirChamada(e.chamada, aeFase)
  e.chamada.proxConsulta = 0.0

type FimPedido = enum fpOk, fpRecusado, fpSemServidor

proc pedirFimNoServidor(e: var Estado, id: string, recusar: bool): FimPedido =
  ## Recusar, cancelar ou encerrar. `id` vazio é aceito: o servidor encerra a ligação que estiver ativa.
  ## Duas tentativas em call-end; recusar ainda tenta a rota reject-call que já existe.
  var semServidor = true
  for _ in 0 .. 1:
    let (r, a) = acaoChamada(e, "call-end", dadosEncerrar(id, recusar), 8000)
    if not falhou(r) and a.ok: return fpOk
    if r.recebeu: semServidor = false
    logarFalhaLigacao("call-end", r, a)
  if recusar:
    let r2 = api(e, HttpPost, rotaBase(e) & "/reject-call", $(%* {"callId": id}), 8000)
    if not falhou(r2): return fpOk
    if r2.recebeu: semServidor = false
    logarFalhaLigacao("reject-call", r2, RespostaAcao())
  if semServidor: fpSemServidor else: fpRecusado

proc cmdChamadaEncerrar(e: var Estado, recusar: bool) =
  ## Recusar (tocando), cancelar (chamando) ou encerrar (em ligação); vale mesmo sem o id da ligação.
  if not e.chamada.ativo: return
  e.chamada.porMimPedido = true
  let rec = recusar or (e.chamada.direcao == dirEntrada and e.chamada.fase == faseRecebendo)
  case pedirFimNoServidor(e, e.chamada.id, rec)
  of fpOk:
    if e.chamada.id.len == 0: finalizarChamadaForcada(e, "Ligação cancelada.")
    else: e.chamada.proxConsulta = 0.0          # confirma o fim já na próxima volta
  of fpRecusado:
    e.chamada.porMimPedido = false
    negarLigacao("Não foi possível encerrar a ligação. Tente novamente.", e.chamada.direcao, e.chamada.video)
  of fpSemServidor:
    finalizarChamadaForcada(e, "Ligação encerrada. O servidor não respondeu.")

proc cmdChamadaMudo(e: var Estado, mudo: bool) =
  ## Vale chamando, tocando, conectando e em ligação; antes de conectar o servidor guarda o pedido e aplica ao conectar.
  if not e.chamada.ativo or e.chamada.fase in {faseRecebendo, faseNenhuma}: return
  let (r, a) = acaoChamada(e, "call-mute", dadosMudo(e.chamada.id, mudo), 10000)
  if falhou(r) or not a.ok:
    logarFalhaLigacao("call-mute", r, a)
    negarLigacao("Não foi possível alterar o microfone.", e.chamada.direcao, e.chamada.video)
    return
  e.chamada.mudo = mudo
  emitirChamada(e.chamada, aeMudo)

proc cmdChamadaRecusarOutra(e: var Estado, id: string) =
  ## Chegou uma 2ª ligação durante outra: recusa sozinha pela rota que já existe.
  if id.len == 0: return
  let r = api(e, HttpPost, rotaBase(e) & "/reject-call", $(%* {"callId": id}), 15000)
  if falhou(r): logarFalhaLigacao("reject-call (2ª ligação)", r, RespostaAcao())

proc sondarLigacaoRecebida(e: var Estado) =
  ## Rede de segurança do webhook "incomingcall": sem ligação em curso, consulta o servidor de tempos em tempos
  ## (isso também rearma os ouvintes de ligação se a página do WhatsApp recarregou).
  let agora = epochTime()
  if agora < e.proxSondaLigacao: return
  e.proxSondaLigacao = agora + INTERVALO_SONDA_ENTRADA_SEG
  let r = api(e, HttpPost, rotaBase(e) & "/call-state", "{}", 4000)
  if falhou(r): return
  var ev: EventoChamada
  if not eventoDoSnapshot(lerSnapshot(r.corpo), ev): return
  if reservarChamada(ev.id) != rvOk: return
  enviarEventoChamada(ev)
  cmdChamadaEntrada(e, codificar(ev))

proc tickChamada(e: var Estado) =
  ## Consulta o servidor a cada INTERVALO_CONSULTA_SEG enquanto há ligação. Sem ligação, só a sonda leve de recebidas.
  if not e.chamada.ativo:
    if e.modo == mConectado: sondarLigacaoRecebida(e)
    return
  if e.modo notin {mConectado, mReconectando}:
    finalizarChamadaForcada(e, "A ligação foi encerrada porque a sessão do WhatsApp foi desconectada.")
    return
  let agora = epochTime()
  if agora < e.chamada.proxConsulta: return
  let r = api(e, HttpPost, rotaBase(e) & "/call-state", "{}", 5000)
  var snap: Snapshot
  if not falhou(r): snap = lerSnapshot(r.corpo)
  for ev in avancar(e.chamada, snap, epochTime()):
    enviarEventoChamada(ev)
  if not e.chamada.ativo:
    liberarChamada()
    return
  if e.chamada.id.len > 0: revelarIdChamada(e.chamada.id)
