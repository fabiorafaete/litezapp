## Ponte FFI direta com `bin\neonize-windows-amd64.dll` (Go / whatsmeow).
## Os callbacks Go rodam em goroutines externas ao runtime Nim,
## portanto usam apenas heap Win32 (`HeapAlloc`) + `CRITICAL_SECTION` sem tocar no coletor ORC.

import std/[os, strutils]
import protobuf_mini

type
  BytesReturn* {.bycopy.} = object
    data*: pointer
    size*: csize_t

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

  FnQrCb = proc(uuid: pointer, qrPtr: pointer) {.cdecl, gcsafe.}
  FnLoginCb = proc(uuid: pointer, status: cint) {.cdecl, gcsafe.}
  FnEventCb = proc(uuid: cstring, data: pointer, size: cint, eventId: cint) {.cdecl, gcsafe.}
  FnLogCb = proc(data: pointer, size: cint) {.cdecl, gcsafe.}

  FnNeonize = proc(
    dbName: cstring, id: cstring,
    jidBuf: pointer, jidSize: cint,
    newDevice: cint, logLevel: cstring,
    qrCb: FnQrCb, loginCb: FnLoginCb, eventCb: FnEventCb, logCb: FnLogCb,
    subBuf: pointer, subLen: cint,
    devPropsBuf: pointer, devPropsLen: cint,
    extra1: pointer, extra2: cint,
    proxyRef: pointer
  ): pointer {.cdecl, gcsafe.}

  FnBoolStr = proc(id: cstring): bool {.cdecl, gcsafe.}
  FnVoidStr = proc(id: cstring) {.cdecl, gcsafe.}
  FnPtrStr = proc(id: cstring): pointer {.cdecl, gcsafe.}
  FnGetBytesStr = proc(id: cstring): ptr BytesReturn {.cdecl, gcsafe.}
  FnGetBytesPayload = proc(id: cstring, buf: pointer, size: cint): ptr BytesReturn {.cdecl, gcsafe.}
  FnSendMsg = proc(id: cstring, jidBuf: pointer, jidLen: cint, msgBuf: pointer, msgLen: cint): ptr BytesReturn {.cdecl, gcsafe.}
  FnMarkRead = proc(id, ids: cstring, ts: cint, chatBuf: pointer, chatLen: cint, senderBuf: pointer, senderLen: cint, rec: cstring): pointer {.cdecl, gcsafe.}
  FnRequestHistorySync = proc(id: cstring, chatBuf: pointer, chatLen: cint, msgId: cstring, fromMe: cint, ts: int64, count: cint): ptr BytesReturn {.cdecl, gcsafe.}
  FnTryFetchPrivacySettings = proc(id: cstring, ignoreCache: bool): ptr BytesReturn {.cdecl, gcsafe.}
  FnBuildRevoke = proc(id: cstring, chatBuf: pointer, chatLen: cint, senderBuf: pointer, senderLen: cint, msgId: cstring): ptr BytesReturn {.cdecl, gcsafe.}
  FnSendAppState = proc(id: cstring, buf: pointer, size: cint): pointer {.cdecl, gcsafe.}
  FnBuildEdit = proc(id: cstring, chatBuf: pointer, chatLen: cint, msgId: cstring, novoBuf: pointer, novoLen: cint): ptr BytesReturn {.cdecl, gcsafe.}
  FnStrStr = proc(id, valor: cstring): pointer {.cdecl, gcsafe.}
  FnPutContactName = proc(id: cstring, buf: pointer, size: cint, fullName, firstName: cstring): pointer {.cdecl, gcsafe.}
  FnUpdateBlocklist = proc(id: cstring, buf: pointer, size: cint, action, dhash: cstring): ptr BytesReturn {.cdecl, gcsafe.}
  FnGetBlocklist = proc(id: cstring, dhash: cstring): ptr BytesReturn {.cdecl, gcsafe.}
  FnUpload = proc(id: cstring, buf: pointer, size: cint, mediaType: cint): ptr BytesReturn {.cdecl, gcsafe.}
  FnBuildReaction = proc(id: cstring, chatBuf: pointer, chatLen: cint, senderBuf: pointer, senderLen: cint, msgId, reaction: cstring): ptr BytesReturn {.cdecl, gcsafe.}
  FnCallCb = proc(uuid: cstring, payload: cstring) {.cdecl, gcsafe.}
  FnUploadFile = proc(id, path: cstring, mediaType: cint, tag: cstring): ptr BytesReturn {.cdecl, gcsafe.}
  FnDownloadToPath = proc(id: cstring, buf: pointer, size: cint, path, tag: cstring): pointer {.cdecl, gcsafe.}
  FnTransferProgress = proc(tag: cstring): clonglong {.cdecl, gcsafe.}
  FnCancelTransfer = proc(tag: cstring) {.cdecl, gcsafe.}
  FnSetCallCb = proc(cb: FnCallCb) {.cdecl, gcsafe.}
  FnCallStart = proc(id, target: cstring, video: bool): pointer {.cdecl, gcsafe.}
  FnCallId = proc(id, callId: cstring): pointer {.cdecl, gcsafe.}
  FnCallMute = proc(id, callId: cstring, muted: bool): pointer {.cdecl, gcsafe.}
  FnCallVideoOn = proc(id, callId: cstring, enabled: cint): pointer {.cdecl, gcsafe.}
  FnCallSendVideo = proc(id, callId: cstring, data: pointer, length: cint): cint {.cdecl, gcsafe.}
  FnVideoCb* = proc(uuid, callId: cstring, data: pointer, length: cint) {.cdecl, gcsafe.}
  FnSetVideoCb = proc(cb: FnVideoCb) {.cdecl, gcsafe.}
  FnFreeBytes = proc(p: ptr BytesReturn) {.cdecl, gcsafe.}
  FnFreePtr = proc(p: pointer) {.cdecl, gcsafe.}
  FnGetVersion = proc(): cstring {.cdecl, gcsafe.}

  CriticalSection {.bycopy.} = object
    debugInfo: pointer
    lockCount: int32
    recursionCount: int32
    owningThread: pointer
    lockSemaphore: pointer
    spinCount: uint

