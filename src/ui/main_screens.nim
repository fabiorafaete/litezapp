## The screens of the main window (loading, sign-in, QR code, number, chats, notice): layout, what is visible and the focus.

import winim/lean
import acessibilidade, winutil, menuprincipal, segundoplano, i18n, chat_controls, chat_layout, chat_windows,
  open_chat_state, voice_playback
import main_window_state

proc doLayout*(w, h: int) =
  case telaAtual
  of tCarregando:
    mover(hwndLblStatus, 20, 20, w - 40, 80)
  of tSync:
    mover(hwndLblStatus, 20, 20, w - 40, 80)
    mover(hwndProg, 20, 110, w - 40, 32)
  of tLogin:
    mover(hwndLblStatus, 20, 20, w - 40, 80)
    let bw = 400
    let bh = 56
    let y0 = max(120, (h - (bh * 2 + 20)) div 2)
    mover(hwndBtnNum, (w - bw) div 2, y0, bw, bh)
    mover(hwndBtnQr, (w - bw) div 2, y0 + bh + 20, bw, bh)
  of tQr:
    mover(hwndLblStatus, 20, 10, w - 40, 60)
    mover(hwndQrView, 20, 80, w - 40, max(120, h - 160))
    let bw = (w - 40 - 12) div 2
    mover(hwndBtnQrNum, 20, h - 64, bw, 52)
    mover(hwndBtnVoltar, 20 + bw + 12, h - 64, bw, 52)
  of tNumero:
    let cw = min(w - 40, 580)
    let x0 = (w - cw) div 2
    mover(hwndLblStatus, x0, 10, cw, 90)
    mover(hwndLblNum, x0, 110, cw, 50)
    mover(hwndEditNum, x0, 162, cw, 36)
    mover(hwndBtnGerar, x0, 210, cw, 48)
    mover(hwndLblCod, x0, 272, cw, 26)
    mover(hwndEditCod, x0, 300, cw, 40)
    mover(hwndBtnRepetir, x0, 352, cw, 48)
    mover(hwndBtnVoltar, x0, 412, cw, 48)
  of tChat:
    layoutChat(w, h)
  of tAviso:
    mover(hwndLblAviso, 20, 10, w - 40, 30)
    mover(hwndEditAviso, 20, 46, w - 40, h - 46 - 90)
    let bw = min(w - 40, 400)
    mover(hwndBtnAceitar, (w - bw) div 2, h - 70, bw, 52)

proc visibilidade() =
  let todos = @[hwndLblStatus, hwndBtnNum, hwndBtnQr, hwndQrView, hwndBtnQrNum,
                hwndLblNum, hwndEditNum, hwndBtnGerar, hwndLblCod, hwndEditCod, hwndBtnRepetir,
                hwndBtnVoltar, hwndLblAviso, hwndEditAviso, hwndBtnAceitar, hwndProg] & controlesChat()
  let ativos = case telaAtual
    of tCarregando: @[hwndLblStatus]
    of tSync: @[hwndLblStatus, hwndProg]
    of tLogin: @[hwndLblStatus, hwndBtnNum, hwndBtnQr]
    of tQr: @[hwndLblStatus, hwndQrView, hwndBtnQrNum, hwndBtnVoltar]
    of tNumero: @[hwndLblStatus, hwndLblNum, hwndEditNum, hwndBtnGerar, hwndLblCod,
                  hwndEditCod, hwndBtnRepetir, hwndBtnVoltar]
    of tChat: controlesChatAtivos()
    of tAviso: @[hwndLblAviso, hwndEditAviso, hwndBtnAceitar]
  for h in todos:
    let vis = h in ativos
    discard ShowWindow(h, if vis: SW_SHOW else: SW_HIDE)
    # Desabilita controles ocultos para que nenhum leitor de tela foque "Escrever mensagem" em tSync/tCarregando.
    discard EnableWindow(h, if vis: TRUE else: FALSE)
  if telaAtual == tChat: atualizarBotaoReproduzir()

proc focoInicialConversas*(): HWND =
  ## Ao entrar no aplicativo o foco vai direto para a lista de conversas, não para as guias e filtros.
  if hwndListConv != 0: hwndListConv else: hwndTabs

proc controlePadraoDaTela*(): HWND =
  case telaAtual
  of tCarregando: hwndLblStatus
  of tSync: hwndProg
  of tLogin: hwndBtnNum
  of tQr: hwndBtnVoltar
  of tNumero: hwndEditNum
  of tChat:
    if chatAbertoId.len > 0: hwndEditMsg
    else: focoInicialConversas()
  of tAviso: hwndEditAviso

proc darTeclasLogin*() =
  ## Telas de entrada: Alt+letra nos botões, sem repetir as letras da barra de menus. O chat tem as suas.
  if telaAtual == tChat: return
  var reservadas: set[char]
  for c in t("MCJ", "MSH", "MAY"): reservadas.incl c
  darTeclas(hwndMain, reservadas)

proc mostrarTela*(t: Tela, foco: HWND, fala: string = "") =
  telaAtual = t
  ultimoControleFocado = foco
  habilitarDesconectar(t == tChat)
  if t == tQr:
    if not maximizadoPeloQr:
      discard ShowWindow(hwndMain, SW_MAXIMIZE)
      maximizadoPeloQr = true
    discard SetWindowPos(hwndMain, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE or SWP_NOSIZE)
  else:
    if maximizadoPeloQr:
      discard ShowWindow(hwndMain, SW_RESTORE)
      maximizadoPeloQr = false
    discard SetWindowPos(hwndMain, HWND_NOTOPMOST, 0, 0, 0, 0, SWP_NOMOVE or SWP_NOSIZE)
  var rc: RECT
  discard GetClientRect(hwndMain, rc.addr)
  visibilidade()
  darTeclasLogin()
  doLayout(rc.right.int, rc.bottom.int)
  if menuPrincipalAberto or escondido:
    focoPendenteAposMenu = true
  else:
    discard SetFocus(foco)
    if fala.len > 0: falar(fala)

proc trazerParaFrente*() =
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
