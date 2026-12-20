## Records voice messages: microphone, computer sound or chosen programs.

import std/os
import winim/lean, accessibility, app_log, sounds, i18n, opus_decoder, audio_native, audio_player

var
  gravando* = false
  gravacaoPausada* = false   ## gravação em pausa (Espaço): o microfone fica aberto mas nada é gravado

proc iniciarGravacao*(): bool =
  pararReproducao()
  if gravando: return false

  tocarSom(sGravacaoInicio)        # k69 antes de abrir o microfone (abrir leva alguns décimos de segundo)
  let res = start_miniaudio_capture()
  if res != 0:
    falar(t("Microfone indisponível.", "Microphone unavailable.", "Micrófono no disponible."))
    escreverLog("Áudio: falha ao iniciar a captura do microfone (código " & $res & ").")
    return false

  gravando = true
  gravacaoPausada = false
  falar(t("Gravando.", "Recording.", "Grabando."))
  true

proc iniciarGravacaoComputador*(comVoz: bool): bool =
  ## Loopback do computador. Com `comVoz`, mistura o microfone na mesma gravação.
  pararReproducao()
  if gravando: return false
  tocarSom(sGravacaoInicio)
  let res = start_miniaudio_loopback(if comVoz: 1 else: 0)
  if res < 0:
    falar(t("Não foi possível gravar o áudio do computador.",
      "Couldn't record the computer audio.", "No se pudo grabar el audio del equipo."))
    escreverLog("Áudio: falha ao iniciar o loopback (código " & $res & ").")
    return false
  gravando = true
  gravacaoPausada = false
  if not comVoz:
    falar(t("Gravando só o áudio do computador.", "Recording only the computer audio.", "Grabando solo el audio del equipo."))
  elif res == 1:
    falar(t("Microfone indisponível. Gravando só o áudio do computador.",
      "Microphone unavailable. Recording only the computer audio.",
      "Micrófono no disponible. Grabando solo el audio del equipo."))
  else:
    falar(t("Gravando o áudio do computador e a sua voz.",
      "Recording the computer audio and your voice.",
      "Grabando el audio del equipo y tu voz."))
  true

proc iniciarGravacaoAplicativos*(pids: openArray[uint32], comVoz: bool): bool =
  ## Só os processos marcados. Não cai no áudio do computador inteiro.
  if pids.len == 0: return false
  pararReproducao()
  if gravando: return false
  tocarSom(sGravacaoInicio)
  var lista = @pids
  let res = start_captura_processos(addr lista[0], lista.len.cint, if comVoz: 1 else: 0)
  if res < 0:
    falar(t("Não foi possível gravar só esses aplicativos.",
      "Couldn't record only those apps.", "No se pudo grabar solo esas aplicaciones."))
    escreverLog("Áudio: falha na captura por aplicativo (código " & $res & ").")
    return false
  gravando = true
  gravacaoPausada = false
  if not comVoz:
    falar(t("Gravando o áudio dos aplicativos escolhidos.",
      "Recording audio from the chosen apps.", "Grabando el audio de las aplicaciones elegidas."))
  elif res == 1:
    falar(t("Microfone indisponível. Gravando só o áudio dos aplicativos escolhidos.",
      "Microphone unavailable. Recording only audio from the chosen apps.",
      "Micrófono no disponible. Grabando solo el audio de las aplicaciones elegidas."))
  else:
    falar(t("Gravando o áudio dos aplicativos escolhidos e a sua voz.",
      "Recording audio from the chosen apps and your voice.",
      "Grabando el audio de las aplicaciones elegidas y tu voz."))
  true

proc pararGravacao*(enviar: bool, somEnvio = true): string =
  if not gravando: return ""
  var pcmData: pointer = nil
  let pcmSize = stop_miniaudio_capture(addr pcmData)
  gravando = false
  gravacaoPausada = false

  if not enviar or pcmSize < 320 or pcmData == nil:
    if pcmData != nil:
      mf_free_pcm(pcmData)
    return ""

  if somEnvio: tocarSom(sGravacaoEnvio)         # k67 na hora em que solta, antes de codificar (a codificação demora conforme o tamanho)
  # Nome único: uma gravação ainda na fila de envio (sem internet) não é sobrescrita pela próxima.
  let arqOgg = getTempDir() / ("zapacessivel_gravacao_" & $GetTickCount64() & ".ogg")
  if fileExists(arqOgg):
    try: removeFile(arqOgg)
    except Exception: discard

  let numSamples = pcmSize div csize_t(sizeof(int16))
  let res = gravar_pcm_para_ogg_opus(arqOgg.cstring, cast[ptr int16](pcmData), numSamples.csize_t, 48000, lz_cap_canais())
  
  mf_free_pcm(pcmData)

  if res != 0:
    escreverLog("Áudio: falha ao codificar Opus (código " & $res & ").")
    return ""

  return arqOgg

proc alternarPausaGravacao*(): bool =
  ## Espaço durante a gravação: pausa/retoma (o que for falado em pausa não entra no áudio).
  if not gravando: return false
  gravacaoPausada = not gravacaoPausada
  pause_miniaudio_capture(if gravacaoPausada: 1 else: 0)
  falar(if gravacaoPausada: t("Gravação pausada.", "Recording paused.", "Grabación en pausa.")
        else: t("Gravação retomada.", "Recording resumed.", "Grabación reanudada."))
  true