const
  LOAD_WITH_ALTERED_SEARCH_PATH = 0x00000008'u32
  SUB_EVENTOS = [
    1'u8,   # QREv
    2'u8,   # PairStatusEv
    3'u8,   # ConnectedEv
    6'u8,   # LoggedOutEv
    12'u8,  # DisconnectedEv
    13'u8,  # HistorySyncEv
    17'u8,  # MessageEv
    18'u8,  # ReceiptEv
    20'u8,  # PresenceEv (online / visto por último de quem foi assinado)
    25'u8,  # PrivacySettingsEv
    27'u8,  # OfflineSyncCompletedEv
    30'u8,  # BlocklistEv (bloqueio feito no celular)
    46'u8,  # ChatArchiveEv
    47'u8,  # ChatPinEv
    48'u8,  # ChatMuteEv
    49'u8,  # ChatMarkAsReadEv
    51'u8,  # ChatDeleteEv
    52'u8,  # MessageDeleteForMeEv
    54'u8,  # ChatClearEv
    56'u8,  # AppStateSyncCompleteEv
    58'u8,  # ContactSyncEv
    59'u8   # PushNameEv
  ]

proc winLoadLibEx(lpFileName: WideCString, hFile: pointer, dwFlags: uint32): pointer
  {.stdcall, dynlib: "kernel32", importc: "LoadLibraryExW".}
proc winGetProcAddress(hMod: pointer, name: cstring): pointer
  {.stdcall, dynlib: "kernel32", importc: "GetProcAddress".}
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
proc winSleep(ms: uint32)
  {.stdcall, dynlib: "kernel32", importc: "Sleep".}
proc winPostMessage(h: pointer, msg: uint32, wp, lp: uint): int32
  {.stdcall, dynlib: "user32", importc: "PostMessageW".}

var
  dllHandle: pointer
  fnNeonize: FnNeonize
  fnIsConnected: FnBoolStr
  fnIsLoggedIn: FnBoolStr
  fnStop: FnVoidStr
  fnDisconnect: FnVoidStr
  fnLogout: FnPtrStr
  fnGetMe: FnGetBytesStr
  fnPairPhone: FnGetBytesPayload
  fnGetAllContacts: FnGetBytesStr
  fnGetPnFromLid: FnGetBytesPayload
  fnGetLidFromPn: FnGetBytesPayload
  fnSendMessage: FnSendMsg
  fnGetJoinedGroups: FnGetBytesStr
  fnMarkRead: FnMarkRead
  fnRequestHistorySync: FnRequestHistorySync
  fnGetPrivacySettings: FnGetBytesStr
  fnTryFetchPrivacySettings: FnTryFetchPrivacySettings
  fnBuildRevoke: FnBuildRevoke
  fnUpload: FnUpload
  fnBuildReaction: FnBuildReaction
  fnSendAppState: FnSendAppState
  fnBuildEdit: FnBuildEdit
  fnSubscribePresence: FnSendAppState
  fnSendPresence: FnStrStr
  fnPutContactName: FnPutContactName
  fnUpdateBlocklist: FnUpdateBlocklist
  fnGetBlocklist: FnGetBlocklist
  fnDownloadAny: FnGetBytesPayload
  fnUploadFile: FnUploadFile
  fnDownloadToPath: FnDownloadToPath
  fnTransferProgress: FnTransferProgress
  fnCancelTransfer: FnCancelTransfer
  fnFreeBytesStruct: FnFreeBytes
  fnFreeString: FnFreePtr
  fnGetVersion: FnGetVersion
  fnGetUserInfo: FnGetBytesPayload
  fnSetCallCallback: FnSetCallCb
  fnCallStart: FnCallStart
  fnCallAnswer, fnCallHangup: FnCallId
  fnCallSetMute: FnCallMute
  fnCallStartVideo, fnCallAcceptVideo, fnCallStopVideo: FnCallId
  fnCallSetVideoEnabled: FnCallVideoOn
  fnCallSendVideo: FnCallSendVideo
  fnSetVideoCallback: FnSetVideoCb

  filaCs: CriticalSection
  csIniciado = false
  filaHead, filaTail: PNeonizeEvNode
  chHead, chTail: PNeonizeEvNode        ## eventos de ligação: fila própria, esvaziada pela janela da ligação
  avisoChHwnd: pointer                  ## janela avisada (PostMessage) a cada evento de ligação
  avisoChMsg: uint32
  receptorVideo: FnVideoCb

  thrGo: Thread[cstring]
  goRodando* {.volatile.} = false

const
  GO_UUID = "litezapp_sessao_01"

proc initFilaCs() =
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

proc enfileirarRaw(kind, eventId, statusOrLen: cint, src: pointer, copyLen: csize_t) {.cdecl, gcsafe.} =
  let no = novoNo(kind, eventId, statusOrLen, src, copyLen)
  if no != nil: anexarNo(filaHead, filaTail, no)

proc cbChamada(uuid: cstring, payload: cstring) {.cdecl, gcsafe.} =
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

