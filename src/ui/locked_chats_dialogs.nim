## Windows of the protection of the locked chats: the short forms (PIN, key, code), the recovery key and the options.
## They only ask. What the answers mean is in locked_chats.

import winim/lean
import accessibility, contact_details, i18n, message_tools, winutil

const
  MARGIN = 12
  ID_FIRST_FIELD = 9801
  ID_OK = 9811
  ID_EXTRA = 9812
  ID_CANCEL = 9813
  ID_CHECK = 9814
  ID_COMBO = 9815
  ID_FIRST_ACTION = 9821

type
  FormField* = object
    label*: string
    password*: bool      ## the screen reader does not say what is typed
    limit*: int

  FormAnswer* = enum faCancel, faOk, faExtra

  FormProblem* = tuple[field: int, text: string]   ## empty text = the answers are good

  LockedOptions* = object
    hideRow*: bool
    minutes*: int        ## position in the list of times

proc wide(dlg: HWND): int =
  var rc: RECT
  discard GetClientRect(dlg, rc.addr)
  rc.right.int - 2 * MARGIN

proc newButton(dlg: HWND, text: string, x, y, w, id: int, font: WPARAM): HWND =
  criarControleDlg(dlg, "BUTTON", text, WS_TABSTOP or BS_PUSHBUTTON, x, y, w, 32, id, font)

proc buttonOf(m: MSG, focus: HWND, buttons: openArray[HWND]): HWND =
  ## Button that Enter, Space or the click has just activated; 0 = none.
  if m.message == WM_KEYDOWN and m.wParam in [VK_RETURN.WPARAM, VK_SPACE.WPARAM] and teclaNova(m) and focus in buttons: focus
  elif m.message == WM_LBUTTONUP and m.hwnd in buttons:
    discard ReleaseCapture()       # the button does not see this message, and would take the next click too
    m.hwnd
  else: 0

proc askForm*(parent: HWND, title, intro: string, fields: seq[FormField], okLabel: string,
              values: var seq[string], problem: proc (values: seq[string]): FormProblem,
              extraLabel = "", checkLabel = "", checked: ptr bool = nil): FormAnswer =
  ## Explanation, fields, an optional check box and the buttons. Enter confirms from any field. While `problem` finds
  ## something wrong the window stays, with the focus on the field and the reason on the screen and spoken.
  let total = fields.len
  let height = 74 + total * 52 + (if checkLabel.len > 0: 34 else: 0) + 32 + 56
  let dlg = criarDialogoModal(parent, title, 500, height)
  if dlg == 0: return faCancel
  let font = fontePadraoDialogo()
  let width = dlg.wide
  let introLabel = criarControleDlg(dlg, "STATIC", intro, SS_NOPREFIX, MARGIN, MARGIN, width, 50, 0, font)
  var y = 70
  var edits, order: seq[HWND]
  for i, f in fields:
    discard criarControleDlg(dlg, "STATIC", f.label, 0, MARGIN, y, width, 18, 0, font)
    let edit = criarControleDlg(dlg, "EDIT", "", WS_TABSTOP or (ES_AUTOHSCROLL or (if f.password: ES_PASSWORD else: 0)).DWORD,
                                MARGIN, y + 18, width, 24, ID_FIRST_FIELD + i, font, WS_EX_CLIENTEDGE)
    discard SendMessageW(edit, EM_LIMITTEXT, f.limit.WPARAM, 0)
    edits.add edit
    y += 52
  order = edits
  var check: HWND = 0
  if checkLabel.len > 0:
    check = mkCheck(dlg, checkLabel, MARGIN, y, width, 24, ID_CHECK, checked != nil and checked[], font)
    order.add check
    y += 34
  let count = if extraLabel.len > 0: 3 else: 2
  let buttonWidth = (width - (count - 1) * MARGIN) div count
  let btnOk = newButton(dlg, okLabel, MARGIN, y, buttonWidth, ID_OK, font)
  var btnExtra: HWND = 0
  if extraLabel.len > 0: btnExtra = newButton(dlg, extraLabel, MARGIN + buttonWidth + MARGIN, y, buttonWidth, ID_EXTRA, font)
  let btnCancel = newButton(dlg, t("Cancelar", "Cancel", "Cancelar"), MARGIN + (count - 1) * (buttonWidth + MARGIN), y,
                            buttonWidth, ID_CANCEL, font)
  order.add btnOk
  if btnExtra != 0: order.add btnExtra
  order.add btnCancel
  discard SetFocus(edits[0])

  var answer = faCancel
  var typed: seq[string]
  proc confirm(): ResultadoTecla =
    typed.setLen(0)
    for e in edits: typed.add getWinText(e)
    let wrong = problem(typed)
    if wrong.text.len == 0:
      if check != 0 and checked != nil: checked[] = isChecked(check)
      answer = faOk
      return rtFechar
    setWinText(introLabel, wrong.text)       # also for who reads the screen
    if fields[wrong.field].password: setWinText(edits[wrong.field], "")
    discard SetFocus(edits[wrong.field])
    discard SendMessageW(edits[wrong.field], EM_SETSEL, 0, -1)
    falar(wrong.text)                        # after the focus, which would cut it
    rtConsumida
  rodarModal(parent, dlg, order, proc (m: MSG, focus: HWND): ResultadoTecla =
    let button = m.buttonOf(focus, [btnOk, btnExtra, btnCancel])
    if button != 0:
      if button == btnOk: return confirm()
      if button == btnExtra: answer = faExtra
      return rtFechar
    if m.wParam == VK_RETURN.WPARAM:
      if m.message == WM_CHAR: return rtConsumida       # Windows would beep
      if m.message == WM_KEYDOWN: return if teclaNova(m) and (focus in edits or focus == check): confirm() else: rtConsumida
    rtSeguir)
  if answer == faOk: values = typed
  elif answer == faCancel: falar(t("Cancelado.", "Canceled.", "Cancelado."))
  answer

