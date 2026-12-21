# LiteZapp — Ligações de voz e vídeo, parte 2: os pedidos, executados na thread do WhatsApp pela DLL do Neonize.
# Parte do wppapi.nim: é incluído por ele (include) e não compila sozinho. A ordem dos includes importa.

# ==============================================================================
# CallStart / CallAnswer / CallHangup / CallSetMute (meowcaller + malgo, dentro da DLL). O estado da ligação é o
# da janela (call_screen_window.nim), alimentado pelos eventos da DLL; aqui só se executa o que ela pede e se vigia a
# conexão. Regras e textos: calls.nim.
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
  if ',' in alvo:                        # ligação em grupo feita só com contatos
    var todos: seq[string]
    for a in alvo.split(','): todos.add alvoParaDll(a)
    return todos.join(",")
  wireJid(alvo)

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
  let grupo = classificarAlvo(alvo) == alvoGrupo
  if not grupo and e.modo in {mConectado, mReconectando}:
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
  emitirCh(aeFase, id, dirSaida, faseChamando, peer = (if grupo: "" else: alvo), video = video)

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
    negarLigacao(t("Não foi possível alterar o microfone.", "Couldn't change the microphone.", "No se pudo cambiar el micrófono."))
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
      negarLigacao(if "not a video call" in erro: TEXTO_CAMERA_GRUPO_VOZ else: TEXTO_CAMERA_FALHOU)
      emitirCh(aeCamera, id, dirSaida)
      return
    enviarEventoChamada(EventoChamada(acao: aeCamera, id: id, camera: true))
  else:
    var erro = neonizeCallVideo(id, ovDesligar)
    if erro.len > 0: erro = neonizeCallVideo(id, ovParar)
    if erro.len > 0: logarFalhaLigacao("Câmera (desligar)", erro)

proc cmdChamadaAdicionar(e: var Estado, payload: string) =
  ## payload = id SEP_CAMPO alvo. A janela já mostra "Ligando..."; só a falha volta (aeAdicaoFalhou).
  let f = campos(payload, 2)
  if f.len < 2 or f[0].len == 0 or f[1].len == 0: return
  let erro = neonizeCallAddParticipant(f[0], f[1])
  if erro.len > 0:
    logarFalhaLigacao("CallAddParticipant", erro)
    enviarEventoChamada(EventoChamada(acao: aeAdicaoFalhou, id: f[0], peer: f[1], texto: erro))

proc cmdChamadaEntrar(e: var Estado, payload: string) =
  ## payload = id SEP_CAMPO geração. A janela já está aberta em "Conectando..." com a vaga reservada; a DLL manda
  ## preaccept + accept com o mesmo id e a mídia começa quando o servidor devolve o relay.
  let f = campos(payload, 2)
  if f.len < 2 or f[0].len == 0: return
  let id = f[0]
  let geracao = try: parseInt(f[1]) except ValueError: -1
  template aindaEhEsta(): bool = chamadaOcupada() and geracaoChamada() == geracao
  if not aindaEhEsta(): return
  if e.modo notin {mConectado, mReconectando}:
    liberarChamada()
    naoIniciouLigacao(t("Sem conexão com o WhatsApp.", "No connection to WhatsApp.", "Sin conexión con WhatsApp."), false)
    return
  let erro = neonizeCallJoin(id)
  if erro.len > 0:
    logarFalhaLigacao("CallJoin", erro)
    if aindaEhEsta():
      liberarChamada()
      naoIniciouLigacao(textoFalhaEntrar(erro), false)
    return
  if not aindaEhEsta():
    discard neonizeCallHangup(id)          # a janela desistiu enquanto o pedido saía
    return
  revelarIdChamada(id)
  emitirCh(aeFase, id, dirSaida, faseConectando)   # confirma o pedido (a janela já está em "Conectando")

proc resultadoNoWhatsApp(r: RegistroLigacao): string =
  ## O resultado como o celular grava no registro de ligações (o inverso de call_log.registroDoCelular).
  case r.resultado
  of rlAtendida: "CONNECTED"
  of rlOutroAparelho: "ACCEPTEDELSEWHERE"
  of rlRecusada: "REJECTED"
  of rlCancelada: "CANCELLED"
  of rlNaoAtendida, rlPerdida: "MISSED"
  of rlFalhou: "FAILED"
  of rlSemFim: ""

