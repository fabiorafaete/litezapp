## Plays the video of a link (YouTube, TikTok, Instagram...) inside the chat.

import winim/lean
import std/[strutils, tables]
import accessibility, wppapi, audio, message_tools, status_webvideo, status_reply, media_player, player_rules,
  web_video, video_title_fetcher, i18n
import chat_layout, chat_windows, link_video_rows, media_state, message_history, message_rows, open_chat_state,
  voice_playback
from config import nil

proc storeVideoTitle*(url, titulo: string) =
  if knownTitles.getOrDefault(url) == titulo: return
  knownTitles[url] = titulo
  enviarComando(CMD_TITULO_VIDEO, url & SEP_CAMPO & titulo.replace($SEP_CAMPO, " "))
  if url != webVideoUrl: refreshVideoButtons(url = url)   # no vídeo aberto, entra na próxima troca do rótulo

proc onVideoTitle*() =
  ## WM_TITULO_VIDEO: troca só o rótulo do botão, se o link ainda estiver na tela.
  var r: TituloVideo
  while proximoTituloVideo(r): storeVideoTitle(r.url, r.titulo)

proc announceWebVideo() =
  ## Once per change: the same state comes from the key and, next, from the page.
  let state = estadoVideoWeb()
  if state == webVideoSpoken: return
  webVideoSpoken = state
  case state
  of vwCarregando: falar(t("Carregando.", "Loading.", "Cargando."))
  of vwTocando: announcePlayback(paused = false)
  of vwPausado: announcePlayback(paused = true)
  else: discard

proc playLinkVideo(m: MsgUi, v: InfoVideo) =
  ## Botão do vídeo: Reproduzir -> Pausar -> Reproduzir. O estado é falado por announceWebVideo.
  if webVideoMessageId == m.id and webVideoUrl == v.urlPagina:
    if estadoVideoWeb() in {vwTocando, vwPausado}:
      alternarVideoWeb()
      refreshVideoButtons(msgId = m.id)
      announceWebVideo()
    return                       # ainda carregando: um segundo Enter não desfaz o primeiro
  # Uma fonte de som por vez: o outro vídeo, a mensagem de áudio e a voz param antes.
  stopChatMedia()
  pararVideoWebStatus()          # o player é um só: o vídeo de link de um Status também para
  atualizarBotoesPlayerStatus()
  awaitingDownloadId = ""
  filaAudios.setLen(0)
  indiceFilaAtual = -1
  pararReproducao()
  refreshPlayButton()
  placeVideoPanel()
  discard ShowWindow(hwndVideoPanel, SW_SHOWNA)
  if not iniciarVideoWeb(v, hwndVideoPanel, hwndChatParent):
    discard ShowWindow(hwndVideoPanel, SW_HIDE)
    falar(t("Erro ao reproduzir: o componente de vídeo do Windows (Microsoft Edge WebView2) não está disponível.",
            "Playback error: the Windows video component (Microsoft Edge WebView2) is not available.",
            "Error al reproducir: el componente de video de Windows (Microsoft Edge WebView2) no está disponible."))
    return
  webVideoMessageId = m.id
  webVideoUrl = v.urlPagina
  refreshVideoButtons(msgId = m.id)
  announceWebVideo()

proc chooseVideo(m: MsgUi, videos: seq[InfoVideo]): int =
  ## More than one video in the message: a menu with their names. -1 = closed without choosing.
  let menu = CreatePopupMenu()
  if menu == 0: return -1
  for i, v in videos:
    discard AppendMenuW(menu, MF_STRING, UINT_PTR(i + 1), newWideCString(videoLabel(m, v).replace("&", "&&")))
  var rc: RECT
  discard GetWindowRect(hwndMessageList, rc.addr)
  result = TrackPopupMenu(menu, TPM_RETURNCMD or TPM_NONOTIFY, rc.left + 20, rc.top + 20, 0, hwndChatParent, nil).int - 1
  discard DestroyMenu(menu)
  discard SetFocus(hwndMessageList)

proc activateVideo*(): bool =
  ## Enter, Space or double click on a message: true if it has a link video, which plays or pauses.
  let i = selectedMessageIndex()
  if i < 0 or i >= shownMessages.len: return false
  let m = shownMessages[i]
  let videos = videosOfMessage(m)
  if videos.len == 0: return false
  var chosen = if videos.len == 1: 0 else: -1
  if webVideoMessageId == m.id:          # one of them is already open: the same key pauses and resumes it
    for k, v in videos:
      if v.urlPagina == webVideoUrl: chosen = k
  if chosen < 0: chosen = chooseVideo(m, videos)
  if chosen >= 0 and chosen < videos.len: playLinkVideo(m, videos[chosen])
  true

proc onWebVideoEvent*() =
  ## WM_VIDEO_WEB: o player mudou de estado sozinho (começou, terminou, falhou) ou a página trouxe o título.
  let titulo = tomarTituloDaPagina()
  if titulo.len > 0 and webVideoUrl.len > 0: storeVideoTitle(webVideoUrl, titulo)
  if webVideoUrl.len == 0: return
  case estadoVideoWeb()
  of vwTerminou: stopLinkVideo()
  of vwFalhou:
    stopLinkVideo()
    falar(t("Erro. Não foi possível reproduzir este vídeo.", "Error. Couldn't play this video.",
            "Error. No se pudo reproducir este video."))
  of vwTocando, vwPausado:
    refreshVideoButtons(msgId = webVideoMessageId)
    announceWebVideo()
  else: discard                  # carregando: o título novo entra junto com "Pausar"

proc handleWebVideoKey*(wParam: WPARAM, foco: HWND, ctrlOn, shiftOn, altOn: bool): bool =
  ## Mesmos atalhos da mensagem de áudio/vídeo, só enquanto há vídeo de link aberto.
  ## Nos campos de texto, Shift/Ctrl+setas continuam selecionando e movendo o cursor.
  if not videoWebAtivo() or webVideoUrl.len == 0 or altOn or foco == hwndEditMessage or foco == hwndEditSearch: return false
  if shiftOn and wParam in [VK_RIGHT.WPARAM, VK_LEFT.WPARAM]:
    let passo = if ctrlOn: 30 else: 5
    saltarVideoWeb(if wParam == VK_RIGHT: passo else: -passo)
    return true
  if ctrlOn and not shiftOn and wParam in [VK_UP.WPARAM, VK_DOWN.WPARAM]:
    falar(t("Volume ", "Volume ", "Volumen ") & $ajustarVolumeVideoWeb(if wParam == VK_UP: 5 else: -5) & "%")
    return true
  if foco == hwndMessageList and not ctrlOn and not shiftOn and wParam == ord('T').WPARAM:
    let p = posicaoVideoWeb()
    if p.tempo >= 0:
      falar(tempoTexto(p.tempo) & (if p.duracao > 0: t(" de ", " of ", " de ") & tempoTexto(p.duracao) else: ""))
    return true
  false

proc applyInlineVideoSetting() =
  ## A opção mudou em Configurações: os botões aparecem ou somem já na conversa aberta.
  if not config.videoNaConversa():
    stopLinkVideo()
    pararVideoWebStatus()        # a mesma chave vale para o vídeo de link dos Status
    atualizarBotoesPlayerStatus()
    esquecerPedidosTitulo()
  if shownMessages.len == 0: return
  let i = selectedMessageIndex()
  rebuildMessageList(loadedMessages.len - shownMessages.len, (if i >= 0: shownMessages[i].id else: ""), false)

config.aoMudarVideoNaConversa(applyInlineVideoSetting)
