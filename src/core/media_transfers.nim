## Uploads and downloads of media, outside the WhatsApp thread: a large file does not hold the messages.
##
## Each lane is a thread that does one transfer at a time, in order. The result goes back to the WhatsApp thread
## (takeFinished), the only one that uses the database and sends messages.

import std/[locks, os, times]
import neonize_ffi, protobuf_mini, transfer_progress, app_log
import ../utils/[audio_convert, media_look]

type
  TransferLane* = enum
    ## Voice never waits for a large file, and what the person opens never waits for an automatic download.
    tlFileUpload, tlVoiceUpload, tlFileDownload, tlAudioDownload, tlAutoDownload

  TransferJob* = object
    id*: int                ## given by queueTransfer
    lane*: TransferLane
    path*: string           ## file to send, or where to save
    convertTo*: string      ## upload: first makes this M4A from the file, and sends it ("" = as it is)
    mediaKind*: int         ## upload: kind of media of the DLL
    look*: bool             ## upload: the photo or video also needs its size, length and small image
    proto*: string          ## download: the original message
    place*: MessagePlace    ## download: set when the phone may be asked for a file that the server lost
    target*: string         ## message on the screen that shows the progress ("" = none)
    total*: int64
    quiet*: bool            ## the message does not show the progress, but the transfer can be canceled

  TransferResult* = object
    id*: int
    lane*: TransferLane
    path*: string           ## what was sent: convertTo, when it was converted
    upload*: PbUploadRet
    look*: MediaLook
    error*: string

  ProgressState = object
    active, canceled, quiet: bool
    tag, target, path: string
    startedAt: float
    estimator: Estimador
    phase: TransferPhase
    percent, shownPercent, shownEta: int   ## shownEta: seconds, -1 = none

  ProgressHook* = proc (target: string, percent: int, text: string) {.nimcall, gcsafe.}
    ## percent -1 = finished
  FinishedHook* = proc () {.nimcall, gcsafe.}

const CANCELED_ERROR* = "context canceled"   ## the same text that the DLL gives

const READ_INTERVAL_MS = 300   ## the screen only changes when the percentage or the remaining time do

var
  stateLock: Lock
  progress: array[TransferLane, ProgressState]
  lastId, canceledUpTo: int
  onProgress: ProgressHook
  onFinished: FinishedHook
  finished: Channel[TransferResult]
  jobs: array[TransferLane, Channel[TransferJob]]
  workers: array[TransferLane, Thread[TransferLane]]
  monitors: array[TransferLane, Thread[(TransferLane, string, int64)]]
  started: array[TransferLane, bool]
  busy: array[TransferLane, bool]      ## from taking a job until the DLL lets go of its file
initLock(stateLock)
finished.open()
for lane in TransferLane: jobs[lane].open()

proc setTransferHooks*(progressHook: ProgressHook, finishedHook: FinishedHook) =
  onProgress = progressHook
  onFinished = finishedHook

proc isDownload*(lane: TransferLane): bool = lane in {tlFileDownload, tlAudioDownload, tlAutoDownload}

proc show(target: string, percent: int, text: string) =
  ## With stateLock held: a late reading never comes after the final notice.
  if target.len > 0 and onProgress != nil: onProgress(target, percent, text)

proc beginProgress(job: TransferJob, tag: string) =
  withLock stateLock:
    progress[job.lane] = ProgressState(active: true, tag: tag, target: job.target, path: job.path, quiet: job.quiet, startedAt: epochTime(), shownEta: -1)
    iniciarEstimador(progress[job.lane].estimator, epochTime())
    if not job.quiet: show(job.target, 0, textoProgresso(job.lane.isDownload, 0, ""))

proc endProgress(lane: TransferLane): bool =
  ## true: someone canceled it.
  withLock stateLock:
    result = progress[lane].canceled
    if progress[lane].active and not progress[lane].quiet: show(progress[lane].target, -1, "")
    progress[lane] = ProgressState()

proc isRunning(lane: TransferLane, tag: string): bool =
  withLock stateLock: result = progress[lane].active and progress[lane].tag == tag

proc isCanceled(lane: TransferLane): bool =
  withLock stateLock: result = progress[lane].canceled

