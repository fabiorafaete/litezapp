## Events of the call that come from the DLL and from the WhatsApp thread, and the timer that makes sure
## nothing rings forever when an event is lost.

import winim/lean
import std/[atomics, strutils, times]
import accessibility, call_actions, call_camera, call_participants, call_records, call_screen, call_session,
  call_shortcuts, hotkeys, shortcut_rules, call_state, call_waiting_room, calls, i18n, app_log, pc_sound, sounds, call_video, wppapi
from mentions import pareceTelefone

const
  REQUEST_TIMEOUT_SEC = 30.0   ## se a oferta não sair (a DLL desiste em 20 s), a janela fecha

proc updateNames(ev: EventoChamada) =
  if ev.grupo:
    call.nome = if call.direcao == dirSaida and requestName.len > 0: requestName
                else: nameOf(if ev.grupoId.len > 0: ev.grupoId else: call.grupoId)
    call.quem = if ev.peer.len > 0: nameOf(ev.peer) else: ""
  else:
    call.nome = if call.direcao == dirSaida and requestName.len > 0: requestName else: nameOf(ev.peer)
    call.quem = ""

proc atualizarNomeChamada*() =
  ## Reavalia o nome da chamada ativa se novos contatos/conversas chegarem após a abertura.
  if not call.ativa: return
  let alvo = if call.grupo and call.grupoId.len > 0: call.grupoId else: call.peer
  if alvo.len == 0: return
  let n = nameOf(alvo)
  if n.len > 0 and n != unknownContact() and not pareceTelefone(n) and
     (call.nome.len == 0 or pareceTelefone(call.nome) or call.nome == unknownContact()):
    call.nome = n
    if call.direcao == dirSaida and not call.grupo: requestName = n
    updateScreen()

proc onNewCall(ev: EventoChamada) =
  call = Chamada(ativa: true, id: ev.id, direcao: ev.direcao, video: ev.video, grupo: ev.grupo, peer: ev.peer,
                 grupoId: ev.grupoId, fase: ev.fase, mudo: false, inicio: epochTime())
  updateNames(ev)
  answering = false
  ending = false
  requesting = false
  startTimer()
  syncShortcuts()
  updateScreen()
  let comFoco = userIsInLiteZapp()
  showCallWindow(comFoco)
  if ev.direcao == dirEntrada:
    startRinging()
    let rotA = hotkeySpeech(saAnswerCall)
    let rotR = hotkeySpeech(saEndCall)
    let dicaA = if rotA.len > 0: rotA else: t("use o botão Atender", "use the Answer button", "usa el botón Contestar")
    let dicaR = if rotR.len > 0: rotR else: t("use o botão Recusar", "use the Decline button", "usa el botón Rechazar")
    # Com foco, o leitor de tela lê a janela primeiro; o aviso (com os atalhos) vem depois, sem cortá-la.
    falar(textoAvisoEntrada(nomeExibido(call), ev.video, ev.grupo, dicaA, dicaR), not comFoco)
  elif not comFoco:   # com foco, o leitor de tela já lê o título da janela
    falar(tituloLigacao(nomeExibido(call), dirSaida, ev.video, ev.grupo) & ".")

proc onPhase(ev: EventoChamada) =
  let antes = call.fase
  if call.direcao == dirSaida: requesting = false        # o servidor confirmou que a chamada existe
  if ev.id.len > 0 and ev.id != call.id:
    call.id = ev.id
    revelarIdChamada(ev.id)
    if wantsCamera:                       # a câmera pedida antes de a ligação ter id
      wantsCamera = false
      if not turnCameraOn(not call.video): falar(TEXTO_CAMERA_FALHOU, false)
  if ev.peer.len > 0 and (ev.peer != call.peer or call.nome.len == 0 or pareceTelefone(call.nome) or
                          call.nome == unknownContact()):
    call.peer = ev.peer
    updateNames(ev)
  if ord(ev.fase) < ord(antes):           # aviso atrasado (ex.: "Chamando" depois de "Tocando"): só o id vale
    updateScreen()
    return
  call.fase = ev.fase
  if ev.fase == antes:
    updateScreen()
    return
  if ev.fase in {faseConectando, faseEmLigacao}: stopRinging()   # atendida: o áudio da ligação assume
  case ev.fase
  of faseEmLigacao:
    call.conectouEm = epochTime()
    answering = false
    let avisoVideo = startConnectedVideo()
    tocarSom(sConectou)
    falar(if call.reentrada or call.porLink: t("Você entrou na ligação.", "You joined the call.", "Entraste en la llamada.")
          else: textoAtendida(call.direcao, call.nome))
    if avisoVideo.len > 0: falar(avisoVideo, false)
    announceAfterJoining()
    if INICIAR_MICROFONE_MUDO and call.id.len > 0: enviarComando(CMD_CHAMADA_MUDO, call.id & SEP_CH & "1")
  of faseRecebendo, faseNenhuma: discard
  of faseChamando, faseTocando:
    # Ligação feita: "Chamando..." / "Tocando..." ficam na linha de estado da janela (o leitor de tela lê ao
    # passar por ela). Falar a cada passo repetia o que o título da janela já tinha dito ao abrir.
    if call.direcao != dirSaida:
      let t = textoFase(ev.fase, call.nome)
      if t.len > 0: falar(t)
  else:
    let t = textoFase(ev.fase, call.nome)
    if t.len > 0: falar(t)
  syncShortcuts()
  updateScreen()

