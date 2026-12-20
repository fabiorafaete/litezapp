## Settings, Shortcuts page: the commands of the program and their keys, which the person can change, add and remove.

import winim/lean
import accessibility, config, hotkeys, i18n, question_dialog, settings_controls, shortcut_names, shortcut_rules, winutil

const
  ID_GROUP = 900
  ID_LIST = 901
  ID_KEYS = 902
  ID_CHANGE = 903
  ID_ADD = 904
  ID_REMOVE = 905
  ID_RESTORE = 906
  ID_RESTORE_ALL = 907

type Row = tuple[action: ShortcutAction, at: int]   ## `at` = which shortcut of the command; -1 = it has none

var
  groupLabel, groupCombo, listLabel, list, keysLabel, keysField: HWND
  changeButton, addButton, removeButton, restoreButton, restoreAllButton: HWND
  rows: seq[Row]
  capturing = false
  capturingNew = false        ## the keys pressed are one more shortcut, not the change of the selected one

proc selectedGroup(): ShortcutGroup =
  ShortcutGroup(clamp(SendMessageW(groupCombo, CB_GETCURSEL, 0, 0).int, 0, ShortcutGroup.high.ord))

proc selectedRow(): Row = rows[clamp(SendMessageW(list, LB_GETCURSEL, 0, 0).int, 0, rows.high)]

proc keysOf(r: Row): string =
  if r.at < 0: t("nenhum atalho", "no shortcut", "ningún atajo")
  else: comboText(config.shortcutsOf(r.action)[r.at])

proc showKeys() =
  let text =
    if capturing: t("Pressione as teclas do atalho. Esc cancela.", "Press the shortcut keys. Esc cancels.",
                    "Pulse las teclas del atajo. Esc cancela.")
    else: keysOf(selectedRow())
  if getWinText(keysField) != text: setWinText(keysField, text)
  discard EnableWindow(removeButton, WINBOOL(selectedRow().at >= 0))

proc fillList(keep: Row) =
  ## One row for each shortcut, so that each one is changed and removed by itself. The selection stays on `keep`.
  rows.setLen(0)
  var selected = 0
  discard SendMessageW(list, WM_SETREDRAW, 0, 0)
  discard SendMessageW(list, LB_RESETCONTENT, 0, 0)
  for a in ShortcutAction:
    if groupOf(a) != selectedGroup(): continue
    let count = config.shortcutsOf(a).len
    for at in (if count == 0: -1 else: 0) .. count - 1:
      if a == keep.action and (at <= keep.at or at <= 0): selected = rows.len
      rows.add (a, at)
      var text = utf8ToWchar(actionName(a) & ": " & keysOf((a, at)))
      discard SendMessageW(list, LB_ADDSTRING, 0, cast[LPARAM](text[0].addr))
  discard SendMessageW(list, LB_SETCURSEL, selected.WPARAM, 0)
  discard SendMessageW(list, WM_SETREDRAW, 1, 0)
  discard InvalidateRect(list, nil, TRUE)
  showKeys()

proc refreshList() = fillList(selectedRow())

proc applyTexts*() =
  if list == 0: return
  setWinText(groupLabel, t("Mostrar atalhos de", "Show shortcuts of", "Mostrar atajos de"))
  var names: seq[string]
  for g in ShortcutGroup: names.add groupName(g)
  fillCombo(groupCombo, names, SendMessageW(groupCombo, CB_GETCURSEL, 0, 0).int)
  setWinText(listLabel, t("Comandos", "Commands", "Comandos"))
  setWinText(keysLabel, t("Teclas", "Keys", "Teclas"))
  setWinText(changeButton, t("Mudar atalho", "Change shortcut", "Cambiar atajo"))
  setWinText(addButton, t("Adicionar outro atalho", "Add another shortcut", "Agregar otro atajo"))
  setWinText(removeButton, t("Remover atalho", "Remove shortcut", "Quitar atajo"))
  setWinText(restoreButton, t("Voltar este ao padrão", "Restore this one", "Restaurar este"))
  setWinText(restoreAllButton, t("Voltar todos ao padrão", "Restore all", "Restaurar todos"))
  definirDica(list, t("Enter muda o atalho e Delete remove.", "Enter changes the shortcut and Delete removes it.",
                      "Enter cambia el atajo y Supr lo quita."))
  fillList(if rows.len > 0: selectedRow() else: (saShowWindow, 0))

proc loadValues*() =
  if list != 0: refreshList()

proc stopCapture*() =
  ## Also when the window closes or another program comes to the front: the global shortcuts must work again.
  if not capturing: return
  capturing = false
  resumeHotkeys()
  showKeys()

proc startCapture(adding: bool) =
  if adding and config.shortcutsOf(selectedRow().action).len >= MAX_COMBOS:
    falar(t("Este comando já tem o máximo de atalhos.", "This command already has the maximum number of shortcuts.",
            "Este comando ya tiene el máximo de atajos."))
    return
  capturing = true
  capturingNew = adding
  pauseHotkeys()
  showKeys()
  discard SetFocus(keysField)      # a screen reader reads what the field asks for
  if not leitorDeTelaAtivo(): falar(getWinText(keysField))

