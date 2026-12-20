## The screens of the main window (loading, sign-in, QR code, number, chats, notice): layout, what is visible and the focus.

import winim/lean
import accessibility, winutil, main_menu, background, i18n, chat_controls, chat_layout, chat_windows,
  open_chat_state, voice_playback
import main_window_state

proc doLayout*(w, h: int) =
  case currentScreen
  of tCarregando:
    mover(hwndLblStatus, 20, 20, w - 40, 80)
  of tSync:
    mover(hwndLblStatus, 20, 20, w - 40, 80)
    mover(hwndProgress, 20, 110, w - 40, 32)
  of tLogin:
    mover(hwndLblStatus, 20, 10, w - 40, 56)
    let bw = 400
    let bh = 56
    let y0 = max(190, h - (bh * 2 + 20) - 20)
    mover(hwndLblWelcome, 20, 70, w - 40, 28)
    mover(hwndEditWelcome, 20, 100, w - 40, y0 - 120)
    mover(hwndBtnPhone, (w - bw) div 2, y0, bw, bh)
    mover(hwndBtnQr, (w - bw) div 2, y0 + bh + 20, bw, bh)
  of tQr:
    mover(hwndLblStatus, 20, 10, w - 40, 60)
    mover(hwndQrView, 20, 80, w - 40, max(120, h - 160))
    let bw = (w - 40 - 12) div 2
    mover(hwndBtnQrToPhone, 20, h - 64, bw, 52)
    mover(hwndBtnBack, 20 + bw + 12, h - 64, bw, 52)
  of tNumero:
    let cw = min(w - 40, 580)
    let x0 = (w - cw) div 2
    mover(hwndLblStatus, x0, 10, cw, 90)
    mover(hwndLblPhone, x0, 110, cw, 50)
    mover(hwndEditPhone, x0, 162, cw, 36)
    mover(hwndBtnGenerate, x0, 210, cw, 48)
    mover(hwndLblCode, x0, 272, cw, 26)
    mover(hwndEditCode, x0, 300, cw, 40)
    mover(hwndBtnRepeat, x0, 352, cw, 48)
    mover(hwndBtnBack, x0, 412, cw, 48)
  of tChat:
    layoutChatScreen(w, h)
  of tAviso:
    mover(hwndLblNotice, 20, 10, w - 40, 30)
    mover(hwndEditNotice, 20, 46, w - 40, h - 46 - 90)
    let bw = min(w - 40, 400)
    mover(hwndBtnAccept, (w - bw) div 2, h - 70, bw, 52)

proc updateVisibility() =
  let todos = @[hwndLblStatus, hwndLblWelcome, hwndEditWelcome, hwndBtnPhone, hwndBtnQr, hwndQrView, hwndBtnQrToPhone,
                hwndLblPhone, hwndEditPhone, hwndBtnGenerate, hwndLblCode, hwndEditCode, hwndBtnRepeat,
                hwndBtnBack, hwndLblNotice, hwndEditNotice, hwndBtnAccept, hwndProgress] & chatScreenControls()
  let ativos = case currentScreen
    of tCarregando: @[hwndLblStatus]
    of tSync: @[hwndLblStatus, hwndProgress]
    of tLogin: @[hwndLblStatus, hwndLblWelcome, hwndEditWelcome, hwndBtnPhone, hwndBtnQr]
    of tQr: @[hwndLblStatus, hwndQrView, hwndBtnQrToPhone, hwndBtnBack]
    of tNumero: @[hwndLblStatus, hwndLblPhone, hwndEditPhone, hwndBtnGenerate, hwndLblCode,
                  hwndEditCode, hwndBtnRepeat, hwndBtnBack]
    of tChat: activeChatControls()
    of tAviso: @[hwndLblNotice, hwndEditNotice, hwndBtnAccept]
  for h in todos:
    let vis = h in ativos
    discard ShowWindow(h, if vis: SW_SHOW else: SW_HIDE)
    # Desabilita controles ocultos para que nenhum leitor de tela foque "Escrever mensagem" em tSync/tCarregando.
    discard EnableWindow(h, if vis: TRUE else: FALSE)
  if currentScreen == tChat: refreshPlayButton()

proc initialChatsFocus*(): HWND =
  ## Ao entrar no aplicativo o foco vai direto para a lista de conversas, não para as guias e filtros.
  if hwndChatList != 0: hwndChatList else: hwndTabs

proc defaultControlOfScreen*(): HWND =
  case currentScreen
  of tCarregando: hwndLblStatus
  of tSync: hwndProgress
  of tLogin: hwndBtnPhone
  of tQr: hwndBtnBack
  of tNumero: hwndEditPhone
  of tChat:
    if openChatId.len > 0: hwndEditMessage
    else: initialChatsFocus()
  of tAviso: hwndEditNotice

proc giveLoginAccessKeys*() =
  ## Telas de entrada: Alt+letra nos botões, sem repetir as letras da barra de menus. O chat tem as suas.
  if currentScreen == tChat: return
  var reservadas: set[char]
  for c in t("MCJ", "MSH", "MAY"): reservadas.incl c
  darTeclas(hwndMain, reservadas)

proc showScreen*(t: Screen, foco: HWND, fala: string = "") =
  currentScreen = t
  lastFocusedControl = foco
  habilitarDesconectar(t == tChat)
  if t == tQr:
    if not maximizedByQr:
      discard ShowWindow(hwndMain, SW_MAXIMIZE)
      maximizedByQr = true
    discard SetWindowPos(hwndMain, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE or SWP_NOSIZE)
  else:
    if maximizedByQr:
      discard ShowWindow(hwndMain, SW_RESTORE)
      maximizedByQr = false
    discard SetWindowPos(hwndMain, HWND_NOTOPMOST, 0, 0, 0, 0, SWP_NOMOVE or SWP_NOSIZE)
  var rc: RECT
  discard GetClientRect(hwndMain, rc.addr)
  updateVisibility()
  giveLoginAccessKeys()
  doLayout(rc.right.int, rc.bottom.int)
  if mainMenuOpen or escondido:
    pendingFocusAfterMenu = true
  else:
    discard SetFocus(foco)
    if fala.len > 0: falar(fala)

proc bringToFront*() =
  ## QR Code em primeiro plano, acima de qualquer outro programa aberto.
  if IsIconic(hwndMain) != 0: discard ShowWindow(hwndMain, SW_RESTORE)
  let fg = GetForegroundWindow()
  let tFg = if fg != 0: GetWindowThreadProcessId(fg, nil) else: 0
  let tMeu = GetCurrentThreadId()
  let anexou = tFg != 0 and tFg != tMeu and AttachThreadInput(tFg, tMeu, TRUE) != 0
  discard SetWindowPos(hwndMain, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE or SWP_NOSIZE)
  discard BringWindowToTop(hwndMain)
  discard SetForegroundWindow(hwndMain)
  if anexou: discard AttachThreadInput(tFg, tMeu, FALSE)

proc translateAndDispatch*(msg: var MSG) =
  discard TranslateMessage(msg.addr)
  discard DispatchMessage(msg.addr)