proc readProgress(lane: TransferLane, tag: string, done, total: int64) =
  let now = epochTime()
  withLock stateLock:
    template st: untyped = progress[lane]
    if not st.active or st.tag != tag: return
    var percent = int(min(100'i64, done * 100 div max(1'i64, total)))
    var exact = min(100.0, float(done) * 100.0 / float(max(1'i64, total)))
    var eta = -1.0
    if lane.isDownload:
      if percent < st.percent: reiniciarAmostras(st.estimator)   # the DLL started the download again
    else:
      let phase = uploadPhase(done, total)
      if phase < st.phase: return
      st.phase = phase
      percent = if phase == tpFinishing: 100 else: max(percent, st.percent)
    st.percent = percent
    if lane.isDownload or st.phase != tpFinishing:
      if exact > 0.0: registrarAmostra(st.estimator, exact, now)
      eta = estimarEta(st.estimator, exact, now)
    let etaShown = etaArredondado(eta)
    if percent == st.shownPercent and etaShown == st.shownEta: return
    st.shownPercent = percent
    st.shownEta = etaShown
    show(st.target, percent, textoProgresso(lane.isDownload, percent, textoEta(eta), min(done, total), total))

proc monitorMain(arg: (TransferLane, string, int64)) {.thread.} =
  let (lane, tag, total) = arg
  while true:
    sleep(READ_INTERVAL_MS)
    {.cast(gcsafe).}:
      if not isRunning(lane, tag): break
      if isCanceled(lane):   # again: the DLL may not have known the tag yet at the first time
        neonizeCancelarTransferencia(tag)
        continue
      if total <= 0: continue
      let done = neonizeBytesTransferidos(tag)
      if done >= 0: readProgress(lane, tag, done, total)

proc transfer(job: TransferJob, tag: string): TransferResult =
  result = TransferResult(id: job.id, lane: job.lane, path: job.path)
  case job.lane
  of tlFileUpload:
    result.upload = neonizeUploadArquivo(job.path, job.mediaKind, tag)
    result.error = result.upload.erro
  of tlVoiceUpload:
    result.upload = if neonizeTransfPorArquivo(): neonizeUploadArquivo(job.path, job.mediaKind, tag)
                    else: neonizeUpload(readFile(job.path), job.mediaKind)
    result.error = result.upload.erro
  of tlFileDownload, tlAudioDownload, tlAutoDownload:
    result.error = neonizeBaixarParaArquivo(job.proto, job.path, tag, job.place)

proc convert(job: var TransferJob) =
  if job.convertTo.len == 0: return
  if convertToAac(job.path, job.convertTo):
    job.path = job.convertTo
    job.total = getFileSize(job.path)
  else: escreverLog("TRANSFER: the audio could not be converted, and goes as it is")

proc takeLane(job: TransferJob): bool =
  ## false: canceled while it was waiting.
  withLock stateLock:
    result = job.id > canceledUpTo
    busy[job.lane] = result

proc workerMain(lane: TransferLane) {.thread.} =
  {.cast(gcsafe).}:
    while true:
      var job = jobs[lane].recv()
      if not takeLane(job): continue
      let tag = "litezapp-" & $job.id
      var res = TransferResult(id: job.id, lane: lane, path: job.path)
      let monitored = job.target.len > 0
      beginProgress(job, tag)
      try:
        convert(job)
        if monitored: createThread(monitors[lane], monitorMain, (lane, tag, (if job.quiet: 0'i64 else: job.total)))
        if not isCanceled(lane): res = transfer(job, tag)
        if job.look and res.error.len == 0:
          res.look = if job.mediaKind == NEONIZE_MIDIA_VIDEO: lookOfVideo(job.path) else: lookOfPhoto(job.path)
      except CatchableError as ex: res.error = ex.msg
      if endProgress(lane) and res.error.len == 0: res.error = CANCELED_ERROR   # it ended before the DLL knew
      if monitored: joinThread(monitors[lane])
      withLock stateLock: busy[lane] = false
      finished.send(res)
      if onFinished != nil: onFinished()

proc queueTransfer*(job: TransferJob): int =
  ## Only the WhatsApp thread calls this. Returns the id that comes back in the result.
  {.cast(gcsafe).}:
    var j = job
    withLock stateLock:
      inc lastId
      j.id = lastId
    if not started[j.lane]:
      started[j.lane] = true
      createThread(workers[j.lane], workerMain, j.lane)
    jobs[j.lane].send(j)
    j.id

proc takeFinished*(res: var TransferResult): bool =
  {.cast(gcsafe).}:
    let (has, item) = finished.tryRecv()
    if has: res = item
    has

proc hasFinished*(): bool =
  {.cast(gcsafe).}: finished.peek() > 0

proc cancelTransferOf*(isTarget: proc (target: string): bool): bool =
  ## Called by the window: stops the transfer shown on a message. false = none is running for it.
  var tags: seq[string]
  withLock stateLock:
    for st in progress.mitems:
      if st.active and st.target.len > 0 and isTarget(st.target):
        st.canceled = true
        tags.add st.tag
  for tag in tags: neonizeCancelarTransferencia(tag)
  tags.len > 0

proc cancelDownloadTo*(path: string) =
  ## Stops the download that is writing to this file. Safe to repeat until it ends.
  {.cast(gcsafe).}:
    var tags: seq[string]
    withLock stateLock:
      for st in progress.mitems:
        if st.active and st.path == path:
          st.canceled = true
          tags.add st.tag
    for tag in tags: neonizeCancelarTransferencia(tag)

proc cancelAllTransfers*(waitSeconds = 2.0) =
  ## The account or the program is closing: what is running stops, and what is waiting does not start.
  ## Waits for the downloads to let go of their files, so that the media folder can be deleted.
  {.cast(gcsafe).}:
    withLock stateLock: canceledUpTo = lastId
    let limit = epochTime() + waitSeconds
    while true:
      var tags: seq[string]
      var downloading = false
      withLock stateLock:
        for lane in TransferLane:
          if progress[lane].active:
            progress[lane].canceled = true
            tags.add progress[lane].tag
          if lane.isDownload and busy[lane]: downloading = true
      for tag in tags: neonizeCancelarTransferencia(tag)   # again each time: the DLL may not know the tag yet
      if not downloading: break
      if epochTime() > limit:
        escreverLog("TRANSFER: a download did not stop in time")
        break
      sleep(20)
