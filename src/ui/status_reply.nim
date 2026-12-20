## Status window: the reply bar (text, emojis, voice message) and the buttons that change with the Status on screen.
## Both live together because each one updates the other.
import std/[os, strutils]
import winim/lean
import acessibilidade, audio, emojiview, i18n, msgacoes, statusplayer, videoweb, winutil
import status_controls, status_data, status_host, status_webvideo

var
  statusPausadoParaResposta = false
  statusVozArq = ""
  statusRespondendoId = ""

proc atualizarBotaoReprodStatus*() =
  if hwndBtnRespReprodStatus == 0 or statusVozEstado != 2: return
  let rot =
    if tocando and msgIdTocandoAtual == "previa_status":
      if pausado: t("Continuar", "Resume", "Continuar") else: t("Pausar", "Pause", "Pausar")
    else:
      t("Reproduzir gravação", "Play recording", "Reproducir grabación")
  if getWinText(hwndBtnRespReprodStatus) != rot:
    setWinText(hwndBtnRespReprodStatus, rot)

proc atualizarControlesVozStatus*() =
  if not statusRespAberta: return
  let rotVoz = if statusVozEstado == 1: t("Parar gravação", "Stop recording", "Detener grabación")
               else: t("Mensagem de voz", "Voice message", "Mensaje de voz")
  if hwndBtnRespVozStatus != 0 and getWinText(hwndBtnRespVozStatus) != rotVoz:
    setWinText(hwndBtnRespVozStatus, rotVoz)
  let rotCanc = if statusVozEstado == 0: t("Cancelar", "Cancel", "Cancelar") else: t("Descartar", "Discard", "Descartar")
  if hwndBtnRespCancelarStatus != 0 and getWinText(hwndBtnRespCancelarStatus) != rotCanc:
    setWinText(hwndBtnRespCancelarStatus, rotCanc)
  let lbl =
    case statusVozEstado
    of 1: t("Gravando", "Recording", "Grabando")
    of 2: t("Gravação pronta", "Recording ready", "Grabación lista")
    else: t("Resposta", "Reply", "Respuesta")
  if hwndLblRespStatus != 0 and getWinText(hwndLblRespStatus) != lbl:
    setWinText(hwndLblRespStatus, lbl)
  let showText = statusVozEstado == 0
  let showVoz = statusVozEstado in {0, 1}
  let showReprod = statusVozEstado == 2
  let temResposta =
    statusVozEstado == 2 or
    (hwndEditRespStatus != 0 and getWinText(hwndEditRespStatus).strip().len > 0)
  let showEnviar = temResposta and statusVozEstado in {0, 2}
  for par in [(hwndLblRespStatus, true), (hwndEditRespStatus, showText),
              (hwndBtnRespEmojisStatus, showText),
              (hwndBtnRespVozStatus, showVoz), (hwndBtnRespReprodStatus, showReprod),
              (hwndBtnRespEnviarStatus, showEnviar), (hwndBtnRespCancelarStatus, true)]:
    if par[0] != 0:
      discard EnableWindow(par[0], if par[1]: TRUE else: FALSE)
      discard ShowWindow(par[0], if par[1]: SW_SHOW.int32 else: SW_HIDE.int32)
  if GetFocus() == hwndBtnRespEnviarStatus and not showEnviar and hwndEditRespStatus != 0:
    discard SetFocus(hwndEditRespStatus)
  atualizarBotaoReprodStatus()
  if hwndJanelaStatus != 0: posicionarControlesStatus(hwndJanelaStatus)

proc descartarVozStatus*(atualizarUi: bool = true) =
  if statusVozEstado == 0 and statusVozArq.len == 0: return
  if tocando and msgIdTocandoAtual == "previa_status": pararReproducao()
  if gravando: discard pararGravacao(false)
  if statusVozArq.len > 0:
    try: removeFile(statusVozArq)
    except Exception: discard
  statusVozArq = ""
  statusVozEstado = 0
  if atualizarUi and statusRespAberta:
    atualizarControlesVozStatus()

proc atualizarBotoesPlayerStatus*()

