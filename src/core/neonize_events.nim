## Event queues between the Go threads and Nim.
## The Go callbacks run in threads that the Nim runtime does not know, so they only use the Win32 heap
## (HeapAlloc) and a CRITICAL_SECTION, and never touch the ORC memory manager.

type
  NeonizeEvKind* = enum
    nekQr = 1
    nekLogin = 2
    nekEvent = 3
    nekSaiu = 4

  NeonizeEvent* = object
    kind*: NeonizeEvKind
    eventId*: int
    status*: int
    payload*: string
  PNeonizeEvNode = ptr NeonizeEvNode

  NeonizeEvNode {.bycopy.} = object
    kind: cint
    eventId: cint
    statusOrLen: cint
    dataPtr: pointer
    next: PNeonizeEvNode
  FnVideoCb* = proc(uuid, callId: cstring, data: pointer, length: cint) {.cdecl, gcsafe.}

  CriticalSection {.bycopy.} = object
    debugInfo: pointer
    lockCount: int32
    recursionCount: int32
    owningThread: pointer
    lockSemaphore: pointer
    spinCount: uint

proc winInitCS(cs: ptr CriticalSection)
  {.stdcall, dynlib: "kernel32", importc: "InitializeCriticalSection".}

proc winEnterCS(cs: ptr CriticalSection)
  {.stdcall, dynlib: "kernel32", importc: "EnterCriticalSection".}

proc winLeaveCS(cs: ptr CriticalSection)
  {.stdcall, dynlib: "kernel32", importc: "LeaveCriticalSection".}

proc winGetProcessHeap(): pointer
  {.stdcall, dynlib: "kernel32", importc: "GetProcessHeap".}

proc winHeapAlloc(hHeap: pointer, dwFlags: uint32, dwBytes: csize_t): pointer
  {.stdcall, dynlib: "kernel32", importc: "HeapAlloc".}

proc winHeapFree(hHeap: pointer, dwFlags: uint32, lpMem: pointer): cint
  {.stdcall, dynlib: "kernel32", importc: "HeapFree".}

proc winMoveMem(dst: pointer, src: pointer, length: csize_t)
  {.stdcall, dynlib: "kernel32", importc: "RtlMoveMemory".}

proc winSleep*(ms: uint32)
  {.stdcall, dynlib: "kernel32", importc: "Sleep".}

proc winSetEvent(hEvent: pointer): int32
  {.stdcall, dynlib: "kernel32", importc: "SetEvent".}

proc winPostMessage(h: pointer, msg: uint32, wp, lp: uint): int32
  {.stdcall, dynlib: "user32", importc: "PostMessageW".}

var
  filaCs: CriticalSection
  csIniciado = false
  filaHead, filaTail: PNeonizeEvNode
  chHead, chTail: PNeonizeEvNode        ## eventos de ligação: fila própria, esvaziada pela janela da ligação
  avisoChHwnd: pointer                  ## janela avisada (PostMessage) a cada evento de ligação
  avisoChMsg: uint32
  eventoWpp: pointer                    ## evento Win32 que acorda threadWpp sem esperar polling
  receptorVideo*: FnVideoCb

proc initFilaCs*() =
  if not csIniciado:
    winInitCS(addr filaCs)
    csIniciado = true

