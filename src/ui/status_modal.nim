## Base of the modal windows of My status: window procedure, opening, closing and the accessible yes/no question.
import winim/lean
import winim/inc/shellapi
import accessibility, winutil, theme

const
  ID_CF_LBL          = 9785
  ID_CF_NAO          = 9786
  ID_CF_SIM          = 9787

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

proc confirmarSimNaoAcessivel*(pai: HWND, hFont: HFONT, titulo, texto, rotNao, rotSim: string): bool =
  ## Diálogo modal acessível com rótulos exatos e foco inicial no botão Não/Manter.
  if pai == 0: return false
  var confirmado, fechou = false
  var m = iniciarModalNs(pai, titulo, 430, 175, proc(id, code: int) =
    if id == ID_CF_NAO: fechou = true
    elif id == ID_CF_SIM:
      confirmado = true
      fechou = true
  )
  if m.dlg == 0: return false
  var rc: RECT
  discard GetClientRect(m.dlg, rc.addr)
  let cw = rc.right.int
  let font = fontePadraoDialogo(hFont)
  discard criarControleDlg(m.dlg, "STATIC", texto, SS_LEFT, 16, 16, cw - 32, 54, ID_CF_LBL, font)
  let btnNao = criarBotaoNs(m.dlg, rotNao, 16, 86, (cw - 44) div 2, 34, ID_CF_NAO, font, padrao = true)
  let btnSim = criarBotaoNs(m.dlg, rotSim, 28 + (cw - 44) div 2, 86, (cw - 44) div 2, 34, ID_CF_SIM, font)

  discard EnableWindow(pai, FALSE)
  discard SetForegroundWindow(m.dlg)
  discard SetFocus(btnNao)
  falar(texto & " " & rotNao, not leitorDeTelaAtivo())

  var msg: MSG
  darTeclas(m.dlg)
  while not fechou and not fechouDlgX and IsWindow(m.dlg) != 0 and nextModalMessage(msg):
    traduzirTeclaAcesso(m.dlg, msg)
    if msg.message in [WM_KEYDOWN.UINT, WM_SYSKEYDOWN.UINT]:
      let rep = (msg.lParam and (1 shl 30)) != 0
      if (msg.wParam == VK_ESCAPE and not rep) or (msg.message == WM_SYSKEYDOWN and msg.wParam == VK_F4):
        break
      let f = GetFocus()
      if msg.wParam in [VK_TAB.WPARAM, VK_LEFT.WPARAM, VK_RIGHT.WPARAM] and not rep:
        discard SetFocus(if f == btnNao: btnSim else: btnNao)
        if not leitorDeTelaAtivo(): falar(getWinText(GetFocus()))
        continue
      if msg.wParam in [VK_RETURN.WPARAM, VK_SPACE.WPARAM] and not rep:
        cbCmdModal(GetDlgCtrlID(f).int, 0)
        continue
    if IsDialogMessage(m.dlg, msg.addr) != 0: continue
    discard TranslateMessage(msg.addr)
    discard DispatchMessage(msg.addr)

  finalizarModalNs(m.dlg, pai, m.focoAntes, m.prevProc, m.prevCb)
  confirmado
