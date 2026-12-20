## Looks for the preview of a link outside the interface thread. Only the last link asked matters: a new one stops the
## search of the one before. Nothing about the person or the program goes in the request, and links are never logged.

import std/[locks, strutils]
import winim/lean
import win_http, thumbnail, link_previews

const
  WM_LINK_PREVIEW* = (WM_APP + 47).UINT   ## the search ended: the chat reads it with takeFoundPreview
  HEADERS = [("User-Agent", "Mozilla/5.0 (compatible; LinkPreview/1.0)"),
             ("Accept-Language", "pt-BR,pt;q=0.9,en;q=0.7,es;q=0.5")]
  WAIT_MS = 5_000                         ## for each answer of the server
  READ_MS = 8_000'i64                     ## for the whole page, and again for the image
  MAX_PAGE = 3 * 1024 * 1024              ## YouTube and others write megabytes before the end of the <head>
  MAX_IMAGE = 5 * 1024 * 1024
  THUMBNAIL_SIDE = 200

type FoundPreview* = object
  url*: string
  preview*: LinkPreview                   ## without a title when the link has no preview

var
  lock: Lock
  wantedUrl, wantedMatched: string
  wantedNumber: int                       ## grows with each request and each cancel
  running: bool
  found: seq[FoundPreview]
  target: HWND
  worker: Thread[void]
  workerCreated: bool

initLock(lock)

proc isCurrent(number: int): bool {.gcsafe.} =
  {.cast(gcsafe).}:
    acquire(lock)
    result = number == wantedNumber
    release(lock)

proc read(url: string, limit, number: int, isPage: bool): string =
  ## What came until the limit, the deadline or, in a page, the end of the <head>.
  let body = new string
  let enough = new bool
  let deadline = GetTickCount64().int64 + READ_MS
  try:
    let answer = httpRequest("GET", url, HEADERS, timeoutMs = WAIT_MS,
      onData = (proc (data: string, received, total: int64) {.gcsafe.} =
        let start = max(0, body[].len - 8)
        body[].add data
        if body[].len >= limit or (isPage and body[].find("</head", start) >= 0): enough[] = true),
      canceled = (proc (): bool {.gcsafe.} =
        enough[] or GetTickCount64().int64 > deadline or not isCurrent(number)))
    if answer.status notin [200, 206]: return ""
  except CatchableError:
    if not isPage: return ""              # half an image is no image; half a page may already have the title
  result = body[]

proc search(url, matched: string, number: int): LinkPreview =
  var page: PageInfo
  let short = oembedAddress(url)
  if short.len > 0: page = readOembed(read(short, MAX_IMAGE, number, false), url)
  if page.title.len == 0 and isCurrent(number): page = readPage(read(url, MAX_PAGE, number, true), url)
  if page.title.len == 0: return
  result = LinkPreview(matched: matched, title: page.title, description: page.description)
  if page.image.len > 0 and isCurrent(number):
    result.thumbnail = makeThumbnail(read(page.image, MAX_IMAGE, number, false), THUMBNAIL_SIDE)

proc work() {.thread.} =
  {.cast(gcsafe).}:
    var last = 0
    while true:
      acquire(lock)
      if wantedUrl.len == 0 or wantedNumber == last:
        running = false
        release(lock)
        return
      let (url, matched, number) = (wantedUrl, wantedMatched, wantedNumber)
      release(lock)
      last = number
      var preview: LinkPreview
      try: preview = search(url, matched, number)
      except Exception: discard
      acquire(lock)
      let current = number == wantedNumber
      if current: found = @[FoundPreview(url: url, preview: preview)]
      let window = target
      release(lock)
      if current and window != 0: discard PostMessageW(window, WM_LINK_PREVIEW, 0, 0)

proc askLinkPreview*(url, matched: string, window: HWND) =
  acquire(lock)
  defer: release(lock)
  inc wantedNumber
  (wantedUrl, wantedMatched, target) = (url, matched, window)
  found.setLen(0)
  if running: return                      # the thread sees the new one when it ends this one
  if workerCreated: joinThread(worker)    # it already let go of the lock for the last time: only gives its resources back
  running = true
  workerCreated = true
  try: createThread(worker, work)
  except CatchableError:
    running = false
    workerCreated = false

proc cancelLinkPreview*() =
  acquire(lock)
  inc wantedNumber
  wantedUrl = ""
  found.setLen(0)
  release(lock)

proc takeFoundPreview*(res: var FoundPreview): bool =
  acquire(lock)
  defer: release(lock)
  if found.len == 0: return false
  res = found.pop()
  true
