## Shortcuts that the person can change: what each command accepts, who loses a combination, and what is saved.
import std/[sets, strutils, unittest]
import shortcut_rules

const
  F5 = 0x74
  LEFT = 0x25
  TAB = 0x09
  SPACE = 0x20
  K = ord('K')
  CTRL = MOD_KEY_CTRL
  ALT = MOD_KEY_ALT
  SHIFT = MOD_KEY_SHIFT

suite "the first shortcuts":
  test "each command accepts its own, and no two of them compete":
    let first = firstShortcuts()
    for a in ShortcutAction:
      for c in first[a]:
        checkpoint $a
        check comboProblem(a, c) == cpNone
        check first.ownersOf(a, c).len == 0

  test "the call no longer takes Alt+letter from the other programs":
    for a in [saAnswerCall, saEndCall, saAnywhereMicrophone]:
      for c in firstCombos(a) & fallback(a): check c.mods notin [ALT, CTRL, SHIFT]

  test "every command has a name of its own in the file and in the help":
    var keys, places: HashSet[string]
    for a in ShortcutAction:
      keys.incl settingKey(a)
      places.incl placeholder(a)
    check keys.len == ShortcutAction.high.ord + 1 and places.len == keys.len
    check settingKey(saShowWindow) == "show_shortcut"      # saved by older versions
    for a in LASTING - {saShowWindow}: check settingKey(a).startsWith(LASTING_PREFIX)

suite "what a command accepts":
  test "a letter by itself only where no text is typed":
    check comboProblem(saReply, combo(0, K)) == cpNone
    check comboProblem(saStatusNext, combo(SHIFT, K)) == cpNone
    for a in [saNewChat, saRecordVoice, saShowWindow, saMicrophone]:
      check comboProblem(a, combo(0, K)) == cpNeedsModifier
      check comboProblem(a, combo(SHIFT, K)) == cpNeedsModifier
      check comboProblem(a, combo(CTRL, K)) == cpNone
      check comboProblem(a, combo(0, F5)) == cpNone

  test "the keys that move, edit and belong to Windows stay":
    for a in ShortcutAction:
      check comboProblem(a, combo(CTRL, TAB)) == cpReserved
      check comboProblem(a, combo(0, 0x1B)) == cpReserved
      check comboProblem(a, combo(ALT, 0x73)) == cpReserved
      check comboProblem(a, combo(0, SPACE)) == cpReserved
      check comboProblem(a, combo(CTRL, 0x11)) == cpReserved
    check comboProblem(saNewChat, combo(CTRL, ord('V'))) == cpReserved
    check comboProblem(saNewChat, combo(CTRL, LEFT)) == cpReserved
    check comboProblem(saReply, combo(0, LEFT)) == cpReserved
    check comboProblem(saReply, combo(CTRL, LEFT)) == cpNone

  test "in the chat list a letter goes to a name, and Shift with the arrows marks a range":
    for a in [saMarkChat, saMarkAll]:
      check comboProblem(a, combo(0, K)) == cpNeedsModifier
      check comboProblem(a, combo(CTRL, ord('A'))) == cpNone
    for a in [saMarkChat, saMarkAll, saReply]:
      for key in [0x26, 0x28, 0x24, 0x23]: check comboProblem(a, combo(SHIFT, key)) == cpReserved
    check firstShortcuts().ownersOf(saMarkChat, combo(CTRL, SPACE)).len == 0      # the messages are another list

  test "the Windows key only from any program":
    check comboProblem(saNewChat, combo(MOD_KEY_WIN, K)) == cpWindowsKey
    check comboProblem(saShowWindow, combo(MOD_KEY_WIN, K)) == cpNone

  test "the numeric keypad counts as the numbers, except with Alt":
    check pressedCombo(0x61, false, false, false) == combo(0, ord('1'))
    check pressedCombo(0x61, true, false, false) == combo(CTRL, ord('1'))
    check pressedCombo(0x61, false, true, false) == combo(ALT, 0x61)

suite "changing":
  test "a combination in use leaves its owner":
    var all = firstShortcuts()
    check all.ownersOf(saForward, combo(CTRL, ord('N'))) == @[saNewChat]
    all.give(saForward, combo(CTRL, ord('N')), replacing = combo(CTRL, ord('E')))
    check all[saForward] == @[combo(CTRL, ord('N'))] and all[saNewChat].len == 0

  test "the same keys serve two commands that are never heard together":
    let all = firstShortcuts()
    check all.ownersOf(saDeclineWaiting, combo(CTRL, ord('R'))).len == 0      # voice message, in another window
    check all.ownersOf(saForward, combo(CTRL, ord('E'))).len == 0             # camera, only in a call
    check all.ownersOf(saAnswerCall, combo(CTRL, ord('R'))) == @[saRecordVoice, saDeclineWaiting]   # global: all of them

  test "one more, the same again, and the limit":
    var all = firstShortcuts()
    all.give(saNewChat, combo(CTRL, K))
    check all[saNewChat] == @[combo(CTRL, ord('N')), combo(CTRL, K)]
    all.give(saNewChat, combo(CTRL, K), replacing = combo(CTRL, ord('N')))
    check all[saNewChat] == @[combo(CTRL, K)]
    for key in ord('1') .. ord('9'): all.give(saNewChat, combo(CTRL or ALT, key))
    check all[saNewChat].len == MAX_COMBOS

  test "the first one back takes the combination again":
    var all = firstShortcuts()
    all.give(saTranscribe, combo(0, ord('R')))
    check all[saReply] == @[combo(ALT, ord('R'))]
    all.giveFirst(saReply)
    check all[saReply] == firstCombos(saReply) and combo(0, ord('R')) notin all[saTranscribe]

suite "file":
  test "what is written is read back":
    var all = firstShortcuts()
    all.readShortcut("shortcut.reply", "2,75;3,76")
    check all[saReply] == @[combo(2, 75), combo(3, 76)] and combosToText(all[saReply]) == "2,75;3,76"
    all.readShortcut("show_shortcut", "3,76")
    check all[saShowWindow] == @[combo(3, 76)]

  test "empty is a removed shortcut, and what is broken changes nothing":
    var all = firstShortcuts()
    all.readShortcut("shortcut.reply", "")
    check all[saReply].len == 0
    all.readShortcut("shortcut.forward", "x,y")
    all.readShortcut("shortcut.nothing", "2,75")
    check all[saForward] == firstCombos(saForward)

suite "help (F1)":
  test "every command is there, and nothing else is in braces":
    const help = staticRead("../src/ui/shortcuts.nim")
    var known: HashSet[string]
    for a in ShortcutAction:
      known.incl placeholder(a)
      if a notin {saAccount2 .. saAccount8, saStatusReact7}:       # "1 to 9", "1 to 8"
        checkpoint placeholder(a)
        check help.count(placeholder(a)) >= 3               # the three languages
    for piece in help.split('{')[1 .. ^1]:
      let name = "{" & piece.split('}')[0] & "}"
      if name.allCharsInSet({'a'..'z', '0'..'9', '_', '.', '{', '}'}) and not name.startsWith("{.") and name.len > 2:
        checkpoint name
        check name in known
