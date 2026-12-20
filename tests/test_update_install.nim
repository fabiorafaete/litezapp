## A whole update, with real processes and a local server: download, signature, swap of the program in use and of a
## DLL, start of the new version and return to the old one. This program plays every part:
##   "old" downloads and installs; UPDATED_FLAG is the new version; without arguments, it runs the tests.
import std/[atomics, base64, nativesockets, net, options, os, osproc, strutils, times, unittest]
import accounts, crypto_ffi, download, file_swap, github, installer, semver, update_manifest

const VERSION = "1.0.0-alpha.2"

proc note(text: string) =
  let file = open(appFolder() / "notes.txt", fmAppend)
  file.writeLine(text)
  file.close()

proc quietPhase(phase: DownloadPhase, received, total: int64) {.gcsafe.} = discard

proc releaseAt(port: string): ReleaseInfo =
  result = ReleaseInfo(version: VERSION, preRelease: true)
  for name in [packageName(VERSION), "SHA256SUMS", "SHA256SUMS.minisig"]:
    result.assets.add ReleaseAsset(name: name, url: "http://127.0.0.1:" & port & "/" & name, size: 10)

if paramCount() == 3 and paramStr(1) == "old":
  var canceled: Atomic[bool]
  let update = downloadUpdate(releaseAt(paramStr(2)), appFolder(), appName(), quietPhase, addr canceled, paramStr(3))
  if not update.ok: note "refused"
  else:
    note "downloaded " & $update.files.len
    note(if installAndStart(update.files).len == 0: "installed" else: "returned")
  quit 0

if paramCount() == 3 and paramStr(1) == UPDATED_FLAG and paramStr(3) == accountArguments(1):
  if fileExists(appFolder() / "broken"): quit 1
  finishUpdate(parseInt(paramStr(2)))
  discard recoverInterruptedUpdate()
  note "new version running"
  quit 0

if paramCount() == 1 and paramStr(1) == "start":
  note(if recoverInterruptedUpdate(): "recovered" else: "normal start")
  quit 0
if paramCount() == 2 and paramStr(1) == ROLLED_BACK_FLAG and paramStr(2) == accountArguments(1):
  note "earlier version running"
  quit 0

# ------------------------------------------------------------------ local server

var
  served: string              ## folder with the files of the release
  server: Socket
  serving: Thread[void]

proc serve() {.thread.} =
  {.cast(gcsafe).}:
    while true:
      var client: Socket
      try:
        server.accept(client)
        let path = served / extractFilename(client.recvLine().split(' ')[1])
        while client.recvLine() notin ["\r\n", ""]: discard
        if fileExists(path):
          let data = readFile(path)
          client.send("HTTP/1.1 200 OK\r\nConnection: close\r\nContent-Length: " & $data.len & "\r\n\r\n" & data)
        else: client.send("HTTP/1.1 404 Not Found\r\nConnection: close\r\nContent-Length: 0\r\n\r\n")
        client.close()
      except CatchableError: discard

let root = getTempDir() / "litezapp_update_test_" & $getCurrentProcessId()
served = root / "release"
createDir(served)
server = newSocket()
server.bindAddr(Port(0), "127.0.0.1")
server.listen()
let port = $server.getLocalAddr()[1].int
createThread(serving, serve)

let (secret, public) = gerarParEd25519ParaTeste()
let publicKey = encode("Ed" & "12345678" & public)

let content = root / "content" / PACKAGE_FOLDER      ## what the package has inside

proc pack() =
  let process = startProcess(getEnv("SystemRoot") / "System32" / "tar.exe", content.parentDir,
                             ["-a", "-cf", "new.zip", PACKAGE_FOLDER], options = {poDaemon})
  doAssert process.waitForExit() == 0
  process.close()
  moveFile(content.parentDir / "new.zip", served / packageName(VERSION))

proc publish(version = VERSION, wrongEngineHash = false) =
  ## The new program is this one with one more byte: another hash, and it still runs.
  createDir(content / "bin")
  writeFile(content / "LiteZapp.exe", readFile(getAppFilename()) & "x")
  writeFile(content / "bin" / "engine.dll", "new engine")
  writeFile(content / "bin" / "added.dll", "added")
  writeFile(content / "bin" / "same.dll", "same")
  pack()
  var list = "# LiteZapp " & version & "\n"
  for path in ["LiteZapp.exe", "bin/engine.dll", "bin/added.dll", "bin/same.dll"]:
    let hash = if wrongEngineHash and path == "bin/engine.dll": sha256Hex("other") else: sha256ArquivoHex(content / path)
    list.add hash & "  " & path & "\n"
  list.add sha256ArquivoHex(served / packageName(VERSION)) & "  " & packageName(version) & "\n"
  writeFile(served / "SHA256SUMS", list)
  writeFile(served / "SHA256SUMS.minisig",
            "untrusted comment: x\n" & encode("Ed" & "12345678" & assinarEd25519ParaTeste(secret, list)) & "\n")

proc install(name: string): string =
  ## A folder with the old version.
  result = root / name
  createDir(result / "bin")
  copyFile(getAppFilename(), result / "LiteZapp.exe")
  writeFile(result / "bin" / "engine.dll", "old engine")
  writeFile(result / "bin" / "same.dll", "same")

proc notes(folder: string): seq[string] =
  try: readFile(folder / "notes.txt").strip().splitLines()
  except CatchableError: @[]