proc onEnd(ev: EventoChamada) =
  midiaReconectando.store(false)
  if not call.ativa:
    requesting = false
    if ev.texto.len > 0: falar(ev.texto)
    return
  var perdida = false
  let texto = if ev.texto.len > 0: ev.texto
              elif call.naEspera: TEXTO_ENTRADA_NAO_APROVADA
              else: textoFim(call.direcao, ev.resultado, call.nome, ev.porMim or ending, ev.conectou,
                             ev.duracaoSeg, perdida)
  finishCall(texto, ev.resultado)

proc onNotStarted(ev: EventoChamada) =
  ## Pedido de ligar recusado (regra do app ou do servidor): a janela já aberta fecha e fala o motivo.
  if call.ativa and call.direcao == dirSaida: finishCall(ev.texto)
  elif ev.texto.len > 0 and requesting:
    requesting = false
    falar(ev.texto)

proc onRefused(ev: EventoChamada) =
  if not call.ativa:
    if ev.texto.len > 0: falar(ev.texto)
    requesting = false
    liberarChamada()
    return
  let txtLower = ev.texto.toLowerAscii()
  if ending or "nenhuma chamada" in txtLower or ev.texto == textoFalhaAtender("nenhuma chamada"):   # i18n-ok: error text sent by the DLL
    finishCall(if ev.texto.len > 0: ev.texto else: endText())
    return
  if ev.texto.len > 0: falar(ev.texto)
  # Pedido da ligação em curso que o servidor não cumpriu (atender, recusar, microfone): volta ao estado anterior.
  let refazerToque = (answering or ending) and call.direcao == dirEntrada and call.fase == faseRecebendo
  answering = false
  ending = false
  if refazerToque: startRinging()
  syncShortcuts()
  updateScreen()

proc handleEvent(ev: EventoChamada) =
  # Aviso de OUTRA ligação (pedido atrasado de uma que já acabou) não mexe na atual.
  if ev.acao in {aeFase, aeMudo, aeFim, aeCamera, aeParticipantes, aeMudoParticipante, aeAdicaoFalhou,
                 aeReconexao, aeVideoParticipante, aeAvisoCodec, aeSalaEspera, aeMao, aeLimite} and
     ev.id.len > 0 and call.id.len > 0 and ev.id != call.id: return
  case ev.acao
  of aeNova:
    if not call.ativa: onNewCall(ev)
  of aeFase:
    if call.ativa: onPhase(ev)
  of aeMudo:
    if call.ativa and ev.mudo != call.mudo:
      call.mudo = ev.mudo
      tocarSom(if ev.mudo: sMudo else: sDesmudo)
      updateScreen()
      # Com o foco no botão, o leitor de tela já lê o rótulo novo ("Microfone desativado"): falar repetiria.
      # Pelo atalho de fora da janela, o rótulo não é lido, então fala.
      if GetFocus() != mainButton: falar(textoMicrofone(ev.mudo))
      if ev.mudo and somPcAtivo(): falar(t("O som do PC continua sendo compartilhado.", "PC sound is still being shared.", "El sonido del PC se sigue compartiendo."), false)
  of aeFim: onEnd(ev)
  of aeNegada: onRefused(ev)
  of aeNaoIniciou: onNotStarted(ev)
  of aeCamera:
    if not call.ativa: discard
    elif ev.camera:
      if call.camera and not cameraStartedByApp and GetFocus() != cameraButton: falar(textoCamera(true))
    elif call.camera:
      turnCameraOff(false)          # a rede recusou: o motivo já foi falado (aeNegada)
  of aeVideoOutro:
    if call.ativa:
      if ev.pedidoVideo and not call.cameraOutro and call.id.len > 0:
        enviarComando(CMD_CHAMADA_CAMERA, call.id & SEP_CH & "a" & SEP_CH & (if call.video: "1" else: "0"))
      call.cameraOutro = ev.camera
      if ev.camera: call.video = true
      updateScreen()
      if ev.camera: girarRemoto(ev.orientacao)
      if call.fase == faseEmLigacao:
        falar(textoCameraOutro(call.nome, ev.camera, ev.pedidoVideo and not call.camera), false)
  of aeOrientacao:
    if call.ativa: girarRemoto(ev.orientacao)
  of aeQuadroChave:
    if call.ativa: pedirQuadroChave()
  of aeMudoOutro:
    if call.ativa:
      call.outroMudo = ev.mudo
      # Só com a janela da ligação em primeiro plano: em outro programa, o aviso só atrapalharia.
      # Com a lista de participantes, quem fala é aeMudoParticipante (com o nome de quem mudou).
      if call.fase == faseEmLigacao and GetForegroundWindow() == callWindow and not hasParticipants() and
         epochTime() - peopleChangedAt >= ESPERA_MUDO_SEG:   # quem acabou de sair pode ter deixado só a 1:1
        falar(textoMicrofoneOutro(call.nome, ev.mudo), false)   # sem cortar um anúncio de entrada ou saída
  of aeParticipantes:
    if call.ativa: onParticipants(ev.texto)
  of aeMudoParticipante:
    if call.ativa and not souEu(ev.peer, ""): onParticipantMuted(ev.peer, ev.mudo)
  of aeAdicaoFalhou:
    if call.ativa: onAddFailed(ev.peer, ev.texto)
  of aeReconexao:
    # A conexão desta ponta caiu: a ligação continua e a DLL refaz a conexão (até 30 s, depois encerra).
    if call.ativa:
      midiaReconectando.store(not ev.conectou)
      if call.reconectando != not ev.conectou:
        call.reconectando = not ev.conectou
        if call.reconectando: tocarSom(sRedeFraca)
        updateScreen()
        falar(if call.reconectando: TEXTO_RECONECTANDO else: TEXTO_RECONECTADO, false)
  of aeVideoParticipante:
    if call.ativa:
      videoParticipantId = ev.peer
      call.video = true
      call.cameraOutro = true
      fillParticipants()
      updateScreen()
  of aeAvisoCodec:
    if ev.texto.len > 0:
      escreverLog("LIGACAO codec: " & ev.texto)
      if call.ativa: falar(ev.texto, false)
  of aeSalaEspera:
    if call.ativa: onWaitingRoom(ev.texto)
  of aeMao:
    if call.ativa: onHand(ev.peer, ev.texto)
  of aeModeracao:
    if call.ativa: onModeration(ev.peer, ev.texto, ev.conectou)
  of aeLimite:
    if call.ativa:
      try: call.limite = max(0, parseInt(ev.texto))
      except ValueError: discard