proc cbQr(uuid: pointer, qrPtr: pointer) {.cdecl, gcsafe.} =
  if qrPtr == nil: return
  let bytes = cast[ptr UncheckedArray[byte]](qrPtr)
  var n = 0
  while n < 4096 and bytes[n] != 0'u8:
    inc n
  if n > 0:
    enfileirarRaw(cint(ord(nekQr)), 1'i32, cint(n), qrPtr, csize_t(n))

proc cbLogin(uuid: pointer, status: cint) {.cdecl, gcsafe.} =
  enfileirarRaw(cint(ord(nekLogin)), 0'i32, status, nil, 0'u)

proc cbEvent(uuid: cstring, data: pointer, size: cint, eventId: cint) {.cdecl, gcsafe.} =
  let clen = if size > 0 and data != nil: csize_t(size) else: 0'u
  enfileirarRaw(cint(ord(nekEvent)), eventId, size, data, clen)

proc cbLog(data: pointer, size: cint) {.cdecl, gcsafe.} =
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

proc acharDllNeonize(): string =
  let appDir = getAppDir()
  let candidatos = [
    appDir / "bin" / "neonize-windows-amd64.dll",
    parentDir(appDir) / "bin" / "neonize-windows-amd64.dll",
    appDir / "neonize-windows-amd64.dll",
    getCurrentDir() / "bin" / "neonize-windows-amd64.dll",
    getCurrentDir() / "liteZapp" / "bin" / "neonize-windows-amd64.dll"
  ]
  for c in candidatos:
    if fileExists(c): return c
  ""

proc carregarDllNeonize*(erro: var string): bool =
  if dllHandle != nil: return true
  initFilaCs()
  let caminho = acharDllNeonize()
  if caminho.len == 0:
    erro = "DLL neonize-windows-amd64.dll não encontrada na pasta bin."
    return false
  dllHandle = winLoadLibEx(newWideCString(caminho), nil, LOAD_WITH_ALTERED_SEARCH_PATH)
  if dllHandle == nil:
    erro = "Falha ao carregar neonize-windows-amd64.dll."
    return false

  template pega(dest: untyped, T: typedesc, nome: string) =
    let p = winGetProcAddress(dllHandle, cstring(nome))
    if p == nil:
      erro = "Símbolo ausente na DLL Neonize: " & nome
      return false
    dest = cast[T](p)

  pega(fnNeonize, FnNeonize, "Neonize")
  pega(fnIsConnected, FnBoolStr, "IsConnected")
  pega(fnIsLoggedIn, FnBoolStr, "IsLoggedIn")
  pega(fnStop, FnVoidStr, "Stop")
  pega(fnDisconnect, FnVoidStr, "Disconnect")
  pega(fnLogout, FnPtrStr, "Logout")
  pega(fnGetMe, FnGetBytesStr, "GetMe")
  pega(fnPairPhone, FnGetBytesPayload, "PairPhone")
  pega(fnGetAllContacts, FnGetBytesStr, "GetAllContacts")
  pega(fnGetPnFromLid, FnGetBytesPayload, "GetPNFromLID")
  pega(fnGetLidFromPn, FnGetBytesPayload, "GetLIDFromPN")
  pega(fnSendMessage, FnSendMsg, "SendMessage")
  pega(fnGetJoinedGroups, FnGetBytesStr, "GetJoinedGroups")
  pega(fnMarkRead, FnMarkRead, "MarkRead")
  fnRequestHistorySync = cast[FnRequestHistorySync](winGetProcAddress(dllHandle, cstring("RequestHistorySync")))
  fnGetPrivacySettings = cast[FnGetBytesStr](winGetProcAddress(dllHandle, cstring("GetPrivacySettings")))
  fnTryFetchPrivacySettings = cast[FnTryFetchPrivacySettings](winGetProcAddress(dllHandle, cstring("TryFetchPrivacySettings")))
  fnBuildRevoke = cast[FnBuildRevoke](winGetProcAddress(dllHandle, cstring("BuildRevoke")))
  fnUpload = cast[FnUpload](winGetProcAddress(dllHandle, cstring("Upload")))
  fnBuildReaction = cast[FnBuildReaction](winGetProcAddress(dllHandle, cstring("BuildReaction")))
  fnSendAppState = cast[FnSendAppState](winGetProcAddress(dllHandle, cstring("SendAppState")))
  fnBuildEdit = cast[FnBuildEdit](winGetProcAddress(dllHandle, cstring("BuildEdit")))
  fnSubscribePresence = cast[FnSendAppState](winGetProcAddress(dllHandle, cstring("SubscribePresence")))
  fnSendPresence = cast[FnStrStr](winGetProcAddress(dllHandle, cstring("SendPresence")))
  fnPutContactName = cast[FnPutContactName](winGetProcAddress(dllHandle, cstring("PutContactName")))
  fnUpdateBlocklist = cast[FnUpdateBlocklist](winGetProcAddress(dllHandle, cstring("UpdateBlocklist")))
  fnGetBlocklist = cast[FnGetBlocklist](winGetProcAddress(dllHandle, cstring("GetBlocklist")))
  fnDownloadAny = cast[FnGetBytesPayload](winGetProcAddress(dllHandle, cstring("DownloadAny")))
  fnGetUserInfo = cast[FnGetBytesPayload](winGetProcAddress(dllHandle, cstring("GetUserInfo")))
  pega(fnFreeBytesStruct, FnFreeBytes, "FreeBytesStruct")
  pega(fnFreeString, FnFreePtr, "FreeString")
  fnGetVersion = cast[FnGetVersion](winGetProcAddress(dllHandle, cstring("GetVersion")))
  # Ligações (meowcaller + malgo): opcionais, uma DLL antiga só fica sem ligação.
  fnSetCallCallback = cast[FnSetCallCb](winGetProcAddress(dllHandle, cstring("SetCallCallback")))
  fnCallStart = cast[FnCallStart](winGetProcAddress(dllHandle, cstring("CallStart")))
  fnCallAnswer = cast[FnCallId](winGetProcAddress(dllHandle, cstring("CallAnswer")))
  fnCallHangup = cast[FnCallId](winGetProcAddress(dllHandle, cstring("CallHangup")))
  fnCallSetMute = cast[FnCallMute](winGetProcAddress(dllHandle, cstring("CallSetMute")))
  if fnSetCallCallback != nil: fnSetCallCallback(cbChamada)
  # Vídeo da ligação: opcional, uma DLL sem ele só faz ligação de voz.
  fnCallStartVideo = cast[FnCallId](winGetProcAddress(dllHandle, cstring("CallStartVideo")))
  fnCallAcceptVideo = cast[FnCallId](winGetProcAddress(dllHandle, cstring("CallAcceptVideo")))
  fnCallStopVideo = cast[FnCallId](winGetProcAddress(dllHandle, cstring("CallStopVideo")))
  fnCallSetVideoEnabled = cast[FnCallVideoOn](winGetProcAddress(dllHandle, cstring("CallSetVideoEnabled")))
  fnCallSendVideo = cast[FnCallSendVideo](winGetProcAddress(dllHandle, cstring("CallSendVideo")))
  fnSetVideoCallback = cast[FnSetVideoCb](winGetProcAddress(dllHandle, cstring("SetVideoCallback")))
  if fnSetVideoCallback != nil and receptorVideo != nil: fnSetVideoCallback(receptorVideo)
  # Mídia por arquivo (streaming, com progresso e cancelamento): opcionais, sem elas usa a memória.
  fnUploadFile = cast[FnUploadFile](winGetProcAddress(dllHandle, cstring("UploadFile")))
  fnDownloadToPath = cast[FnDownloadToPath](winGetProcAddress(dllHandle, cstring("DownloadToPath")))
  fnTransferProgress = cast[FnTransferProgress](winGetProcAddress(dllHandle, cstring("TransferProgress")))
  fnCancelTransfer = cast[FnCancelTransfer](winGetProcAddress(dllHandle, cstring("CancelTransfer")))
  true

proc neonizeVersao*(): string =
  var err = ""
  if not carregarDllNeonize(err): return ""
  if fnGetVersion == nil: return ""
  $fnGetVersion()

proc lerBytesRet(p: ptr BytesReturn): string =
  if p == nil: return ""
  defer: fnFreeBytesStruct(p)
  if p.data == nil or p.size == 0'u: return ""
  let n = int(p.size)
  result = newString(n)
  copyMem(addr result[0], p.data, n)

proc lerCStrEFree(p: pointer): string =
  if p == nil: return ""
  defer: fnFreeString(p)
  $cast[cstring](p)

# ---- Ligações (a mídia, microfone e alto-falante em modo compartilhado do WASAPI, fica toda na DLL) ----
const SEM_LIGACAO_NA_DLL = "Esta versão do Neonize não faz ligações. Atualize a DLL da pasta bin."

proc erroDaDll(r: string): string =
  ## As funções de ligação devolvem NULL (ok) ou "ERR: motivo".
  if r.startsWith("ERR:"): r[4 .. ^1].strip() else: ""

proc neonizeLigacoesDisponiveis*(): bool = fnCallStart != nil and fnCallHangup != nil

proc winCoInitEx(reservado: pointer, modelo: uint32): int32
  {.stdcall, dynlib: "ole32", importc: "CoInitializeEx".}

type
  TipoPedidoCall = enum pcStart, pcAnswer, pcHangup, pcMute
  PedidoCall = object
    tipo: TipoPedidoCall
    alvo: cstring
    flag: bool
    ret: pointer

proc threadPedidoCall(p: ptr PedidoCall) {.thread.} =
  ## O malgo abre microfone e alto-falante (WASAPI) na thread que chama a DLL. Na thread do WhatsApp o COM pode
  ## estar em STA sem laço de mensagens: os dispositivos abrem, mas as threads de áudio do miniaudio não
  ## conseguem usá-los e a ligação fica muda nos dois sentidos. Aqui a chamada roda numa thread em MTA, como o
  ## WASAPI espera. Sem CoUninitialize: o MTA continua vivo enquanto os dispositivos da ligação existirem.
  discard winCoInitEx(nil, 0'u32)   # 0 = COINIT_MULTITHREADED
  case p.tipo
  of pcStart: p.ret = fnCallStart(cstring(GO_UUID), p.alvo, p.flag)
  of pcAnswer: p.ret = fnCallAnswer(cstring(GO_UUID), p.alvo)
  of pcHangup: p.ret = fnCallHangup(cstring(GO_UUID), p.alvo)
  of pcMute: p.ret = fnCallSetMute(cstring(GO_UUID), p.alvo, p.flag)

proc pedirCallEmMta(tipo: TipoPedidoCall, alvo: string, flag = false): string =
  ## Executa o pedido de ligação numa thread MTA e espera a resposta (quem chama já esperaria a DLL).
  var ped = PedidoCall(tipo: tipo, alvo: cstring(alvo), flag: flag)
  var thr: Thread[ptr PedidoCall]
  createThread(thr, threadPedidoCall, addr ped)
  joinThread(thr)
  lerCStrEFree(ped.ret)

proc neonizeCallStart*(alvo: string, video: bool): tuple[id, erro: string] =
  ## Bloqueia até a oferta sair (até 20 s, na DLL). Devolve o id da ligação.
  if dllHandle == nil or fnCallStart == nil: return ("", SEM_LIGACAO_NA_DLL)
  let r = pedirCallEmMta(pcStart, alvo, video)
  let erro = erroDaDll(r)
  if erro.len > 0 or r.startsWith("ERR:"): return ("", (if erro.len > 0: erro else: "falha"))
  if r.strip().len == 0: return ("", "a ligação não começou")
  (r.strip(), "")

proc neonizeCallAnswer*(callId: string): string =
  if dllHandle == nil or fnCallAnswer == nil: return SEM_LIGACAO_NA_DLL
  erroDaDll(pedirCallEmMta(pcAnswer, callId))

proc neonizeCallHangup*(callId: string): string =
  ## Recusa (tocando) ou encerra; fecha microfone e alto-falante na hora.
  if dllHandle == nil or fnCallHangup == nil: return SEM_LIGACAO_NA_DLL
  erroDaDll(pedirCallEmMta(pcHangup, callId))

proc neonizeCallSetMute*(callId: string, mudo: bool): string =
  if dllHandle == nil or fnCallSetMute == nil: return SEM_LIGACAO_NA_DLL
  erroDaDll(pedirCallEmMta(pcMute, callId, mudo))

# ---- Vídeo da ligação (H.264 Annex-B; a codificação e o desenho ficam em videochamada.nim) ----
type OpVideo* = enum ovIniciar, ovAceitar, ovParar, ovLigar, ovDesligar

proc neonizeVideoDisponivel*(): bool = fnCallSendVideo != nil and fnCallSetVideoEnabled != nil

proc neonizeCallVideo*(callId: string, op: OpVideo): string =
  ## Sinalização do vídeo (sem dispositivo de som: não precisa da thread MTA).
  if dllHandle == nil or not neonizeVideoDisponivel(): return "Esta versão do Neonize não faz vídeo."
  let id = cstring(GO_UUID)
  let r = case op
    of ovIniciar: fnCallStartVideo(id, cstring(callId))
    of ovAceitar: fnCallAcceptVideo(id, cstring(callId))
    of ovParar: fnCallStopVideo(id, cstring(callId))
    of ovLigar: fnCallSetVideoEnabled(id, cstring(callId), 1)
    of ovDesligar: fnCallSetVideoEnabled(id, cstring(callId), 0)
  erroDaDll(lerCStrEFree(r))

proc neonizeCallSendVideo*(callId: cstring, dados: pointer, n: cint): cint {.gcsafe.} =
  ## Um quadro da câmera. Roda na thread da câmera a cada quadro: não aloca. 0 = enviado.
  if fnCallSendVideo == nil: return 1
  fnCallSendVideo(cstring(GO_UUID), callId, dados, n)

proc definirReceptorVideo*(cb: FnVideoCb) =
  ## Quem desenha o vídeo do outro lado. O callback roda numa goroutine: só memória nativa, sem ORC.
  receptorVideo = cb
  if fnSetVideoCallback != nil: fnSetVideoCallback(cb)

proc workerNeonize(dbCstr: cstring) {.thread.} =
  {.gcsafe.}:
    let devProps = codificarDeviceProps("liteZapp", 0'i32)
    var sub = SUB_EVENTOS
    let pDev = if devProps.len > 0: unsafeAddr devProps[0] else: nil
    let errPtr = fnNeonize(
      dbCstr,
      cstring(GO_UUID),
      nil, 0'i32,
      0'i32,
      cstring("ERROR"),
      cbQr, cbLogin, cbEvent, cbLog,
      addr sub[0], cint(sub.len),
      pDev, cint(devProps.len),
      nil, 0'i32,
      nil
    )
    if dbCstr != nil: deallocShared(dbCstr)
    let errMsg = lerCStrEFree(errPtr)
    let srcPtr = if errMsg.len > 0: unsafeAddr errMsg[0] else: nil
    enfileirarRaw(cint(ord(nekSaiu)), 0'i32, cint(errMsg.len), srcPtr, csize_t(errMsg.len))
    goRodando = false

proc iniciarNeonize*(dbPath: string, erro: var string, limparFila: bool = false): bool =
  ## `limparFila` só no login (QR/telefone). Ao reconectar uma sessão salva, os eventos que
  ## ainda estão na fila já foram confirmados ao WhatsApp e não voltam: precisam ser gravados.
  if not carregarDllNeonize(erro): return false
  if goRodando: return true
  if limparFila: limparFilaNeonize()
  let pasta = parentDir(dbPath)
  if pasta.len > 0 and not dirExists(pasta):
    createDir(pasta)
  let buf = cast[cstring](allocShared0(dbPath.len + 1))
  if dbPath.len > 0:
    copyMem(buf, unsafeAddr dbPath[0], dbPath.len)
  goRodando = true
  createThread(thrGo, workerNeonize, buf)
  true

proc neonizeParar*() =
  if dllHandle != nil and fnStop != nil and goRodando:
    try: fnStop(cstring(GO_UUID))
    except: discard
    for _ in 0 ..< 40:
      if not goRodando: break
      winSleep(50'u32)

proc neonizeDesconectarSocket*() =
  ## Fecha só o socket (Disconnect): nada novo chega, mas o laço de eventos da DLL continua
  ## entregando o que já recebeu. Usar antes de `neonizeParar` para não perder esses eventos.
  if dllHandle != nil and fnDisconnect != nil and goRodando:
    try: fnDisconnect(cstring(GO_UUID))
    except: discard

proc neonizeConectado*(): bool =
  if dllHandle == nil or fnIsConnected == nil or not goRodando: return false
  try: fnIsConnected(cstring(GO_UUID))
  except: false

proc neonizeLogado*(): bool =
  if dllHandle == nil or fnIsLoggedIn == nil or not goRodando: return false
  try: fnIsLoggedIn(cstring(GO_UUID))
  except: false

proc neonizeLogout*(): string =
  if dllHandle == nil or fnLogout == nil: return "Neonize não carregada."
  lerCStrEFree(fnLogout(cstring(GO_UUID)))

proc neonizeParearTelefone*(fone: string, showPush: bool = true): PbPairPhoneRet =
  if dllHandle == nil or fnPairPhone == nil:
    return PbPairPhoneRet(erro: "Neonize não carregada.")
  let limpa = fone.multiReplace(("+", ""), (" ", ""), ("-", ""), ("(", ""), (")", ""))
  let params = codificarPairPhoneParams(limpa, showPush, 9'i32, "liteZapp (Windows)")
  let pParams = if params.len > 0: unsafeAddr params[0] else: nil
  let raw = lerBytesRet(fnPairPhone(cstring(GO_UUID), pParams, cint(params.len)))
  if raw.len == 0:
    return PbPairPhoneRet(erro: "Resposta vazia ao solicitar código de pareamento.")
  decodificarPairPhoneRet(raw)

proc neonizeGetMe*(): (bool, PbDevice) =
  var dev: PbDevice
  if dllHandle == nil or fnGetMe == nil: return (false, dev)
  let raw = lerBytesRet(fnGetMe(cstring(GO_UUID)))
  if raw.len == 0: return (false, dev)
  (true, decodificarDevice(raw))

proc neonizeGetAllContacts*(): PbContactsRet =
  if dllHandle == nil or fnGetAllContacts == nil:
    return PbContactsRet(erro: "Neonize não carregada.")
  let raw = lerBytesRet(fnGetAllContacts(cstring(GO_UUID)))
  if raw.len == 0: return PbContactsRet()
  decodificarAllContactsRet(raw)

proc neonizeGetPnFromLid*(lidStr: string): string =
  if dllHandle == nil or fnGetPnFromLid == nil: return ""
  var jid = parsearJidString(lidStr)
  if jid.server.len == 0: jid.server = "lid"
  let req = codificarJid(jid)
  let raw = lerBytesRet(fnGetPnFromLid(cstring(GO_UUID), unsafeAddr req[0], cint(req.len)))
  if raw.len == 0: return ""
  let ret = decodificarGetJidRet(raw)
  if ret.erro.len > 0: return ""
  jidParaString(ret.jid)

proc neonizeNomesVerificados*(jids: seq[string]): seq[(string, string)] =
  ## GetUserInfo: devolve (jid, nome verificado) das contas comerciais da lista.
  if dllHandle == nil or fnGetUserInfo == nil or jids.len == 0: return
  var lista: seq[PbJid]
  for s in jids:
    var j = parsearJidString(s)
    if j.server.len == 0 or j.server == "c.us": j.server = "s.whatsapp.net"
    if j.user.len > 0: lista.add j
  if lista.len == 0: return
  let req = codificarJidArray(lista)
  let raw = lerBytesRet(fnGetUserInfo(cstring(GO_UUID), unsafeAddr req[0], cint(req.len)))
  if raw.len == 0: return
  for (j, nome) in decodificarNomesVerificados(raw):
    result.add (jidParaString(j), nome)

proc neonizeGetLidFromPn*(pnStr: string): string =
  if dllHandle == nil or fnGetLidFromPn == nil: return ""
  var jid = parsearJidString(pnStr)
  if jid.server.len == 0: jid.server = "s.whatsapp.net"
  let req = codificarJid(jid)
  let raw = lerBytesRet(fnGetLidFromPn(cstring(GO_UUID), unsafeAddr req[0], cint(req.len)))
  if raw.len == 0: return ""
  let ret = decodificarGetJidRet(raw)
  if ret.erro.len > 0: return ""
  jidParaString(ret.jid)

proc neonizeSendRawMessage*(destinoJid, msgBytes: string): PbSendMessageRet =
  if dllHandle == nil or fnSendMessage == nil:
    return PbSendMessageRet(erro: "Neonize não carregada.")
  let jidObj = parsearJidString(destinoJid)
  let jidBytes = codificarJid(jidObj)
  let pJid = if jidBytes.len > 0: unsafeAddr jidBytes[0] else: nil
  let pMsg = if msgBytes.len > 0: unsafeAddr msgBytes[0] else: nil
  let raw = lerBytesRet(fnSendMessage(cstring(GO_UUID), pJid, cint(jidBytes.len), pMsg, cint(msgBytes.len)))
  if raw.len == 0:
    return PbSendMessageRet(erro: "Resposta vazia ao enviar mensagem.")
  decodificarSendMessageRet(raw)

proc neonizeSendMessage*(destinoJid, texto: string, quotedId: string = "",
                         quotedTexto: string = "", quotedParticipant: string = "",
                         mentionedJids: seq[string] = @[], quotedMsgRaw: string = ""): PbSendMessageRet =
  let msgBytes = codificarMensagemTexto(texto, quotedId, quotedTexto, quotedParticipant, "", mentionedJids, quotedMsgRaw)
  neonizeSendRawMessage(destinoJid, msgBytes)

proc neonizeRevokeMessage*(chatJid, senderJid, msgId: string): PbSendMessageRet =
  if dllHandle == nil or fnBuildRevoke == nil or fnSendMessage == nil:
    return PbSendMessageRet(erro: "BuildRevoke indisponível na DLL.")
  if chatJid.len == 0 or msgId.len == 0:
    return PbSendMessageRet(erro: "Parâmetros insuficientes para revogar mensagem.")
  let cBytes = codificarJid(parsearJidString(chatJid))
  let sBytes = if senderJid.len > 0: codificarJid(parsearJidString(senderJid))
               else: codificarJid(PbJid(isEmpty: true))
  let pC = if cBytes.len > 0: unsafeAddr cBytes[0] else: nil
  let pS = if sBytes.len > 0: unsafeAddr sBytes[0] else: nil
  let rawBuilt = lerBytesRet(fnBuildRevoke(cstring(GO_UUID), pC, cint(cBytes.len), pS, cint(sBytes.len), cstring(msgId)))
  if rawBuilt.len == 0:
    return PbSendMessageRet(erro: "Resposta vazia em BuildRevoke.")
  let built = decodificarBuildMessageRet(rawBuilt)
  if built.erro.len > 0:
    return PbSendMessageRet(erro: built.erro)
  if built.msgBytes.len == 0:
    return PbSendMessageRet(erro: "Mensagem de revogação vazia.")
  neonizeSendRawMessage(chatJid, built.msgBytes)

proc neonizeEditMessage*(chatJid, msgId, novoTexto: string): PbSendMessageRet =
  ## Edição de mensagem própria (BuildEdit + SendMessage). O WhatsApp só aceita até 15 min após o envio.
  if dllHandle == nil or fnBuildEdit == nil or fnSendMessage == nil:
    return PbSendMessageRet(erro: "BuildEdit indisponível na DLL.")
  if chatJid.len == 0 or msgId.len == 0 or novoTexto.len == 0:
    return PbSendMessageRet(erro: "Parâmetros insuficientes para editar mensagem.")
  let cBytes = codificarJid(parsearJidString(chatJid))
  let novo = codificarMensagemTexto(novoTexto)
  let pC = if cBytes.len > 0: unsafeAddr cBytes[0] else: nil
  let pN = if novo.len > 0: unsafeAddr novo[0] else: nil
  let rawBuilt = lerBytesRet(fnBuildEdit(cstring(GO_UUID), pC, cint(cBytes.len), cstring(msgId), pN, cint(novo.len)))
  if rawBuilt.len == 0:
    return PbSendMessageRet(erro: "Resposta vazia em BuildEdit.")
  let built = decodificarBuildMessageRet(rawBuilt)
  if built.erro.len > 0:
    return PbSendMessageRet(erro: built.erro)
  if built.msgBytes.len == 0:
    return PbSendMessageRet(erro: "Mensagem de edição vazia.")
  neonizeSendRawMessage(chatJid, built.msgBytes)

proc neonizeSendPresence*(disponivel: bool): string =
  ## "available" é exigido pelo WhatsApp para receber a presença dos contatos assinados.
  if dllHandle == nil or fnSendPresence == nil: return "SendPresence indisponível na DLL."
  lerCStrEFree(fnSendPresence(cstring(GO_UUID), cstring(if disponivel: "available" else: "unavailable")))

proc neonizeSubscribePresence*(jid: string): string =
  ## Pede ao servidor o evento 20 (Presence) deste contato. A assinatura expira: refazer periodicamente.
  if dllHandle == nil or fnSubscribePresence == nil: return "SubscribePresence indisponível na DLL."
  let b = codificarJid(parsearJidString(jid))
  if b.len == 0: return "JID inválido."
  lerCStrEFree(fnSubscribePresence(cstring(GO_UUID), unsafeAddr b[0], cint(b.len)))

const NEONIZE_MIDIA_AUDIO* = 2   ## índice de whatsmeow.MediaAudio em utils.MediaType (goneonize)

proc neonizeUpload*(dados: string, tipoMidia: int): PbUploadRet =
  ## Criptografa e envia a mídia ao servidor do WhatsApp; devolve URL, chave e hashes para a mensagem.
  if dllHandle == nil or fnUpload == nil:
    return PbUploadRet(erro: "Upload indisponível na DLL.")
  if dados.len == 0:
    return PbUploadRet(erro: "Arquivo vazio.")
  let raw = lerBytesRet(fnUpload(cstring(GO_UUID), unsafeAddr dados[0], cint(dados.len), cint(tipoMidia)))
  if raw.len == 0:
    return PbUploadRet(erro: "Resposta vazia do Upload.")
  result = decodificarUploadRet(raw)
  if result.erro.len == 0 and (result.url.len == 0 or result.mediaKey.len == 0):
    result.erro = "Upload sem URL ou chave da mídia."

const
  NEONIZE_MIDIA_IMAGEM* = 0
  NEONIZE_MIDIA_VIDEO* = 1
  NEONIZE_MIDIA_DOCUMENTO* = 3

proc neonizeTransfPorArquivo*(): bool =
  fnUploadFile != nil and fnDownloadToPath != nil and fnTransferProgress != nil and fnCancelTransfer != nil

proc neonizeUploadArquivo*(caminho: string, tipoMidia: int, tag: string): PbUploadRet =
  ## Cifra e envia lendo o arquivo do disco aos pedaços (nada do arquivo fica inteiro na memória).
  if dllHandle == nil or fnUploadFile == nil:
    return PbUploadRet(erro: "Upload por arquivo indisponível na DLL.")
  let raw = lerBytesRet(fnUploadFile(cstring(GO_UUID), cstring(caminho), cint(tipoMidia), cstring(tag)))
  if raw.len == 0:
    return PbUploadRet(erro: "Resposta vazia do Upload.")
  result = decodificarUploadRet(raw)
  if result.erro.len == 0 and (result.url.len == 0 or result.mediaKey.len == 0):
    result.erro = "Upload sem URL ou chave da mídia."

proc neonizeBaixarParaArquivo*(msgBytes, caminho, tag: string): string =
  ## Baixa e decifra direto no disco. Devolve "" se deu certo, senão o erro (o arquivo parcial é apagado).
  if dllHandle == nil or fnDownloadToPath == nil: return "Download por arquivo indisponível na DLL."
  if msgBytes.len == 0: return "Conteúdo da mensagem ausente para download."
  lerCStrEFree(fnDownloadToPath(cstring(GO_UUID), unsafeAddr msgBytes[0], cint(msgBytes.len),
                                cstring(caminho), cstring(tag)))

proc neonizeBytesTransferidos*(tag: string): int64 =
  ## Bytes que já passaram pela rede na transferência `tag` (-1 = não está em andamento).
  if fnTransferProgress == nil: return -1
  int64(fnTransferProgress(cstring(tag)))

proc neonizeCancelarTransferencia*(tag: string) =
  if fnCancelTransfer != nil and tag.len > 0: fnCancelTransfer(cstring(tag))

proc neonizeReactMessage*(chatJid, senderJid, msgId, emoji: string): PbSendMessageRet =
  ## senderJid vazio = mensagem minha (como no BuildRevoke). emoji vazio remove a reação.
  if dllHandle == nil or fnBuildReaction == nil or fnSendMessage == nil:
    return PbSendMessageRet(erro: "BuildReaction indisponível na DLL.")
  if chatJid.len == 0 or msgId.len == 0:
    return PbSendMessageRet(erro: "Parâmetros insuficientes para reagir.")
  let cBytes = codificarJid(parsearJidString(chatJid))
  let sBytes = if senderJid.len > 0: codificarJid(parsearJidString(senderJid))
               else: codificarJid(PbJid(isEmpty: true))
  let pC = if cBytes.len > 0: unsafeAddr cBytes[0] else: nil
  let pS = if sBytes.len > 0: unsafeAddr sBytes[0] else: nil
  let rawBuilt = lerBytesRet(fnBuildReaction(cstring(GO_UUID), pC, cint(cBytes.len), pS, cint(sBytes.len),
                                             cstring(msgId), cstring(emoji)))
  if rawBuilt.len == 0:
    return PbSendMessageRet(erro: "Resposta vazia em BuildReaction.")
  let built = decodificarBuildMessageRet(rawBuilt)
  if built.erro.len > 0:
    return PbSendMessageRet(erro: built.erro)
  if built.msgBytes.len == 0:
    return PbSendMessageRet(erro: "Mensagem de reação vazia.")
  neonizeSendRawMessage(chatJid, built.msgBytes)

proc neonizeSendAppState*(patchBytes: string): string =
  if dllHandle == nil or fnSendAppState == nil:
    return "SendAppState indisponível na DLL."
  if patchBytes.len == 0:
    return "Patch AppState vazio."
  lerCStrEFree(fnSendAppState(cstring(GO_UUID), unsafeAddr patchBytes[0], cint(patchBytes.len)))

proc neonizePutContactName*(jid, nomeCompleto, primeiroNome: string): string =
  ## Grava o nome na base local do whatsmeow (de onde GetAllContacts lê). Nomes vazios = deixa de ser salvo.
  if dllHandle == nil or fnPutContactName == nil: return "PutContactName indisponível na DLL."
  let b = codificarJid(parsearJidString(jid))
  if b.len == 0: return "JID inválido."
  lerCStrEFree(fnPutContactName(cstring(GO_UUID), unsafeAddr b[0], cint(b.len),
                                cstring(nomeCompleto), cstring(primeiroNome)))

proc neonizeUpdateBlocklist*(jid: string, bloquear: bool): tuple[jids: seq[string], erro: string] =
  if dllHandle == nil or fnUpdateBlocklist == nil: return (@[], "UpdateBlocklist indisponível na DLL.")
  let b = codificarJid(parsearJidString(jid))
  if b.len == 0: return (@[], "JID inválido.")
  let raw = lerBytesRet(fnUpdateBlocklist(cstring(GO_UUID), unsafeAddr b[0], cint(b.len),
                                          cstring(if bloquear: "block" else: "unblock"), cstring("")))
  if raw.len == 0: return (@[], "")
  decodificarBlocklistRet(raw)

proc neonizeGetBlocklist*(): tuple[jids: seq[string], erro: string] =
  if dllHandle == nil or fnGetBlocklist == nil: return (@[], "GetBlocklist indisponível na DLL.")
  let raw = lerBytesRet(fnGetBlocklist(cstring(GO_UUID), cstring("")))
  if raw.len == 0: return (@[], "Resposta vazia em GetBlocklist.")
  decodificarBlocklistRet(raw)

proc neonizeGetPrivacySettings*(forcarServidor: bool = false): PbPrivacySettings =
  if dllHandle == nil:
    return PbPrivacySettings(erro: "Neonize não carregada.")
  if fnTryFetchPrivacySettings != nil:
    let raw = lerBytesRet(fnTryFetchPrivacySettings(cstring(GO_UUID), forcarServidor))
    if raw.len > 0:
      return decodificarTryFetchPrivacySettingsRet(raw)
  if fnGetPrivacySettings != nil:
    let raw = lerBytesRet(fnGetPrivacySettings(cstring(GO_UUID)))
    if raw.len > 0:
      return decodificarPrivacySettings(raw)
  PbPrivacySettings(erro: "GetPrivacySettings indisponível.")

proc neonizeDownloadAny*(msgBytes: string): PbDownloadRet =
  if dllHandle == nil or fnDownloadAny == nil:
    return PbDownloadRet(erro: "DownloadAny indisponível na DLL.")
  if msgBytes.len == 0:
    return PbDownloadRet(erro: "Conteúdo da mensagem ausente para download.")
  let raw = lerBytesRet(fnDownloadAny(cstring(GO_UUID), unsafeAddr msgBytes[0], cint(msgBytes.len)))
  if raw.len == 0:
    return PbDownloadRet(erro: "Resposta vazia ao baixar mídia.")
  decodificarDownloadRet(raw)

proc neonizeGetJoinedGroups*(): PbJoinedGroupsRet =
  if dllHandle == nil or fnGetJoinedGroups == nil:
    return PbJoinedGroupsRet(erro: "Neonize não carregada.")
  let raw = lerBytesRet(fnGetJoinedGroups(cstring(GO_UUID)))
  if raw.len == 0: return PbJoinedGroupsRet()
  decodificarJoinedGroupsRet(raw)

proc neonizeMarkRead*(chatJid, senderJid: string, msgIds: seq[string], ts: int64,
                      receiptType: string = "read"): string =
  if dllHandle == nil or fnMarkRead == nil or msgIds.len == 0: return ""
  let cBytes = codificarJid(parsearJidString(chatJid))
  let sBytes = if senderJid.len > 0: codificarJid(parsearJidString(senderJid))
               else: codificarJid(PbJid(isEmpty: true))
  let idsStr = msgIds.join(" ")
  let recTipo = if receiptType.len > 0: receiptType else: "read"
  let pC = if cBytes.len > 0: unsafeAddr cBytes[0] else: nil
  let pS = if sBytes.len > 0: unsafeAddr sBytes[0] else: nil
  lerCStrEFree(fnMarkRead(cstring(GO_UUID), cstring(idsStr), cint(ts), pC, cint(cBytes.len), pS, cint(sBytes.len), cstring(recTipo)))

proc neonizeRequestHistorySync*(chatJid, oldestMsgId: string, fromMe: bool, timestamp: int64, count: int = 100): PbSendMessageRet =
  if dllHandle == nil or fnRequestHistorySync == nil:
    return PbSendMessageRet(erro: "RequestHistorySync indisponível na DLL.")
  if chatJid.len == 0 or oldestMsgId.len == 0 or timestamp <= 0:
    return PbSendMessageRet(erro: "Parâmetros insuficientes para histórico.")
  let cBytes = codificarJid(parsearJidString(chatJid))
  let pC = if cBytes.len > 0: unsafeAddr cBytes[0] else: nil
  let raw = lerBytesRet(fnRequestHistorySync(
    cstring(GO_UUID), pC, cint(cBytes.len),
    cstring(oldestMsgId), cint(if fromMe: 1 else: 0), timestamp, cint(max(1, count))
  ))
  if raw.len == 0:
    return PbSendMessageRet(erro: "Resposta vazia em RequestHistorySync.")
  decodificarSendMessageRet(raw)
