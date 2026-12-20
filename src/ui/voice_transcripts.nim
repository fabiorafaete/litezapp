## Transcripts of voice messages, asked by the person or automatic.

import winim/lean
import std/[strutils, os, tables, sets]
import accessibility, winutil, wppapi, audio, message_tools, transcription, i18n
import chat_windows, media_state, message_rows, open_chat_state

proc atualizarEstadoTranscricaoUi(msgId, texto: string, emCurso: bool,
                                  anunciarConclusao: bool = false, erroTexto: string = "") =
  var achouNaLista = false
  for m in todasMsgs.mitems:
    if m.id == msgId:
      m.transcrevendo = emCurso
      if texto.len > 0: m.transcricao = texto
  for i in 0 ..< msgsAtuais.len:
    if msgsAtuais[i].id != msgId: continue
    achouNaLista = true
    msgsAtuais[i].transcrevendo = emCurso
    if texto.len > 0: msgsAtuais[i].transcricao = texto
    let r = linhaDaMsg(i)
    if r >= 0:
      let novaLinha = formatarLinhaCompleta(msgsAtuais[i])
      substituirLinha(r, novaLinha)
      if anunciarConclusao:
        if GetFocus() == hwndListMsg and indiceMsgSelecionada() == i:
          notifyWinEvent(EVENT_OBJECT_NAMECHANGE, hwndListMsg, OBJID_CLIENT, int32(r + 1))
          notifyWinEvent(EVENT_OBJECT_FOCUS, hwndListMsg, OBJID_CLIENT, int32(r + 1))
          if texto.len > 0 and not leitorDeTelaAtivo():
            falar(novaLinha, false)
        elif texto.len > 0:
          falar(t("Transcrição concluída: ", "Transcript ready: ", "Transcripción lista: ") & texto, false)
    break
  if anunciarConclusao:
    if erroTexto.len > 0:
      falar(erroTexto, false)
    elif not achouNaLista and texto.len > 0:
      falar(t("Transcrição concluída: ", "Transcript ready: ", "Transcripción lista: ") & texto, false)

proc transcreverMensagemSelecionada*() =
  ## Ctrl+T ou menu: transcreve sob demanda; se já houver transcrição, transcreve de novo com o
  ## modelo escolhido agora (útil depois de trocar a qualidade nas Configurações).
  if not transcricaoDisponivel():
    if not transcricaoAtivaNasConfigs():
      falar(t("Ative a transcrição em Configurações do aplicativo, aba Transcrições.", "Turn on transcription in App settings, Transcripts tab.", "Activa la transcripción en Ajustes de la aplicación, pestaña Transcripciones."))
    elif transcricaoOnlineEscolhida():
      falar(t("Falta a chave de API do serviço de transcrição. Coloque nas configurações de transcrição.",
              "The transcription service API key is missing. Add it in transcription settings.",
              "Falta la clave de API del servicio de transcripción. Agrégala en los ajustes de transcripción."))
    else:
      falar(t("O modelo de transcrição ainda não está disponível.", "The transcription model is not available yet.", "El modelo de transcripción todavía no está disponible."))
    return

  let idx = indiceMsgSelecionada()
  if idx < 0 or idx >= msgsAtuais.len: return
  let m = msgsAtuais[idx]
  if m.chave.len != 0 or m.id.len == 0 or not isVoice(m) or ehApagada(m):
    falar(t("Selecione uma mensagem de voz para transcrever.", "Select a voice message to transcribe.", "Selecciona un mensaje de voz para transcribir."))
    return

  if m.transcrevendo or transcricaoEmAndamento(m.id) or aguardandoAudioTranscricao.hasKey(m.id):
    falar(t("Transcrevendo...", "Transcribing...", "Transcribiendo..."))
    return

  atualizarEstadoTranscricaoUi(m.id, "", true)
  falar(t("Transcrevendo...", "Transcribing...", "Transcribiendo..."))

  let arq = caminhoCacheParaId(m.id)
  if arq.len > 0:
    if not solicitarTranscricao(m.id, chatAbertoId, arq, hwndPai):
      atualizarEstadoTranscricaoUi(m.id, "", false, true, t("Não foi possível iniciar a transcrição.", "Could not start transcription.", "No se pudo iniciar la transcripción."))
  else:
    aguardandoAudioTranscricao[m.id] = chatAbertoId
    enviarComando(CMD_PREFETCH_AUDIO, m.id)

