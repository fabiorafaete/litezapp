## Every page of Settings receives the commands of all of them: two controls with the same number would act together.
import std/[os, strutils, tables, unittest]

suite "numbers of the controls in Settings":
  test "no two controls share one":
    var owner: Table[int, string]
    for path in walkFiles(currentSourcePath().parentDir.parentDir / "src" / "ui" / "settings*.nim"):
      for line in readFile(path).splitLines():
        let parts = line.split('#')[0].split('=')
        if parts.len != 2 or not parts[0].startsWith("  ID_"): continue
        let value = parts[1].strip()
        if value.len == 0 or not value.allCharsInSet(Digits): continue
        let name = path.extractFilename & " " & parts[0].strip()
        let number = parseInt(value)
        checkpoint name & " and " & owner.getOrDefault(number)
        check number notin owner
        owner[number] = name
    check owner.len > 30
