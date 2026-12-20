## Prepares the audio when the program opens and releases it when it closes.

import winim/lean, app_log, sounds, opus_decoder, audio_devices, audio_effects, audio_engine, audio_native, audio_player,
  audio_recorder

proc preaquecerMotorAudio*() =
  discard garantirEngineAudio()
  tocadorSistema = tocarEfeitoSistema      # sons nativos (k70, k69, k67, new-message-1, k4q) tocam por aqui
  tocadorLoop = tocarEfeitoLoop            # tom de chamada e toque da ligação recebida
  pararTocadorLoop = pararEfeitoLoop
  tocadorPrevia = tocarEfeitoPrevia        # prévia dos sons nas Configurações
  pararTocadorPrevia = pararEfeitoPrevia
  pcmEfeitosPreCarregar()

proc encerrarMotorAudio*() =
  try:
    if gravando:
      var pcmSobra: pointer = nil
      discard stop_miniaudio_capture(addr pcmSobra)
      if pcmSobra != nil:
        mf_free_pcm(pcmSobra)
      gravando = false
    pararTesteMicrofone()   # não deixa o microfone aberto se a janela de Configurações não fechou
    pararReproducao()
    liberarEfeitosSistema()
    if engineOk and enginePtr != nil:
      ma_engine_uninit(enginePtr)
      c_free_engine(enginePtr)
      enginePtr = nil
      engineOk = false
  except Exception:
    registrarExcecao("Erro ao encerrar o motor de áudio")
