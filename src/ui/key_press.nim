## One key press, as the handlers of the chat screen receive it.

import winim/lean
import config, shortcut_rules

type
  KeyOutcome* = enum
    ## What a handler decided. The three outcomes are different: do not turn them into a bool.
    keyNotMine      ## not for this handler: the next one is tried
    keyHandled      ## done: handleChatKey returns true and Windows does not see the message
    keyPassThrough  ## stop looking: handleChatKey returns false and the main loop goes on with the message
  KeyPress* = object
    ## A key press and the modifiers read once, when it arrived.
    wParam*: WPARAM
    focus*: HWND
    ctrl*, alt*, shift*: bool
    repeated*: bool   ## automatic repetition (key held down)

var
  pressedOn: HWND        ## control where Enter or Space went down (0 = in a menu)
  shiftLeftoverOn: HWND  ## list that received focus via Shift+Tab while Shift was still held

proc noteShiftFocusMove*(target: HWND) =
  ## Remembers that focus moved to `target` with Shift held (e.g. Shift+Tab), so arrows before releasing Shift
  ## do not start a range selection.
  shiftLeftoverOn = target

proc clearShiftFocusMove*(msg: MSG, focus: HWND) =
  if shiftLeftoverOn == 0: return
  if focus != shiftLeftoverOn or (msg.message == WM_KEYUP and msg.wParam == VK_SHIFT) or
     (GetKeyState(VK_SHIFT) and 0x8000) == 0:
    shiftLeftoverOn = 0

proc asks*(a: ShortcutAction, wParam: WPARAM, ctrl, alt, shift: bool): bool =
  ## Whether the key pressed is a shortcut of the command, with the choices of Settings.
  pressedCombo(wParam.int, ctrl, alt, shift) in config.shortcutsOf(a)

proc asks*(key: KeyPress, a: ShortcutAction): bool = asks(a, key.wParam, key.ctrl, key.alt, key.shift)

proc asksAny*(key: KeyPress, actions: set[ShortcutAction]): bool =
  for a in actions:
    if key.asks(a): return true

proc secondsAsked*(key: KeyPress): float =
  ## How far to move in what is playing; 0 = the key is not one of those.
  if key.asks(saBack5): -5.0
  elif key.asks(saForward5): 5.0
  elif key.asks(saBack30): -30.0
  elif key.asks(saForward30): 30.0
  else: 0.0

proc activates*(key: KeyPress): bool =
  ## Enter or Space on an item of a list. Space counts only by itself: with Ctrl it marks messages.
  key.wParam == VK_RETURN or (key.wParam == VK_SPACE and not key.ctrl and not key.alt and not key.shift)

proc rangeTarget*(key: KeyPress, list: HWND): int =
  ## Shift with Up, Down, Home or End on a list: the row to go to, which may be past the ends. -1 = not one of those.
  if not key.shift or key.ctrl or key.alt or shiftLeftoverOn == list: return -1
  let row = SendMessageW(list, LB_GETCURSEL, 0, 0).int
  if row < 0: return -1
  case key.wParam.int
  of VK_UP: max(0, row - 1)
  of VK_DOWN: row + 1
  of VK_HOME: 0
  of VK_END: SendMessageW(list, LB_GETCOUNT, 0, 0).int
  else: -1

proc heldAfterFocusMoved*(key: int, control: HWND, repeated, inMenu: bool): bool =
  ## Enter or Space still held down after it opened a chat, a window or a menu item. The control that received the
  ## focus did not ask for that key: there it would type spaces, send the draft or press a button.
  if key != VK_RETURN and key != VK_SPACE: return false
  if not repeated:
    pressedOn = if inMenu: HWND(0) else: control
    return false
  not inMenu and control != pressedOn
