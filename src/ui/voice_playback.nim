## Plays voice messages, one after the other, and says what is playing.

import winim/lean
import accessibility, winutil, wppapi, audio, message_tools, sounds, status_reply, media_player, web_video, i18n
import chat_windows, media_state, message_buttons, message_rows, open_chat_state
from config import nil

proc announcePlayback*(paused: bool) =
  ## Only the state. The message itself was already read when the person reached it.
  falar(if paused: t("Pausado.", "Paused.", "Pausado.") else: t("Reproduzindo.", "Playing.", "Reproduciendo."))

proc announceDownloadCancelled*() =
  falar(t("Download cancelado.", "Download cancelled.", "Descarga cancelada."))

proc stopLinkVideo*() =
  ## Fecha o player e devolve a memória. Chamado por stopChatMedia: conversa fechada, outra mídia, saída.
  if webVideoUrl.len == 0: return
  let antes = webVideoMessageId
  webVideoMessageId = ""
  webVideoUrl = ""
  webVideoSpoken = vwParado
  pararVideoWeb()
  discard ShowWindow(hwndVideoPanel, SW_HIDE)
  refreshVideoButtons(msgId = antes)

proc stopChatMedia*() =
  ## Para a mensagem de áudio/vídeo, oculta o painel de vídeo e destrói a instância da libmpv.
  ## O vídeo de link (WebView2) para junto: quem chama daqui quer a conversa sem nenhuma mídia aberta.
  stopLinkVideo()
  let antes = if mediaMessageId.len > 0: mediaMessageId else: mediaAwaitingId
  mediaAwaitingId = ""
  mediaMessageId = ""
  stopAndDestroy()
  if hwndVideoPanel != 0: discard ShowWindow(hwndVideoPanel, SW_HIDE)
  if antes.len > 0: refreshMediaRow(antes)

proc playButtonLabel(t: string) =
  if getWinText(hwndBtnPlay) != t:
    setWinText(hwndBtnPlay, t)

proc refreshPlayButton*() =
  ## Runs whenever the focused message changes, so the buttons of the message follow it too.
  refreshMessageButtons()
  atualizarBotaoReprodStatus()
  if voiceState == 2:
    discard EnableWindow(hwndBtnPlay, TRUE)
    if tocando and msgIdTocandoAtual == "previa":
      playButtonLabel(if pausado: t("Continuar", "Resume", "Continuar") else: t("Pausar", "Pause", "Pausar"))
    else:
      playButtonLabel(t("Reproduzir", "Play", "Reproducir"))
    return
  let idx = selectedMessageIndex()
  if idx >= 0 and idx < shownMessages.len and isPlayable(shownMessages[idx]):
    discard EnableWindow(hwndBtnPlay, TRUE)
    let id = shownMessages[idx].id
    if tocando and id == msgIdTocandoAtual:
      playButtonLabel(if pausado: t("Continuar", "Resume", "Continuar") else: t("Pausar", "Pause", "Pausar"))
    elif awaitingDownloadId == id:
      playButtonLabel(t("Cancelar", "Cancel", "Cancelar"))
    else:
      playButtonLabel(t("Reproduzir", "Play", "Reproducir"))
  else:
    discard EnableWindow(hwndBtnPlay, FALSE)
    playButtonLabel(t("Reproduzir", "Play", "Reproducir"))

proc checkDownloadWait*() =
  if mediaAwaitingId.len > 0 and not mediaWaitAnnounced and mediaWaitingSince > 0 and
     int64(GetTickCount64()) - mediaWaitingSince > 1500:
    mediaWaitAnnounced = true
    falar(t("Baixando.", "Downloading.", "Descargando."))
  if awaitingDownloadId.len == 0:
    waitAnnounced = true
    return
  if not waitAnnounced and waitingSince > 0 and
     int64(GetTickCount64()) - waitingSince > 1500:
    waitAnnounced = true
    falar(t("Baixando.", "Downloading.", "Descargando."))

proc prefetchNextInQueue() =
  let proxIdx = indiceFilaAtual + 1
  if proxIdx >= 0 and proxIdx < filaAudios.len:
    let proxId = filaAudios[proxIdx]
    if caminhoCacheParaId(proxId).len == 0:
      enviarComando(CMD_PREFETCH_AUDIO, proxId)

