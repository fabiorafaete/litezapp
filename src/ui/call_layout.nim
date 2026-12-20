## Size and position of the call window: compact for voice, larger with the stage when there is video.

import winim/lean
import call_state, chamadas, somdopc, videochamada
from neonize_ffi import neonizeAdicionarParticipanteDisponivel

const
  WAITING_BUTTON_HEIGHT = 34
  WAITING_HEIGHT = 90             ## lista "Aguardando aprovação"
  WAITING_EXTRA_HEIGHT = WAITING_HEIGHT + 46 + 34 + 10   ## o que ela soma à janela compacta (rótulo, lista, botões e espaço)
  WIDTH_3_BUTTONS = 640   ## compacta com três botões lado a lado (câmera ou som do PC)
  WIDTH_4_BUTTONS = 800   ## compacta com quatro botões lado a lado
  WIDTH_5_BUTTONS = 900    ## compacta com cinco botões (câmera, som do PC e adicionar participante)
  WIDTH_6_BUTTONS = 1040    ## compacta com seis botões (mais levantar a mão)
  HEIGHT_WITH_LIST = 400     ## compacta com a lista de participantes
  LIST_HEIGHT = 120
  LIST_WIDTH_VIDEO = 220      ## no vídeo, a lista fica à direita do palco
  VIDEO_WIDTH = 800
  VIDEO_HEIGHT = 600
  BUTTON_HEIGHT = 64

var
  compactWidth = WIDTH_2_BUTTONS
  compactHeight = HEIGHT_COMPACT

proc cornerPosition*(w, h: int32): tuple[x, y: int32] =
  var areaTrab = RECT(left: 0, top: 0, right: GetSystemMetrics(SM_CXSCREEN), bottom: GetSystemMetrics(SM_CYSCREEN))
  discard SystemParametersInfoW(SPI_GETWORKAREA, 0, addr areaTrab, 0)
  result.x = max(areaTrab.left, areaTrab.right - w - 16)
  result.y = max(areaTrab.top, areaTrab.bottom - h - 16)

proc allButtons*(): array[6, HWND] =
  ## Todos os botões, na ordem do Tab (padrão do WhatsApp): microfone (ou Atender), câmera, som do PC,
  ## adicionar participante, levantar a mão e, por último, encerrar (ou Recusar).
  [mainButton, cameraButton, pcSoundButton, addButton, handButton, endButton]

proc tabStops*(): seq[HWND] =
  ## Ordem do Tab: aguardando aprovação (a lista, Aprovar e Recusar), participantes e os botões.
  for h in [waitingList, approveButton, declineButton, participantsList]:
    if isShown(h): result.add h
  for h in allButtons():
    if isShown(h): result.add h

proc layoutWindow*() =
  ## Posição de tudo a partir do tamanho atual da janela (WM_SIZE): compacto (voz) ou com o palco (vídeo).
  if not windowCreated: return
  var rc: RECT
  discard GetClientRect(callWindow, addr rc)
  let w = int(rc.right)
  let h = int(rc.bottom)
  var yBotoes: int
  if videoMode:
    yBotoes = max(140, h - BUTTON_HEIGHT - 12)
    let topoPalco = 70
    let altPalco = max(40, yBotoes - 36 - topoPalco)
    let largLista = if hasParticipants() or hasWaiting(): LIST_WIDTH_VIDEO + 12 else: 0
    let largPalco = w - 32 - largLista
    var topoLista = topoPalco
    if hasWaiting():
      discard MoveWindow(waitingLabel, int32(w - 16 - LIST_WIDTH_VIDEO), int32(topoLista), LIST_WIDTH_VIDEO, 24, TRUE)
      discard MoveWindow(waitingList, int32(w - 16 - LIST_WIDTH_VIDEO), int32(topoLista + 26), LIST_WIDTH_VIDEO, WAITING_HEIGHT, TRUE)
      let meio = (LIST_WIDTH_VIDEO - 8) div 2
      discard MoveWindow(approveButton, int32(w - 16 - LIST_WIDTH_VIDEO), int32(topoLista + 30 + WAITING_HEIGHT), int32(meio), WAITING_BUTTON_HEIGHT, TRUE)
      discard MoveWindow(declineButton, int32(w - 16 - LIST_WIDTH_VIDEO + meio + 8), int32(topoLista + 30 + WAITING_HEIGHT), int32(meio), WAITING_BUTTON_HEIGHT, TRUE)
      topoLista += 26 + WAITING_HEIGHT + 4 + WAITING_BUTTON_HEIGHT + 10
    if hasParticipants():
      discard MoveWindow(participantsLabel, int32(w - 16 - LIST_WIDTH_VIDEO), int32(topoLista), LIST_WIDTH_VIDEO, 24, TRUE)
      discard MoveWindow(participantsList, int32(w - 16 - LIST_WIDTH_VIDEO), int32(topoLista + 26), LIST_WIDTH_VIDEO,
                         int32(max(40, altPalco - 26 - (topoLista - topoPalco))), TRUE)
    discard MoveWindow(titleLabel, 16, 6, int32(w - 32), 30, TRUE)
    discard MoveWindow(statusLabel, 16, 38, int32(w - 32), 28, TRUE)
    discard MoveWindow(videoPanel, 16, int32(topoPalco), int32(largPalco), int32(altPalco), TRUE)
    let lp = largPalco * 22 div 100
    let ap = lp * 9 div 16
    discard SetWindowPos(ownVideoPanel, HWND_TOP, int32(16 + largPalco - lp - 10), int32(topoPalco + altPalco - ap - 10),
                         int32(lp), int32(ap), SWP_NOACTIVATE)
    discard MoveWindow(hintLabel, 16, int32(yBotoes - 32), int32(w - 32), 28, TRUE)
  else:
    yBotoes = 120
    var y = 112
    discard MoveWindow(titleLabel, 20, 16, int32(w - 40), 56, TRUE)
    discard MoveWindow(statusLabel, 20, 76, int32(w - 40), 30, TRUE)
    if hasWaiting():
      discard MoveWindow(waitingLabel, 20, int32(y), int32(w - 40), 24, TRUE)
      discard MoveWindow(waitingList, 20, int32(y + 26), int32(w - 40), WAITING_HEIGHT, TRUE)
      let meio = (w - 40 - 12) div 2
      discard MoveWindow(approveButton, 20, int32(y + 30 + WAITING_HEIGHT), int32(meio), WAITING_BUTTON_HEIGHT, TRUE)
      discard MoveWindow(declineButton, int32(32 + meio), int32(y + 30 + WAITING_HEIGHT), int32(meio), WAITING_BUTTON_HEIGHT, TRUE)
      y += 26 + WAITING_HEIGHT + 4 + WAITING_BUTTON_HEIGHT + 10
      yBotoes = y
    if hasParticipants():
      discard MoveWindow(participantsLabel, 20, int32(y), int32(w - 40), 24, TRUE)
      discard MoveWindow(participantsList, 20, int32(y + 26), int32(w - 40), LIST_HEIGHT, TRUE)
      yBotoes = y + 26 + LIST_HEIGHT + 12
    discard MoveWindow(hintLabel, 20, int32(yBotoes + BUTTON_HEIGHT + 16), int32(w - 40), 56, TRUE)
  var botoes: seq[HWND]
  for hb in tabStops():
    if hb notin [participantsList, waitingList, approveButton, declineButton]: botoes.add hb
  if botoes.len > 0:
    let larg = (w - 40 - 12 * (botoes.len - 1)) div botoes.len
    for i, hb in botoes:
      discard MoveWindow(hb, int32(20 + i * (larg + 12)), int32(yBotoes), int32(larg), BUTTON_HEIGHT, TRUE)

