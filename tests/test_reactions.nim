## Who reacted to a message: each person has one reaction, and the row keeps the summary.
import std/[os, unittest]
import app_data, database

let folder = getTempDir() / "litezapp_reactions_" & $getCurrentProcessId()
createDir(folder)
putEnv("LOCALAPPDATA", folder)

proc by(author, emoji: string, name = ""): Reaction = Reaction(author: author, name: name, emoji: emoji)

suite "reactions":
  check abrirBanco() == ""

  test "the second reaction of a person takes the place of the first":
    var r = withReaction(@[], by("a", "👍"))
    r = withReaction(r, by("b", "👍"))
    r = withReaction(r, by("a", "😂"))
    check r.len == 2
    let summary = parsearReacoesMsg(reactionSummary(r))
    check summary.len == 2
    for item in summary: check item.count == 1

  test "taken back":
    let r = withReaction(@[by("a", "👍"), by("", "👍")], by("a", ""))
    check r == @[by("", "👍")]
    check minhaReacaoNaMsg(reactionSummary(r)) == "👍"
    check reactionSummary(withReaction(r, by("", ""))) == ""

  test "messages that only had the count keep it":
    let old = reactionSummary(@[by("", "👍"), by("a", "👍"), by("b", "😂")])
    check reactionSummary(reactionsFromSummary(old)) == old
    let after = react("m1", old, by("c", "😂", "Cris"))
    var laughs = 0
    for item in parsearReacoesMsg(after):
      if item.emoji == "😂": laughs = item.count
    check laughs == 2
    check reactionsOf("m1").len == 4
    check by("c", "😂", "Cris") in reactionsOf("m1")

  test "saved again after a removal":
    discard react("m2", "", by("a", "👍"))
    check react("m2", "", by("a", "")) == ""
    check reactionsOf("m2").len == 0

  fecharBanco()
  removeDir(folder)
