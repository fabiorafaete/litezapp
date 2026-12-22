## Text of the F1 help: every command is there with its keys of now, in the three languages.
import std/[strutils, unittest]
import config, shortcut_help, shortcut_names, shortcut_rules

proc inLanguage(language: int, all: Shortcuts): string =
  let before = idiomaUi
  idiomaUi = language
  result = shortcutHelp(all)
  idiomaUi = before

suite "shortcut help":
  test "every line of a section is keys and what they do":
    let help = shortcutHelp(firstShortcuts())
    for part in help.split("\n\n"):
      let lines = part.splitLines()
      check lines.len > 1
      check " — " notin lines[0]
      for l in lines[1 .. ^1]:
        checkpoint l
        check l.split(" — ").len == 2 and not l.startsWith(" — ")

  test "the three languages have the same lines":
    let all = firstShortcuts()
    let pt = inLanguage(idPt.ord, all)
    for language in [idEn.ord, idEs.ord]:
      let other = inLanguage(language, all)
      check other != pt
      check other.countLines == pt.countLines
      check other.count(" — ") == pt.count(" — ")

  test "no command is forgotten":
    # With two shortcuts, a command always has a line of its own.
    var all: Shortcuts
    for a in ShortcutAction: all[a] = @[combo(MOD_KEY_CTRL, 1 + a.ord), combo(MOD_KEY_ALT, 1 + a.ord)]
    let help = shortcutHelp(all)
    for a in ShortcutAction:
      checkpoint $a
      check (comboText(all[a][0]) & " / " & comboText(all[a][1]) & " — " & actionName(a)) in help

  test "More options is told for the home screen and for the open chat":
    let help = inLanguage(idPt.ord, firstShortcuts())
    check "Alt+M — Mais opções da tela inicial" in help
    check "Alt+M — Mais opções da conversa aberta" in help

  test "a command without a shortcut has no line":
    var all = firstShortcuts()
    check actionName(saReply) in shortcutHelp(all)
    all[saReply] = @[]
    check actionName(saReply) notin shortcutHelp(all)
    check actionName(saShowWindow) notin shortcutHelp(all)
    var none: Shortcuts
    check actionName(saAnswerCall) notin shortcutHelp(none)

  test "a sequence that the person broke is shown key by key":
    var all = firstShortcuts()
    check "Ctrl+1 a Ctrl+5 — " in inLanguage(idPt.ord, all)
    all[saTab3] = @[combo(MOD_KEY_ALT, ord('S'))]
    let help = inLanguage(idPt.ord, all)
    check "Ctrl+1 a Ctrl+5" notin help
    check "Alt+S — Guia Status" in help
    check "Ctrl+4 — Guia Ligações" in help
