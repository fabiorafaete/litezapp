## Answer, decline or end, microphone and PC sound.

import winim/lean
import std/times
import acessibilidade, call_screen, call_session, call_shortcuts, call_state, chamadas, i18n, somdopc, videochamada,
  wppapi

proc requestEnd*() =
  enviarComando(CMD_CHAMADA_ENCERRAR, call.id & SEP_CH & $generation)

proc answerCall*() =
  if not podeAtender(call) or answering: return
  answering = true
  stopRinging()
  enviarComando(CMD_CHAMADA_ATENDER, call.id)
  syncShortcuts()
  updateScreen()
  # Atendeu pelo atalho global estando no LiteZapp: a janela da chamada vem para o foco. De outro programa, não.
  if GetForegroundWindow() != callWindow and userIsInLiteZapp(): showCallWindow(comFoco = true)
  falar(t("Atendendo.", "Answering.", "Contestando."))

proc endCall*() =
  ## Recusar (tocando), cancelar (chamando) ou encerrar (em ligação). Nunca trava: pedir de novo (ou esperar
  ## ESPERA_FIM_FORCADO_SEG) fecha a janela mesmo que o servidor demore; o pedido já está na fila e desliga a ligação.
  if not call.ativa: return
  if ending:
    if epochTime() - endingSince > 1.0: finishCall(endText())
    return
  ending = true
  endingSince = epochTime()
  stopRinging()
  startTimer()
  requestEnd()   # sem id: a oferta ainda está saindo, vale a reservada (se ainda for esta ligação)

proc toggleMicrophone*() =
  if not podeMudo(call):
    if call.ativa: falar(t("Atenda a ligação para alterar o microfone.", "Answer the call to change the microphone.", "Contesta la llamada para cambiar el micrófono."))
    return
  if call.id.len == 0:
    falar(t("Aguarde a ligação começar para alterar o microfone.", "Wait for the call to start before changing the microphone.", "Espera a que empiece la llamada para cambiar el micrófono."))
    return
  enviarComando(CMD_CHAMADA_MUDO, call.id & SEP_CH & (if call.mudo: "0" else: "1"))   # a fala confirma quando a DLL responde

proc callIdForPcSound(): string =
  ## Lido depois do seletor: vazio se a ligação acabou (ou deixou de estar conectada) com ele aberto.
  if podeSomPc(call): call.id else: ""

proc togglePcSound*() =
  ## Botão "Compartilhar som do PC" / "Parar som do PC". Parar não abre nada: para na hora.
  if somPcAtivo():
    pararSomPc()
    updateScreen()
    # Com o foco no botão, o leitor de tela lê o rótulo novo; de fora, fala.
    if GetFocus() != pcSoundButton: falar(TEXTO_SOM_PC_PARADO)
    return
  if not podeSomPc(call):
    if call.ativa: falar(t("O som do PC pode ser compartilhado depois que a ligação for atendida.", "PC sound can be shared after the call is answered.", "El sonido del PC se puede compartir después de que contesten la llamada."))
    return
  if not somPcDisponivel():
    falar(t("Esta versão do Neonize não compartilha o som do PC. Atualize a DLL da pasta bin.", "This version of Neonize doesn't share PC sound. Update the DLL in the bin folder.", "Esta versión de Neonize no comparte el sonido del PC. Actualiza la DLL de la carpeta bin."))
    return
  let texto = compartilharSomPc(callWindow, callIdForPcSound)
  if not call.ativa: return
  updateScreen()
  if isShown(pcSoundButton) and GetForegroundWindow() == callWindow: discard SetFocus(pcSoundButton)
  if texto.len > 0: falar(texto, false)   # depois do rótulo do botão, que o leitor de tela lê ao voltar o foco

proc checkPcSound*() =
  ## Timer da ligação: o aplicativo escolhido fechou ou a captura parou sozinha.
  case verificarSomPc()
  of fspNada, fspSemLigacao: discard    # sem ligação: o aviso de fim da ligação já vem
  of fspFonteFechou:
    updateScreen()
    falar(textoSomPcFonteFechou(fonteSomPc()))
  of fspParou:
    updateScreen()
    falar(TEXTO_SOM_PC_PAROU)

proc alternarMicrofoneLigacao*() =
  ## Control D na conversa e na janela da ligação.
  toggleMicrophone()
