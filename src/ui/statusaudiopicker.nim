## "Select apps to record": list of the open apps whose audio goes into a voice status.
import winim/lean
import acessibilidade, winutil, i18n

const
  ID_NS_DLG_AUDIO_LISTA    = 9764
  ID_NS_DLG_AUDIO_GRAVAR   = 9765
  ID_NS_DLG_AUDIO_CANCELAR = 9766

type
  AudioApp = tuple[pid: DWORD, titulo: string]

  AppPickerOutcome* = enum
    apoNoApps       ## no open app, so no window was shown
    apoNotOpened    ## the window could not be created
    apoCancelled
    apoConfirmed

var
  nsAppsJanelaAudio: seq[AudioApp]
  nsDlgAudioProcAntigo: WNDPROC
  nsDlgAudioPediuOk = false
  nsDlgAudioPediuCancela = false

proc visitarJanelaAudioStatus(h: HWND, lp: LPARAM): WINBOOL {.stdcall.} =
  result = true
  if IsWindowVisible(h) == 0: return
  if GetWindow(h, 4) != 0: return
  let n = GetWindowTextLengthW(h)
  if n <= 0: return
  var w = newSeq[uint16](n.int + 1)
  if GetWindowTextW(h, cast[ptr uint16](w[0].addr), n.int32 + 1) <= 0: return
  let titulo = $cast[WideCString](w[0].addr)
  if titulo.len == 0: return
  var pid: DWORD = 0
  discard GetWindowThreadProcessId(h, pid.addr)
  if pid == 0 or pid == GetCurrentProcessId(): return
  for a in nsAppsJanelaAudio:
    if a.pid == pid: return
  nsAppsJanelaAudio.add((pid: pid, titulo: titulo))

proc listarAplicativosAudioStatus(): seq[AudioApp] =
  nsAppsJanelaAudio.setLen(0)
  discard EnumWindows(visitarJanelaAudioStatus, 0)
  nsAppsJanelaAudio

proc procDlgAudioStatus(hwnd: HWND, msg: UINT, wParam: WPARAM, lParam: LPARAM): LRESULT {.stdcall.} =
  if msg == WM_COMMAND:
    let id = (wParam and 0xFFFF).int
    if id == ID_NS_DLG_AUDIO_GRAVAR:
      nsDlgAudioPediuOk = true
      discard PostMessageW(hwnd, WM_NULL, 0, 0)
      return 0
    if id in [ID_NS_DLG_AUDIO_CANCELAR, IDCANCEL]:   # IDCANCEL: the X
      nsDlgAudioPediuCancela = true
      discard PostMessageW(hwnd, WM_NULL, 0, 0)
      return 0
  if nsDlgAudioProcAntigo != nil:
    return CallWindowProcW(nsDlgAudioProcAntigo, hwnd, msg, wParam, lParam)
  DefWindowProcW(hwnd, msg, wParam, lParam)

proc createPickerControls(dlgApps: HWND, hFont: HFONT, apps: seq[AudioApp]): HWND =
  ## Creates the list, which is returned, and the two buttons.
  let fonteApps = fontePadraoDialogo(hFont)
  result = criarControleDlg(dlgApps, "LISTBOX", "",
    WS_TABSTOP or WS_VSCROLL or LBS_MULTIPLESEL or LBS_NOTIFY or LBS_NOINTEGRALHEIGHT,
    12, 12, 440, 300, ID_NS_DLG_AUDIO_LISTA, fonteApps, WS_EX_CLIENTEDGE)
  discard criarControleDlg(dlgApps, "BUTTON", t("Gravar selecionados", "Record selected", "Grabar seleccionados"),
    WS_TABSTOP or BS_DEFPUSHBUTTON, 12, 328, 200, 36, ID_NS_DLG_AUDIO_GRAVAR, fonteApps)
  discard criarControleDlg(dlgApps, "BUTTON", t("Cancelar", "Cancel", "Cancelar"),
    WS_TABSTOP or BS_PUSHBUTTON, 224, 328, 140, 36, ID_NS_DLG_AUDIO_CANCELAR, fonteApps)
  definirNomeAcessivel(result, t("Aplicativos abertos. Espaço marca ou desmarca.", "Open apps. Space checks or unchecks.", "Aplicaciones abiertas. Espacio marca o desmarca."))
  for a in apps: listaAdicionar(result, a.titulo)
  discard SendMessageW(result, 0x019E, 0, 0)