proc handleDllEvent(nz: EventoNeonizeCh) =
  ## Evento da DLL: ligação recebida reserva a vaga (uma por vez; com outra em curso, recusa sozinha).
  if handleOngoingEvent(nz) or handlePhoneRecord(nz): return
  if nz.nome == "incoming":
    case reservarChamada(nz.id)
    of rvMesmaChamada: return
    of rvOcupado:
      enviarComando(CMD_CHAMADA_RECUSAR_OUTRA, nz.id)   # não há ligação em espera: a 2ª é recusada
      recordMissed(nz)
      return
    of rvOk: generation = geracaoChamada()
  for ev in traduzirEventoNeonize(nz, call, epochTime()): handleEvent(ev)

proc drainEvents*() =
  var nz: EventoNeonizeCh
  while proximoEventoNeonizeCh(nz):
    try: handleDllEvent(nz)
    except Exception: registrarExcecao("Erro ao tratar evento de ligação da DLL")
  var s = ""
  while proximoEventoChamada(s):
    var ev: EventoChamada
    try:
      if decodificar(s, ev): handleEvent(ev)
    except Exception:
      registrarExcecao("Erro ao tratar evento de ligação")

proc onTimer*() =
  somChamadaTick()
  let agora = epochTime()
  # Vigias locais: mesmo que o aviso de fim da rede se perca, nada fica tocando nem chamando para sempre.
  if call.ativa and not ending and not answering:
    if call.direcao == dirEntrada and call.fase == faseRecebendo and agora - ringingSince > TEMPO_MAX_TOQUE_SEG:
      requestEnd()
      finishCall(t("Ligação perdida de ", "Missed call from ", "Llamada perdida de ") & nomeExibido(call) & ".")
      return
    if call.direcao == dirSaida and call.fase in {faseChamando, faseTocando} and not requesting and
       agora - ringingSince > TEMPO_MAX_CHAMANDO_SEG:
      requestEnd()
      finishCall(nomeExibido(call) & t(" não atendeu.", " did not answer.", " no contestó."))
      return
    if (call.reentrada or call.porLink) and call.fase == faseConectando and not requesting and not call.naEspera and
       agora - ringingSince > TEMPO_MAX_CHAMANDO_SEG:
      requestEnd()
      finishCall(t("Não foi possível entrar na ligação.", "Couldn't join the call.", "No se pudo entrar en la llamada."))
      return
  if call.ativa and ending and epochTime() - endingSince > ESPERA_FIM_FORCADO_SEG:
    finishCall(endText())
  if requesting and epochTime() - requestedAt > REQUEST_TIMEOUT_SEC:
    if call.ativa: requestEnd()   # se a ligação surgir depois, o worker a desliga (geração vencida)
    finishCall(t("O WhatsApp não respondeu ao pedido de ligação. Verifique a internet.",
      "WhatsApp did not answer the call request. Check your internet.",
      "WhatsApp no respondió al pedido de llamada. Revisa tu internet."))
  checkPcSound()
  if participants.len > 0: expireInvites()
  if call.ativa and call.fase == faseEmLigacao:
    let s = int(epochTime() - call.conectouEm)
    if s != shownSecond:
      shownSecond = s
      setText(statusLabel, statusText())
  if not call.ativa and not requesting and windowCreated:
    discard KillTimer(callWindow, ID_TIMER)