proc reportAudioPlayed*(msgId: string) =
  if openChatId.len == 0 or msgId.len == 0: return
  for m in shownMessages:
    if m.id == msgId:
      if not m.euMesmo:
        enviarComando(CMD_MARCAR_REPRODUZIDO, openChatId & SEP_CAMPO & msgId)
      return

proc voiceStarted*(msgId: string) =
  ## A voice message began to play. The next ones of the queue have their own sound and no speech.
  if indiceFilaAtual <= 0: announcePlayback(paused = false)
  reportAudioPlayed(msgId)
  refreshPlayButton()
  prefetchNextInQueue()

proc startPlaybackById(msgId: string, falarInicio: bool = true, moverSelecao: bool = true) =
  if not moverSelecao:
    pendingAudioSelection = msgId
  else:
    pendingAudioSelection = ""
  for i in 0 ..< shownMessages.len:
    if moverSelecao and shownMessages[i].id == msgId:
      let r = rowOfMessage(i)
      if r >= 0 and SendMessageW(hwndMessageList, LB_GETCURSEL, 0, 0).int != r:
        selectRow(r)
      break

  let arqCache = caminhoCacheParaId(msgId)
  var erro = ""
  if arqCache.len > 0:
    awaitingDownloadId = ""
    if tocarArquivoLocal(arqCache, msgId, erro):
      voiceStarted(msgId)
    else:
      refreshPlayButton()
      falar(t("Erro ao reproduzir: ", "Couldn't play: ", "Error al reproducir: ") & erro)
      pararReproducao()
  else:
    awaitingDownloadId = msgId
    waitingSince = int64(GetTickCount64())
    waitAnnounced = not falarInicio
    refreshPlayButton()
    enviarComando(CMD_BAIXAR_AUDIO, msgId)

proc advanceAudioQueue*() =
  if indiceFilaAtual < 0 or filaAudios.len == 0:
    refreshPlayButton()
    return

  inc indiceFilaAtual
  if indiceFilaAtual >= filaAudios.len:
    pendingAudioSelection = ""
    # Igual ao WhatsApp: som de fim quando uma sequência de áudios (mais de um) termina.
    if filaAudios.len > 1: tocarSom(sFimAudios)
    pararReproducao()
    refreshPlayButton()
    return

  let proxId = filaAudios[indiceFilaAtual]
  # Não move a seleção (o leitor de tela leria a mensagem por cima do áudio): só o som do WhatsApp.
  # A próxima seta na lista leva até o áudio que está tocando.
  tocarSom(sProximoAudio)
  startPlaybackById(proxId, falarInicio = false, moverSelecao = false)

proc goToPlayingAudio*(): bool =
  ## Seta na lista depois que o próximo áudio começou sozinho: a seleção vai até ele. Devolve true se foi.
  if pendingAudioSelection.len == 0: return false
  let id = pendingAudioSelection
  pendingAudioSelection = ""
  for i in 0 ..< shownMessages.len:
    if shownMessages[i].id == id:
      let r = rowOfMessage(i)
      if r < 0: return false
      selectRow(r)
      return true
  false

proc seekCurrentAudio*(deltaSeg: float) =
  case buscarRelativo(deltaSeg)
  of 0:
    if pausado: falar(textoPosicaoAudio())
  of 1:
    advanceAudioQueue()
  else: discard

proc playSelectedMessage*() =
  let idx = selectedMessageIndex()
  if idx < 0 or idx >= shownMessages.len:
    return

  let m = shownMessages[idx]
  if not isPlayable(m):
    return

  if tocando and m.id == msgIdTocandoAtual:
    if pausado: discard retomarReproducao()
    else: discard pausarReproducao()
    refreshPlayButton()
    announcePlayback(pausado)
    return

  if awaitingDownloadId == m.id:
    awaitingDownloadId = ""
    pararReproducao()
    refreshPlayButton()
    announceDownloadCancelled()
    return

  awaitingDownloadId = ""
  pararReproducao()
  stopChatMedia()

  velocidadeAtual = config.velocidadeAudio().float32   # a última escolhida com V / Shift+V
  filaAudios.setLen(0)
  filaAudios.add(m.id)

  if isVoice(m):
    for i in (idx + 1) ..< shownMessages.len:
      if isVoice(shownMessages[i]):
        filaAudios.add(shownMessages[i].id)
      else:
        break

  indiceFilaAtual = 0
  startPlaybackById(m.id, falarInicio = true)
