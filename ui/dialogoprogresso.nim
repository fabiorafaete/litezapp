## dialogoprogresso.nim - Componente visual reutilizável de progresso para preparação/atualização.
## Independente das regras de negócio: controlado apenas pela thread da interface.
import winim/lean
import acessibilidade, winutil, registro

const
  CLASSE_PROG = "LiteZappProgressoDlg"
  TITULO_PROG = "Preparando o programa"
  MSG_PROG    = "Baixando e configurando componentes necessários para o funcionamento do programa. Por favor, aguarde..."
  LARG_DLG = 480
  ALT_DLG  = 150

type
  AoCancelarCb* = proc() {.nimcall.}

var
  hDlg, hPaiDlg, hLblMsg, hProgBar: HWND
  registrada = false
  fechandoInterno = false
  confirmandoFechar = false
  fechouDuranteConfirm = false
  aoCancelarCb: AoCancelarCb = nil
  ultimaFalaPct = -1

proc janelaProgressoAtiva*(): bool =
  hDlg != 0 and IsWindow(hDlg) != 0

proc focarProgresso*() =
  if janelaProgressoAtiva():
    discard SetForegroundWindow(hDlg)
    if hLblMsg != 0: discard SetFocus(hLblMsg)

proc pedirFecharProgresso*() =
  if janelaProgressoAtiva(): discard PostMessageW(hDlg, WM_CLOSE, 0, 0)

proc textoMensagem(pct: int): string =
  MSG_PROG & " " & $pct & "%"

proc fecharProgresso*() =
  ## Fecha o diálogo de forma segura e devolve o foco/habilitação à janela principal.
  if hDlg == 0: return
  if confirmandoFechar:
    fechouDuranteConfirm = true
    return
  fechandoInterno = true
  let pai = hPaiDlg
  try:
    if pai != 0 and IsWindow(pai) != 0:
      discard EnableWindow(pai, TRUE)
    discard DestroyWindow(hDlg)
    if pai != 0 and IsWindow(pai) != 0 and IsWindowVisible(pai) != 0:
      discard SetForegroundWindow(pai)
  finally:
    hDlg = 0
    hPaiDlg = 0
    hLblMsg = 0
    hProgBar = 0
    aoCancelarCb = nil
    ultimaFalaPct = -1
    fechandoInterno = false
    fechouDuranteConfirm = false

proc dlgProgProc(hwnd: HWND, msg: UINT, wParam: WPARAM, lParam: LPARAM): LRESULT {.stdcall.} =
  try:
    case msg
    of WM_KEYDOWN, WM_SYSKEYDOWN, WM_CHAR:
      if wParam == VK_ESCAPE:
        if hLblMsg != 0: discard SetFocus(hLblMsg)
        return 0
      return DefWindowProc(hwnd, msg, wParam, lParam)
    of WM_CLOSE:
      if fechandoInterno:
        return DefWindowProc(hwnd, msg, wParam, lParam)
      if confirmandoFechar: return 0
      confirmandoFechar = true
      fechouDuranteConfirm = false
      let resp = MessageBoxW(hwnd,
        "A preparação do programa está em andamento.\n\nDeseja cancelar e fechar o programa? " &
        "Ela será retomada na próxima vez que você abrir.",
        TITULO_PROG, MB_YESNO or MB_ICONQUESTION or MB_DEFBUTTON2)
      confirmandoFechar = false
      if resp != IDYES:
        if fechouDuranteConfirm: fecharProgresso()
        elif hLblMsg != 0: discard SetFocus(hLblMsg)
        return 0
      let cb = aoCancelarCb
      let pai = hPaiDlg
      fecharProgresso()
      if cb != nil: cb()
      if pai != 0 and IsWindow(pai) != 0:
        discard PostMessageW(pai, WM_CLOSE, 0, 0)
      return 0
    of WM_ACTIVATE:
      if (wParam and 0xFFFF) != WA_INACTIVE and not confirmandoFechar and hLblMsg != 0:
        discard SetFocus(hLblMsg)
      return 0
    else:
      return DefWindowProc(hwnd, msg, wParam, lParam)
  except Exception:
    confirmandoFechar = false
    registrarExcecao("Erro no diálogo de progresso")
    return DefWindowProc(hwnd, msg, wParam, lParam)