proc showRecoveryKey*(parent: HWND, key: string): bool =
  ## Shown once. true = the person says it is kept; Esc gives up, and the caller changes nothing.
  let dlg = criarDialogoModal(parent, t("Chave de recuperação", "Recovery key", "Clave de recuperación"), 520, 270)
  if dlg == 0: return false
  let font = fontePadraoDialogo()
  let width = dlg.wide
  discard criarControleDlg(dlg, "STATIC",
    t("Guarde esta chave fora do LiteZapp. Só com ela você cria outro PIN se esquecer o atual. Ela não aparece de novo.",
      "Keep this key outside LiteZapp. It is the only way to create another PIN if you forget the current one. It is not shown again.",
      "Guarda esta clave fuera de LiteZapp. Solo con ella puedes crear otro PIN si olvidas el actual. No se vuelve a mostrar."),
    SS_NOPREFIX, MARGIN, MARGIN, width, 50, 0, font)
  let field = criarCampoLeitura(dlg, t("Chave", "Key", "Clave"), key, MARGIN, 66, width, 24, font).campo
  let half = (width - MARGIN) div 2
  let btnSpell = newButton(dlg, t("Soletrar", "Spell out", "Deletrear"), MARGIN, 122, half, ID_FIRST_ACTION, font)
  let btnCopy = newButton(dlg, t("Copiar", "Copy", "Copiar"), 2 * MARGIN + half, 122, half, ID_FIRST_ACTION + 1, font)
  let check = mkCheck(dlg, t("Já guardei a chave", "I have kept the key", "Ya guardé la clave"), MARGIN, 162, width, 24,
                      ID_CHECK, false, font)
  let btnOk = newButton(dlg, t("Continuar", "Continue", "Continuar"), MARGIN, 194, half, ID_OK, font)
  let btnCancel = newButton(dlg, t("Cancelar", "Cancel", "Cancelar"), 2 * MARGIN + half, 194, half, ID_CANCEL, font)
  discard SetFocus(field)
  var kept = false
  rodarModal(parent, dlg, @[field, btnSpell, btnCopy, check, btnOk, btnCancel], proc (m: MSG, focus: HWND): ResultadoTecla =
    let button = m.buttonOf(focus, [btnSpell, btnCopy, btnOk, btnCancel])
    if button == btnCancel: return rtFechar
    if button == btnSpell: falar(soletrar(key))
    elif button == btnCopy:
      falar(if paraAreaDeTransferencia(dlg, key): t("Copiado.", "Copied.", "Copiado.")
            else: t("Não foi possível copiar.", "Couldn't copy.", "No se pudo copiar."))
    elif button == btnOk:
      if isChecked(check):
        kept = true
        return rtFechar
      discard SetFocus(check)
      falar(t("Guarde a chave e marque esta caixa para continuar.", "Keep the key and check this box to continue.",
              "Guarda la clave y marca esta casilla para continuar."))
    if button != 0 or (m.message == WM_KEYDOWN and m.wParam == VK_RETURN.WPARAM): return rtConsumida
    rtSeguir)
  if not kept: falar(t("Cancelado. Nada mudou.", "Canceled. Nothing changed.", "Cancelado. Nada cambió."))
  kept

