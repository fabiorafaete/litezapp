## What changed in each version: the files of docs/changelog, which go inside the program, and the notes of a release.

import std/[algorithm, os, strutils, times]
import app_version, i18n, semver

type
  Topic* = object
    title*, body*: string        ## plain text
    children*: seq[Topic]

  Texts* = array[3, string]      ## Portuguese, English, Spanish, in Markdown

const
  UNRELEASED* = "unreleased"
  SUFFIXES = [".md", ".en.md", ".es.md"]

  FILES = block:
    ## version -> its texts, read when the program is compiled
    var files: seq[(string, Texts)]
    let folder = currentSourcePath().parentDir.parentDir.parentDir / "docs" / "changelog"
    for kind, path in walkDir(folder):
      let name = path.extractFilename
      if not name.endsWith(".md") or name.endsWith(".en.md") or name.endsWith(".es.md"): continue
      let version = name[0 ..< name.len - ".md".len]
      var texts: Texts
      for i, suffix in SUFFIXES: texts[i] = staticRead(folder / (version & suffix))
      files.add (version, texts)
    files

proc headingLevel(line: string): int =
  ## 0 = not a heading.
  while result < line.len and line[result] == '#': inc result
  if result > 6 or result >= line.len or line[result] != ' ': result = 0

proc plainText*(markdown: string): string =
  ## Without the marks that a screen reader would spell: bold, code, quote and link.
  var lines: seq[string]
  for raw in markdown.splitLines():
    var line = raw.strip(leading = false)
    let start = line.strip()
    if start.startsWith("```") or start.startsWith("<!--"): continue
    if headingLevel(start) > 0: line = start[headingLevel(start) .. ^1].strip()
    elif start.startsWith(">"): line = start[1 .. ^1].strip()
    line = line.multiReplace(("**", ""), ("`", ""))
    var i = 0
    while true:                          # [text](address) -> text (address)
      let middle = line.find("](", i)
      if middle < 0: break
      let open = line.rfind('[', last = middle)
      let close = line.find(')', middle)
      if open < 0 or close < 0:
        i = middle + 2
        continue
      let link = line[open + 1 ..< middle] & " (" & line[middle + 2 ..< close] & ")"
      line = line[0 ..< open] & link & line[close + 1 .. ^1]
      i = open + link.len
    lines.add line
  lines.join("\n").strip()

proc parseTopics*(markdown, title: string): Topic =
  ## "###" is a topic and "####" is inside it. "#" and "##" are the title of the version, which the caller gives.
  type Open = tuple[level: int, topic: Topic, lines: seq[string]]
  var open: seq[Open] = @[(0, Topic(title: title), newSeq[string]())]
  proc closeUntil(open: var seq[Open], level: int) =
    while open.len > 0 and open[^1].level >= level:
      var last = open.pop()
      last.topic.body = plainText(last.lines.join("\n"))
      if open.len == 0:
        open.add last
        return
      open[^1].topic.children.add last.topic
  for line in markdown.splitLines():
    let level = headingLevel(line)
    if level >= 3:
      closeUntil(open, level)
      open.add (level, Topic(title: plainText(line)), newSeq[string]())
    elif level == 0: open[^1].lines.add line
  closeUntil(open, 1)
  closeUntil(open, 0)
  open[0].topic

proc isEmpty*(topic: Topic): bool = topic.body.len == 0 and topic.children.len == 0

proc versionDate(markdown: string): string =
  ## "## [1.2.0] - 2026-12-20"
  for line in markdown.splitLines():
    if not line.startsWith("## ["): continue
    let at = line.find("] - ")
    if at < 0: return ""
    try: return shortDate(parse(line[at + 4 .. ^1].strip(), "yyyy-MM-dd"))
    except CatchableError: return ""

proc history*(files: openArray[(string, Texts)] = FILES): seq[Topic] =
  ## From the newest to the oldest, in the language of the interface. What is not published yet comes first.
  var sorted = @files
  sorted.sort(proc (a, b: (string, Texts)): int =
    if a[0] == UNRELEASED: -1
    elif b[0] == UNRELEASED: 1
    else: compareVersions(b[0], a[0]))
  for (version, texts) in sorted:
    let text = t(texts[0], texts[1], texts[2])
    let date = versionDate(text)
    let title =
      if version != UNRELEASED: version & (if date.len > 0: " (" & date & ")" else: "")
      elif isPreRelease(VERSAO_APP): VERSAO_APP      # a test version has what is not in a final one yet
      else: t("Não lançado", "Unreleased", "Sin publicar")
    let topic = parseTopics(text, title)
    if not topic.isEmpty: result.add topic

proc changelogFiles*(): seq[(string, Texts)] = @FILES