proc names(actions: seq[ShortcutAction]): string =
  for a in actions:
    if result.len > 0: result.add ", "
    result.add actionName(a) & " (" & groupName(groupOf(a)) & ")"

proc save(shortcuts: Shortcuts, keep: Row, speech: string) =
  config.setShortcuts(shortcuts)
  fillList(keep)
  discard SetFocus(list)
  falar(speech)

proc assign(r: Row, c: KeyCombo) =
  ## Gives the combination to the command. Another one that has it loses it, if the person agrees.
  var shortcuts = config.allShortcuts()
  let owners = shortcuts.ownersOf(r.action, c)
  if owners.len > 0 and not askQuestion(settingsWindow,
      t("Atalho já usado", "Shortcut already used", "Atajo ya usado"),
      t("Usar ", "Use ", "¿Usar ") & comboText(c) & t(" neste comando?", " for this command?", " en este comando?"),
      t("Hoje esse atalho é de: ", "Today this shortcut belongs to: ", "Hoy este atajo es de: ") & names(owners) & ".\n\n" &
        t("Ele passa para: ", "It goes to: ", "Pasa a: ") & actionName(r.action) & ".",
      t("Usar", "Use", "Usar"), t("Cancelar", "Cancel", "Cancelar")):
    discard SetFocus(list)
    return
  shortcuts.give(r.action, c, if capturingNew or r.at < 0: KeyCombo() else: shortcuts[r.action][r.at])
  save(shortcuts, (r.action, shortcuts[r.action].find(c)), t("Atalho definido: ", "Shortcut set: ", "Atajo definido: ") & comboText(c) & ", " &
    actionName(r.action) & ".")

proc problemText(p: ComboProblem): string =
  case p
  of cpNeedsModifier: t("Use Ctrl ou Alt junto com outra tecla. Teclas de função podem ir sozinhas.",
    "Use Ctrl or Alt with another key. Function keys can be used alone.",
    "Usa Ctrl o Alt junto con otra tecla. Las teclas de función pueden ir solas.")
  of cpWindowsKey: t("A tecla Windows só vale nos atalhos globais. Pressione outra combinação.",
    "The Windows key only works in global shortcuts. Press another combination.",
    "La tecla Windows solo sirve en los atajos globales. Pulsa otra combinación.")
  of cpReserved: t("Essa combinação é do Windows, da navegação ou da edição de texto. Pressione outra.",
    "That combination belongs to Windows, to navigation or to text editing. Press another one.",
    "Esa combinación es de Windows, de la navegación o de la edición de texto. Pulsa otra.")
  of cpNone: ""

proc modifierDown(key: int32): bool = GetKeyState(key) < 0

proc captured(vk: int) =
  let row = selectedRow()
  var c = pressedCombo(vk, modifierDown(VK_CONTROL), modifierDown(VK_MENU), modifierDown(VK_SHIFT))
  if modifierDown(VK_LWIN) or modifierDown(VK_RWIN): c.mods = c.mods or MOD_KEY_WIN
  if row.action.worksAnywhere: c.key = vk       # for Windows, the numeric keypad has keys of its own
  let problem = comboProblem(row.action, c)
  if problem != cpNone:
    falar(problemText(problem))
    return
  if row.action.worksAnywhere and not hotkeyIsFree(settingsWindow, c):
    falar(comboText(c) & t(" já está em uso por outro programa. Pressione outra combinação.",
      " is already in use by another program. Press another combination.",
      " ya está en uso por otro programa. Pulsa otra combinación."))
    return
  stopCapture()
  assign(row, c)

proc removeSelected() =
  let row = selectedRow()
  if row.at < 0:
    falar(t("Este comando não tem atalho.", "This command has no shortcut.", "Este comando no tiene atajo."))
    return
  var shortcuts = config.allShortcuts()
  shortcuts[row.action].delete(row.at)
  save(shortcuts, (row.action, row.at - 1), t("Atalho removido.", "Shortcut removed.", "Atajo quitado."))

proc restoreSelected() =
  let row = selectedRow()
  var shortcuts = config.allShortcuts()
  var owners: seq[ShortcutAction]
  for c in firstCombos(row.action):
    for a in shortcuts.ownersOf(row.action, c):
      if a notin owners: owners.add a
  shortcuts.giveFirst(row.action)
  save(shortcuts, (row.action, 0), t("Padrão restaurado.", "Default restored.", "Valor inicial restaurado.") &
    (if owners.len > 0: t(" Saiu de: ", " Taken from: ", " Se quitó de: ") & names(owners) & "." else: ""))

