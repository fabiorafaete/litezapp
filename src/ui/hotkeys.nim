## Shortcuts that work from any program: registered in Windows while some window wants them, and registered again when
## the person changes them in Settings.

import winim/lean
import app_log, config, shortcut_names, shortcut_rules

const
  FIRST_ID = 9100
  IDS_PER_ACTION = MAX_COMBOS + 1    ## the last one is the fallback
  MOD_NO_REPEAT = 0x4000             ## holding the key counts once

var
  wantedBy: array[ShortcutAction, HWND]        ## window that receives WM_HOTKEY; 0 = not needed now
  registered: array[ShortcutAction, seq[tuple[id: int32, combo: KeyCombo]]]
  paused = false

proc register(window: HWND, id: int, c: KeyCombo): bool =
  RegisterHotKey(window, id.int32, UINT(c.mods or MOD_NO_REPEAT), c.key.UINT) != 0

proc take(a: ShortcutAction) =
  let window = wantedBy[a]
  if window == 0 or paused or registered[a].len > 0: return
  let first = FIRST_ID + a.ord * IDS_PER_ACTION
  let combos = config.shortcutsOf(a)
  for i, c in combos:
    if register(window, first + i, c): registered[a].add (int32(first + i), c)
    else: escreverLog("ATALHO: em uso por outro programa: " & comboText(c))
  let other = fallback(a)
  if combos.len > 0 and registered[a].len == 0 and other.key != 0 and register(window, first + MAX_COMBOS, other):
    registered[a].add (int32(first + MAX_COMBOS), other)

proc leave(a: ShortcutAction) =
  for r in registered[a]: discard UnregisterHotKey(wantedBy[a], r.id)
  registered[a].setLen(0)

proc wantHotkey*(a: ShortcutAction, window: HWND) =
  if wantedBy[a] != window: leave(a)
  wantedBy[a] = window
  take(a)

proc dropHotkey*(a: ShortcutAction) =
  leave(a)
  wantedBy[a] = 0

proc refreshHotkeys*() =
  for a in ShortcutAction: leave(a)
  for a in ShortcutAction: take(a)

proc pauseHotkeys*() =
  ## While the person presses a new shortcut: Windows would run the old command instead of handing over the keys.
  paused = true
  for a in ShortcutAction: leave(a)

proc resumeHotkeys*() =
  paused = false
  refreshHotkeys()

proc hotkeyIsFree*(window: HWND, c: KeyCombo): bool =
  ## Whether no other program owns it. Only with pauseHotkeys: the ones of LiteZapp also count.
  result = register(window, FIRST_ID - 1, c)
  if result: discard UnregisterHotKey(window, int32(FIRST_ID - 1))

proc hotkeySpeech*(a: ShortcutAction): string =
  ## The keys that work right now; empty when none does.
  if registered[a].len > 0: comboSpeech(registered[a][0].combo) else: ""

proc hotkeyText*(a: ShortcutAction): string =
  ## "Alt+Shift+R": the keys that work right now, to show on a button; empty when none does.
  if registered[a].len > 0: comboText(registered[a][0].combo) else: ""

proc hotkeyAction*(id: WPARAM): ShortcutAction =
  ShortcutAction(clamp((id.int - FIRST_ID) div IDS_PER_ACTION, 0, ShortcutAction.high.ord))

config.onShortcutsChanged(refreshHotkeys)
