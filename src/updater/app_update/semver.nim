## Semantic versions (1.10.0 > 1.9.3) and the two update channels. No I/O.
import std/strutils

type
  Version* = object
    numbers*: seq[int]
    preRelease*: string   ## "" = final version; otherwise e.g. "alpha.1", which is older than the final one
    valid*: bool

  ReleaseChannel* = enum
    rcStable   ## final versions only
    rcAlpha    ## also the test versions

proc parseVersion*(s: string): Version =
  ## Accepts "v1.2.3" and "1.2.3-alpha.1".
  var text = s.strip()
  if text.len > 0 and text[0] in {'v', 'V'}: text = text[1 .. ^1]
  let dash = text.find('-')
  let base = if dash >= 0: text[0 ..< dash] else: text
  for part in base.split('.'):
    if part.len == 0 or part.len > 9 or not part.allCharsInSet(Digits): return Version()
    result.numbers.add parseInt(part)
  if dash >= 0:
    result.preRelease = text[dash + 1 .. ^1]
    if result.preRelease.len == 0: return Version()
  result.valid = true

proc comparePreRelease(a, b: string): int =
  ## Rules of semver.org: numbers compare as numbers, so alpha.10 is newer than alpha.9.
  let x = a.split('.')
  let y = b.split('.')
  for i in 0 ..< min(x.len, y.len):
    let xNumber = x[i].len in 1 .. 9 and x[i].allCharsInSet(Digits)
    let yNumber = y[i].len in 1 .. 9 and y[i].allCharsInSet(Digits)
    let order = if xNumber and yNumber: cmp(parseInt(x[i]), parseInt(y[i]))
                elif xNumber: -1
                elif yNumber: 1
                else: cmp(x[i], y[i])
    if order != 0: return (if order < 0: -1 else: 1)
  cmp(x.len, y.len)

proc compareVersions*(a, b: string): int =
  ## -1, 0 or 1. An invalid version is older than any valid one.
  let x = parseVersion(a)
  let y = parseVersion(b)
  if not x.valid or not y.valid: return ord(x.valid) - ord(y.valid)
  for i in 0 ..< max(x.numbers.len, y.numbers.len):
    let order = cmp(if i < x.numbers.len: x.numbers[i] else: 0, if i < y.numbers.len: y.numbers[i] else: 0)
    if order != 0: return order
  if x.preRelease == y.preRelease: 0
  elif x.preRelease == "": 1
  elif y.preRelease == "": -1
  else: comparePreRelease(x.preRelease, y.preRelease)

proc isNewer*(current, remote: string): bool = compareVersions(remote, current) > 0

proc isPreRelease*(version: string): bool = parseVersion(version).preRelease.len > 0

proc defaultChannel*(version: string): ReleaseChannel =
  ## Who installed a test version keeps getting them, until another channel is chosen in Settings.
  if isPreRelease(version): rcAlpha else: rcStable
