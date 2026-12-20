## One key press, as the handlers of the chat screen receive it.

import winim/lean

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

var pressedOn: HWND   ## control where Enter or Space went down (0 = in a menu)

proc activates*(key: KeyPress): bool =
  ## Enter or Space on an item of a list. Space counts only by itself: with Ctrl it marks messages.
  key.wParam == VK_RETURN or (key.wParam == VK_SPACE and not key.ctrl and not key.alt and not key.shift)

proc heldAfterFocusMoved*(key: int, control: HWND, repeated, inMenu: bool): bool =
  ## Enter or Space still held down after it opened a chat, a window or a menu item. The control that received the
  ## focus did not ask for that key: there it would type spaces, send the draft or press a button.
  if key != VK_RETURN and key != VK_SPACE: return false
  if not repeated:
    pressedOn = if inMenu: HWND(0) else: control
    return false
  not inMenu and control != pressedOn
