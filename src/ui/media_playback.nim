## Audio files and videos of the chat, played by libmpv. Voice messages are in voice_playback.

import winim/lean
import std/json
import accessibility, wppapi, audio, message_tools, media_player, media_rules, i18n
import chat_layout, chat_windows, media_state, message_rows, open_chat_state, voice_playback
from link_rules import abrirArquivoMidia

proc startMediaFromFile(msgId, caminho: string) =
  mediaAwaitingId = ""
  var cm = mcNenhuma
  for m in shownMessages:
    if m.id == msgId:
      cm = mediaClassOf(m)
      break
  if not usaLibMpv(cm) or caminho.len == 0:
    refreshMediaRow(msgId)
    return
  let video = cm == mcVideo
  if video: placeVideoPanel()
  var erro = ""
  if not playMedia(caminho, video, hwndVideoPanel, erro):
    mediaMessageId = ""
    discard ShowWindow(hwndVideoPanel, SW_HIDE)
    refreshMediaRow(msgId)
    falar(t("Erro ao reproduzir: ", "Playback error: ", "Error al reproducir: ") & erro)
    return
  mediaMessageId = msgId
  discard ShowWindow(hwndVideoPanel, if video: SW_SHOW else: SW_HIDE)
  if cm == mcAudio: reportAudioPlayed(msgId)
  refreshMediaRow(msgId)
  announcePlayback(paused = false)

proc playMediaMessage*(m: MsgUi) =
  ## Enter na mensagem de áudio/vídeo: Reproduzir -> Pausar -> Reproduzir (pausa sem recriar nada).
  if not isMpvMedia(m): return
  if mediaMessageId == m.id and midiaCarregada():
    let paused = togglePause()
    refreshMediaRow(m.id)
    announcePlayback(paused)
    return
  if mediaAwaitingId == m.id:   # ainda baixando: Enter desiste
    stopChatMedia()
    announceDownloadCancelled()
    return
  stopChatMedia()
  # Uma fonte de som por vez: a voz (e a fila de vozes) do miniaudio para.
  awaitingDownloadId = ""
  filaAudios.setLen(0)
  indiceFilaAtual = -1
  pararReproducao()
  refreshPlayButton()
  usarVelocidadeSalva()
  let arqCache = caminhoCacheParaId(m.id)
  if arqCache.len > 0:
    startMediaFromFile(m.id, arqCache)
    return
  mediaAwaitingId = m.id
  mediaWaitingSince = int64(GetTickCount64())
  mediaWaitAnnounced = false
  refreshMediaRow(m.id)
  enviarComando(CMD_BAIXAR_AUDIO, m.id)

proc onChatMediaReady*(msgId, caminho: string): bool =
  ## EV_AUDIO_PRONTO: true se o arquivo era da mensagem de áudio/vídeo que esperava o download.
  if msgId.len == 0 or msgId != mediaAwaitingId: return false
  startMediaFromFile(msgId, caminho)
  true

proc onChatMediaError*(msgId: string) =
  ## The download that the message was waiting for failed: a linha volta a "Reproduzir ...".
  if msgId.len == 0 or msgId != mediaAwaitingId: return
  let id = mediaAwaitingId
  mediaAwaitingId = ""
  refreshMediaRow(id)

proc onChatMediaEvent*() =
  ## WM_MIDIA_CHAT (a libmpv avisou): no fim ou erro, para tudo e libera a memória da libmpv.
  case processarEventosMidia()
  of fmNada: discard
  of fmTerminou: stopChatMedia()
  of fmErro:
    stopChatMedia()
    falar(t("Erro ao reproduzir a mídia.", "Couldn't play the media.", "Error al reproducir el archivo."))

proc handleMediaKey*(wParam: WPARAM, foco: HWND, ctrlOn, shiftOn, altOn: bool): bool =
  ## Atalhos só enquanto há mensagem de áudio/vídeo carregada; fora disso as setas seguem como sempre.
  ## Nos campos de texto, Shift/Ctrl+setas continuam selecionando e movendo o cursor.
  if not midiaCarregada() or altOn or foco == hwndEditMessage or foco == hwndEditSearch: return false
  if shiftOn and wParam in [VK_RIGHT.WPARAM, VK_LEFT.WPARAM]:
    let passo = if ctrlOn: 30.0 else: 5.0
    seekRelative(if wParam == VK_RIGHT: passo else: -passo)
    return true
  if ctrlOn and not shiftOn and wParam in [VK_UP.WPARAM, VK_DOWN.WPARAM]:
    falar(t("Volume ", "Volume ", "Volumen ") & $adjustVolume(if wParam == VK_UP: 5 else: -5) & "%")
    return true
  if foco == hwndMessageList and not ctrlOn and wParam == ord('V').WPARAM:
    falar(mudarVelocidadeMidia(if shiftOn: -1 else: 1))
    return true
  if foco == hwndMessageList and not ctrlOn and not shiftOn:
    if wParam == ord('T').WPARAM:
      let t = textoPosicaoMidia()
      if t.len > 0: falar(t)
      return true
  false

proc onMediaReady*(payload: string) =
  try:
    let resposta = parseJson(payload)
    if resposta{"status"}.getStr() != "success":
      falar(resposta{"message"}.getStr(t("Não consegui preparar a prévia desta mídia.", "Could not prepare this media preview.", "No pude preparar la vista previa de este archivo.")))
      return
    let caminho = resposta{"response", "path"}.getStr()
    if caminho.len == 0:
      falar(t("O WhatsApp não retornou o arquivo para visualização.", "WhatsApp did not return the file to view.", "WhatsApp no devolvió el archivo para verlo."))
      return
    let abriu = abrirArquivoMidia(hwndChatParent, caminho)
    if abriu.ok: falar(t("Mídia aberta no aplicativo padrão.", "Media opened in the default app.", "Archivo abierto en la aplicación predeterminada."))
    else: falar(abriu.mensagem)
  except CatchableError:
    falar(t("Não consegui interpretar o resultado da prévia de mídia.", "Could not read the media preview result.", "No pude interpretar el resultado de la vista previa."))
