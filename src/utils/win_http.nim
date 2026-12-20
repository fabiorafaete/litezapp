## HTTP requests through WinHTTP. It uses the certificates and the proxy of Windows, so a secure connection works on
## any computer: the Nim client needs a cacert.pem file that only developers have.
##
## Every failure raises IOError. A redirect from https to http is refused by WinHTTP itself.
import std/[strutils, uri]
import winim/lean
import winim/inc/winhttp
import i18n

const
  AGENT = "LiteZapp"
  AUTOMATIC_PROXY = 4                  ## WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY
  CHUNK_BYTES = 64 * 1024
  CONNECT_TIMEOUT_MS = 15_000

type
  HttpHeader* = tuple[name, value: string]
  HttpAnswer* = object
    status*: int
    body*: string                      ## empty when onData received it
    contentLength*: int64              ## -1 = the server did not say
    acceptsRanges*: bool
  OnData* = proc(data: string, received, total: int64) {.gcsafe.}   ## total -1 = unknown
  Canceled* = proc(): bool {.gcsafe.}

let session = WinHttpOpen(newWideCString(AGENT), AUTOMATIC_PROXY, nil, nil, 0)

proc fail() {.noreturn.} =
  raise newException(IOError, t("erro de rede ", "network error ", "error de red ") & $GetLastError())

proc headerText(request: HINTERNET, which: int32): string =
  var size: DWORD
  discard WinHttpQueryHeaders(request, which, nil, nil, addr size, nil)
  if GetLastError() != ERROR_INSUFFICIENT_BUFFER or size <= 0: return ""
  var buffer = newSeq[WCHAR](size.int div 2 + 1)
  if WinHttpQueryHeaders(request, which, nil, addr buffer[0], addr size, nil) == 0: return ""
  $cast[WideCString](addr buffer[0])

proc httpRequest*(verb, url: string, headers: openArray[HttpHeader] = [], body = "", timeoutMs = 30_000,
                  onData: OnData = nil, canceled: Canceled = nil): HttpAnswer {.gcsafe.} =
  ## timeoutMs is for each wait for the server, not for the whole request. onData only gets a 200 or 206 answer.
  let address = parseUri(url)
  let secure = address.scheme.toLowerAscii() == "https"
  if (not secure and address.scheme.toLowerAscii() != "http") or address.hostname.len == 0:
    raise newException(IOError, "invalid address")
  let port = if address.port.len > 0: parseInt(address.port) elif secure: 443 else: 80
  let path = (if address.path.len > 0: address.path else: "/") &
             (if address.query.len > 0: "?" & address.query else: "")

  let connection = WinHttpConnect(session, newWideCString(address.hostname), INTERNET_PORT(port), 0)
  if connection == nil: fail()
  defer: discard WinHttpCloseHandle(connection)
  let request = WinHttpOpenRequest(connection, newWideCString(verb), newWideCString(path), nil, nil, nil,
                                   if secure: WINHTTP_FLAG_SECURE else: 0)
  if request == nil: fail()
  defer: discard WinHttpCloseHandle(request)
  discard WinHttpSetTimeouts(request, CONNECT_TIMEOUT_MS, min(CONNECT_TIMEOUT_MS, timeoutMs).int32,
                             timeoutMs.int32, timeoutMs.int32)

  if verb notin ["GET", "HEAD"]:
    # WinHTTP repeats the headers in a redirect: the key of a service must never reach another address.
    var never = WINHTTP_OPTION_REDIRECT_POLICY_NEVER.DWORD
    if WinHttpSetOption(request, WINHTTP_OPTION_REDIRECT_POLICY, addr never, sizeof(never).DWORD) == 0: fail()

  var lines = ""
  for h in headers: lines.add h.name & ": " & h.value & "\r\n"
  if lines.len > 0 and WinHttpAddRequestHeaders(request, newWideCString(lines), -1, WINHTTP_ADDREQ_FLAG_ADD) == 0:
    fail()
  let data = if body.len > 0: cast[LPVOID](unsafeAddr body[0]) else: nil
  if WinHttpSendRequest(request, nil, 0, data, body.len.DWORD, body.len.DWORD, 0) == 0: fail()
  if WinHttpReceiveResponse(request, nil) == 0: fail()

  var status, size: DWORD
  size = sizeof(status).DWORD
  if WinHttpQueryHeaders(request, WINHTTP_QUERY_STATUS_CODE or WINHTTP_QUERY_FLAG_NUMBER, nil, addr status,
                         addr size, nil) == 0: fail()
  result.status = status.int
  result.acceptsRanges = "bytes" in headerText(request, WINHTTP_QUERY_ACCEPT_RANGES).toLowerAscii()
  result.contentLength = try: parseBiggestInt(headerText(request, WINHTTP_QUERY_CONTENT_LENGTH).strip()).int64
                         except ValueError: -1
  if verb == "HEAD": return

  let stream = onData != nil and result.status in [200, 206]
  var received = 0'i64
  while true:
    if canceled != nil and canceled(): raise newException(IOError, "canceled")
    var chunk = newString(CHUNK_BYTES)
    var count: DWORD
    if WinHttpReadData(request, addr chunk[0], chunk.len.DWORD, addr count) == 0: fail()
    if count <= 0: break
    chunk.setLen(count.int)
    received += count.int64
    if stream: onData(chunk, received, result.contentLength)
    else: result.body.add chunk
  if result.contentLength >= 0 and received != result.contentLength:
    raise newException(IOError, "incomplete answer")

proc downloadTo*(url, path: string, timeoutMs = 30_000, onProgress: proc(received, total: int64) {.gcsafe.} = nil,
                 canceled: Canceled = nil) {.gcsafe.} =
  ## Writes the answer to path. Raises for any status other than 200. On failure the file is left incomplete.
  let file = open(path, fmWrite)
  defer: file.close()
  let answer = httpRequest("GET", url, timeoutMs = timeoutMs, canceled = canceled,
    onData = proc(data: string, received, total: int64) {.gcsafe.} =
      file.write(data)
      if onProgress != nil: onProgress(received, total))
  if answer.status != 200: raise newException(IOError, "HTTP " & $answer.status)
