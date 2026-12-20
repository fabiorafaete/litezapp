## Records, reviews, discards and sends a voice message.

import winim/lean
import std/os
import accessibility, wppapi, audio, sounds, i18n
import chat_controls, chat_layout, chat_windows, media_state, open_chat_state, message_typing, voice_playback

proc playVoicePreview*() =
  if voiceFile.len == 0: return
  if tocando and msgIdTocandoAtual == "previa":
    if pausado: discard retomarReproducao()
    else: discard pausarReproducao()
    refreshPlayButton()
    return
  filaAudios.setLen(0)
  indiceFilaAtual = -1
  velocidadeAtual = 1.0
  awaitingDownloadId = ""
  stopChatMedia()
  var erro = ""
  if not tocarArquivoLocal(voiceFile, "previa", erro):
    falar(t("Erro ao reproduzir: ", "Couldn't play: ", "Error al reproducir: ") & erro)
  refreshPlayButton()

proc discardVoice*(avisar: bool = true, moverFoco: bool = true) =
  if voiceState == 0: return
  if avisar: tocarSom(sCancelarGravacao)
  if tocando and msgIdTocandoAtual == "previa": pararReproducao()
  if gravando: discard pararGravacao(false)
  if voiceFile.len > 0:
    try: removeFile(voiceFile)
    except Exception: discard
  voiceFile = ""
  voiceState = 0
  refreshOwnPresence()
  refreshVoiceBar()
  refreshPlayButton()
  if moverFoco: discard SetFocus(hwndBtnRecord)

proc sendReviewedVoice*() =
  if voiceState != 2 or voiceFile.len == 0 or openChatId.len == 0: return
  let arq = voiceFile
  if tocando and msgIdTocandoAtual == "previa": pararReproducao()
  voiceFile = ""
  voiceState = 0
  refreshOwnPresence()
  refreshVoiceBar()
  refreshPlayButton()
  enviarComando(CMD_ENVIAR_AUDIO, openChatId & SEP_CAMPO &
    (if isGroupId(openChatId): "1" else: "0") & SEP_CAMPO & arq &
    takeReply("Mensagem de voz"))   # i18n-ok: marker of the row being sent

proc toggleRecording*() =
  if openChatId.len == 0:
    falar(t("Abra uma conversa primeiro.", "Open a chat first.", "Abre un chat primero."))
    return
  if voiceState == 0:
    stopChatMedia()   # o microfone não grava a mensagem de áudio/vídeo que estava tocando
    if iniciarGravacao():
      voiceState = 1
      refreshOwnPresence()
      refreshVoiceBar()
      discard SetFocus(hwndBtnRecord)
  elif voiceState == 1:
    # Parou para ouvir antes de enviar: som de parar gravação do WhatsApp (o de envio toca ao mandar).
    let arq = pararGravacao(true, somEnvio = false)
    if arq.len > 0:
      tocarSom(sPararGravacao)
      voiceFile = arq
      voiceState = 2
      refreshOwnPresence()
      refreshVoiceBar()
      refreshPlayButton()
      discard SetFocus(hwndBtnPlay)
    else:
      voiceState = 0
      refreshOwnPresence()
      refreshVoiceBar()
      discard SetFocus(hwndBtnRecord)

proc adjustVoiceFocus*(foco: HWND) =
  ## Se o botão que tinha o foco sumiu da barra (mudou o estado da gravação), o foco vai para o campo.
  if foco in [hwndBtnPlay, hwndBtnEmojis, hwndBtnAttach, hwndBtnSend, hwndBtnRecord, hwndBtnPcAudio, hwndBtnDiscard] and
     foco notin barButtons():
    discard SetFocus(hwndEditMessage)

proc recordingShortcut*(foco: HWND) =
  ## Ctrl+R: inicia a gravação; com ela em andamento, finaliza e já envia (mesmas regras e sons de antes).
  case voiceState
  of 0:
    stopChatMedia()
    if iniciarGravacao():
      voiceState = 1
      refreshOwnPresence()
      refreshVoiceBar()
      # Gravando: o foco vai para Enviar, pronto para mandar com Enter.
      if hwndBtnSend != 0 and IsWindowVisible(hwndBtnSend) != 0: discard SetFocus(hwndBtnSend)
      return
  of 1:
    let arq = pararGravacao(true)
    if arq.len > 0:
      voiceFile = arq
      voiceState = 2
      refreshOwnPresence()
      sendReviewedVoice()
    else:
      voiceState = 0
      refreshOwnPresence()
      refreshVoiceBar()
      falar(t("Gravação muito curta. Descartada.", "Recording too short. Discarded.", "Grabación demasiado corta. Descartada."))
  else:
    sendReviewedVoice()   # gravação pronta (veio do botão): Ctrl+R envia
  adjustVoiceFocus(foco)