proc runPickerLoop(dlgApps, lst: HWND, apps: seq[AudioApp]): bool =
  ## True when the user confirmed the choice.
  var msgApps: MSG
  darTeclas(dlgApps)
  while IsWindow(dlgApps) != 0 and nextModalMessage(msgApps):
    traduzirTeclaAcesso(dlgApps, msgApps)
    if nsDlgAudioPediuCancela: return false
    if nsDlgAudioPediuOk:
      return true
    if msgApps.message == WM_KEYDOWN or msgApps.message == WM_SYSKEYDOWN:
      if msgApps.wParam == VK_ESCAPE or (msgApps.message == WM_SYSKEYDOWN and msgApps.wParam == VK_F4): return false
      let idf = GetDlgCtrlID(GetFocus())
      if msgApps.wParam == VK_RETURN and (msgApps.lParam and (1 shl 30)) == 0 and idf != ID_NS_DLG_AUDIO_CANCELAR:
        return true
    if IsDialogMessageW(dlgApps, msgApps.addr) != 0:
      if msgApps.message == WM_KEYDOWN and msgApps.wParam == VK_SPACE and not leitorDeTelaAtivo():
        let i = SendMessageW(lst, 0x019F, 0, 0).int
        if i >= 0 and i < apps.len:
          let marcado = SendMessageW(lst, 0x0187, i.WPARAM, 0) > 0
          falar(apps[i].titulo & (if marcado: t(", marcado", ", checked", ", marcado") else: t(", desmarcado", ", unchecked", ", desmarcado")))
      continue
    discard TranslateMessage(msgApps.addr)
    discard DispatchMessage(msgApps.addr)

proc checkedPids(lst: HWND, apps: seq[AudioApp]): seq[uint32] =
  ## The checked apps or, with none checked, the one under the caret.
  for i in 0 ..< apps.len:
    if SendMessageW(lst, 0x0187, i.WPARAM, 0) > 0:
      result.add(uint32(apps[i].pid))
  if result.len == 0:
    let i = SendMessageW(lst, 0x019F, 0, 0).int
    if i >= 0 and i < apps.len: result.add(uint32(apps[i].pid))

proc escolherAplicativosAudioStatus*(dlg: HWND, hFont: HFONT): tuple[outcome: AppPickerOutcome, pids: seq[uint32]] =
  ## Opens the modal picker over `dlg`. The caller announces the outcome and moves the focus.
  let apps = listarAplicativosAudioStatus()
  if apps.len == 0: return (apoNoApps, @[])
  let dlgApps = criarDialogoModal(dlg, t("Selecionar aplicativos para gravar", "Select apps to record", "Seleccionar aplicaciones para grabar"), 480, 420)
  if dlgApps == 0: return (apoNotOpened, @[])
  let lst = createPickerControls(dlgApps, hFont, apps)
  nsDlgAudioPediuOk = false
  nsDlgAudioPediuCancela = false
  nsDlgAudioProcAntigo = cast[WNDPROC](SetWindowLongPtrW(dlgApps, GWLP_WNDPROC, cast[LONG_PTR](procDlgAudioStatus)))
  discard EnableWindow(dlg, FALSE)
  discard SetForegroundWindow(dlgApps)
  discard SetFocus(lst)
  falar(t("Selecionar aplicativos para gravar. ", "Select apps to record. ", "Seleccionar aplicaciones para grabar. ") & apps[0].titulo)

  result.outcome = if runPickerLoop(dlgApps, lst, apps): apoConfirmed else: apoCancelled
  if result.outcome == apoConfirmed: result.pids = checkedPids(lst, apps)
  if nsDlgAudioProcAntigo != nil and IsWindow(dlgApps) != 0:
    discard SetWindowLongPtrW(dlgApps, GWLP_WNDPROC, cast[LONG_PTR](nsDlgAudioProcAntigo))
    nsDlgAudioProcAntigo = nil
  discard EnableWindow(dlg, TRUE)
  if IsWindow(dlgApps) != 0: discard DestroyWindow(dlgApps)
  discard SetForegroundWindow(dlg)