proc shareCallMadeHere(e: Estado, r: RegistroLigacao) =
  ## A ligação de duas pessoas que terminou na janela do LiteZapp vai para o registro de ligações do WhatsApp, como
  ## faz o aplicativo oficial: aparece no celular e nos outros aparelhos. Só acrescenta; se o celular já gravou a
  ## mesma ligação, a DLL não faz nada.
  let resultado = resultadoNoWhatsApp(r)
  if not r.daqui or r.grupo or r.peer.len == 0 or r.link.len > 0 or r.t <= 0 or resultado.len == 0: return
  if e.modo notin {mConectado, mReconectando}: return
  let erro = neonizeCallLogRegister(r.id, r.peer, r.t, int64(r.duracaoSeg), not r.feita, r.video, resultado)
  if erro.len > 0: logarFalhaLigacao("CallLogRegister", erro)

proc cmdLigacoesGravar(e: var Estado, payload: string) =
  var regs: seq[RegistroLigacao]
  for item in payload.split(SEP_REG):
    var r: RegistroLigacao
    if decodificar(item, r): regs.add r
  if regs.len == 0: return
  try:
    gravarLigacoesBanco(regs)
    enviarEvento(EV_LIGACOES)
  except Exception as ex: escreverLog("LIGACAO: registro não gravado -> " & ex.msg)
  for r in regs: shareCallMadeHere(e, r)

# ==============================================================================
# Chamada por link (aba Ligações: "Criar link de chamada"): criar, entrar como host, sala de espera e mão.
# ==============================================================================
proc cmdLinkChamadaCriar(e: var Estado, payload: string) =
  ## payload = video(1/0) SEP_CAMPO aprovação(1/0). O link criado vai direto para o registro (topo da aba
  ## Ligações) e volta à tela em EV_LINK_CHAMADA.
  let f = campos(payload, 2)
  let video = f.len >= 1 and f[0] == "1"
  let aprovacao = f.len >= 2 and f[1] == "1"
  var url, erro: string
  if e.modo notin {mConectado, mReconectando}:
    erro = t("O WhatsApp não está conectado.", "WhatsApp isn't connected.", "WhatsApp no está conectado.")
  else:
    (url, erro) = neonizeCallLinkCreate(video)
    if erro.len > 0:
      logarFalhaLigacao("CallLinkCreate", erro)
      erro = textoFalhaCriarLink(erro)
  if url.len > 0:
    let r = registroDoLink(url, video, aprovacao, int64(epochTime()))
    if r.id.len > 0:
      try:
        gravarLigacoesBanco([r])
        enviarEvento(EV_LIGACOES)
      except Exception as ex: escreverLog("LIGACAO: link não gravado no registro -> " & ex.msg)
  enviarEvento(EV_LINK_CHAMADA, url & SEP_CAMPO & erro.replace(SEP_CAMPO, ' '))

proc cmdLinkChamadaEntrar(e: var Estado, payload: string) =
  ## payload = link SEP_CAMPO video SEP_CAMPO aprovação SEP_CAMPO geração. A janela já está aberta em
  ## "Entrando na chamada do link" com a vaga reservada; o id da chamada vem da DLL.
  let f = campos(payload, 4)
  if f.len < 4 or f[0].len == 0: return
  let video = f[1] == "1"
  let geracao = try: parseInt(f[3]) except ValueError: -1
  template aindaEhEsta(): bool = chamadaOcupada() and geracaoChamada() == geracao
  if not aindaEhEsta(): return
  if e.modo notin {mConectado, mReconectando}:
    liberarChamada()
    naoIniciouLigacao(t("Sem conexão com o WhatsApp.", "No connection to WhatsApp.", "Sin conexión con WhatsApp."), video)
    return
  let aprovacao = try: parseInt(f[2]) except ValueError: -1   # 1 exige, 0 não exige, -1 não mexe (convidado)
  let (id, erro, naEspera) = neonizeCallLinkJoin(f[0], video, aprovacao)
  if erro.len > 0:
    logarFalhaLigacao("CallLinkJoin", erro)
    if aindaEhEsta():
      liberarChamada()
      naoIniciouLigacao((if ehErroMicrofone(erro): textoFalhaAtender(erro) else: textoFalhaLinkWhatsApp(lwChamada, erro)), video)
    return
  if not aindaEhEsta():
    discard neonizeCallHangup(id)          # a janela desistiu enquanto o pedido saía
    return
  revelarIdChamada(id)
  # Como no WhatsApp: entrou no link, está na chamada, mesmo sozinho esperando os outros (o áudio só liga quando
  # alguém entra). Esperar a mídia ligar fazia a janela desistir em 60 s com o criador sozinho. Na sala de espera
  # do link de outra pessoa, fica "conectando" até o criador aprovar.
  emitirCh(aeFase, id, dirSaida, (if naEspera: faseConectando else: faseEmLigacao), video = video)