proc novoNo(kind, eventId, statusOrLen: cint, src: pointer, copyLen: csize_t): PNeonizeEvNode {.gcsafe.} =
  ## Só heap Win32: roda dentro de callbacks da goroutine Go.
  let heap = winGetProcessHeap()
  var dataCopy: pointer = nil
  if src != nil and copyLen > 0:
    dataCopy = winHeapAlloc(heap, 0'u32, copyLen)
    if dataCopy != nil:
      winMoveMem(dataCopy, src, copyLen)
  result = cast[PNeonizeEvNode](winHeapAlloc(heap, 8'u32, csize_t(sizeof(NeonizeEvNode))))
  if result == nil:
    if dataCopy != nil: discard winHeapFree(heap, 0'u32, dataCopy)
    return
  result.kind = kind
  result.eventId = eventId
  result.statusOrLen = statusOrLen
  result.dataPtr = dataCopy
  result.next = nil

proc anexarNo(head, tail: var PNeonizeEvNode, no: PNeonizeEvNode) {.gcsafe.} =
  winEnterCS(addr filaCs)
  if tail == nil:
    head = no
    tail = no
  else:
    tail.next = no
    tail = no
  winLeaveCS(addr filaCs)

proc enfileirarRaw*(kind, eventId, statusOrLen: cint, src: pointer, copyLen: csize_t) {.cdecl, gcsafe.} =
  let no = novoNo(kind, eventId, statusOrLen, src, copyLen)
  if no != nil:
    anexarNo(filaHead, filaTail, no)
    if eventoWpp != nil: discard winSetEvent(eventoWpp)

proc cbChamada*(uuid: cstring, payload: cstring) {.cdecl, gcsafe.} =
  ## SetCallCallback: "evento|callID|peer|video|mudo|detalhe". Vai para a fila de ligação e a janela é avisada
  ## na hora (PostMessage), sem esperar a thread do WhatsApp, que pode estar ocupada com histórico.
  if payload == nil: return
  let bytes = cast[ptr UncheckedArray[byte]](payload)
  var n = 0
  while n < 4096 and bytes[n] != 0'u8: inc n
  if n == 0: return
  let no = novoNo(0, 0, cint(n), payload, csize_t(n))
  if no == nil: return
  anexarNo(chHead, chTail, no)
  if avisoChHwnd != nil: discard winPostMessage(avisoChHwnd, avisoChMsg, 0, 0)

proc cbQr*(uuid: pointer, qrPtr: pointer) {.cdecl, gcsafe.} =
  if qrPtr == nil: return
  let bytes = cast[ptr UncheckedArray[byte]](qrPtr)
  var n = 0
  while n < 4096 and bytes[n] != 0'u8:
    inc n
  if n > 0:
    enfileirarRaw(cint(ord(nekQr)), 1'i32, cint(n), qrPtr, csize_t(n))

proc cbLogin*(uuid: pointer, status: cstring) {.cdecl, gcsafe.} =
  ## How the pairing ended: "success", "timeout" or "err-...".
  if status == nil or status.len == 0: return
  enfileirarRaw(cint(ord(nekLogin)), 0'i32, cint(status.len), status, csize_t(status.len))

proc cbEvent*(uuid: cstring, data: pointer, size: cint, eventId: cint) {.cdecl, gcsafe.} =
  let clen = if size > 0 and data != nil: csize_t(size) else: 0'u
  enfileirarRaw(cint(ord(nekEvent)), eventId, size, data, clen)

proc cbLog*(data: pointer, size: cint) {.cdecl, gcsafe.} =
  discard

proc liberarNo(no: PNeonizeEvNode, payload: var string) =
  payload = ""
  if no.dataPtr != nil and no.statusOrLen > 0:
    payload = newString(int(no.statusOrLen))
    copyMem(addr payload[0], no.dataPtr, int(no.statusOrLen))
  let heap = winGetProcessHeap()
  if no.dataPtr != nil: discard winHeapFree(heap, 0'u32, no.dataPtr)
  discard winHeapFree(heap, 0'u32, no)

proc popNeonizeEvent*(ev: var NeonizeEvent): bool =
  if not csIniciado: return false
  winEnterCS(addr filaCs)
  let no = filaHead
  if no != nil:
    filaHead = no.next
    if filaHead == nil:
      filaTail = nil
  winLeaveCS(addr filaCs)
  if no == nil:
    return false
  ev.kind = NeonizeEvKind(no.kind)
  ev.eventId = int(no.eventId)
  ev.status = int(no.statusOrLen)
  liberarNo(no, ev.payload)
  true

proc definirAvisoChamadaNeonize*(hwnd: pointer, msg: uint32) =
  ## Janela da ligação: recebe `msg` a cada evento de ligação da DLL (e esvazia com popChamadaNeonize).
  avisoChHwnd = hwnd
  avisoChMsg = msg

proc definirEventoFilaNeonize*(ev: pointer) =
  ## Evento auto-reset (CreateEventW) sinalizado quando a DLL enfileira eventos para threadWpp.
  eventoWpp = ev

proc popChamadaNeonize*(payload: var string): bool =
  if not csIniciado: return false
  winEnterCS(addr filaCs)
  let no = chHead
  if no != nil:
    chHead = no.next
    if chHead == nil: chTail = nil
  winLeaveCS(addr filaCs)
  if no == nil: return false
  liberarNo(no, payload)
  true

proc limparFilaNeonize*() =
  var tmp: NeonizeEvent
  while popNeonizeEvent(tmp):
    discard

proc neonizeTemEventos*(): bool =
  ## true se ainda há eventos da DLL esperando o thread do WPP (mensagens, histórico...).
  if not csIniciado: return false
  winEnterCS(addr filaCs)
  result = filaHead != nil
  winLeaveCS(addr filaCs)