proc garantirClasse(hInst: HINSTANCE) =
  if registrada: return
  var wc = WNDCLASSW(
    lpfnWndProc: dlgProgProc,
    hInstance: hInst,
    lpszClassName: CLASSE_PROG,
    hCursor: LoadCursor(0, IDC_ARROW),
    hbrBackground: cast[HBRUSH](COLOR_BTNFACE + 1)
  )
  discard RegisterClassW(wc.addr)
  registrada = true

proc abrirProgresso*(hPai: HWND, hFonte: HFONT, onCancelar: AoCancelarCb) =
  ## Abre o diálogo único centralizado sobre `hPai` e bloqueia a janela principal enquanto prepara.
  if janelaProgressoAtiva(): return
  let hInst = GetModuleHandle(nil)
  garantirClasse(hInst)
  hPaiDlg = hPai
  aoCancelarCb = onCancelar
  ultimaFalaPct = -1

  var rc: RECT
  if hPai != 0 and GetWindowRect(hPai, rc.addr) != 0:
    discard
  else:
    rc = RECT(left: 100, top: 100, right: 900, bottom: 700)
  let x = rc.left + max(0, (rc.right - rc.left - LARG_DLG) div 2)
  let y = rc.top + max(0, (rc.bottom - rc.top - ALT_DLG) div 2)

  hDlg = CreateWindowExW(WS_EX_DLGMODALFRAME, CLASSE_PROG, TITULO_PROG,
                         WS_POPUP or WS_CAPTION or WS_SYSMENU,
                         x, y, LARG_DLG, ALT_DLG, hPai, 0, hInst, nil)
  if hDlg == 0: return

  var cr: RECT
  discard GetClientRect(hDlg, cr.addr)
  let cw = cr.right.int32
  hLblMsg = CreateWindowW("STATIC", textoMensagem(0), WS_CHILD or WS_VISIBLE or SS_LEFT,
                          16, 16, cw - 32, 68, hDlg, 0, hInst, nil)
  hProgBar = CreateWindowExW(0, "msctls_progress32", "Progresso", WS_CHILD or WS_VISIBLE,
                             16, 94, cw - 32, 24, hDlg, 0, hInst, nil)
  discard SendMessageW(hProgBar, 0x0406, 0, 100)   # PBM_SETRANGE32 0..100

  if hFonte != 0: discard SendMessageW(hLblMsg, WM_SETFONT, cast[WPARAM](hFonte), 1)

  if hPai != 0 and IsWindow(hPai) != 0:
    discard EnableWindow(hPai, FALSE)
  discard ShowWindow(hDlg, SW_SHOW)
  discard SetFocus(hLblMsg)
  if not leitorDeTelaAtivo():
    falar(TITULO_PROG & ". " & textoMensagem(0), true)

proc dialogoAtivoEmPrimeiroPlano(): bool =
  let fg = GetForegroundWindow()
  fg != 0 and (fg == hDlg or fg == hPaiDlg or GetAncestor(fg, 3) == hDlg)

proc atualizarProgresso*(pct: int, falarAgora: bool) =
  if not janelaProgressoAtiva(): return
  let p = clamp(pct, 0, 100)
  discard SendMessageW(hProgBar, 0x0402, p.WPARAM, 0)   # PBM_SETPOS
  setWinText(hLblMsg, textoMensagem(p))
  if falarAgora and p != ultimaFalaPct and dialogoAtivoEmPrimeiroPlano() and
     not (p == 100 and (leitorDeTelaAtivo() or nvdaAtivo())):
    ultimaFalaPct = p
    falar($p & "%", false)