proc cmdChamadaAprovar(e: var Estado, payload: string) =
  ## payload = id SEP_CAMPO jid SEP_CAMPO aprovar(1/0). A janela já tirou a pessoa da lista de espera; só a
  ## falha volta (aeNegada), e a próxima lista do servidor a devolve se ela continuar esperando.
  let f = campos(payload, 3)
  if f.len < 3 or f[0].len == 0 or f[1].len == 0: return
  let aprovar = f[2] == "1"
  let erro = neonizeCallWaitingAdmit(f[0], f[1], aprovar)
  if erro.len > 0:
    logarFalhaLigacao(if aprovar: "CallWaitingAdmit (aprovar)" else: "CallWaitingAdmit (recusar)", erro)
    negarLigacao(if aprovar: t("Não foi possível aprovar a entrada.", "Couldn't approve the request to join.", "No se pudo aprobar la entrada.")
                 else: t("Não foi possível recusar a entrada.", "Couldn't decline the request to join.", "No se pudo rechazar la entrada."))

proc cmdChamadaModerar(payload: string) =
  ## payload = id SEP_CAMPO jid SEP_CAMPO "mute"/"remove". O resultado do servidor volta pela DLL
  ## ("moderation_ok"/"moderation_failed"); aqui só a falha de nem conseguir enviar.
  let f = campos(payload, 3)
  if f.len < 3 or f[0].len == 0 or f[1].len == 0 or f[2] notin ["mute", "remove"]: return
  let erro = neonizeCallModerar(f[0], f[1], f[2])
  if erro.len > 0:
    logarFalhaLigacao("CallModerate (" & f[2] & ")", erro)
    negarLigacao(textoModeracaoFalhou(f[2], ""))

proc cmdChamadaMao(e: var Estado, payload: string) =
  ## payload = id SEP_CAMPO levantar(1/0). A confirmação volta pela DLL (evento "hand" com você no peer).
  let f = campos(payload, 2)
  if f.len < 2 or f[0].len == 0: return
  let erro = neonizeCallSetHandRaised(f[0], f[1] == "1")
  if erro.len > 0:
    logarFalhaLigacao("CallSetHandRaised", erro)
    negarLigacao(t("Não foi possível mudar a sua mão.", "Couldn't change your hand.", "No se pudo cambiar tu mano."))

proc cmdLigacaoRemover(e: var Estado, payload: string) =
  ## Ids separated by commas, or TODAS_LIGACOES (Ctrl+Shift+Delete). Only on this computer: WhatsApp has no way for a
  ## linked device to delete calls from the phone's history, and the sync brings back what is there, as before.
  let ids = chatIdsOf(payload)
  if ids.len == 0: return
  try:
    if ids == @[TODAS_LIGACOES]: limparLigacoesBanco()
    else:
      for id in ids: removerLigacaoBanco(id)
  except Exception as ex:
    escreverLog("LIGACAO: registro não removido -> " & ex.msg)
    return
  enviarEvento(EV_LIGACOES)
  enviarEvento(EV_ACAO_OK, textoRemovida(ids))

proc cmdPerfilLigacao(payload: string) =
  let f = payload.split(SEP_CAMPO)
  if f.len < 2: return
  try: guardarPerfilLigacao(f[0], f[1])
  except Exception as ex: escreverLog("LIGACAO: nome não guardado -> " & ex.msg)

proc cmdChamadaRecusarOutra(e: var Estado, id: string) =
  ## Chegou uma 2ª ligação durante outra: recusa sozinha (não há ligação em espera).
  if id.len == 0: return
  let erro = neonizeCallHangup(id)
  if erro.len > 0: logarFalhaLigacao("CallHangup (2ª ligação)", erro)

proc tickChamada(e: var Estado) =
  ## Queda de conexão com ligação em curso: enquanto a mídia UDP segue ativa (midiaReconectando == false), tolera
  ## TOLERANCIA_SINALIZACAO_COM_MIDIA_SEG (120 s) para o WebSocket reconectar; quando a própria mídia UDP também caiu,
  ## usa TOLERANCIA_RECONEXAO_SEG (20 s). Passou disso, ou saiu da conta, encerra de forma limpa.
  if not chamadaOcupada() or e.modo == mConectado:
    desconectadoDesde = 0.0
    return
  let agora = epochTime()
  let tolerancia = if midiaReconectando.load(): TOLERANCIA_RECONEXAO_SEG else: TOLERANCIA_SINALIZACAO_COM_MIDIA_SEG
  if e.modo == mReconectando and (desconectadoDesde == 0.0 or agora - desconectadoDesde < tolerancia):
    if desconectadoDesde == 0.0: desconectadoDesde = agora
    return
  desconectadoDesde = 0.0
  finalizarChamadaForcada(e, t("A ligação caiu: sem conexão com o WhatsApp.", "The call dropped: no connection to WhatsApp.", "La llamada se cortó: sin conexión con WhatsApp."))