proc editLockedOptions*(parent: HWND, options: var LockedOptions, times, actions: openArray[string],
                        act: proc (dlg: HWND, action: int): bool): bool =
  ## Hidden row and time to close, saved by the Save button, and one button for each of `actions`, which acts at once.
  ## `act` = true closes the window without saving the rest.
  let dlg = criarDialogoModal(parent, t("Conversas trancadas", "Locked chats", "Chats bloqueados"), 520, 214 + actions.len * 40)
  if dlg == 0: return false
  let font = fontePadraoDialogo()
  let width = dlg.wide
  let check = mkCheck(dlg, t("Ocultar a linha Conversas trancadas e abrir pelo PIN ou código secreto na pesquisa",
                             "Hide the Locked chats row and open them with the PIN or secret code in the search",
                             "Ocultar la fila Chats bloqueados y abrirlos con el PIN o código secreto en la búsqueda"),
                      MARGIN, MARGIN, width, 24, ID_CHECK, options.hideRow, font)
  discard criarControleDlg(dlg, "STATIC", t("Fechar sozinhas depois de", "Close by themselves after", "Cerrar solos después de"),
                           0, MARGIN, 46, width, 18, 0, font)
  let combo = criarControleDlg(dlg, "COMBOBOX", "", WS_TABSTOP or WS_VSCROLL or CBS_DROPDOWNLIST, MARGIN, 64, width, 200,
                               ID_COMBO, font)
  for time in times:
    var w = utf8ToWchar(time)
    discard SendMessageW(combo, CB_ADDSTRING, 0, cast[LPARAM](w[0].addr))
  discard SendMessageW(combo, CB_SETCURSEL, options.minutes.WPARAM, 0)
  var y = 100
  var actionButtons: seq[HWND]
  for i, text in actions:
    actionButtons.add newButton(dlg, text, MARGIN, y, width, ID_FIRST_ACTION + i, font)
    y += 40
  let half = (width - MARGIN) div 2
  let btnOk = newButton(dlg, t("Salvar", "Save", "Guardar"), MARGIN, y + 8, half, ID_OK, font)
  let btnCancel = newButton(dlg, t("Cancelar", "Cancel", "Cancelar"), 2 * MARGIN + half, y + 8, half, ID_CANCEL, font)
  discard SetFocus(check)
  var saved = false
  var chosen: LockedOptions
  rodarModal(parent, dlg, @[check, combo] & actionButtons & @[btnOk, btnCancel], proc (m: MSG, focus: HWND): ResultadoTecla =
    if m.message == WM_KEYDOWN and m.wParam in [VK_RETURN.WPARAM, VK_ESCAPE.WPARAM] and
       SendMessageW(combo, CB_GETDROPPEDSTATE, 0, 0) != 0:
      discard SendMessageW(combo, CB_SHOWDROPDOWN, 0, 0)      # only the list closes
      return rtConsumida
    let button = m.buttonOf(focus, actionButtons & @[btnOk, btnCancel])
    if button == btnCancel: return rtFechar
    if button == btnOk:
      chosen = LockedOptions(hideRow: isChecked(check), minutes: max(0, SendMessageW(combo, CB_GETCURSEL, 0, 0).int))
      saved = true
      return rtFechar
    let action = actionButtons.find(button)
    if button != 0 and action >= 0:
      if act(dlg, action): return rtFechar
      discard SetFocus(button)
      return rtConsumida
    if m.message == WM_KEYDOWN and m.wParam == VK_RETURN.WPARAM: return rtConsumida
    rtSeguir)
  if saved: options = chosen
  saved
