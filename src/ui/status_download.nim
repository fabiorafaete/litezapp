## Downloads the media of the Statuses on one thread: first the current one, then the next ones. The queue
## uses fixed buffers because the two threads share it.

import winim/lean
import std/locks
import i18n, status_media, status_player_state

type
  SharedText = object
    n: int
    buf: array[512, char]

  SharedRequest = object
    geracao: int
    chatId, messageId, pastaCache: SharedText
    hwndAlvo: HWND
    prefetch: bool
    baixarCb: CallbackBaixarMidia

  DownloadRequest = object
    geracao: int
    chatId, messageId, pastaCache: string
    hwndAlvo: HWND
    prefetch: bool
    baixarCb: CallbackBaixarMidia

var
  queueLock: Lock
  queueChanged: Cond
  workerStarted = false
  stopWorker = false
  requestGeneration = 0
  hasCurrent = false
  currentRequest: SharedRequest
  prefetchQueue: array[12, SharedRequest]
  prefetchStart = 0
  prefetchCount = 0
  hasResult = false
  resultGeneration = 0
  resultPath, resultError, downloadingId: SharedText
  workerThread: Thread[void]
  uiGeneration = 0

initLock(queueLock)
initCond(queueChanged)

proc storeText(dst: var SharedText, s: string) =
  dst.n = min(s.len, dst.buf.len)
  if dst.n > 0:
    copyMem(addr dst.buf[0], unsafeAddr s[0], dst.n)

proc readText(src: SharedText): string =
  if src.n <= 0: return ""
  result = newString(src.n)
  copyMem(addr result[0], unsafeAddr src.buf[0], src.n)

proc readRequest(r: SharedRequest): DownloadRequest =
  DownloadRequest(
    geracao: r.geracao,
    chatId: readText(r.chatId),
    messageId: readText(r.messageId),
    pastaCache: readText(r.pastaCache),
    hwndAlvo: r.hwndAlvo,
    prefetch: r.prefetch,
    baixarCb: r.baixarCb
  )

proc storeRequest(ger: int, chatId, messageId, pasta: string,
                     hwndAlvo: HWND, prefetch: bool, cb: CallbackBaixarMidia): SharedRequest =
  result.geracao = ger
  storeText(result.chatId, chatId)
  storeText(result.messageId, messageId)
  storeText(result.pastaCache, pasta)
  result.hwndAlvo = hwndAlvo
  result.prefetch = prefetch
  result.baixarCb = cb

proc downloadWorker() {.thread.} =
  ## The only download thread: the current Status first, then the next ones.
  while true:
    var raw: SharedRequest
    acquire(queueLock)
    try:
      while not stopWorker and not hasCurrent and prefetchCount == 0:
        wait(queueChanged, queueLock)
      if stopWorker: break
      if hasCurrent:
        raw = currentRequest
        hasCurrent = false
      else:
        raw = prefetchQueue[prefetchStart]
        prefetchStart = (prefetchStart + 1) mod prefetchQueue.len
        dec prefetchCount
      downloadingId = raw.messageId
    finally:
      release(queueLock)

    let req = readRequest(raw)
    var erro = ""
    var caminho = ""
    try:
      if req.baixarCb != nil:
        try:
          caminho = req.baixarCb(req.chatId, req.messageId, req.pastaCache, erro)
        except CatchableError as ex:
          erro = t("Falha ao baixar a mídia: ", "Failed to download the media: ", "Error al descargar el archivo: ") & ex.msg
      else:
        erro = t("Callback de download não configurado.", "Download callback is not set.", "La función de descarga no está configurada.")
    finally:
      acquire(queueLock)
      downloadingId.n = 0
      release(queueLock)

    if req.prefetch: continue

    var postar = false
    acquire(queueLock)
    try:
      if req.geracao == requestGeneration and req.hwndAlvo != 0:
        hasResult = true
        resultGeneration = req.geracao
        storeText(resultPath, caminho)
        storeText(resultError, erro)
        postar = true
    finally:
      release(queueLock)
    if postar:
      discard PostMessageW(req.hwndAlvo, WM_STATUS_PRONTO, req.geracao.WPARAM, 0)

proc ensureWorker() =
  if workerStarted: return
  workerStarted = true
  stopWorker = false
  createThread(workerThread, downloadWorker)

proc cancelarDownloadsStatus*() =
  ## The user left the Status or closed the player: what is still downloading no longer matters.
  inc uiGeneration
  acquire(queueLock)
  try:
    inc requestGeneration
    hasCurrent = false
    prefetchStart = 0
    prefetchCount = 0
    hasResult = false
  finally:
    release(queueLock)

proc requestDownload*(chatId, messageId: string, cb: CallbackBaixarMidia) =
  ensureWorker()
  inc uiGeneration
  let ger = uiGeneration
  acquire(queueLock)
  try:
    requestGeneration = ger
    hasCurrent = true
    currentRequest = storeRequest(ger, chatId, messageId, pastaCacheStatus(), hwndCanvas, false, cb)
    signal(queueChanged)
  finally:
    release(queueLock)

proc takeDownload*(generation: int, path, error: var string): bool =
  ## Result of the last request. false: it belongs to a Status the user already left.
  if generation != uiGeneration: return false
  acquire(queueLock)
  try:
    if hasResult and resultGeneration == generation:
      path = readText(resultPath)
      error = readText(resultError)
      hasResult = false
      result = true
  finally:
    release(queueLock)

proc stopDownloadWorker*() =
  if not workerStarted: return
  acquire(queueLock)
  try:
    stopWorker = true
    signal(queueChanged)
  finally:
    release(queueLock)
  joinThread(workerThread)
  workerStarted = false

proc agendarPrefetchStatus*(chatId, messageId: string, cb: CallbackBaixarMidia) =
  ## Downloads the media of the next Status ahead of time.
  if chatId.len == 0 or messageId.len == 0 or cb == nil: return
  ensureWorker()
  acquire(queueLock)
  try:
    for i in 0 ..< prefetchCount:
      let slot = (prefetchStart + i) mod prefetchQueue.len
      if readText(prefetchQueue[slot].messageId) == messageId:
        return
    if readText(downloadingId) == messageId: return
    if prefetchCount >= prefetchQueue.len:
      prefetchStart = (prefetchStart + 1) mod prefetchQueue.len
      dec prefetchCount
    let fim = (prefetchStart + prefetchCount) mod prefetchQueue.len
    prefetchQueue[fim] = storeRequest(requestGeneration, chatId, messageId, pastaCacheStatus(), 0, true, cb)
    inc prefetchCount
    signal(queueChanged)
  finally:
    release(queueLock)

proc isDownloading*(messageId: string): bool =
  if messageId.len == 0: return false
  acquire(queueLock)
  try:
    result = readText(downloadingId) == messageId
  finally:
    release(queueLock)