proc retomarPlaybackPosResposta() =
  if statusPausadoParaResposta:
    statusPausadoParaResposta = false
    if videoWebNoStatus():
      if estadoVideoWeb() == vwPausado:
        alternarVideoWeb()
        atualizarBotoesPlayerStatus()
    elif playerPodePausar() and playerStatusPausado():
      discard definirPausaPlayerStatus(false, anunciar = false)
      atualizarBotoesPlayerStatus()

proc pausarPlaybackParaResposta() =
  if videoWebNoStatus():
    if estadoVideoWeb() == vwTocando:
      alternarVideoWeb()
      statusPausadoParaResposta = true
      atualizarBotoesPlayerStatus()
  elif playerPodePausar() and not playerStatusPausado() and
     definirPausaPlayerStatus(true, anunciar = false):
    statusPausadoParaResposta = true
    atualizarBotoesPlayerStatus()

proc fecharBarraRespostaStatus*(restaurarFoco: bool, retomarPlayback: bool = true) =
  descartarVozStatus(atualizarUi = false)
  let estavaAberta = statusRespAberta
  statusRespAberta = false
  definirControlesBarraRespStatus(false)
  if hwndEditRespStatus != 0: setWinText(hwndEditRespStatus, "")
  if estavaAberta:
    posicionarControlesStatus(hwndJanelaStatus)
    if restaurarFoco:
      if hwndCanvasStatus != 0 and IsWindowVisible(hwndCanvasStatus) != 0:
        discard SetFocus(hwndCanvasStatus)
      elif hwndBtnStatusResponder != 0 and IsWindowVisible(hwndBtnStatusResponder) != 0:
        discard SetFocus(hwndBtnStatusResponder)
      falar(t("Resposta cancelada.", "Reply canceled.", "Respuesta cancelada."))
  if retomarPlayback:
    retomarPlaybackPosResposta()
  else:
    statusPausadoParaResposta = false

proc normalizarTextoCaixaWindows(s: string): string =
  s.replace("\r\n", "\n").replace("\r", "\n").replace("\n", "\r\n")

proc atualizarCaixaTextoStatus() =
  ## Exibe caixa de leitura (EDIT somente leitura) somente quando o Status tiver texto ou legenda.
  if hwndEditTextoStatus == 0: return
  let texto = normalizarTextoCaixaWindows(textoCaixaStatusAtual()).strip()
  let temTexto = texto.len > 0
  if temTexto:
    if getWinText(hwndEditTextoStatus) != texto:
      setWinText(hwndEditTextoStatus, texto)
      discard SendMessageW(hwndEditTextoStatus, EM_SETSEL, 0, 0)
    discard EnableWindow(hwndEditTextoStatus, TRUE)
    if hwndLblTextoStatus != 0 and IsWindowVisible(hwndLblTextoStatus) == 0:
      discard ShowWindow(hwndLblTextoStatus, SW_SHOW)
    if IsWindowVisible(hwndEditTextoStatus) == 0:
      discard ShowWindow(hwndEditTextoStatus, SW_SHOW)
      posicionarControlesStatus(hwndJanelaStatus)
  else:
    if GetFocus() == hwndEditTextoStatus and hwndCanvasStatus != 0:
      discard SetFocus(hwndCanvasStatus)
    if getWinText(hwndEditTextoStatus).len > 0:
      setWinText(hwndEditTextoStatus, "")
    discard EnableWindow(hwndEditTextoStatus, FALSE)
    if hwndLblTextoStatus != 0 and IsWindowVisible(hwndLblTextoStatus) != 0:
      discard ShowWindow(hwndLblTextoStatus, SW_HIDE)
    if IsWindowVisible(hwndEditTextoStatus) != 0:
      discard ShowWindow(hwndEditTextoStatus, SW_HIDE)
      posicionarControlesStatus(hwndJanelaStatus)

