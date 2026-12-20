## Hides from the log what identifies a person: phone numbers, ids of people, groups and messages, keys, links and the
## names of files. Done once, in the text that goes to the file (app_log.nim), so no caller has to remember it.
##
## Each number or key becomes "<id3>": the same one all the time while the program is open, so it is still possible to
## follow it through the files. It is a count, not a code made from the number, which could be turned back into it.
##
## The name of a contact, of a group or the text of a message has no shape to recognize: never put it in the log.
import std/[os, strutils, tables]

const
  PHONE_DIGITS = 8        ## a number with this many digits or more may be a phone number or an id
  KEY_LENGTH = 20         ## letters and digits together: id of a message, code of an invite
  LONG_KEY_LENGTH = 30    ## the same with "-" and "_", which names of files also have
  KEY_CHARS = Letters + Digits + {'-', '_'}
  PATH_END = {'"', '<', '>', '|', '*', '?', '\n', '\r', '\t', ':'}     ## what a path cannot have in Windows
  LINK_END = Whitespace + {'"', '\'', '<', '>', ')', ']', ','}
  SCHEMES = ["https://", "http://", "wss://", "whatsapp://"]
  WHATSAPP_LINKS = ["whatsapp.com/", "wa.me/"]

type HiddenIds* = object
  known: Table[string, int]

proc hidden(ids: var HiddenIds, value: string): string =
  "<id" & $ids.known.mgetOrPut(value, ids.known.len + 1) & ">"

proc at(text, part: string, i: int): bool =
  part.len > 0 and i + part.len <= text.len and cmpIgnoreCase(text[i ..< i + part.len], part) == 0

proc untilAny(text: string, start: int, ends: set[char]): int =
  result = start
  while result < text.len and text[result] notin ends: inc result

proc hideRun(ids: var HiddenIds, run: string): string =
  ## A word made of KEY_CHARS.
  if run.len <= 10 and run.startsWith("0x"): return run       # error code of Windows
  var digits, letters, marks = 0
  for c in run:
    if c in Digits: inc digits
    elif c in Letters: inc letters
    else: inc marks
  if digits > 0 and letters > 0 and run.len >= (if marks == 0: KEY_LENGTH else: LONG_KEY_LENGTH): return ids.hidden(run)
  var i = 0
  while i < run.len:
    if run[i] notin Digits:
      result.add run[i]
      inc i
      continue
    var last = i
    while last < run.len and run[last] in Digits: inc last
    let number = run[i ..< last]
    result.add(if number.len >= PHONE_DIGITS: ids.hidden(number) else: number)
    i = last

proc hideSensitive*(ids: var HiddenIds, text: string, folders: openArray[(string, string)] = []): string =
  ## folders: (path, name) of the folders of the program, whose files may be named. From any other, only the extension stays.
  var i = 0
  while i < text.len:
    block piece:
      for scheme in SCHEMES:
        if not text.at(scheme, i): continue
        let host = i + scheme.len
        let last = text.untilAny(i, LINK_END)
        let hostEnd = min(last, text.untilAny(host, {'/', '?', '#'}))
        result.add text[i ..< hostEnd]
        if hostEnd < last: result.add "/..."
        i = last
        break piece
      for link in WHATSAPP_LINKS:
        if not text.at(link, i): continue
        result.add link & "..."
        i = text.untilAny(i, LINK_END)
        break piece
      for (path, name) in folders:
        let last = i + path.len
        if text.at(path, i) and (last == text.len or text[last] in PATH_END + {'\\', '/', ' '}):
          result.add name
          i = last
          break piece
      let drive = i + 2 < text.len and text[i] in Letters and text[i + 1] == ':' and text[i + 2] in {'\\', '/'} and
                  (i == 0 or text[i - 1] notin Letters + Digits)
      if drive or text.at("\\\\", i):
        let last = text.untilAny(i + 2, PATH_END)
        let extension = splitFile(text[i ..< last]).ext
        result.add "<file>"
        if extension.len in 2 .. 6 and extension[1 .. ^1].allCharsInSet(Letters + Digits): result.add extension
        i = last
        break piece
      if text[i] == '+' and i + 1 < text.len and text[i + 1] in Digits:
        var last = i + 1
        var number = ""
        for j in i + 1 ..< text.len:
          if text[j] in Digits:
            number.add text[j]
            last = j + 1
          elif text[j] notin {' ', '(', ')', '-', '.'}: break
        if number.len >= PHONE_DIGITS:
          result.add ids.hidden(number)
          i = last
          break piece
      if text[i] in KEY_CHARS:
        var last = i
        while last < text.len and text[last] in KEY_CHARS: inc last
        result.add ids.hideRun(text[i ..< last])
        i = last
        break piece
      result.add text[i]
      inc i
