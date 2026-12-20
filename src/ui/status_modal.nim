## Base of the modal windows of My status: window procedure, opening and closing.
import winim/lean
import winim/inc/shellapi
import winutil, theme

const
  MSG_WM_DROPFILES   = 0x0233.UINT

type
  CbComandoModal* = proc(id, code: int) {.closure.}

var
  procDlgAntAtual: LONG_PTR = 0
  cbCmdModal: CbComandoModal = nil
  fechouDlgX = false
  arquivoDropPendente = ""

proc modalClosedByX*(): bool = fechouDlgX   ## the current window got WM_CLOSE

proc takeDroppedFile*(): string =
  ## File dropped on a window opened with `comDrag`. Each one is returned only once.
  result = arquivoDropPendente
  arquivoDropPendente = ""

proc wndProcModalStatus(hwnd: HWND, msg: UINT, wp: WPARAM, lp: LPARAM): LRESULT {.stdcall.} =
  case msg
  of WM_COMMAND:
    if cbCmdModal != nil:
      cbCmdModal(int(wp.int and 0xFFFF), int((wp.int shr 16) and 0xFFFF))
    return 0
  of WM_CLOSE:
    fechouDlgX = true
    return 0
  of WM_CTLCOLORSTATIC:
    return cast[LRESULT](tratarCorControle(cast[HDC](wp), deEdicao = false))
  of WM_CTLCOLOREDIT, WM_CTLCOLORLISTBOX:
    return cast[LRESULT](tratarCorControle(cast[HDC](wp), deEdicao = true))
  of MSG_WM_DROPFILES:
    let hd = cast[HDROP](wp)
    if hd != 0:
      if DragQueryFileW(hd, -1'i32, nil, 0) > 0:
        let tam = DragQueryFileW(hd, 0'i32, nil, 0)
        if tam > 0:
          var buf = newSeq[WCHAR](tam.int + 2)
          let lido = DragQueryFileW(hd, 0'i32, cast[LPWSTR](buf[0].addr), (tam + 1).int32)
          if lido > 0: arquivoDropPendente = wcharToUtf8(buf[0].addr, lido.int)
      DragFinish(hd)
    return 0
  else: discard
  CallWindowProcW(cast[WNDPROC](procDlgAntAtual), hwnd, msg, wp, lp)

proc criarBotaoNs*(dlg: HWND, txt: string, x, y, w, h, id: int, font: WPARAM, padrao = false): HWND =
  let st = WS_TABSTOP or (if padrao: BS_DEFPUSHBUTTON else: BS_PUSHBUTTON)
  criarControleDlg(dlg, "BUTTON", txt, st.DWORD, x, y, w, h, id, font)

proc iniciarModalNs*(pai: HWND, titulo: string, larg, alt: int, cb: CbComandoModal,
                    comDrag = false): tuple[dlg: HWND, prevProc: LONG_PTR, prevCb: CbComandoModal, focoAntes: HWND] =
  result.focoAntes = GetFocus()
  result.prevProc = procDlgAntAtual
  result.prevCb = cbCmdModal
  fechouDlgX = false
  let dlg = criarDialogoModal(pai, titulo, larg, alt)
  if dlg == 0: return
  aplicarFundoJanela(dlg)
  if comDrag: DragAcceptFiles(dlg, TRUE)
  procDlgAntAtual = SetWindowLongPtrW(dlg, GWLP_WNDPROC, cast[LONG_PTR](wndProcModalStatus))
  cbCmdModal = cb
  result.dlg = dlg

proc finalizarModalNs*(dlg, pai, focoRetorno: HWND, prevProc: LONG_PTR, prevCb: CbComandoModal, comDrag = false) =
  cbCmdModal = prevCb
  procDlgAntAtual = prevProc
  fechouDlgX = false
  if IsWindow(dlg) != 0:
    if comDrag: DragAcceptFiles(dlg, FALSE)
    removerJanela(dlg)
    discard EnableWindow(pai, TRUE)
    discard DestroyWindow(dlg)
  else:
    discard EnableWindow(pai, TRUE)
  discard SetForegroundWindow(pai)
  if focoRetorno != 0 and IsWindow(focoRetorno) != 0 and
     IsWindowVisible(focoRetorno) != 0 and IsWindowEnabled(focoRetorno) != 0:
    discard SetFocus(focoRetorno)
