## Puts a downloaded version in place and only keeps it if it starts.
##
##   1. The running version swaps the files (file_swap.nim) and starts the new one with UPDATED_FLAG and its own pid.
##   2. The new one checks that its DLLs load, signals and waits for the old one to close.
##   3. Without that signal, the old one puts everything back and stays open.
##
## Everything happens inside the folder of the app and never asks for administrator rights.
import std/os
import winim/lean
import accounts, app_data, app_log, download, file_swap, i18n

const
  UPDATED_FLAG* = "--pos-atualizacao"
  ROLLED_BACK_FLAG* = "--atualizacao-revertida"
  START_TIMEOUT_MS = 60_000     ## an antivirus may hold the first start of a new file for a long time
  CLOSE_TIMEOUT_MS = 60_000

proc appFolder*(): string = getAppDir()
proc appName*(): string = extractFilename(getAppFilename())   ## someone may have renamed it
proc eventName(pid: int): string = "LiteZappUpdateOk-" & $pid

const UPDATING_MUTEX = r"Local\LiteZapp.Updating"
var updating: HANDLE = 0

proc startUpdating*(): bool =
  ## False = another account is already updating the program. It lasts until stopUpdating or the end of this copy.
  if updating != 0: return true
  let h = CreateMutexW(nil, FALSE, UPDATING_MUTEX)
  if h == 0: return true
  if GetLastError() == ERROR_ALREADY_EXISTS:
    discard CloseHandle(h)
    return false
  updating = h
  true

proc stopUpdating*() =
  if updating != 0: discard CloseHandle(updating)
  updating = 0

proc getProgramPath*(): string = getAppFilename()

proc startApp*(program, arguments: string): HANDLE =
  ## Process handle, 0 = it did not start.
  var si = STARTUPINFOW(cb: sizeof(STARTUPINFOW).DWORD)
  var pi: PROCESS_INFORMATION
  let command = newWideCString("\"" & program & "\" " & arguments)
  if CreateProcessW(nil, command, nil, nil, FALSE, 0, nil, newWideCString(program.parentDir), si.addr, pi.addr) == 0:
    return 0
  discard CloseHandle(pi.hThread)
  pi.hProcess

proc installAndStart*(files: openArray[tuple[source, target: string]]): string =
  ## "" = the new version is open and waits for this one to close. Otherwise the reason, and nothing changed.
  # Read before the swap: afterwards Windows may answer with the new name of the running file.
  let folder = appFolder()
  let program = getAppFilename()
  let problem = swapFiles(folder, files)
  if problem.len > 0:
    escreverLog("UPDATE: could not replace the files: " & problem)
    return t("Não foi possível substituir os arquivos do programa. Nada foi alterado.",
      "Couldn't replace the program files. Nothing was changed.",
      "No se pudieron reemplazar los archivos del programa. No se cambió nada.")

  let pid = GetCurrentProcessId().int
  let started = CreateEventW(nil, TRUE, FALSE, newWideCString(eventName(pid)))
  defer:
    if started != 0: discard CloseHandle(started)
  let process = if started != 0: startApp(program, UPDATED_FLAG & " " & $pid & " " & accountArguments(accountNumber)) else: 0
  if process != 0:
    defer: discard CloseHandle(process)
    var both = [started, process]
    let answer = WaitForMultipleObjects(2, addr both[0], FALSE, START_TIMEOUT_MS)
    if answer == WAIT_OBJECT_0: return ""
    if answer == WAIT_TIMEOUT and not updatePending(folder): return ""   # it accepted the update at the last moment
    discard TerminateProcess(process, 1)
    discard WaitForSingleObject(process, 5_000)
  let restored = undoUpdate(folder)
  escreverLog("UPDATE: the new version did not start. Restored: " & $restored)
  t("A nova versão não conseguiu iniciar; a versão anterior foi restaurada.",
    "The new version couldn't start; the earlier version was restored.",
    "La versión nueva no pudo iniciar; se restauró la versión anterior.")

proc finishUpdate*(oldPid: int) =
  ## In the new version, after it checked itself: the update stays, and the old version is told to close.
  let old = OpenProcess(SYNCHRONIZE, FALSE, oldPid.DWORD)
  acceptUpdate(appFolder())
  let started = OpenEventW(EVENT_MODIFY_STATE, FALSE, newWideCString(eventName(oldPid)))
  if started != 0:
    discard SetEvent(started)
    discard CloseHandle(started)
  if old != 0:
    discard WaitForSingleObject(old, CLOSE_TIMEOUT_MS)
    discard CloseHandle(old)

proc recoverInterruptedUpdate*(): bool =
  ## At every start, as the only open copy. True = an update stopped in the middle, everything is as before and the
  ## earlier version was started: this process must end.
  if not startUpdating(): return false     # another account is downloading or installing: those files are in use
  defer: stopUpdating()
  let folder = appFolder()
  let program = getAppFilename()
  if updatePending(folder):
    escreverLog("UPDATE: undoing an interrupted update. Restored: " & $undoUpdate(folder))
    let process = startApp(program, ROLLED_BACK_FLAG & " " & accountArguments(accountNumber))
    if process == 0: return false
    discard CloseHandle(process)
    return true
  removeLeftovers(folder, appName())
  try: removeDir(stagingFolder(folder))
  except CatchableError: discard
  false
