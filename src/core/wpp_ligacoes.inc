# LiteZapp — Ligações de voz e vídeo, parte 2: os pedidos, executados na thread do WhatsApp pela DLL do Neonize.
# Parte do wppapi.nim: é incluído por ele (include) e não compila sozinho. A ordem dos includes importa.

# ==============================================================================
# CallStart / CallAnswer / CallHangup / CallSetMute (meowcaller + malgo, dentro da DLL). O estado da ligação é o
# da janela (janelachamada.nim), alimentado pelos eventos da DLL; aqui só se executa o que ela pede e se vigia a
# conexão. Regras e textos: chamadas.nim.
# ==============================================================================
var desconectadoDesde {.threadvar.}: float   ## início da queda de conexão com uma ligação em curso (0 = conectado)

proc emitirCh(acao: AcaoEv, id: string, direcao: Direcao, fase = faseNenhuma, mudo = false, texto = "",
              peer = "", video = false) =
  enviarEventoChamada(EventoChamada(acao: acao, id: id, direcao: direcao, fase: fase, mudo: mudo, texto: texto,
                                    peer: peer, video: video))

proc negarLigacao(texto: string, direcao: Direcao = dirSaida, video: bool = false) =
  ## Pedido da ligação em curso que não foi cumprido (atender, microfone): a ligação continua.
  emitirCh(aeNegada, "", direcao, texto = texto, video = video)

proc naoIniciouLigacao(texto: string, video: bool) =
  ## O pedido de ligar não foi aceito: a janela (já aberta em "Chamando...") fecha e fala o motivo.
  emitirCh(aeNaoIniciou, "", dirSaida, texto = texto, video = video)

proc logarFalhaLigacao(acao, erro: string) =
  escreverLog("LIGACAO: " & acao & " falhou -> " & erro)

proc finalizarChamadaForcada(e: var Estado, texto: string) =
  ## Fim sem aviso da DLL (sessão caiu ou saiu da conta): desliga, solta microfone e alto-falante e avisa a janela.
  if not chamadaOcupada(): return
  let id = idChamadaReservada()
  if id.len > 0: discard neonizeCallHangup(id)
  emitirCh(aeFim, id, dirSaida, texto = texto)
  liberarChamada()

proc alvoParaDll(alvo: string): string =
  ## A DLL aceita @s.whatsapp.net, @lid e @g.us.
  let n = normalizarJid(alvo)
  if n.endsWith("@c.us"): n[0 ..< n.len - 5] & "@s.whatsapp.net" else: n

proc cmdLigar(e: var Estado, payload: string) =
  ## payload = chatId SEP_CAMPO video(1/0) SEP_CAMPO geração. A janela já está aberta ("Chamando...", tom de
  ## chamada tocando) e a vaga da ligação já foi reservada (reservarLigacaoSaida) com essa geração.
  let f = campos(payload, 3)
  if f.len < 3: return
  let alvo = f[0]
  let video = f[1] == "1"
  let geracao = try: parseInt(f[2]) except ValueError: -1
  template aindaEhEsta(): bool = chamadaOcupada() and geracaoChamada() == geracao
  if not aindaEhEsta(): return            # a janela já desistiu antes de o pedido sair
  if not ehGrupo(alvo) and e.modo in {mConectado, mReconectando}:
    garantirMeusIdsWpp(e)
    if ehMeuContato(e, alvo):
      registrarMeuId(e, alvo)
      emitirMeusIdsSeMudou(e)
  let perm = validarInicio(ContextoInicio(alvo: alvo, proprio: ehMeuContato(e, alvo),
                                          conectado: e.modo in {mConectado, mReconectando},
                                          reconectando: e.modo == mReconectando, emChamada: false))
  if not perm.permitido:
    if aindaEhEsta():
      liberarChamada()
      naoIniciouLigacao(perm.motivo, video)
    return
  var destino = alvo
  if alvo.endsWith("@lid"):
    let fone = resolverFoneDeLid(e, alvo)
    if fone.len > 0: destino = fone
  let (id, erro) = neonizeCallStart(alvoParaDll(destino), video)
  if erro.len > 0:
    logarFalhaLigacao("CallStart", erro)
    if aindaEhEsta():
      liberarChamada()
      naoIniciouLigacao(textoFalhaLigar(erro), video)
    return
  if not aindaEhEsta():
    discard neonizeCallHangup(id)          # a janela desistiu enquanto a oferta saía (a vaga pode já ser de outra)
    return
  revelarIdChamada(id)
  emitirCh(aeFase, id, dirSaida, faseChamando, peer = (if ehGrupo(alvo): "" else: alvo), video = video)

