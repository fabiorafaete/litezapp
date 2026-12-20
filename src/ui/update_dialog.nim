## Janela acessível de confirmação de atualização (3 botões + notas da versão num campo somente
## leitura). Roda inteiramente na thread de atualização (não na da GUI) com seu próprio laço de
## mensagens — não interfere no laço de mensagens de main.nim. Fecha assim que o usuário escolhe.
## O progresso em si (download/instalação) é só falado (falar()), que não depende de foco de janela;
## cancelar é feito pela tecla Esc tratada no próprio main.nim (ver integração no main.nim).
import winim/lean
import winutil
import app_updater
import i18n

const
  ID_BTN_ATUALIZAR = 1
  ID_BTN_DEPOIS = 2
  ID_BTN_PULAR = 3
  ID_EDIT_NOTAS = 5
  ID_LBL_MSG = 6
  CLASSE = "LitZapDialogoAtualizacaoClass"

var
  classeRegistrada = false
  hwndDlg: HWND = 0
  hwndLbl, hwndEdit: HWND = 0
  hwndBtnAtualizar: HWND = 0
  respostaFinal: RespostaUsuario = ruLembrarDepois

proc centralizar(hwnd, hOwner: HWND, w, h: int) =
  var rc: RECT
  if hOwner != 0 and GetWindowRect(hOwner, rc.addr) != 0:
    let cx = (rc.left + rc.right) div 2
    let cy = (rc.top + rc.bottom) div 2
    discard SetWindowPos(hwnd, 0, (cx - w div 2).int32, (cy - h div 2).int32,
                          w.int32, h.int32, SWP_NOZORDER)
  else:
    discard SetWindowPos(hwnd, 0, 200, 200, w.int32, h.int32, SWP_NOZORDER)

proc closeDialog(hwnd: HWND) =
  ## The owner first: with it still disabled, Windows gives the focus to another program and LiteZapp goes behind it.
  let owner = GetWindow(hwnd, GW_OWNER)
  if owner != 0: discard EnableWindow(owner, TRUE)
  discard DestroyWindow(hwnd)

proc WndProcDialogo(hwnd: HWND, msg: UINT, wParam: WPARAM, lParam: LPARAM): LRESULT {.stdcall.} =
  case msg
  of WM_COMMAND:
    let id = (wParam and 0xFFFF).int
    case id
    of ID_BTN_ATUALIZAR: respostaFinal = ruAtualizarAgora
    of ID_BTN_DEPOIS: respostaFinal = ruLembrarDepois
    of ID_BTN_PULAR: respostaFinal = ruPularVersao
    else: return 0
    closeDialog(hwnd)
    return 0
  of WM_NEXTDLGCTL:
    focusNextControl(hwnd, wParam, lParam)
    return 0
  of WM_CLOSE:
    respostaFinal = ruLembrarDepois
    closeDialog(hwnd)
    return 0
  of WM_KEYDOWN:
    if wParam == VK_ESCAPE:
      discard PostMessageW(hwnd, WM_CLOSE, 0, 0)
      return 0
    return DefWindowProc(hwnd, msg, wParam, lParam)
  of WM_DESTROY:
    hwndDlg = 0   # o laço sai sozinho. PostQuitMessage aqui fecharia o LiteZapp inteiro (ver settings.nim)
    return 0
  else:
    return DefWindowProc(hwnd, msg, wParam, lParam)

proc registrarClasse(hInst: HINSTANCE) =
  if classeRegistrada: return
  var wc: WNDCLASSEX
  wc.cbSize = sizeof(wc).UINT
  wc.lpfnWndProc = WndProcDialogo
  wc.hInstance = hInst
  wc.hbrBackground = cast[HBRUSH](COLOR_BTNFACE + 1)
  wc.hCursor = LoadCursor(0, IDC_ARROW)
  wc.lpszClassName = CLASSE
  discard RegisterClassEx(wc.addr)
  classeRegistrada = true