proc showsCamera*(): bool = podeCamera(call) and videoDisponivel()

proc showsPcSound*(): bool = podeSomPc(call) and somPcDisponivel()

proc showsAdd*(): bool = podeAdicionarParticipante(call) and neonizeAdicionarParticipanteDisponivel()

proc widthForButtons(): int =
  ## Dois botões fixos (microfone e encerrar) mais câmera, som do PC, adicionar participante e mão, quando aparecem.
  case ord(showsCamera()) + ord(showsPcSound()) + ord(showsAdd()) + ord(canRaiseHand())
  of 0: WIDTH_2_BUTTONS
  of 1: WIDTH_3_BUTTONS
  of 2: WIDTH_4_BUTTONS
  of 3: WIDTH_5_BUTTONS
  else: WIDTH_6_BUTTONS

proc fitWindowToCall*() =
  ## Cresce para o palco quando algum lado liga a câmera; volta ao tamanho da voz quando os dois desligam.
  let querVideo = temVideo(call)
  let larg = widthForButtons()
  let alt = (if hasParticipants(): HEIGHT_WITH_LIST else: HEIGHT_COMPACT) + (if hasWaiting(): WAITING_EXTRA_HEIGHT else: 0)
  if querVideo == videoMode and (querVideo or (larg == compactWidth and alt == compactHeight)): return   # no vídeo, vale o tamanho do usuário
  videoMode = querVideo
  if not videoMode:
    compactWidth = larg
    compactHeight = alt
  var estilo = GetWindowLongPtrW(callWindow, GWL_STYLE)
  if videoMode: estilo = estilo or LONG_PTR(WS_THICKFRAME or WS_MAXIMIZEBOX)
  else:
    estilo = estilo and not LONG_PTR(WS_THICKFRAME or WS_MAXIMIZEBOX)
    if IsZoomed(callWindow) != 0: discard ShowWindow(callWindow, SW_RESTORE)
  discard SetWindowLongPtrW(callWindow, GWL_STYLE, estilo)
  var area = if videoMode: RECT(left: 0, top: 0, right: VIDEO_WIDTH, bottom: VIDEO_HEIGHT)
             else: RECT(left: 0, top: 0, right: int32(compactWidth), bottom: int32(compactHeight))
  # DWORD do winim é int32: estilos com WS_POPUP (bit 31) estouram numa conversão comum.
  discard AdjustWindowRectEx(addr area, cast[DWORD](uint32(estilo and 0xFFFFFFFF)), FALSE,
                             cast[DWORD](uint32(GetWindowLongPtrW(callWindow, GWL_EXSTYLE) and 0xFFFFFFFF)))
  let w = area.right - area.left
  let h = area.bottom - area.top
  var x, y: int32
  if videoMode:
    var trab: RECT
    discard SystemParametersInfoW(SPI_GETWORKAREA, 0, addr trab, 0)
    x = max(trab.left, trab.left + (trab.right - trab.left - w) div 2)
    y = max(trab.top, trab.top + (trab.bottom - trab.top - h) div 2)
  else:
    (x, y) = cornerPosition(w, h)
  discard SetWindowPos(callWindow, 0, x, y, w, h, SWP_NOZORDER or SWP_NOACTIVATE or SWP_FRAMECHANGED)
