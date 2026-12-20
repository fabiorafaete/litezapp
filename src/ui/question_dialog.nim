## Question with its details and two buttons, reusable by any screen. Every question has the same parts, as in "Open
## link": the title, the question itself as the description of the window, the read-only field "Information" with the
## details, which can be read again by letter, word or line and copied, and the buttons. No part repeats another.
## A question with nothing to explain stays in the MessageBox of Windows, unless its buttons need names of their own.

import winim/lean
import accessibility, i18n, winutil

const
  QUESTION_MARGIN* = 12
  QUESTION_TEXT_HEIGHT* = 34 + 8 + 20   ## what addQuestionText takes besides the field: question, space and label

proc runQuestion*(parent, dlg, focus, btnConfirm, btnCancel: HWND, speech = "",
                  onToggle: proc (h: HWND) = nil, mayConfirm: proc (): bool = nil): bool =
  ## Loop of the confirmation dialogs: disables `parent`, puts the focus on `focus` and speaks `speech`, if any.
  ## Without it, the screen reader reads the focused field by itself (falar() would interrupt that reading).
  ## true = confirmed. Enter and Space only act on the buttons; Esc and Alt+F4 cancel. `onToggle` receives the check
  ## box that Space or the click has just changed; `mayConfirm` = false holds the confirmation (the caller says why).
  ## The dialog stays open, so that the caller can read the choices before closeQuestion.
  discard EnableWindow(parent, FALSE)
  discard SetForegroundWindow(dlg)
  discard SetFocus(focus)
  if speech.len > 0: falar(speech)
  proc confirms(): bool = mayConfirm == nil or mayConfirm()
  var msg: MSG
  darTeclas(dlg)
  while IsWindow(dlg) != 0 and nextModalMessage(msg):
    traduzirTeclaAcesso(dlg, msg)
    let current = GetFocus()
    if msg.message == WM_KEYDOWN or msg.message == WM_SYSKEYDOWN:
      if msg.wParam == VK_ESCAPE or (msg.message == WM_SYSKEYDOWN and msg.wParam == VK_F4):
        return false
      if msg.wParam == VK_RETURN or msg.wParam == VK_SPACE:
        if (msg.lParam and (1 shl 30)) != 0: continue   # the Enter that opened the dialog, still held down
        if current == btnConfirm:
          if confirms(): return true
          continue
        if current == btnCancel: return false
        if msg.wParam == VK_RETURN: continue       # Enter outside the buttons does nothing
    if msg.message == WM_COMMAND and msg.hwnd == dlg and LOWORD(msg.wParam.DWORD).int == IDCANCEL: return false   # the X
    if msg.message == WM_LBUTTONUP:
      if msg.hwnd == btnConfirm:
        if confirms(): return true
        continue
      if msg.hwnd == btnCancel: return false
    if IsDialogMessage(dlg, msg.addr) == 0:
      discard TranslateMessage(msg.addr)
      discard DispatchMessage(msg.addr)
    if onToggle != nil:
      if msg.message == WM_KEYUP and msg.wParam == VK_SPACE: onToggle(current)
      elif msg.message == WM_LBUTTONUP: onToggle(msg.hwnd)
  false

proc closeQuestion*(parent, dlg: HWND, focusBefore: HWND = 0) =
  discard EnableWindow(parent, TRUE)
  if IsWindow(dlg) != 0: discard DestroyWindow(dlg)
  discard SetForegroundWindow(parent)
  if focusBefore != 0 and IsWindowVisible(focusBefore) != 0 and IsWindowEnabled(focusBefore) != 0:
    discard SetFocus(focusBefore)

proc addQuestionText*(dlg: HWND, question, information: string, width, fieldHeight: int, font: WPARAM): HWND =
  ## Puts the question and the "Information" field at the top of the dialog. Returns the field, which should get the
  ## focus: the screen reader then says the title, the question and the field, each one once.
  discard criarControleDlg(dlg, "STATIC", question, SS_NOPREFIX, QUESTION_MARGIN, QUESTION_MARGIN, width, 34, 0, font)
  criarCampoLeitura(dlg, t("Informação", "Information", "Información"), information,
                    QUESTION_MARGIN, QUESTION_MARGIN + 34 + 8, width, fieldHeight, font, variasLinhas = true).campo

proc askQuestion*(parent: HWND, title, question, information, confirmLabel, cancelLabel: string): bool =
  ## Asks `question`, with what happens next in `information` (one idea per line), and returns true only if the person
  ## activates `confirmLabel`. The focus starts on the field, so an accidental Enter confirms nothing. Tab: field,
  ## confirm, cancel. Without `information` there is no field, and the focus starts on cancel.
  const
    WIDTH = 500
    MARGIN = QUESTION_MARGIN
    BUTTON_HEIGHT = 36
  let focusBefore = GetFocus()
  let dlg = criarDialogoModal(parent, title, WIDTH, if information.len > 0: 310 else: 150)
  if dlg == 0: return false
  var rc: RECT
  discard GetClientRect(dlg, rc.addr)
  let width = rc.right.int - 2 * MARGIN
  let buttonWidth = (width - MARGIN) div 2
  let buttonTop = rc.bottom.int - MARGIN - BUTTON_HEIGHT
  let font = fontePadraoDialogo()
  var field: HWND = 0
  if information.len > 0:
    field = addQuestionText(dlg, question, information, width, buttonTop - 2 * MARGIN - QUESTION_TEXT_HEIGHT, font)
  else:
    discard criarControleDlg(dlg, "STATIC", question, SS_NOPREFIX, MARGIN, MARGIN, width, 34, 0, font)
  let btnConfirm = criarControleDlg(dlg, "BUTTON", confirmLabel, WS_TABSTOP or BS_PUSHBUTTON,
    MARGIN, buttonTop, buttonWidth, BUTTON_HEIGHT, 0, font)
  let btnCancel = criarControleDlg(dlg, "BUTTON", cancelLabel, WS_TABSTOP or BS_PUSHBUTTON,
    2 * MARGIN + buttonWidth, buttonTop, buttonWidth, BUTTON_HEIGHT, 0, font)
  result = runQuestion(parent, dlg, (if field != 0: field else: btnCancel), btnConfirm, btnCancel)
  closeQuestion(parent, dlg, focusBefore)