proc aoVozRecebida*(payload: string) =
  ## EV_VOZ_RECEBIDA: mensagem de voz que acabou de chegar. Com "Transcrever automaticamente" marcado para esse
  ## tipo de conversa (Configurações, aba Transcrições), transcreve sem pedir; o texto fica salvo com a mensagem.
  let f = payload.split(SEP_CAMPO, 2)
  if f.len < 3 or f[0].len == 0: return
  let msgId = f[0]
  let chatId = f[1]
  if not transcreverSozinhoNasConfigs(chatId, grupo = f[2] == "1") or not transcricaoDisponivel(): return
  if transcricaoEmAndamento(msgId) or aguardandoAudioTranscricao.hasKey(msgId): return
  transcricoesAutomaticas.incl msgId
  atualizarEstadoTranscricaoUi(msgId, "", true)   # na conversa aberta, a linha mostra "transcrevendo"
  let arq = caminhoCacheParaId(msgId)
  if arq.len > 0:
    if not solicitarTranscricao(msgId, chatId, arq, hwndPai):
      transcricoesAutomaticas.excl msgId
      atualizarEstadoTranscricaoUi(msgId, "", false)
  else:
    aguardandoAudioTranscricao[msgId] = chatId
    enviarComando(CMD_PREFETCH_AUDIO, msgId)

proc aoAudioParaTranscricao*(msgId, caminho: string) =
  if not aguardandoAudioTranscricao.hasKey(msgId): return
  let chatOrig = aguardandoAudioTranscricao[msgId]
  aguardandoAudioTranscricao.del(msgId)
  let auto = msgId in transcricoesAutomaticas    # automática: o erro não é falado, só registrado
  if caminho.len > 0 and fileExists(caminho):
    if not solicitarTranscricao(msgId, chatOrig, caminho, hwndPai):
      transcricoesAutomaticas.excl msgId
      atualizarEstadoTranscricaoUi(msgId, "", false, not auto, t("Não foi possível iniciar a transcrição.", "Could not start transcription.", "No se pudo iniciar la transcripción."))
  else:
    transcricoesAutomaticas.excl msgId
    if auto: escreverLog("TRANSCRICAO AUTO: áudio não baixou " & msgId)
    atualizarEstadoTranscricaoUi(msgId, "", false, not auto, t("Não foi possível baixar este áudio para transcrever.", "Could not download this audio to transcribe.", "No se pudo descargar este audio para transcribir."))

proc tratarResultadosTranscricao*() =
  var res: ResultadoTranscricao
  while proximoResultadoTranscricao(res):
    # Automática: o texto só é falado se a mensagem está na conversa aberta; fora dela fica salvo, em silêncio.
    let auto = res.msgId in transcricoesAutomaticas
    transcricoesAutomaticas.excl res.msgId
    var naTela = false
    for m in msgsAtuais:
      if m.id == res.msgId: naTela = true
    if res.ok and res.texto.len > 0:
      atualizarEstadoTranscricaoUi(res.msgId, res.texto, false, not auto or naTela)
    else:
      let msgErro = if res.erro.len > 0: res.erro else: t("Não foi possível transcrever o áudio.", "Could not transcribe the audio.", "No se pudo transcribir el audio.")
      if auto: escreverLog("TRANSCRICAO AUTO: " & res.msgId & " " & msgErro)
      atualizarEstadoTranscricaoUi(res.msgId, "", false, not auto, msgErro)
