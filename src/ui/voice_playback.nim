## Plays voice messages, one after the other, and says what is playing.

import winim/lean
import accessibility, winutil, wppapi, audio, message_tools, sounds, status_reply, media_player, web_video, i18n
import chat_windows, media_state, message_rows, open_chat_state
from config import nil

proc announcePlayback*(paused: bool) =
  ## Only the state. The message itself was already read when the person reached it.
  falar(if paused: t("Pausado.", "Paused.", "Pausado.") else: t("Reproduzindo.", "Playing.", "Reproduciendo."))

proc announceDownloadCancelled*() =
  falar(t("Download cancelado.", "Download cancelled.", "Descarga cancelada."))

proc pararVideoDeLink*() =
  ## Fecha o player e devolve a memória. Chamado por pararMidiaChat: conversa fechada, outra mídia, saída.
  if videoWebUrl.len == 0: return
  let antes = videoWebMsgId
  videoWebMsgId = ""
  videoWebUrl = ""
  webVideoSpoken = vwParado
  pararVideoWeb()
  discard ShowWindow(hwndPainelVideo, SW_HIDE)
  atualizarBotoesVideo(msgId = antes)

proc pararMidiaChat*() =
  ## Para a mensagem de áudio/vídeo, oculta o painel de vídeo e destrói a instância da libmpv.
  ## O vídeo de link (WebView2) para junto: quem chama daqui quer a conversa sem nenhuma mídia aberta.
  pararVideoDeLink()
  let antes = if midiaMsgId.len > 0: midiaMsgId else: midiaAguardandoId
  midiaAguardandoId = ""
  midiaMsgId = ""
  stopAndDestroy()
  if hwndPainelVideo != 0: discard ShowWindow(hwndPainelVideo, SW_HIDE)
  if antes.len > 0: atualizarLinhaMidia(antes)

proc rotuloBotaoReprod(t: string) =
  if getWinText(hwndBtnReprod) != t:
    setWinText(hwndBtnReprod, t)

proc atualizarBotaoReproduzir*() =
  atualizarBotaoReprodStatus()
  if estadoVoz == 2:
    discard EnableWindow(hwndBtnReprod, TRUE)
    if tocando and msgIdTocandoAtual == "previa":
      rotuloBotaoReprod(if pausado: t("Continuar", "Resume", "Continuar") else: t("Pausar", "Pause", "Pausar"))
    else:
      rotuloBotaoReprod(t("Reproduzir", "Play", "Reproducir"))
    return
  let idx = indiceMsgSelecionada()
  if idx >= 0 and idx < msgsAtuais.len and msgEhReproduzivel(msgsAtuais[idx]):
    discard EnableWindow(hwndBtnReprod, TRUE)
    let id = msgsAtuais[idx].id
    if tocando and id == msgIdTocandoAtual:
      rotuloBotaoReprod(if pausado: t("Continuar", "Resume", "Continuar") else: t("Pausar", "Pause", "Pausar"))
    elif msgIdAguardandoDownload == id:
      rotuloBotaoReprod(t("Cancelar", "Cancel", "Cancelar"))
    else:
      rotuloBotaoReprod(t("Reproduzir", "Play", "Reproducir"))
  else:
    discard EnableWindow(hwndBtnReprod, FALSE)
    rotuloBotaoReprod(t("Reproduzir", "Play", "Reproducir"))

proc verificarEsperaDownload*() =
  if midiaAguardandoId.len > 0 and not midiaEsperaAnunciada and midiaEsperaDesde > 0 and
     int64(GetTickCount64()) - midiaEsperaDesde > 1500:
    midiaEsperaAnunciada = true
    falar(t("Baixando.", "Downloading.", "Descargando."))
  if msgIdAguardandoDownload.len == 0:
    esperaAnunciada = true
    return
  if not esperaAnunciada and esperaDesde > 0 and
     int64(GetTickCount64()) - esperaDesde > 1500:
    esperaAnunciada = true
    falar(t("Baixando.", "Downloading.", "Descargando."))

proc agendarPrefetchProximoFila() =
  let proxIdx = indiceFilaAtual + 1
  if proxIdx >= 0 and proxIdx < filaAudios.len:
    let proxId = filaAudios[proxIdx]
    if caminhoCacheParaId(proxId).len == 0:
      enviarComando(CMD_PREFETCH_AUDIO, proxId)

proc notificarAudioReproduzido*(msgId: string) =
  if chatAbertoId.len == 0 or msgId.len == 0: return
  for m in msgsAtuais:
    if m.id == msgId:
      if not m.euMesmo:
        enviarComando(CMD_MARCAR_REPRODUZIDO, chatAbertoId & SEP_CAMPO & msgId)
      return

