## One key press, as the handlers of the chat screen receive it.

import winim/lean

type
  KeyOutcome* = enum
    ## What a handler decided. The three outcomes are different: do not turn them into a bool.
    keyNotMine      ## not for this handler: the next one is tried
    keyHandled      ## done: tratarTeclaChat returns true and Windows does not see the message
    keyPassThrough  ## stop looking: tratarTeclaChat returns false and the main loop goes on with the message
  KeyPress* = object
    ## A key press and the modifiers read once, when it arrived.
    wParam*: WPARAM
    focus*: HWND
    ctrl*, alt*, shift*: bool
    repeated*: bool   ## automatic repetition (key held down)
