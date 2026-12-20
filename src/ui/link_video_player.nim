## Plays the video of a link (YouTube, TikTok, Instagram...) inside the chat.

import winim/lean
import std/[strutils, tables]
import accessibility, wppapi, audio, message_tools, status_webvideo, status_reply, media_player, player_rules,
  web_video, video_title_fetcher, i18n
import chat_layout, chat_windows, link_video_rows, media_state, message_history, message_rows, open_chat_state,
  voice_playback
from config import nil

proc guardarTituloVideo*(url, titulo: string) =
  if titulosConhecidos.getOrDefault(url) == titulo: return
  titulosConhecidos[url] = titulo
  enviarComando(CMD_TITULO_VIDEO, url & SEP_CAMPO & titulo.replace($SEP_CAMPO, " "))
  if url != videoWebUrl: atualizarBotoesVideo(url = url)   # no vídeo aberto, entra na próxima troca do rótulo

proc aoTituloVideo*() =
  ## WM_TITULO_VIDEO: troca só o rótulo do botão, se o link ainda estiver na tela.
  var r: TituloVideo
  while proximoTituloVideo(r): guardarTituloVideo(r.url, r.titulo)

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

proc reproduzirVideoDeLink(m: MsgUi, v: InfoVideo) =
  ## Botão do vídeo: Reproduzir -> Pausar -> Reproduzir. O estado é falado por announceWebVideo.
  if videoWebMsgId == m.id and videoWebUrl == v.urlPagina:
    if estadoVideoWeb() in {vwTocando, vwPausado}:
      alternarVideoWeb()
      atualizarBotoesVideo(msgId = m.id)
      announceWebVideo()
    return                       # ainda carregando: um segundo Enter não desfaz o primeiro
  # Uma fonte de som por vez: o outro vídeo, a mensagem de áudio e a voz param antes.
  pararMidiaChat()
  pararVideoWebStatus()          # o player é um só: o vídeo de link de um Status também para
  atualizarBotoesPlayerStatus()
  msgIdAguardandoDownload = ""
  filaAudios.setLen(0)
  indiceFilaAtual = -1
  pararReproducao()
  atualizarBotaoReproduzir()
  posicionarPainelVideo()
  discard ShowWindow(hwndPainelVideo, SW_SHOWNA)
  if not iniciarVideoWeb(v, hwndPainelVideo, hwndPai):
    discard ShowWindow(hwndPainelVideo, SW_HIDE)
    falar(t("Erro ao reproduzir: o componente de vídeo do Windows (Microsoft Edge WebView2) não está disponível.",
            "Playback error: the Windows video component (Microsoft Edge WebView2) is not available.",
            "Error al reproducir: el componente de video de Windows (Microsoft Edge WebView2) no está disponible."))
    return
  videoWebMsgId = m.id
  videoWebUrl = v.urlPagina
  atualizarBotoesVideo(msgId = m.id)
  announceWebVideo()

proc acionarBotaoVideo*(): bool =
  ## Enter, Espaço ou clique duplo na linha selecionada: true se ela era um botão de vídeo.
  let r = SendMessageW(hwndListMsg, LB_GETCURSEL, 0, 0).int
  let k = posicaoBotaoVideo(r)
  if k < 0: return false
  let m = msgsAtuais[linhaMsg[r]]
  let vs = videosDaMsg(m)
  if k < vs.len: reproduzirVideoDeLink(m, vs[k])
  true

proc aoEventoVideoWeb*() =
  ## WM_VIDEO_WEB: o player mudou de estado sozinho (começou, terminou, falhou) ou a página trouxe o título.
  let titulo = tomarTituloDaPagina()
  if titulo.len > 0 and videoWebUrl.len > 0: guardarTituloVideo(videoWebUrl, titulo)
  if videoWebUrl.len == 0: return
  case estadoVideoWeb()
  of vwTerminou: pararVideoDeLink()
  of vwFalhou:
    pararVideoDeLink()
    falar(t("Erro. Não foi possível reproduzir este vídeo.", "Error. Couldn't play this video.",
            "Error. No se pudo reproducir este video."))
  of vwTocando, vwPausado:
    atualizarBotoesVideo(msgId = videoWebMsgId)
    announceWebVideo()
  else: discard                  # carregando: o título novo entra junto com "Pausar"

proc tratarTeclaVideoWeb*(wParam: WPARAM, foco: HWND, ctrlOn, shiftOn, altOn: bool): bool =
  ## Mesmos atalhos da mensagem de áudio/vídeo, só enquanto há vídeo de link aberto.
  ## Nos campos de texto, Shift/Ctrl+setas continuam selecionando e movendo o cursor.
  if not videoWebAtivo() or videoWebUrl.len == 0 or altOn or foco == hwndEditMsg or foco == hwndEditBusca: return false
  if shiftOn and wParam in [VK_RIGHT.WPARAM, VK_LEFT.WPARAM]:
    let passo = if ctrlOn: 30 else: 5
    saltarVideoWeb(if wParam == VK_RIGHT: passo else: -passo)
    return true
  if ctrlOn and not shiftOn and wParam in [VK_UP.WPARAM, VK_DOWN.WPARAM]:
    falar(t("Volume ", "Volume ", "Volumen ") & $ajustarVolumeVideoWeb(if wParam == VK_UP: 5 else: -5) & "%")
    return true
  if foco == hwndListMsg and not ctrlOn and not shiftOn and wParam == ord('T').WPARAM:
    let p = posicaoVideoWeb()
    if p.tempo >= 0:
      falar(tempoTexto(p.tempo) & (if p.duracao > 0: t(" de ", " of ", " de ") & tempoTexto(p.duracao) else: ""))
    return true
  false

proc aplicarVideoNaConversa() =
  ## A opção mudou em Configurações: os botões aparecem ou somem já na conversa aberta.
  if not config.videoNaConversa():
    pararVideoDeLink()
    pararVideoWebStatus()        # a mesma chave vale para o vídeo de link dos Status
    atualizarBotoesPlayerStatus()
    esquecerPedidosTitulo()
  if msgsAtuais.len == 0: return
  let i = indiceMsgSelecionada()
  reconstruirLista(todasMsgs.len - msgsAtuais.len, (if i >= 0: msgsAtuais[i].id else: ""), false)

config.aoMudarVideoNaConversa(aplicarVideoNaConversa)
