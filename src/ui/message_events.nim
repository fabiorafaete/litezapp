## Reactions to message events that do not depend on the screen being shown: a new message arrived
## (sound, speech or Windows notification) and an audio file finished downloading (playback).
import std/strutils
import acessibilidade, chatview, segundoplano, sons, config, audio, wppapi, i18n

proc notifyNewMessage*(s: string, windowInUse: bool) =
  # chatId, grupo (1/0), nome da conversa, "remetente: texto"
  let f = s.split(SEP_CAMPO, 3)
  if f.len == 4:
    if not conversaArquivada(f[0]) and deveNotificar(f[0], chatAbertoId, windowInUse):
      tocarSom(if f[1] == "1": sGrupo else: sMensagem)
      if conversaTrancada(f[0]):   # neither who nor what, as in WhatsApp
        let notice = t("Nova mensagem em conversa trancada.", "New message in a locked chat.",
                       "Nuevo mensaje en un chat bloqueado.")
        if windowInUse or not (config.mostrarNotificacaoMensagem() and mostrarAviso("LiteZapp", notice)):
          falar(notice, false)
        return
      # Janela em uso: fala curta, como antes. Em outro programa ou na bandeja: notificação do Windows
      # (o leitor de tela lê sozinho), a menos que o usuário tenha desligado em Configurações > Geral.
      # Essa opção só controla a notificação visual do Windows — o aviso falado (acessibilidade)
      # sempre acontece quando ela não foi mostrada, desligada ou não.
      if windowInUse:
        falar(textoFalaAviso(f[2], f[3], f[1] == "1"), false)
      else:
        let mostrou = config.mostrarNotificacaoMensagem() and
                      mostrarAviso(f[2], corpoDoAviso(f[2], f[3], f[1] == "1"))
        if not mostrou:
          falar(textoFalaAviso(f[2], f[3], f[1] == "1"), false)

proc handleAudioReady*(s: string) =
  let f = s.split(SEP_CAMPO, 3)
  if f.len == 4:
    let msgId = f[0]
    let apenasCache = f[1] == "1"
    let caminho = f[3]
    aoAudioParaTranscricao(msgId, caminho)
    if not apenasCache and aoMidiaChatPronta(msgId, caminho):
      discard   # mensagem de áudio/vídeo: tocou na libmpv
    elif not apenasCache and msgId == msgIdAguardandoDownload:
      msgIdAguardandoDownload = ""
      var erro = ""
      if tocarArquivoLocal(caminho, msgId, erro):
        notificarAudioReproduzido(msgId)
        atualizarBotaoReproduzir()
        agendarPrefetchProximoFila()
      else:
        pararReproducao()
        atualizarBotaoReproduzir()
        falar(t("Erro ao reproduzir: ", "Playback error: ", "Error al reproducir: ") & erro)
