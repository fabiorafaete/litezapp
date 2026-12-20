## Shortcuts of the call that work from any program. They exist only while the call needs them.

import call_state, calls, hotkeys, shortcut_rules

proc sync(a: ShortcutAction, needed: bool) =
  if needed and callWindow != 0: wantHotkey(a, callWindow) else: dropHotkey(a)

proc syncShortcuts*() =
  ## Answering only while it rings; declining or ending during the whole call; microphone and camera once it allows them.
  sync(saAnswerCall, podeAtender(call) and not answering)
  sync(saEndCall, call.ativa)
  sync(saAnywhereMicrophone, podeMudo(call))
  sync(saAnywhereCamera, podeMudo(call))

proc dropCallShortcuts*() =
  for a in [saAnswerCall, saEndCall, saAnywhereMicrophone, saAnywhereCamera]: dropHotkey(a)
