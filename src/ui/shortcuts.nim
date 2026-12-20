## Ajuda somente leitura com os atalhos de teclado do LiteZapp. O texto vem de shortcut_help.
import winim/lean
import config, i18n, shortcut_help, winutil

proc textoAtalhosTela(): string = comQuebras(shortcutHelp(config.allShortcuts()))

const ID_AJUDA_FECHAR = 9501
var hwndAjuda, hwndCampoAjuda, hwndBotaoAjuda: HWND

proc ajudaAtalhosAberta*(): bool =
  ## true enquanto a janela de atalhos está aberta: o laço principal deve só despachar as
  ## mensagens (sem os atalhos da tela de chat), senão Esc ali rouba o foco e atalhos somem.
  hwndAjuda != 0 and IsWindowVisible(hwndAjuda) != 0

proc tratarTeclaAjuda*(msg: ptr MSG): bool =
  ## Tab, Enter e Alt+letra dentro da janela de atalhos.
  hwndAjuda != 0 and IsDialogMessage(hwndAjuda, msg) != 0

proc fecharAjudaAtalhos*() =
  if hwndAjuda != 0: discard DestroyWindow(hwndAjuda)

proc moverAjuda(h: HWND, x, y, w, hh: int) =
  discard MoveWindow(h, x.int32, y.int32, max(w, 1).int32, max(hh, 1).int32, TRUE)

proc wndProcAjuda(hwnd: HWND, msg: UINT, wParam: WPARAM, lParam: LPARAM): LRESULT {.stdcall.} =
  case msg
  of WM_SIZE:
    var rc: RECT
    discard GetClientRect(hwnd, rc.addr)
    let w = rc.right.int
    let h = rc.bottom.int
    moverAjuda(hwndCampoAjuda, 12, 12, w - 24, h - 58)
    moverAjuda(hwndBotaoAjuda, w - 128, h - 42, 116, 30)
    return 0
  of WM_NEXTDLGCTL:
    focusNextControl(hwnd, wParam, lParam)
    return 0
  of WM_COMMAND:
    if (wParam and 0xFFFF).int == ID_AJUDA_FECHAR:
      discard DestroyWindow(hwnd)
      return 0
  of WM_KEYDOWN:
    if wParam == VK_ESCAPE:
      discard DestroyWindow(hwnd)
      return 0
  of WM_CLOSE:
    discard DestroyWindow(hwnd)
    return 0
  of WM_DESTROY:
    hwndAjuda = 0
    hwndCampoAjuda = 0
    hwndBotaoAjuda = 0
    return 0
  else: discard
  DefWindowProcW(hwnd, msg, wParam, lParam)

proc mostrarAjudaAtalhos*(janelaPai: HWND) =
  if hwndAjuda != 0:
    discard SetWindowTextW(hwndCampoAjuda, textoAtalhosTela())
    discard SetForegroundWindow(hwndAjuda)
    return
  let inst = GetModuleHandle(nil)
  let nomeClasse = "LiteZappAtalhosAjuda"
  var wc = WNDCLASSW(lpfnWndProc: wndProcAjuda, hInstance: inst,
    lpszClassName: nomeClasse, hCursor: LoadCursor(0, IDC_ARROW),
    hbrBackground: cast[HBRUSH](COLOR_WINDOW + 1))
  discard RegisterClassW(wc.addr)
  hwndAjuda = CreateWindowExW(WS_EX_APPWINDOW, nomeClasse, t("Ajuda rápida de atalhos", "Quick shortcut help", "Ayuda rápida de atajos"),
    WS_OVERLAPPEDWINDOW or WS_VISIBLE, CW_USEDEFAULT, CW_USEDEFAULT, 760, 600,
    janelaPai, 0, inst, nil)
  if hwndAjuda == 0: return
  hwndCampoAjuda = CreateWindowExW(WS_EX_CLIENTEDGE, "EDIT", textoAtalhosTela(),
    WS_CHILD or WS_VISIBLE or WS_TABSTOP or WS_VSCROLL or WS_HSCROLL or ES_MULTILINE or ES_READONLY or ES_AUTOVSCROLL or ES_AUTOHSCROLL,
    12, 12, 720, 500, hwndAjuda, 0, inst, nil)
  hwndBotaoAjuda = CreateWindowExW(0, "BUTTON", t("Fechar", "Close", "Cerrar"),
    WS_CHILD or WS_VISIBLE or WS_TABSTOP or BS_DEFPUSHBUTTON,
    616, 528, 116, 30, hwndAjuda, cast[HMENU](ID_AJUDA_FECHAR), inst, nil)
  definirNomeAcessivel(hwndCampoAjuda, t("Lista de atalhos", "List of shortcuts", "Lista de atajos"))
  for h in [hwndCampoAjuda, hwndBotaoAjuda]: h.setFont(cast[HFONT](GetStockObject(DEFAULT_GUI_FONT)))
  darTeclas(hwndAjuda)
  discard SetFocus(hwndCampoAjuda)
  discard ShowWindow(hwndAjuda, SW_SHOW)
  discard UpdateWindow(hwndAjuda)