proc voiceStarted*(msgId: string) =
  ## A voice message began to play. The next ones of the queue have their own sound and no speech.
  if indiceFilaAtual <= 0: announcePlayback(paused = false)
  notificarAudioReproduzido(msgId)
  atualizarBotaoReproduzir()
  agendarPrefetchProximoFila()

proc iniciarReproducaoPorId(msgId: string, falarInicio: bool = true, moverSelecao: bool = true) =
  if not moverSelecao:
    audioSelecaoPendente = msgId
  else:
    audioSelecaoPendente = ""
  for i in 0 ..< msgsAtuais.len:
    if moverSelecao and msgsAtuais[i].id == msgId:
      let r = linhaDaMsg(i)
      if r >= 0 and SendMessageW(hwndListMsg, LB_GETCURSEL, 0, 0).int != r:
        discard SendMessageW(hwndListMsg, LB_SETCURSEL, r.WPARAM, 0)
      break

  let arqCache = caminhoCacheParaId(msgId)
  var erro = ""
  if arqCache.len > 0:
    msgIdAguardandoDownload = ""
    if tocarArquivoLocal(arqCache, msgId, erro):
      voiceStarted(msgId)
    else:
      atualizarBotaoReproduzir()
      falar(t("Erro ao reproduzir: ", "Couldn't play: ", "Error al reproducir: ") & erro)
      pararReproducao()
  else:
    msgIdAguardandoDownload = msgId
    esperaDesde = int64(GetTickCount64())
    esperaAnunciada = not falarInicio
    atualizarBotaoReproduzir()
    enviarComando(CMD_BAIXAR_AUDIO, msgId)

proc avancarFilaAudio*() =
  if indiceFilaAtual < 0 or filaAudios.len == 0:
    atualizarBotaoReproduzir()
    return

  inc indiceFilaAtual
  if indiceFilaAtual >= filaAudios.len:
    audioSelecaoPendente = ""
    # Igual ao WhatsApp: som de fim quando uma sequência de áudios (mais de um) termina.
    if filaAudios.len > 1: tocarSom(sFimAudios)
    pararReproducao()
    atualizarBotaoReproduzir()
    return

  let proxId = filaAudios[indiceFilaAtual]
  # Não move a seleção (o leitor de tela leria a mensagem por cima do áudio): só o som do WhatsApp.
  # A próxima seta na lista leva até o áudio que está tocando.
  tocarSom(sProximoAudio)
  iniciarReproducaoPorId(proxId, falarInicio = false, moverSelecao = false)

proc irParaAudioTocando*(): bool =
  ## Seta na lista depois que o próximo áudio começou sozinho: a seleção vai até ele. Devolve true se foi.
  if audioSelecaoPendente.len == 0: return false
  let id = audioSelecaoPendente
  audioSelecaoPendente = ""
  for i in 0 ..< msgsAtuais.len:
    if msgsAtuais[i].id == id:
      let r = linhaDaMsg(i)
      if r < 0: return false
      discard SendMessageW(hwndListMsg, LB_SETCURSEL, r.WPARAM, 0)
      return true
  false

proc buscarNoAudioAtual*(deltaSeg: float) =
  case buscarRelativo(deltaSeg)
  of 0:
    if pausado: falar(textoPosicaoAudio())
  of 1:
    avancarFilaAudio()
  else: discard

proc reproduzirMensagemSelecionada*() =
  let idx = indiceMsgSelecionada()
  if idx < 0 or idx >= msgsAtuais.len:
    return

  let m = msgsAtuais[idx]
  if not msgEhReproduzivel(m):
    return

  if tocando and m.id == msgIdTocandoAtual:
    if pausado: discard retomarReproducao()
    else: discard pausarReproducao()
    atualizarBotaoReproduzir()
    announcePlayback(pausado)
    return

  if msgIdAguardandoDownload == m.id:
    msgIdAguardandoDownload = ""
    pararReproducao()
    atualizarBotaoReproduzir()
    announceDownloadCancelled()
    return

  msgIdAguardandoDownload = ""
  pararReproducao()
  pararMidiaChat()

  velocidadeAtual = config.velocidadeAudio().float32   # a última escolhida com V / Shift+V
  filaAudios.setLen(0)
  filaAudios.add(m.id)

  if isVoice(m):
    for i in (idx + 1) ..< msgsAtuais.len:
      if isVoice(msgsAtuais[i]):
        filaAudios.add(msgsAtuais[i].id)
      else:
        break

  indiceFilaAtual = 0
  iniciarReproducaoPorId(m.id, falarInicio = true)