proc criarControles(hwnd: HWND, hInst: HINSTANCE) =
  hwndLbl = CreateWindowW("STATIC", "", WS_CHILD or WS_VISIBLE or SS_LEFT,
    16, 12, 420, 40, hwnd, cast[HMENU](ID_LBL_MSG), hInst, nil)
  hwndEdit = CreateWindowExW(WS_EX_CLIENTEDGE, "EDIT", "",
    WS_CHILD or WS_VISIBLE or WS_TABSTOP or WS_VSCROLL or WS_HSCROLL or ES_MULTILINE or ES_READONLY or ES_AUTOVSCROLL or ES_AUTOHSCROLL,
    16, 56, 420, 160, hwnd, cast[HMENU](ID_EDIT_NOTAS), hInst, nil)
  definirNomeAcessivel(hwndEdit, t("Notas da versão", "Release notes", "Notas de la versión"))
  hwndBtnAtualizar = CreateWindowW("BUTTON", t("&Atualizar agora", "&Update now", "&Actualizar ahora"),
    WS_CHILD or WS_VISIBLE or WS_TABSTOP or BS_PUSHBUTTON or BS_DEFPUSHBUTTON,
    16, 226, 130, 28, hwnd, cast[HMENU](ID_BTN_ATUALIZAR), hInst, nil)
  discard CreateWindowW("BUTTON", t("&Lembrar depois", "&Remind me later", "&Recordar después"), WS_CHILD or WS_VISIBLE or WS_TABSTOP or BS_PUSHBUTTON,
    152, 226, 130, 28, hwnd, cast[HMENU](ID_BTN_DEPOIS), hInst, nil)
  discard CreateWindowW("BUTTON", t("&Pular esta versão", "&Skip this version", "&Omitir esta versión"), WS_CHILD or WS_VISIBLE or WS_TABSTOP or BS_PUSHBUTTON,
    288, 226, 148, 28, hwnd, cast[HMENU](ID_BTN_PULAR), hInst, nil)

proc perguntarAtualizacaoDialogo*(hwndOwner: HWND, atual, nova, notas: string): RespostaUsuario =
  let hInst = cast[HINSTANCE](GetModuleHandle(nil))
  registrarClasse(hInst)
  respostaFinal = ruLembrarDepois
  hwndDlg = CreateWindowExW(WS_EX_DLGMODALFRAME, CLASSE, t("Atualização do LiteZapp", "LiteZapp update", "Actualización de LiteZapp"),
    WS_POPUP or WS_CAPTION or WS_SYSMENU,
    0, 0, 470, 290, hwndOwner, 0, hInst, nil)
  if hwndDlg == 0: return ruLembrarDepois
  criarControles(hwndDlg, hInst)
  centralizar(hwndDlg, hwndOwner, 470, 290)
  setWinText(hwndLbl, t("Versão atual: ", "Current version: ", "Versión actual: ") & atual &
    t("   Versão nova disponível: ", "   New version available: ", "   Versión nueva disponible: ") & nova)
  setWinText(hwndEdit, if notas.len > 0: comQuebras(notas) else: t("(sem notas de versão)", "(no release notes)", "(sin notas de la versión)"))
  if hwndOwner != 0: discard EnableWindow(hwndOwner, FALSE)
  discard ShowWindow(hwndDlg, SW_SHOW)
  discard SetFocus(hwndBtnAtualizar)

  var msg: MSG
  while nextModalMessage(msg):
    if hwndDlg == 0 or IsDialogMessage(hwndDlg, msg.addr) == 0:
      discard TranslateMessage(msg.addr)
      discard DispatchMessageW(msg.addr)
    if hwndDlg == 0: break

  if hwndOwner != 0:
    discard EnableWindow(hwndOwner, TRUE)
    discard SetForegroundWindow(hwndOwner)
  respostaFinal