proc restoreAll() =
  if askQuestion(settingsWindow, t("Voltar todos ao padrão", "Restore all", "Restaurar todos"),
      t("Voltar todos os atalhos ao padrão?", "Restore every shortcut?", "¿Restaurar todos los atajos?"),
      t("Os atalhos que você mudou, adicionou ou removeu voltam a ser os do programa.",
        "The shortcuts you changed, added or removed go back to the ones of the program.",
        "Los atajos que cambiaste, agregaste o quitaste vuelven a ser los del programa."),
      t("Restaurar", "Restore", "Restaurar"), t("Cancelar", "Cancel", "Cancelar")):
    save(firstShortcuts(), (selectedRow().action, 0), t("Padrões restaurados.", "Defaults restored.", "Valores iniciales restaurados."))

proc handleKey*(msg: MSG): bool =
  ## Before the dialog: the keys of a new shortcut, and Enter, Space and Delete in the list. true = already handled.
  let repeated = (msg.lParam and (1 shl 30)) != 0
  if capturing:
    if msg.message in [WM_KEYUP.UINT, WM_SYSKEYUP.UINT, WM_CHAR.UINT, WM_SYSCHAR.UINT]: return true
    if msg.message notin [WM_KEYDOWN.UINT, WM_SYSKEYDOWN.UINT]: return false
    result = true
    if repeated or isModifierKey(msg.wParam.int): return
    if msg.wParam == VK_ESCAPE and not modifierDown(VK_CONTROL) and not modifierDown(VK_MENU):
      stopCapture()
      discard SetFocus(list)
      falar(t("Cancelado.", "Cancelled.", "Cancelado."))
    else: captured(msg.wParam.int)
  elif msg.message == WM_KEYDOWN and list != 0 and msg.hwnd == list and not modifierDown(VK_CONTROL) and
      not modifierDown(VK_SHIFT):
    case msg.wParam.int
    of VK_RETURN, VK_SPACE:
      if not repeated: startCapture(adding = false)
      return true
    of VK_DELETE:
      if not repeated: removeSelected()
      return true
    else: discard

proc handleCommand*(id, code: int) =
  case id
  of ID_GROUP:
    if code == CBN_SELCHANGE: fillList((saShowWindow, 0))
  of ID_LIST:
    if code == LBN_SELCHANGE: showKeys()
    elif code == LBN_DBLCLK: startCapture(adding = false)
  of ID_CHANGE:
    if code == BN_CLICKED: startCapture(adding = false)
  of ID_ADD:
    if code == BN_CLICKED: startCapture(adding = true)
  of ID_REMOVE:
    if code == BN_CLICKED: removeSelected()
  of ID_RESTORE:
    if code == BN_CLICKED: restoreSelected()
  of ID_RESTORE_ALL:
    if code == BN_CLICKED: restoreAll()
  else: discard

proc createPage*(hInst: HINSTANCE, parent: HWND): seq[HWND] =
  const
    LIST_HEIGHT = 300
    BUTTONS_X = 392
    BUTTON_WIDTH = 210
  let top = CONTENT_TOP
  let frame = newGroup(hInst, parent, gcAtalho, 8, top, GROUP_WIDTH, LIST_HEIGHT + 130)
  groupLabel = newLabel(hInst, parent, 16, top + 26, 150, 20)
  groupCombo = newCombo(hInst, parent, ID_GROUP, 170, top + 22, 300, [])
  listLabel = newLabel(hInst, parent, 16, top + 58, 200, 20)
  list = CreateWindowW("LISTBOX", "", WS_CHILD or WS_TABSTOP or WS_VSCROLL or WS_BORDER or LBS_NOTIFY or
    LBS_HASSTRINGS or LBS_NOINTEGRALHEIGHT,
    16, int32(top + 80), 364, LIST_HEIGHT, parent, cast[HMENU](ID_LIST), hInst, nil)
  changeButton = newButton(hInst, parent, ID_CHANGE, BUTTONS_X, top + 80, BUTTON_WIDTH)
  addButton = newButton(hInst, parent, ID_ADD, BUTTONS_X, top + 116, BUTTON_WIDTH)
  removeButton = newButton(hInst, parent, ID_REMOVE, BUTTONS_X, top + 152, BUTTON_WIDTH)
  restoreButton = newButton(hInst, parent, ID_RESTORE, BUTTONS_X, top + 188, BUTTON_WIDTH)
  restoreAllButton = newButton(hInst, parent, ID_RESTORE_ALL, BUTTONS_X, top + 224, BUTTON_WIDTH)
  keysLabel = newLabel(hInst, parent, 16, top + LIST_HEIGHT + 94, 60, 20)
  keysField = CreateWindowExW(WS_EX_CLIENTEDGE, "EDIT", "", WS_CHILD or WS_TABSTOP or ES_READONLY or ES_AUTOHSCROLL,
    80, int32(top + LIST_HEIGHT + 90), 522, 26, parent, cast[HMENU](ID_KEYS), hInst, nil)
  startGroup(groupLabel)
  rows = @[(saShowWindow, -1)]
  @[frame, groupLabel, groupCombo, listLabel, list, changeButton, addButton, removeButton, restoreButton, restoreAllButton,
    keysLabel, keysField]

proc takeSnapshot*(): Shortcuts = config.allShortcuts()

proc restore*(shortcuts: Shortcuts) =
  stopCapture()
  config.setShortcuts(shortcuts)
