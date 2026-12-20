## The signed list of files of a version (SHA256SUMS). First line: "# LiteZapp 1.2.0". Then "hash  path".
import std/strutils

const
  APP_FILE* = "LiteZapp.exe"
  PACKAGE_FOLDER* = "LiteZapp"

type
  ManifestFile* = object
    path*: string     ## "LiteZapp.exe" or "bin/name.dll"
    hash*: string     ## SHA-256, lower case hexadecimal

  Manifest* = object
    version*: string  ## signed too, so an old list cannot be offered as a new version
    files*: seq[ManifestFile]
    packageHash*: string        ## of packageName(version)

proc packageName*(version: string): string =
  ## The only download of a release. Its files are inside the folder PACKAGE_FOLDER.
  "LiteZapp-" & version & ".zip"

proc isUpdatable*(path: string): bool =
  ## Only the program and the DLLs of bin/. Never a path that leaves the folder of the app.
  if path == APP_FILE: return true
  if not path.startsWith("bin/") or not path.endsWith(".dll"): return false
  let name = path["bin/".len .. ^1]
  name.len > ".dll".len and name[0] != '.' and name.allCharsInSet(Letters + Digits + {'.', '_', '-'})

proc parseManifest*(text: string): Manifest =
  ## Other lines are left out.
  for line in text.splitLines():
    let parts = line.splitWhitespace()
    if parts.len == 3 and parts[0] == "#" and parts[1] == "LiteZapp" and result.version.len == 0:
      result.version = parts[2]
    elif parts.len == 2 and parts[0].len == 64 and parts[0].allCharsInSet(HexDigits):
      let path = parts[1].strip(trailing = false, chars = {'*'})
      if isUpdatable(path): result.files.add ManifestFile(path: path, hash: parts[0].toLowerAscii())
      elif path == packageName(result.version): result.packageHash = parts[0].toLowerAscii()
