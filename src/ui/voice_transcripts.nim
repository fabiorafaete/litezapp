## Transcripts of voice messages and audio, asked by the person or automatic (only voice messages).

import winim/lean
import std/[strutils, os, tables, sets]
import db_transcripts, accessibility, winutil, wppapi, audio, message_tools, transcription, i18n
import chat_windows, media_state, message_rows, open_chat_state

proc refreshTranscriptState(msgId, texto: string, emCurso: bool,
                                  anunciarConclusao: bool = false, erroTexto: string = "") =
  var achouNaLista = false
  for m in loadedMessages.mitems:
    if m.id == msgId:
      m.transcrevendo = emCurso
      if texto.len > 0: m.transcricao = texto
  for i in 0 ..< shownMessages.len:
    if shownMessages[i].id != msgId: continue
    achouNaLista = true
    shownMessages[i].transcrevendo = emCurso
    if texto.len > 0: shownMessages[i].transcricao = texto
    let r = rowOfMessage(i)
    if r >= 0:
      let novaLinha = fullRowText(shownMessages[i])
      replaceRow(r, novaLinha)
      if anunciarConclusao:
        if GetFocus() == hwndMessageList and selectedMessageIndex() == i:
          notifyWinEvent(EVENT_OBJECT_NAMECHANGE, hwndMessageList, OBJID_CLIENT, int32(r + 1))
          notifyWinEvent(EVENT_OBJECT_FOCUS, hwndMessageList, OBJID_CLIENT, int32(r + 1))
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

proc transcribeSelectedMessage*() =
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

  let idx = selectedMessageIndex()
  if idx < 0 or idx >= shownMessages.len: return
  let m = shownMessages[idx]
  if m.chave.len != 0 or m.id.len == 0 or not canHaveTranscript(m) or ehApagada(m):
    falar(t("Selecione uma mensagem de voz ou um áudio para transcrever.", "Select a voice message or audio to transcribe.", "Selecciona un mensaje de voz o un audio para transcribir."))
    return

  if m.transcrevendo or transcricaoEmAndamento(m.id) or awaitingTranscriptAudio.hasKey(m.id):
    falar(t("Transcrevendo...", "Transcribing...", "Transcribiendo..."))
    return

  refreshTranscriptState(m.id, "", true)
  falar(t("Transcrevendo...", "Transcribing...", "Transcribiendo..."))

  let arq = caminhoCacheParaId(m.id)
  if arq.len > 0:
    if not solicitarTranscricao(m.id, openChatId, arq, hwndChatParent):
      refreshTranscriptState(m.id, "", false, true, t("Não foi possível iniciar a transcrição.", "Could not start transcription.", "No se pudo iniciar la transcripción."))
  else:
    awaitingTranscriptAudio[m.id] = openChatId
    enviarComando(CMD_PREFETCH_AUDIO, m.id)

var
  pendingResumed = false   ## what was left from the last time is already in the queue
  notDownloaded = initTable[string, string]()   ## msgId -> chatId, automatic: tried again in the next connection

proc transcribeInBackground(msgId, chatId: string) =
  ## Without announcing errors. The text stays saved with the message.
  if transcricaoEmAndamento(msgId) or awaitingTranscriptAudio.hasKey(msgId): return
  automaticTranscripts.incl msgId
  refreshTranscriptState(msgId, "", true)   # na conversa aberta, a linha mostra "transcrevendo"
  let arq = caminhoCacheParaId(msgId)
  if arq.len > 0:
    if not solicitarTranscricao(msgId, chatId, arq, hwndChatParent):
      automaticTranscripts.excl msgId
      refreshTranscriptState(msgId, "", false)
  else:
    awaitingTranscriptAudio[msgId] = chatId
    enviarComando(CMD_PREFETCH_AUDIO, msgId)

proc onVoiceReceived*(payload: string) =
  ## EV_VOZ_RECEBIDA: mensagem de voz que acabou de chegar. Com "Transcrever automaticamente" marcado para esse
  ## tipo de conversa (Configurações, aba Transcrições), transcreve sem pedir; o texto fica salvo com a mensagem.
  let f = payload.split(SEP_CAMPO, 2)
  if f.len < 3 or f[0].len == 0: return
  let msgId = f[0]
  let chatId = f[1]
  if not transcreverSozinhoNasConfigs(chatId, grupo = f[2] == "1") or not transcricaoDisponivel(): return
  transcribeInBackground(msgId, chatId)

proc resumePendingTranscripts*() =
  ## Connected: goes on with what was left when the program closed, and with what the connection did not let download.
  if not transcricaoDisponivel(): return
  let again = notDownloaded
  notDownloaded.clear()
  for msgId, chatId in again: transcribeInBackground(msgId, chatId)
  if pendingResumed: return
  pendingResumed = true
  for (msgId, chatId) in pendingTranscripts(): transcribeInBackground(msgId, chatId)

proc stopTranscripts*(waitMs = 3_000) =
  ## The program is closing: stops at once and keeps what was left for the next time.
  var left = encerrarTranscricao(waitMs)
  for msgId in awaitingTranscriptAudio.keys: left.add msgId
  for msgId in notDownloaded.keys: left.add msgId
  if left.len > 0 or pendingResumed: discard savePendingTranscripts(left, keepOld = not pendingResumed)

proc onAudioForTranscript*(msgId, caminho: string) =
  if not awaitingTranscriptAudio.hasKey(msgId): return
  let chatOrig = awaitingTranscriptAudio[msgId]
  awaitingTranscriptAudio.del(msgId)
  let auto = msgId in automaticTranscripts    # automática: o erro não é falado, só registrado
  if caminho.len > 0 and fileExists(caminho):
    if not solicitarTranscricao(msgId, chatOrig, caminho, hwndChatParent):
      automaticTranscripts.excl msgId
      refreshTranscriptState(msgId, "", false, not auto, t("Não foi possível iniciar a transcrição.", "Could not start transcription.", "No se pudo iniciar la transcripción."))
  else:
    automaticTranscripts.excl msgId
    if auto:
      escreverLog("TRANSCRICAO AUTO: áudio não baixou " & msgId)
      notDownloaded[msgId] = chatOrig
    refreshTranscriptState(msgId, "", false, not auto, t("Não foi possível baixar este áudio para transcrever.", "Could not download this audio to transcribe.", "No se pudo descargar este audio para transcribir."))

proc handleTranscriptResults*() =
  var res: ResultadoTranscricao
  while proximoResultadoTranscricao(res):
    # Automática: o texto só é falado se a mensagem está na conversa aberta; fora dela fica salvo, em silêncio.
    let auto = res.msgId in automaticTranscripts
    automaticTranscripts.excl res.msgId
    var naTela = false
    for m in shownMessages:
      if m.id == res.msgId: naTela = true
    if res.ok and res.texto.len > 0:
      refreshTranscriptState(res.msgId, res.texto, false, not auto or naTela)
    else:
      let msgErro = if res.erro.len > 0: res.erro else: t("Não foi possível transcrever o áudio.", "Could not transcribe the audio.", "No se pudo transcribir el audio.")
      if auto: escreverLog("TRANSCRICAO AUTO: " & res.msgId & " " & msgErro)
      refreshTranscriptState(res.msgId, "", false, not auto, msgErro)
