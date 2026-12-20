## Records, reviews, discards and sends a voice message.

import winim/lean
import std/os
import accessibility, wppapi, audio, sounds, i18n
import chat_controls, chat_layout, chat_windows, media_state, open_chat_state, typing_state, voice_playback

proc reproduzirPrevia*() =
  if arqVoz.len == 0: return
  if tocando and msgIdTocandoAtual == "previa":
    if pausado: discard retomarReproducao()
    else: discard pausarReproducao()
    atualizarBotaoReproduzir()
    return
  filaAudios.setLen(0)
  indiceFilaAtual = -1
  velocidadeAtual = 1.0
  msgIdAguardandoDownload = ""
  pararMidiaChat()
  var erro = ""
  if not tocarArquivoLocal(arqVoz, "previa", erro):
    falar(t("Erro ao reproduzir: ", "Couldn't play: ", "Error al reproducir: ") & erro)
  atualizarBotaoReproduzir()

proc descartarVoz*(avisar: bool = true, moverFoco: bool = true) =
  if estadoVoz == 0: return
  if avisar: tocarSom(sCancelarGravacao)
  if tocando and msgIdTocandoAtual == "previa": pararReproducao()
  if gravando: discard pararGravacao(false)
  if arqVoz.len > 0:
    try: removeFile(arqVoz)
    except Exception: discard
  arqVoz = ""
  estadoVoz = 0
  atualizarMinhaPresenca()
  atualizarBarraVoz()
  atualizarBotaoReproduzir()
  if moverFoco: discard SetFocus(hwndBtnGravar)

proc enviarVozRevisada*() =
  if estadoVoz != 2 or arqVoz.len == 0 or chatAbertoId.len == 0: return
  let arq = arqVoz
  if tocando and msgIdTocandoAtual == "previa": pararReproducao()
  arqVoz = ""
  estadoVoz = 0
  atualizarMinhaPresenca()
  atualizarBarraVoz()
  atualizarBotaoReproduzir()
  enviarComando(CMD_ENVIAR_AUDIO, chatAbertoId & SEP_CAMPO &
    (if ehGrupoId(chatAbertoId): "1" else: "0") & SEP_CAMPO & arq)

proc alternarGravacao*() =
  if chatAbertoId.len == 0:
    falar(t("Abra uma conversa primeiro.", "Open a chat first.", "Abre un chat primero."))
    return
  if estadoVoz == 0:
    pararMidiaChat()   # o microfone não grava a mensagem de áudio/vídeo que estava tocando
    if iniciarGravacao():
      estadoVoz = 1
      atualizarMinhaPresenca()
      atualizarBarraVoz()
      discard SetFocus(hwndBtnGravar)
  elif estadoVoz == 1:
    # Parou para ouvir antes de enviar: som de parar gravação do WhatsApp (o de envio toca ao mandar).
    let arq = pararGravacao(true, somEnvio = false)
    if arq.len > 0:
      tocarSom(sPararGravacao)
      arqVoz = arq
      estadoVoz = 2
      atualizarMinhaPresenca()
      atualizarBarraVoz()
      atualizarBotaoReproduzir()
      discard SetFocus(hwndBtnReprod)
    else:
      estadoVoz = 0
      atualizarMinhaPresenca()
      atualizarBarraVoz()
      discard SetFocus(hwndBtnGravar)

proc ajustarFocoVoz*(foco: HWND) =
  ## Se o botão que tinha o foco sumiu da barra (mudou o estado da gravação), o foco vai para o campo.
  if foco in [hwndBtnReprod, hwndBtnEmojis, hwndBtnAnexar, hwndBtnEnviar, hwndBtnGravar, hwndBtnAudioPc, hwndBtnDescartar] and
     foco notin botoesBarra():
    discard SetFocus(hwndEditMsg)

proc atalhoGravacao*(foco: HWND) =
  ## Ctrl+R: inicia a gravação; com ela em andamento, finaliza e já envia (mesmas regras e sons de antes).
  case estadoVoz
  of 0:
    pararMidiaChat()
    if iniciarGravacao():
      estadoVoz = 1
      atualizarMinhaPresenca()
      atualizarBarraVoz()
      # Gravando: o foco vai para Enviar, pronto para mandar com Enter.
      if hwndBtnEnviar != 0 and IsWindowVisible(hwndBtnEnviar) != 0: discard SetFocus(hwndBtnEnviar)
      return
  of 1:
    let arq = pararGravacao(true)
    if arq.len > 0:
      arqVoz = arq
      estadoVoz = 2
      atualizarMinhaPresenca()
      enviarVozRevisada()
    else:
      estadoVoz = 0
      atualizarMinhaPresenca()
      atualizarBarraVoz()
      falar(t("Gravação muito curta. Descartada.", "Recording too short. Discarded.", "Grabación demasiado corta. Descartada."))
  else:
    enviarVozRevisada()   # gravação pronta (veio do botão): Ctrl+R envia
  ajustarFocoVoz(foco)
