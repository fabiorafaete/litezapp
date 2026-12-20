## Reactions to message events that do not depend on the screen being shown: a new message arrived
## (sound, speech or Windows notification) and an audio file finished downloading (playback).
import std/strutils
import accessibility, accounts, chat_access, media_playback, media_state, open_chat_state, voice_playback, voice_transcripts, background, sounds, config, audio, wppapi, i18n

proc notifyNewMessage*(s: string, windowInUse: bool) =
  # chatId, grupo (1/0), nome da conversa, "remetente: texto"
  let f = s.split(SEP_CAMPO, 3)
  if f.len == 4:
    if not isChatArchived(f[0]) and deveNotificar(f[0], openChatId, windowInUse):
      tocarSom(if not windowInUse: sAway elif f[1] == "1": sGrupo else: sMensagem)
      if isChatLocked(f[0]):   # neither who nor what, as in WhatsApp
        let notice = t("Nova mensagem em conversa trancada.", "New message in a locked chat.",
                       "Nuevo mensaje en un chat bloqueado.")
        if windowInUse or not (config.mostrarNotificacaoMensagem() and mostrarAviso(programTitle(), notice)):
          falar((if windowInUse: "" else: noticePrefix()) & notice, false)
        return
      # Janela em uso: fala curta, como antes. Em outro programa ou na bandeja: notificação do Windows
      # (o leitor de tela lê sozinho), a menos que o usuário tenha desligado em Configurações > Geral.
      # Essa opção só controla a notificação visual do Windows — o aviso falado (accessibility)
      # sempre acontece quando ela não foi mostrada, desligada ou não.
      if windowInUse:
        falar(textoFalaAviso(f[2], f[3], f[1] == "1"), false)
      else:
        let mostrou = config.mostrarNotificacaoMensagem() and
                      mostrarAviso(noticePrefix() & f[2], corpoDoAviso(f[2], f[3], f[1] == "1"))
        if not mostrou:
          falar(noticePrefix() & textoFalaAviso(f[2], f[3], f[1] == "1"), false)

proc audioFailed(msgId, reason: string) =
  ## The person asked to play this message and it could not be downloaded.
  onChatMediaError(msgId)
  if msgId.len > 0 and awaitingDownloadId == msgId:
    awaitingDownloadId = ""
    pararReproducao()
    refreshPlayButton()
  falar(t("Erro. ", "Error. ", "Error. ") & reason)

proc handleAudioReady*(s: string) =
  let f = s.split(SEP_CAMPO, 3)
  if f.len == 4:
    let msgId = f[0]
    let apenasCache = f[1] == "1"
    let caminho = f[3]
    if not apenasCache and caminho.len == 0:
      audioFailed(msgId, f[2])
      return
    onAudioForTranscript(msgId, caminho)
    if not apenasCache and onChatMediaReady(msgId, caminho):
      discard   # mensagem de áudio/vídeo: tocou na libmpv
    elif not apenasCache and msgId == awaitingDownloadId:
      awaitingDownloadId = ""
      var erro = ""
      if tocarArquivoLocal(caminho, msgId, erro):
        voiceStarted(msgId)
      else:
        pararReproducao()
        refreshPlayButton()
        falar(t("Erro ao reproduzir: ", "Playback error: ", "Error al reproducir: ") & erro)
