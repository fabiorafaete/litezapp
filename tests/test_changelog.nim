## Notes of each version: topics, plain text, order and the three languages.
import std/[strutils, unittest]
import changelog, config, github, i18n

proc shape(t: Topic): string =
  result = "(" & $t.body.count("\n- ") & $t.body.startsWith("- ")
  for c in t.children: result.add shape(c)
  result.add ")"

suite "topics of the notes":
  test "topics inside topics, without the title of the version":
    let t = parseTopics("## [1.2.0] - 2026-01-02\n\nIntro.\n\n### Added\n\n#### Chats\n- One\n- Two\n#### Calls\n- Three\n### Fixed\n- Four", "Title")
    check t.title == "Title" and t.body == "Intro."
    check t.children.len == 2 and t.children[0].title == "Added" and t.children[0].body == ""
    check t.children[0].children.len == 2 and t.children[0].children[0].body == "- One\n- Two"
    check t.children[1].title == "Fixed" and t.children[1].body == "- Four"

  test "notes without topics, and no notes":
    check parseTopics("Just text\n#hashtag", "x").body == "Just text\n#hashtag"
    check parseTopics("", "x").isEmpty and parseTopics("## [Unreleased]\n", "x").isEmpty

  test "the marks of Markdown are not read":
    check plainText("- **Bold** and `Ctrl+A`, see [page](https://a.b/c) [x](y)") == "- Bold and Ctrl+A, see page (https://a.b/c) x (y)"
    check plainText("a ](b) [c") == "a ](b) [c"
    check plainText("<!-- note -->\n> quote\n```\ncode\n```") == "quote\ncode"

suite "history":
  let texts = ["1.9.0", "unreleased", "1.10.0"]
  test "newest first, with what is not published on top, in the language of the interface":
    var files: seq[(string, Texts)]
    for v in texts:
      files.add (v, ["## [" & v & "] - 2026-02-03\n### Pt\n- a", "## [" & v & "] - 2026-02-03\n### En\n- a", "### Es\n- a"])
    idiomaUi = idEn.ord
    let h = history(files)
    check h.len == 3 and h[1].title == "1.10.0 (02/03/2026)" and h[2].title == "1.9.0 (02/03/2026)"
    check h[0].children[0].title == "En"
    idiomaUi = idPt.ord
    check history(files)[1].title == "1.10.0 (03/02/2026)" and history(files)[1].children[0].title == "Pt"

  test "the files of this version have the same topics and items in the three languages":
    check changelogFiles().len > 0
    for (version, texts) in changelogFiles():
      checkpoint version
      let pt = parseTopics(texts[0], "")
      check shape(pt) == shape(parseTopics(texts[1], "")) and shape(pt) == shape(parseTopics(texts[2], ""))

suite "notes of a release":
  test "each language reads its part":
    let notes = "<!-- pt -->\r\n### Novo\r\n<!-- /pt -->\n<details>\n<!-- en -->\n### New\n<!-- /en -->\n</details>"
    idiomaUi = idEn.ord
    check localizedNotes(ReleaseInfo(notes: notes)) == "### New"
    idiomaUi = idPt.ord
    check localizedNotes(ReleaseInfo(notes: notes)) == "### Novo"

  test "without the marks, the whole text of the release":
    idiomaUi = idEn.ord
    check localizedNotes(ReleaseInfo(notes: "Texto")) == "Texto"
    idiomaUi = idPt.ord
    check localizedNotes(ReleaseInfo(notes: "Texto")) == "Texto"
