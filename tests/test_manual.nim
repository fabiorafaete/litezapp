## The user manual: sections and topics, the search and the three languages.
import std/[strutils, unittest]
import changelog, config, manual

const SAMPLE = """# Title

## Chats

About **chats**.

### Find a chat

1. Press `Ctrl+F`.

### Lock

Ligação trancada.

## Calls

Calling people.
"""

suite "manual":
  test "sections have their opening text and their topics":
    let m = parseManual(SAMPLE)
    check m.len == 2 and m[0].title == "Chats" and m[0].body == "About chats."
    check m[0].children.len == 2 and m[0].children[0].body == "1. Press Ctrl+F."
    check m[1].title == "Calls" and m[1].children.len == 0

  test "the three languages have the same sections, topics and lines":
    let pt = parseManual(MANUAL_FILES[0])
    check pt.len > 5
    for language in 1 .. 2:
      let other = parseManual(MANUAL_FILES[language])
      check other.len == pt.len
      for i, section in pt:
        checkpoint section.title
        check other[i].children.len == section.children.len
        check other[i].body.countLines == section.body.countLines
        for j, topic in section.children:
          checkpoint topic.title
          check other[i].children[j].body.countLines == topic.body.countLines

  test "every section and topic has text, without marks of Markdown":
    for text in MANUAL_FILES:
      for section in parseManual(text):
        checkpoint section.title
        check section.body.len > 0
        for topic in section.children:
          checkpoint topic.title
          check topic.body.len > 0 and topic.children.len == 0
          check "**" notin topic.body and '`' notin topic.body

suite "search in the manual":
  let m = parseManual(SAMPLE)
  test "all the words, in any order, without accents or capitals":
    let found = searchTopics(m, "TRANCADA ligacao")
    check found.len == 1 and found[0].children.len == 1 and found[0].children[0].title == "Lock"
    check countTopics(found) == 1

  test "the opening text of a section also counts":
    let found = searchTopics(m, "people")
    check found.len == 1 and found[0].title == "Calls"

  test "nothing found, and no words":
    check searchTopics(m, "chat xyz").len == 0
    check searchTopics(m, "  ").len == m.len and countTopics(searchTopics(m, "")) == 3

  test "the real manual finds its subjects in the language of the interface":
    idiomaUi = idPt.ord
    check searchTopics(manual.manual(), "transcrever voz").len > 0
    idiomaUi = idEn.ord
    check searchTopics(manual.manual(), "schedule message").len > 0
    idiomaUi = idPt.ord
