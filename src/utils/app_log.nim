## The log of LiteZapp: the folder "log", beside the program. See docs/logs.md.
##
##   litezapp.log   start, end, screens, settings and data        whatsapp.log   connection, messages, groups, status
##   calls.log      voice and video calls                         media.log      sound, recording, files, transcription
##   update.log     new versions                                  events.log     every event and command, with its size
##                                                                               (only with LITEZAPP_EVENTS_LOG=1)
##   errors.log     a copy of the errors of all the others
##
## The subject and the place in the code come from who calls it. log_privacy.nim hides what identifies a person, but it
## cannot recognize a name or the text of a message: never put them here.
##
## It never raises an exception and never shows anything to the user. It can be called from any thread.
import std/[os, times, locks, hashes, strutils]
import log_privacy

type LogFile* = enum
  lfProgram = "litezapp", lfWhatsApp = "whatsapp", lfCalls = "calls", lfMedia = "media", lfUpdate = "update",
  lfEvents = "events", lfErrors = "errors"

const
  SIZE_LIMIT = 1024 * 1024        ## after it the file becomes ".old.log", in place of the earlier one
  REPEATED_INTERVAL = 10.0        ## seconds: the same error again in less than this is not written
  FOLDER_VARIABLE = "LITEZAPP_LOG_FOLDER"     ## the DLL reads it: neonize-src/goneonize/litezapp_log.go
  EVENTS_VARIABLE = "LITEZAPP_EVENTS_LOG"     ## "1" turns events.log on, for support

var
  logLock: Lock
  lastHash = 0
  lastTime = 0.0
  folder = ""
  session = "LiteZapp"
  started: array[LogFile, bool]
  ids: HiddenIds
  programFolders: array[2, (string, string)]
  eventsFile: File               ## events.log aberto (só com logLock preso)
  eventsPath = ""
  eventsOpen = false

initLock(logLock)

var eventsLogOn* = getEnv(EVENTS_VARIABLE) == "1"   ## read once, before any thread starts; the tests turn it on

proc logFolder*(): string =
  if folder.len > 0: folder else: getAppDir() / "log"

proc logFileOf*(source: string): LogFile =
  ## By the name of the file of code.
  let name = source.splitFile.name
  proc starts(prefixes: varargs[string]): bool =
    for p in prefixes:
      if name.startsWith(p): return true
  if starts("call", "wpp_call"): lfCalls
  elif starts("app_update", "download", "github", "installer", "update_"): lfUpdate
  elif starts("audio", "sound", "pc_sound", "pc_audio", "transcription", "voice", "media", "wpp_download", "wpp_media",
              "wpp_transfers", "web_video", "webvideo", "webview2", "link_video", "status_playback"): lfMedia
  elif starts("wpp", "neonize"): lfWhatsApp
  else: lfProgram

proc append(file: LogFile, lines: string) =
  ## With the lock held.
  let path = logFolder() / $file & ".log"
  if file == lfEvents and eventsOpen:
    if eventsPath == path and getFileSize(eventsFile) < SIZE_LIMIT:
      eventsFile.write(lines)
      eventsFile.flushFile()
      return
    eventsFile.close()             # pasta mudou (startLog) ou vai girar: fecha antes do moveFile
    eventsOpen = false
  createDir(logFolder())
  if fileExists(path) and getFileSize(path) >= SIZE_LIMIT: moveFile(path, logFolder() / $file & ".old.log")
  let f = open(path, fmAppend)
  var kept = false
  defer: (if not kept: f.close())   # also when writing fails
  if not started[file]:
    started[file] = true
    f.write("\n[" & now().format("yyyy-MM-dd HH:mm:ss") & "] ===== " & session & " =====\n")
  f.write(lines)
  if file == lfEvents:
    f.flushFile()
    (eventsFile, eventsPath, eventsOpen) = (f, path, true)
    kept = true

proc writeLog*(files: set[LogFile], level, text, source: string, line: int) {.gcsafe.} =
  {.cast(gcsafe).}:
    acquire(logLock)
    try:
      if lfErrors in files:
        let h = int(hash(text))
        let t = epochTime()
        if h == lastHash and t - lastTime < REPEATED_INTERVAL: return
        lastHash = h
        lastTime = t
      if programFolders[0][0].len == 0:
        programFolders = [(getAppDir(), "<program>"), (getEnv("LOCALAPPDATA", getAppDir()) / "liteZapp", "<data>")]
      let entry = "[" & now().format("yyyy-MM-dd HH:mm:ss'.'fff") & "] [" & level & "] (" & source & ":" & $line & ") " &
        ids.hideSensitive(text, programFolders) & "\n"
      for file in files: append(file, entry)
    except Exception:
      discard      # writing an error can never cause another one
    finally:
      release(logLock)

proc describeException*(context: string, ex: ref Exception): string =
  ## The message of a ValueError quotes what was being read, which may be the text of a message: only its start stays.
  if ex == nil: return context
  let text = if ex of ValueError: ex.msg.split(':')[0] else: ex.msg
  context & ": [" & $ex.name & "] " & text & "\n" & getStackTrace(ex)

proc startLog*(version: string, account: int) =
  ## Once, after knowing that this is the only copy of this account. The other accounts have a folder of their own.
  session = "LiteZapp " & version & " opened, account " & $account
  folder = getAppDir() / "log"
  if account > 1: folder = folder / "account" & $account
  reset(started)
  try: putEnv(FOLDER_VARIABLE, folder)
  except CatchableError: discard
  writeLog({lfProgram}, "INFO", "Windows " & hostCPU, "app_log.nim", 0)

proc endLog*() =
  ## A run that does not end with this line was killed or crashed.
  writeLog({lfProgram}, "INFO", "===== closed =====", "app_log.nim", 0)
  {.cast(gcsafe).}:
    withLock logLock:
      if eventsOpen:
        eventsFile.close()
        eventsOpen = false

template escreverLog*(texto: string) =
  ## Something went wrong.
  writeLog({logFileOf(instantiationInfo().filename), lfErrors}, "ERROR", texto, instantiationInfo().filename,
           instantiationInfo().line)

template logInfo*(texto: string) =
  ## Something worth knowing later, that is not an error.
  writeLog({logFileOf(instantiationInfo().filename)}, "INFO", texto, instantiationInfo().filename, instantiationInfo().line)

template registrarEvento*(texto: string) =
  ## Each step of the day to day: the only ones in events.log. Off unless LITEZAPP_EVENTS_LOG=1, and then the text is
  ## not even built.
  if eventsLogOn:
    writeLog({lfEvents}, "DEBUG", texto, instantiationInfo().filename, instantiationInfo().line)

template registrarExcecao*(contexto: string) =
  ## To call inside an `except`: the context, the type, the message and the stack.
  writeLog({logFileOf(instantiationInfo().filename), lfErrors}, "ERROR", describeException(contexto, getCurrentException()),
           instantiationInfo().filename, instantiationInfo().line)