proc runAndWait(folder: string, args: openArray[string], last: string): seq[string] =
  let process = startProcess(folder / "LiteZapp.exe", folder, args)
  discard process.waitForExit(60_000)
  process.close()
  let limit = epochTime() + 30
  while epochTime() < limit:
    result = notes(folder)
    if result.len > 0 and last in result: break
    sleep 100

proc isNewProgram(folder: string): bool =
  getFileSize(folder / "LiteZapp.exe") == getFileSize(getAppFilename()) + 1

suite "update from start to end":
  test "only what changed is downloaded, the new version runs and nothing is left behind":
    publish()
    let app = install("good Ω ação")     # letters that tar does not understand in an argument
    let seen = runAndWait(app, ["old", port, publicKey], "new version running")
    check seen == @["downloaded 3", "installed", "new version running"]
    check isNewProgram(app)
    check readFile(app / "bin" / "engine.dll") == "new engine"
    check readFile(app / "bin" / "added.dll") == "added"
    check not updatePending(app)
    check not fileExists(app / "LiteZapp.exe.old") and not fileExists(app / "bin" / "engine.dll.old")
    check not dirExists(stagingFolder(app))

  test "a new version that does not start gives place to the old one":
    publish()
    let app = install("broken_version")
    writeFile(app / "broken", "")
    check runAndWait(app, ["old", port, publicKey], "returned") == @["downloaded 3", "returned"]
    check not isNewProgram(app)
    check readFile(app / "bin" / "engine.dll") == "old engine"
    check not fileExists(app / "bin" / "added.dll")
    check not updatePending(app)

  test "the computer turned off in the middle: the next start goes back to the old version":
    publish()
    let app = install("interrupted")
    copyFile(content / "bin" / "engine.dll", app / "engine.tmp")
    copyFile(content / "LiteZapp.exe", app / "app.tmp")
    check swapFiles(app, [(app / "engine.tmp", "bin/engine.dll"), (app / "app.tmp", "LiteZapp.exe")]) == ""
    check isNewProgram(app)
    check runAndWait(app, ["start"], "earlier version running") == @["recovered", "earlier version running"]
    check not isNewProgram(app)
    check readFile(app / "bin" / "engine.dll") == "old engine"

  test "refused: changed package, changed list, other key and an old list offered as a new version":
    let app = install("refused")
    publish()
    writeFile(content / "bin" / "engine.dll", "bad engine")
    pack()
    check runAndWait(app, ["old", port, publicKey], "refused") == @["refused"]
    publish()
    writeFile(served / "SHA256SUMS", readFile(served / "SHA256SUMS") & "\n")
    check runAndWait(app, ["old", port, publicKey], "refused") == @["refused", "refused"]
    publish()
    let other = encode("Ed" & "12345678" & gerarParEd25519ParaTeste().pub)
    check runAndWait(app, ["old", port, other], "refused").len == 3
    publish(version = "0.9.0")
    check runAndWait(app, ["old", port, publicKey], "refused") == @["refused", "refused", "refused", "refused"]
    publish(wrongEngineHash = true)
    check runAndWait(app, ["old", port, publicKey], "refused").len == 5
    check not isNewProgram(app) and readFile(app / "bin" / "engine.dll") == "old engine"

suite "swap of files":
  test "a file that cannot be replaced leaves everything as it was":
    let app = install("failed_swap")
    writeFile(app / "engine.tmp", "new engine")
    check swapFiles(app, [(app / "engine.tmp", "bin/engine.dll"), (app / "missing.tmp", "LiteZapp.exe")]).len > 0
    check readFile(app / "bin" / "engine.dll") == "old engine"
    check fileExists(app / "LiteZapp.exe") and not updatePending(app)

suite "list of files":
  test "only the program and the DLLs of bin":
    for path in ["LiteZapp.exe", "bin/whisper.dll", "bin/libcrypto-3-x64.dll"]: check isUpdatable(path)
    for path in ["../a.dll", "bin/../a.dll", "bin/..dll", "bin/a/b.dll", "bin\\a.dll", "C:/a.dll", "bin/a.exe",
                 "sounds/sons.cfg", "bin/a:b.dll", "LiteZapp-1.0.0.zip"]: check not isUpdatable(path)

suite "channels":
  const releases = """[
    {"tag_name":"bin-dlls","assets":[]},
    {"tag_name":"v9.0.0","draft":true},
    {"tag_name":"v1.0.1","body":"fix"},
    {"tag_name":"v1.1.0-alpha.10","prerelease":true},
    {"tag_name":"v1.1.0-alpha.9"},
    {"tag_name":"v1.0.0"}]"""
  test "stable only gets final versions":
    check newestRelease(parseReleases(releases), rcStable).get().version == "1.0.1"
  test "alpha gets the highest one, with alpha.10 after alpha.9":
    check newestRelease(parseReleases(releases), rcAlpha).get().version == "1.1.0-alpha.10"
  test "alpha moves to the final version when it comes out":
    check newestRelease(parseReleases("""[{"tag_name":"v1.1.0"},{"tag_name":"v1.1.0-alpha.10"}]"""), rcAlpha).get().version == "1.1.0"
  test "no stable version yet":
    check newestRelease(parseReleases("""[{"tag_name":"v1.0.0-alpha.1"}]"""), rcStable).isNone
  test "who installed a test version stays in the alpha channel":
    check defaultChannel("1.0.0-alpha.1") == rcAlpha
    check defaultChannel("1.0.0") == rcStable

try: removeDir(root)
except CatchableError: discard
quit programResult   # the thread of the server never ends
