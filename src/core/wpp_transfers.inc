# Uploads and downloads (media_transfers.nim): starting them, and what to do when they finish.
# Part of wppapi.nim: included by it, does not compile alone. The order of the includes matters.

type
  TransferDone = proc (e: var Estado, r: TransferResult) {.closure, gcsafe.}
  MediaDone = proc (e: var Estado, path, mime, error: string) {.closure, gcsafe.}
    ## path: relative to the media folder ("" = it failed, for the reason in error)

var
  transfersWaiting {.threadvar.}: Table[int, TransferDone]    ## id -> what continues in this thread when it finishes
  mediaWaiting {.threadvar.}: Table[string, seq[MediaDone]]   ## message -> who wants the download that is running
  autoVoice {.threadvar.}: PendingMedia                       ## automatic download of a voice message (id "" = none)
  autoFile {.threadvar.}: PendingMedia                        ## the same, of another kind of media
  stoppedDownloads {.threadvar.}: HashSet[string]             ## automatic ones stopped because the setting changed

proc showTransferProgress(target: string, percent: int, text: string) {.nimcall, gcsafe.} =
  enviarEvento(EV_MIDIA_PROG, target & SEP_CAMPO & $percent & SEP_CAMPO & text)

proc wakeForTransfer() {.nimcall, gcsafe.} =
  if eventoCmd != 0: discard SetEvent(eventoCmd)

setTransferHooks(showTransferProgress, wakeForTransfer)

proc startTransfer(job: TransferJob, done: TransferDone) =
  transfersWaiting[queueTransfer(job)] = done

proc finishTransfers(e: var Estado) =
  ## Continues, in this thread, what was waiting for the transfers that ended.
  var r: TransferResult
  while takeFinished(r):
    var done: TransferDone
    if transfersWaiting.pop(r.id, done):
      try: done(e, r)
      except Exception: registrarExcecao("Transfer: failure after it finished")
    elif r.lane.isDownload or r.lane == tlVoiceUpload:
      # Forgotten (account disconnected): nobody will use the downloaded file or the recording.
      try: removeFile(r.path)
      except Exception: discard

proc forgetTransfers() =
  cancelAllTransfers()
  transfersWaiting.clear()
  mediaWaiting.clear()
  autoVoice.id = ""
  autoFile.id = ""
  stoppedDownloads.clear()
