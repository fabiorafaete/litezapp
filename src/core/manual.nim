## The user manual: the files docs/manual*.md, which go inside the program, by topic, and the search in it.
## In the files, "##" is a section, with its opening text, and "###" is a topic of the section.

import std/[os, strutils]
import changelog, contact_ids, i18n

const
  DOCS = currentSourcePath().parentDir.parentDir.parentDir / "docs"
  MANUAL_FILES*: Texts = [staticRead(DOCS / "manual.md"), staticRead(DOCS / "manual.en.md"), staticRead(DOCS / "manual.es.md")]

proc parseManual*(markdown: string): seq[Topic] =
  ## What comes before the first section is only the title of the file.
  var title = ""
  var lines: seq[string]
  proc close(sections: var seq[Topic]) =
    if title.len > 0: sections.add parseTopics(lines.join("\n"), title)
    lines.setLen(0)
  for line in markdown.splitLines():
    if line.startsWith("## "):
      close(result)
      title = plainText(line)
    else: lines.add line
  close(result)

proc manual*(): seq[Topic] = parseManual(t(MANUAL_FILES[0], MANUAL_FILES[1], MANUAL_FILES[2]))

proc has(text: string, words: seq[string]): bool =
  let folded = normalizarTextoBusca(text)
  for w in words:
    if w notin folded: return false
  true

proc searchTopics*(topics: openArray[Topic], query: string): seq[Topic] =
  ## Only the topics with all the words, in any order, without accents. The name of the section counts for its topics.
  ## A section stays when it has the words or when one of its topics does. No words = everything.
  let words = normalizarTextoBusca(query).splitWhitespace()
  for section in topics:
    var found = Topic(title: section.title, body: section.body)
    for topic in section.children:
      if has(section.title & "\n" & topic.title & "\n" & topic.body, words): found.children.add topic
    if found.children.len > 0 or has(section.title & "\n" & section.body, words): result.add found

func countTopics*(topics: openArray[Topic]): int =
  for section in topics: result += max(section.children.len, 1)
