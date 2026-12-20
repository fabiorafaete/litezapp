## Search in the text of all messages, outside the WhatsApp thread, with a connection of its own that only reads.

import std/[locks, sets, times]
import database, app_log

type
  SearchJob = object
    id: int
    query, normalized: string
    chats: seq[string]
  SearchDone* = proc (query: string, found: seq[string]) {.nimcall, gcsafe.}

var
  searchLock: Lock
  idle: Cond
  newest: int                ## only the last search matters: an older one stops
  reading: bool
  jobs: Channel[SearchJob]
  worker: Thread[void]
  started: bool
  done: SearchDone
  fold: proc (s: string): string {.nimcall, gcsafe.}
initLock(searchLock)
initCond(idle)
jobs.open()

proc isOld(id: int): bool =
  withLock searchLock: result = id != newest

proc run(job: SearchJob) =
  withLock searchLock:
    if job.id != newest: return
    reading = true
  var found: seq[string]
  var ok = false
  let start = epochTime()
  try:
    if abrirBancoLeitura():
      let matches = chatsComTexto(job.normalized, fold, proc (): bool = isOld(job.id))
      for chat in job.chats:
        if chat in matches: found.add chat
      ok = true
  except CatchableError as ex: escreverLog("SEARCH: " & ex.msg)
  finally:
    fecharBanco()      # an open file could not be deleted when the account is disconnected
    withLock searchLock:
      reading = false
      signal(idle)
  if isOld(job.id): return
  if ok: registrarEvento("search: " & $found.len & " chats in " & $int((epochTime() - start) * 1000.0) & " ms")
  else: escreverLog("SEARCH: the database could not be read")
  done(job.query, found)

proc workerMain() {.thread.} =
  {.cast(gcsafe).}:
    while true: run(jobs.recv())

proc startSearch*(query, normalized: string, chats: seq[string],
                  normalize: proc (s: string): string {.nimcall, gcsafe.}, onDone: SearchDone) =
  ## Only the WhatsApp thread calls this. onDone runs in the thread of the search.
  {.cast(gcsafe).}:
    var job = SearchJob(query: query, normalized: normalized, chats: chats)
    withLock searchLock:
      inc newest
      job.id = newest
      fold = normalize
      done = onDone
    if not started:
      started = true
      createThread(worker, workerMain)
    jobs.send(job)

proc stopSearch*() =
  ## Returns only when the database is no longer open here.
  {.cast(gcsafe).}:
    withLock searchLock:
      inc newest
      while reading: wait(idle, searchLock)
