## Replaces the files of the app by the new ones, and puts the old ones back if something goes wrong.
##
## Windows lets a file in use be renamed, so each old file becomes "name.old". Before touching anything, the list of
## files goes to a journal: if the computer turns off in the middle, the next start undoes everything.
import std/[os, strutils]

const
  JOURNAL = "atualizacao_pendente.flag"
  OLD_EXT = ".old"
  FAILED_EXT = ".failed"
  REPLACED = "replaced "
  ADDED = "added "

proc journalPath(folder: string): string = folder / JOURNAL

proc updatePending*(folder: string): bool = fileExists(journalPath(folder))

proc removeQuietly(path: string) =
  try: removeFile(path)
  except CatchableError: discard

proc undoUpdate*(folder: string): bool =
  ## Puts the old files back. False = some file could not be restored. The journal always goes away, so a file that
  ## cannot be restored does not stop the app at every start.
  result = true
  var lines: seq[string]
  try: lines = readFile(journalPath(folder)).splitLines()
  except CatchableError: return false
  for line in lines:
    let replaced = line.startsWith(REPLACED)
    if not replaced and not line.startsWith(ADDED): continue
    let path = folder / line[(if replaced: REPLACED.len else: ADDED.len) .. ^1]
    if replaced and not fileExists(path & OLD_EXT): continue   # stopped before reaching this one
    try:
      if fileExists(path):
        removeQuietly(path & FAILED_EXT)
        moveFile(path, path & FAILED_EXT)
      if replaced: moveFile(path & OLD_EXT, path)
      removeQuietly(path & FAILED_EXT)
    except CatchableError: result = false
  removeQuietly(journalPath(folder))

proc swapFiles*(folder: string, files: openArray[tuple[source, target: string]]): string =
  ## target is relative to folder. "" = done and waiting for acceptUpdate or undoUpdate; otherwise the reason, with
  ## everything as it was. The program itself should be the last one.
  try:
    var journal = ""
    for f in files:
      let path = folder / f.target
      if fileExists(path & OLD_EXT): removeFile(path & OLD_EXT)
      journal.add (if fileExists(path): REPLACED else: ADDED) & f.target & "\n"
    writeFile(journalPath(folder), journal)
  except CatchableError as e:
    removeQuietly(journalPath(folder))
    return e.msg
  try:
    for f in files:
      let path = folder / f.target
      createDir(path.parentDir)
      if fileExists(path): moveFile(path, path & OLD_EXT)
      moveFile(f.source, path)
  except CatchableError as e:
    discard undoUpdate(folder)
    return e.msg

proc acceptUpdate*(folder: string) =
  ## The new version works: it will not be undone. The old files may still be in use, see removeLeftovers.
  removeFile(journalPath(folder))

proc removeLeftovers*(folder, appName: string) =
  ## Old files of a finished update. What is still in use goes at the next start.
  if updatePending(folder): return
  for ext in [OLD_EXT, FAILED_EXT]:
    if fileExists(folder / appName & ext): removeQuietly(folder / appName & ext)
    for path in walkFiles(folder / "bin" / "*.dll" & ext): removeQuietly(path)