proc atualizarBotoesPlayerStatus*() =
  # Os botões permanecem sempre habilitados para continuarem alcançáveis por Tab/setas.
  if hwndBtnStatusPausar != 0:
    let tocandoAgora =
      if videoWebNoStatus(): estadoVideoWeb() in {vwCarregando, vwTocando}
      else: playerPodePausar() and not playerStatusPausado()
    let rot = if tocandoAgora: t("Pausar", "Pause", "Pausar")
              else: t("Reproduzir", "Play", "Reproducir")
    setWinText(hwndBtnStatusPausar, rot)
  let meu = meuStatusAtivo()
  var itAtivo: ItemStatusUi
  let temTerceiro = statusGrupoAtual >= 0 and statusItemEmFoco(itAtivo) and not itAtivo.fromMe
  for b in [hwndBtnStatusVistos, hwndBtnStatusExcluir]:
    if b != 0:
      discard EnableWindow(b, if meu: TRUE else: FALSE)
      discard ShowWindow(b, if meu: SW_SHOW else: SW_HIDE)
  if hwndBtnStatusResponder != 0:
    discard EnableWindow(hwndBtnStatusResponder, if temTerceiro: TRUE else: FALSE)
    discard ShowWindow(hwndBtnStatusResponder, if temTerceiro: SW_SHOW else: SW_HIDE)
  if hwndBtnStatusCurtir != 0:
    let curtido = temTerceiro and itAtivo.reacaoMinha in ["❤️", "❤", "💚", "🩷"]
    setWinText(hwndBtnStatusCurtir, if curtido: t("Curtido ❤️", "Liked ❤️", "Te gusta ❤️") else: t("Curtir ❤️", "Like ❤️", "Me gusta ❤️"))
    discard EnableWindow(hwndBtnStatusCurtir, if temTerceiro: TRUE else: FALSE)
    discard ShowWindow(hwndBtnStatusCurtir, if temTerceiro: SW_SHOW else: SW_HIDE)
  if not temTerceiro and statusRespAberta:
    fecharBarraRespostaStatus(false)
  atualizarCaixaTextoStatus()
  darTeclasStatus()

proc atualizarTextoReproduzir*() =
  ## Seleção da lista mudou: o botão único Reproduzir/Pausar acompanha.
  atualizarBotoesPlayerStatus()

proc abrirBarraRespostaStatus*(focarTexto: bool = true) =
  var it: ItemStatusUi
  if statusGrupoAtual < 0 or not statusItemEmFoco(it) or it.fromMe or it.messageId.len == 0:
    return
  pausarPlaybackParaResposta()
  statusRespAberta = true
  if hwndEditRespStatus != 0: setWinText(hwndEditRespStatus, "")
  atualizarControlesVozStatus()
  if focarTexto:
    if hwndEditRespStatus != 0: discard SetFocus(hwndEditRespStatus)
    if not leitorDeTelaAtivo() and not nvdaAtivo():
      falar(t("Resposta.", "Reply.", "Respuesta."))

proc abrirSeletorEmojisStatus*() =
  abrirSeletorEmojisParaEdit(hwndJanelaStatus, chatScreen.font(), hwndEditRespStatus)

proc finalizarBarraRespostaEnvio(restaurarFocoCanvas: bool = true) =
  statusRespAberta = false
  definirControlesBarraRespStatus(false)
  if hwndEditRespStatus != 0: setWinText(hwndEditRespStatus, "")
  posicionarControlesStatus(hwndJanelaStatus)
  if restaurarFocoCanvas and hwndCanvasStatus != 0 and IsWindowVisible(hwndCanvasStatus) != 0:
    discard SetFocus(hwndCanvasStatus)
  retomarPlaybackPosResposta()

proc enviarVozStatusRevisada() =
  var it: ItemStatusUi
  if statusVozEstado != 2 or statusVozArq.len == 0 or
     statusGrupoAtual < 0 or not statusItemEmFoco(it) or it.fromMe or it.messageId.len == 0:
    return
  let arq = statusVozArq
  if tocando and msgIdTocandoAtual == "previa_status": pararReproducao()
  statusVozArq = ""
  statusVozEstado = 0
  statusRespondendoId = it.messageId
  responderStatusVoz(it.chatId, it.messageId, arq)
  finalizarBarraRespostaEnvio()

proc reproduzirPreviaStatus*() =
  if statusVozEstado != 2 or statusVozArq.len == 0: return
  if tocando and msgIdTocandoAtual == "previa_status":
    if pausado: discard retomarReproducao()
    else: discard pausarReproducao()
    atualizarBotaoReprodStatus()
    return
  filaAudios.setLen(0)
  indiceFilaAtual = -1
  velocidadeAtual = 1.0
  chatScreen.forgetPendingAudio()
  var erro = ""
  if not tocarArquivoLocal(statusVozArq, "previa_status", erro):
    falar(t("Erro ao reproduzir: ", "Couldn't play: ", "Error al reproducir: ") & erro)
  atualizarBotaoReprodStatus()