proc cmdChamadaAtender(e: var Estado, id: string) =
  let erro = neonizeCallAnswer(id)
  if erro.len > 0:
    logarFalhaLigacao("CallAnswer", erro)
    negarLigacao(textoFalhaAtender(erro), dirEntrada)   # a ligação continua tocando
    return
  emitirCh(aeFase, id, dirEntrada, faseConectando)

proc cmdChamadaEncerrar(e: var Estado, payload: string) =
  ## payload = id SEP_CAMPO geração. Recusar (tocando), cancelar (chamando) ou encerrar (em ligação). Sem o id
  ## (oferta ainda saindo) usa o da reserva, mas só se ela ainda for desta ligação: um pedido atrasado nunca
  ## desliga nem libera a ligação seguinte. A DLL fecha o áudio mesmo quando o aviso de fim falha.
  let f = campos(payload, 2)
  let geracao = if f.len >= 2: (try: parseInt(f[1]) except ValueError: -1) else: -1
  let atual = chamadaOcupada() and geracaoChamada() == geracao
  var id = if f.len >= 1: f[0] else: ""
  if id.len == 0 and atual: id = idChamadaReservada()
  if id.len > 0:
    let erro = neonizeCallHangup(id)
    if erro.len > 0: logarFalhaLigacao("CallHangup", erro)
  if atual:
    emitirCh(aeFim, id, dirSaida)           # a janela já sabe que foi o usuário: o texto sai de lá
    liberarChamada()

proc cmdChamadaMudo(e: var Estado, payload: string) =
  ## payload = id SEP_CAMPO mudo(1/0).
  let f = campos(payload, 2)
  if f.len < 2 or f[0].len == 0: return
  let mudo = f[1] == "1"
  let erro = neonizeCallSetMute(f[0], mudo)
  if erro.len > 0:
    logarFalhaLigacao("CallSetMute", erro)
    negarLigacao("Não foi possível alterar o microfone.")
    return
  emitirCh(aeMudo, f[0], dirSaida, mudo = mudo)

proc cmdChamadaCamera(e: var Estado, payload: string) =
  ## payload = id SEP_CAMPO acao(1/0/a) SEP_CAMPO jaEhVideo(1/0). Ligar numa ligação de voz pede a passagem a
  ## vídeo; numa de vídeo, só reativa a câmera. Desligar mantém o vídeo do outro lado chegando. A janela já
  ## mudou na hora: só a confirmação de ligar (camera=1) ou a falha (camera=0) voltam como aeCamera.
  let f = campos(payload, 3)
  if f.len < 3 or f[0].len == 0: return
  let id = f[0]
  let jaVideo = f[2] == "1"
  case f[1]
  of "a":
    let erro = neonizeCallVideo(id, ovAceitar)
    if erro.len > 0: logarFalhaLigacao("CallAcceptVideo", erro)
  of "1":
    var erro = neonizeCallVideo(id, if jaVideo: ovLigar else: ovIniciar)
    if erro.len > 0 and jaVideo: erro = neonizeCallVideo(id, ovIniciar)
    if erro.len > 0:
      logarFalhaLigacao("Câmera (ligar)", erro)
      negarLigacao(TEXTO_CAMERA_FALHOU)
      emitirCh(aeCamera, id, dirSaida)
      return
    enviarEventoChamada(EventoChamada(acao: aeCamera, id: id, camera: true))
  else:
    var erro = neonizeCallVideo(id, ovDesligar)
    if erro.len > 0: erro = neonizeCallVideo(id, ovParar)
    if erro.len > 0: logarFalhaLigacao("Câmera (desligar)", erro)

proc cmdChamadaRecusarOutra(e: var Estado, id: string) =
  ## Chegou uma 2ª ligação durante outra: recusa sozinha (não há ligação em espera).
  if id.len == 0: return
  let erro = neonizeCallHangup(id)
  if erro.len > 0: logarFalhaLigacao("CallHangup (2ª ligação)", erro)

proc tickChamada(e: var Estado) =
  ## Queda de conexão com ligação em curso: tolera TOLERANCIA_RECONEXAO_SEG (a DLL reconecta a mídia sozinha);
  ## passou disso, ou saiu da conta, encerra de forma limpa (a janela para os toques e toca o de fim).
  if not chamadaOcupada() or e.modo == mConectado:
    desconectadoDesde = 0.0
    return
  let agora = epochTime()
  if e.modo == mReconectando and (desconectadoDesde == 0.0 or agora - desconectadoDesde < TOLERANCIA_RECONEXAO_SEG):
    if desconectadoDesde == 0.0: desconectadoDesde = agora
    return
  desconectadoDesde = 0.0
  finalizarChamadaForcada(e, "A ligação caiu: sem conexão com o WhatsApp.")
