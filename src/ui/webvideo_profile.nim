## Leaves nothing behind: waits for the Edge process of the player to end and deletes its profile folder.

import winim/lean
import std/[os, strutils]
import saved_names, webvideo_state
from app_data import dirDados

proc profilesFolder*(): string = savedPath(dirDados(), VIDEO_PLAYER_FOLDER)

proc deleteLeftovers*(raiz: string) =
  ## Profiles left by a forced end (power cut, Task Manager).
  let meu = $GetCurrentProcessId() & "-"
  for tipo, p in walkDir(raiz):
    if tipo == pcDir and not extractFilename(p).startsWith(meu):
      try: removeDir(p)
      except CatchableError: discard

proc waitForBrowser*(pid: int32) =
  ## The Edge of the player ends by itself after Close. If it hangs, it is ended.
  if pid <= 0: return
  let h = OpenProcess(SYNCHRONIZE or PROCESS_TERMINATE, FALSE, pid.DWORD)
  if h == 0: return
  if WaitForSingleObject(h, PROCESS_WAIT_MS) != WAIT_OBJECT_0:
    discard TerminateProcess(h, 0)
    discard WaitForSingleObject(h, 2000)
  discard CloseHandle(h)

proc deleteProfile*(pasta: string) =
  for tentativa in 1 .. 20:  # the child processes let go of the files right after the main one
    try:
      removeDir(pasta)
      return
    except CatchableError: sleep(100)