proc iniciarGravacaoStatusInterno() =
  chatScreen.discardChatRecording()
  if not statusRespAberta: abrirBarraRespostaStatus(focarTexto = false)
  else: pausarPlaybackParaResposta()
  if iniciarGravacao():
    statusVozEstado = 1
    atualizarControlesVozStatus()
    if hwndBtnRespVozStatus != 0: discard SetFocus(hwndBtnRespVozStatus)

proc alternarGravacaoStatus*() =
  var it: ItemStatusUi
  if statusGrupoAtual < 0 or not statusItemEmFoco(it) or it.fromMe or it.messageId.len == 0:
    return
  if statusVozEstado == 0:
    iniciarGravacaoStatusInterno()
  elif statusVozEstado == 1:
    let arq = pararGravacao(true)
    if arq.len > 0:
      statusVozArq = arq
      statusVozEstado = 2
      atualizarControlesVozStatus()
      if hwndBtnRespReprodStatus != 0: discard SetFocus(hwndBtnRespReprodStatus)
    else:
      statusVozEstado = 0
      atualizarControlesVozStatus()
      falar(t("Gravação muito curta. Descartada.", "Recording too short. Discarded.", "Grabación demasiado corta. Descartada."))
      if hwndBtnRespVozStatus != 0: discard SetFocus(hwndBtnRespVozStatus)

proc atalhoGravacaoStatus*() =
  ## Ctrl+R no Status: inicia gravação; se já está gravando ou pronta, envia imediatamente.
  var it: ItemStatusUi
  if statusGrupoAtual < 0 or not statusItemEmFoco(it) or it.fromMe or it.messageId.len == 0:
    return
  case statusVozEstado
  of 0:
    iniciarGravacaoStatusInterno()
  of 1:
    let arq = pararGravacao(true)
    if arq.len > 0:
      statusVozArq = arq
      statusVozEstado = 2
      enviarVozStatusRevisada()
    else:
      statusVozEstado = 0
      atualizarControlesVozStatus()
      falar(t("Gravação muito curta. Descartada.", "Recording too short. Discarded.", "Grabación demasiado corta. Descartada."))
  else:
    enviarVozStatusRevisada()

proc cancelarOuDescartarRespostaStatus*() =
  if statusVozEstado != 0:
    let estavaGravando = statusVozEstado == 1
    descartarVozStatus(atualizarUi = true)
    if hwndEditRespStatus != 0 and IsWindowVisible(hwndEditRespStatus) != 0:
      discard SetFocus(hwndEditRespStatus)
    falar(if estavaGravando: t("Cancelado.", "Canceled.", "Cancelado.") else: t("Gravação descartada.", "Recording discarded.", "Grabación descartada."))
  else:
    fecharBarraRespostaStatus(true)

proc enviarRespostaStatusAtual*() =
  if statusVozEstado == 2:
    enviarVozStatusRevisada()
    return
  if statusVozEstado == 1:
    atalhoGravacaoStatus()
    return
  var it: ItemStatusUi
  if statusGrupoAtual < 0 or not statusItemEmFoco(it) or it.fromMe or it.messageId.len == 0:
    falar(t("Nenhum status válido para responder.", "No valid status to reply to.", "Ningún estado válido para responder."))
    return
  let txt = if hwndEditRespStatus != 0: getWinText(hwndEditRespStatus).strip() else: ""
  if txt.len == 0:
    falar(t("Digite a resposta primeiro.", "Type the reply first.", "Escribe la respuesta primero."))
    if hwndEditRespStatus != 0: discard SetFocus(hwndEditRespStatus)
    return
  statusRespondendoId = it.messageId
  responderStatus(it.chatId, it.messageId, txt)
  finalizarBarraRespostaEnvio()

proc resetReplyState*() =
  ## The window was created or destroyed: no reply in progress.
  statusRespAberta = false
  statusPausadoParaResposta = false
  statusVozEstado = 0
  statusVozArq = ""

proc replyRequestFinished*() =
  statusRespondendoId = ""
