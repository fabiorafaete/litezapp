## Transfers outside the WhatsApp thread: results, lanes and canceling. Without the DLL loaded, every one fails at once.
import std/[unittest, os, times, strutils]
import media_transfers, transfer_progress

var wakes = 0
var notices: seq[string]
proc onNotice(target: string, percent: int, text: string) {.nimcall, gcsafe.} =
  {.cast(gcsafe).}: notices.add target & ":" & $percent

proc onWake() {.nimcall, gcsafe.} =
  {.cast(gcsafe).}: discard atomicInc(wakes)

setTransferHooks(onNotice, onWake)

proc waitResults(n: int): seq[TransferResult] =
  let limit = epochTime() + 5.0
  while result.len < n and epochTime() < limit:
    var r: TransferResult
    if takeFinished(r): result.add r
    else: sleep(5)

suite "media transfers":
  test "each transfer gives back its result, with the error":
    let a = queueTransfer(TransferJob(lane: tlFileDownload, path: "a.part", proto: "x"))
    let b = queueTransfer(TransferJob(lane: tlFileDownload, path: "b.part", proto: "x"))
    let res = waitResults(2)
    check res.len == 2
    check res[0].id == a and res[1].id == b      # the same lane keeps the order
    check res[0].path == "a.part" and res[0].error.len > 0
    check wakes >= 1

  test "a voice file that does not exist is an error, not a crash":
    discard queueTransfer(TransferJob(lane: tlVoiceUpload, path: "does-not-exist.ogg"))
    let res = waitResults(1)
    check res.len == 1 and res[0].error.len > 0

  test "the progress on the message always ends":
    notices.setLen(0)
    discard queueTransfer(TransferJob(lane: tlAudioDownload, path: "c.part", proto: "x", target: "msg1", total: 10))
    check waitResults(1).len == 1
    check notices.len >= 2 and notices[0] == "msg1:0" and notices[^1] == "msg1:-1"

  test "nothing to cancel on a message that is not being transferred":
    check not cancelTransferOf(proc (target: string): bool = true)

  test "after canceling all, new ones still work":
    cancelAllTransfers()
    discard queueTransfer(TransferJob(lane: tlFileDownload, path: "d.part", proto: "x"))
    check waitResults(1).len == 1

  test "canceling everything does not wait when nothing is running":
    let start = epochTime()
    cancelAllTransfers(waitSeconds = 3.0)
    check epochTime() - start < 1.0
    check not hasFinished()

  test "phases of an upload":
    check uploadPhase(0, 10) == tpPreparing
    check uploadPhase(3, 10) == tpSending
    check uploadPhase(10, 10) == tpFinishing
