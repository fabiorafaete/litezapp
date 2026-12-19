## Ponte FFI direta com `bin\neonize-windows-amd64.dll` (Go / whatsmeow).
## Os callbacks Go rodam em goroutines externas ao runtime Nim,
## portanto usam apenas heap Win32 (`HeapAlloc`) + `CRITICAL_SECTION` sem tocar no coletor ORC.

import std/[os, strutils, json]
import protobuf_mini, i18n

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
  FnRemoverContato = proc(id, jids: cstring): pointer {.cdecl, gcsafe.}
  FnPutContactName = proc(id: cstring, buf: pointer, size: cint, fullName, firstName: cstring): pointer {.cdecl, gcsafe.}
  FnPutPinned = proc(id: cstring, buf: pointer, size: cint, pinned: bool): pointer {.cdecl, gcsafe.}
  FnUpdateBlocklist = proc(id: cstring, buf: pointer, size: cint, action, dhash: cstring): ptr BytesReturn {.cdecl, gcsafe.}
  FnGetBlocklist = proc(id: cstring, dhash: cstring): ptr BytesReturn {.cdecl, gcsafe.}
  FnUpload = proc(id: cstring, buf: pointer, size: cint, mediaType: cint): ptr BytesReturn {.cdecl, gcsafe.}
  FnBuildReaction = proc(id: cstring, chatBuf: pointer, chatLen: cint, senderBuf: pointer, senderLen: cint, msgId, reaction: cstring): ptr BytesReturn {.cdecl, gcsafe.}
  FnCallCb = proc(uuid: cstring, payload: cstring) {.cdecl, gcsafe.}
  # Grupos (JID do grupo + parâmetro): devolvem NULL (ok) ou o texto do erro, salvo os de BytesReturn.
  FnJidStr = proc(id: cstring, buf: pointer, size: cint, valor: cstring): pointer {.cdecl, gcsafe.}
  FnJidBool = proc(id: cstring, buf: pointer, size: cint, valor: bool): pointer {.cdecl, gcsafe.}
  FnJidBoolBytes = proc(id: cstring, buf: pointer, size: cint, valor: bool): ptr BytesReturn {.cdecl, gcsafe.}
  FnSetGroupTopic = proc(id: cstring, buf: pointer, size: cint, anterior, novo, texto: cstring): pointer {.cdecl, gcsafe.}
  FnUpdateParticipants = proc(id: cstring, buf: pointer, size: cint, parts: pointer, partsLen: cint,
                              acao: cstring): ptr BytesReturn {.cdecl, gcsafe.}
  FnSetDisappearing = proc(id: cstring, buf: pointer, size: cint, timer, settingTs: int64): pointer {.cdecl, gcsafe.}
  FnLinkGroup = proc(id: cstring, pai: pointer, paiLen: cint, filho: pointer, filhoLen: cint): pointer {.cdecl, gcsafe.}
  FnLzCom1 = proc(id, comunidade: cstring): pointer {.cdecl, gcsafe.}
  FnLzCom2 = proc(id, comunidade, grupo: cstring): pointer {.cdecl, gcsafe.}
  FnLzAgendar = proc(id, chat, texto: cstring, quando: clonglong): pointer {.cdecl, gcsafe.}   ## litezapp_agendar.go
  FnLzAbrirAgendada = proc(evento, chave: cstring, quando: clonglong): pointer {.cdecl, gcsafe.}
  FnLzDesagendar = proc(id, chat, msgId, rkid: cstring): pointer {.cdecl, gcsafe.}
  # Canais (newsletters)
  FnCanalMsgs = proc(id: cstring, buf: pointer, size: cint, count, before: cint): ptr BytesReturn {.cdecl, gcsafe.}
  FnCanalReagir = proc(id: cstring, buf: pointer, size: cint, serverId: cint, reacao, msgId: cstring): pointer {.cdecl, gcsafe.}
  FnBytesDeTexto = proc(id, texto: cstring): ptr BytesReturn {.cdecl, gcsafe.}
  FnCriarEnquete = proc(id, nome: cstring, opcoes: pointer, tam: cint, selecionaveis: cint): ptr BytesReturn {.cdecl, gcsafe.}
  FnVotarEnquete = proc(id: cstring, info: pointer, infoTam: cint, opcoes: pointer, opTam: cint): ptr BytesReturn {.cdecl, gcsafe.}
  FnAbrirVoto = proc(id: cstring, msg: pointer, tam: cint): ptr BytesReturn {.cdecl, gcsafe.}
  FnChatPresence = proc(id: cstring, buf: pointer, size: cint, estado, midia: cint): pointer {.cdecl, gcsafe.}
  FnJidBytes = proc(id: cstring, buf: pointer, size: cint, params: pointer, paramsLen: cint): ptr BytesReturn {.cdecl, gcsafe.}
  FnUploadFile = proc(id, path: cstring, mediaType: cint, tag: cstring): ptr BytesReturn {.cdecl, gcsafe.}
  FnDownloadToPath = proc(id: cstring, buf: pointer, size: cint, path, tag: cstring): pointer {.cdecl, gcsafe.}
  FnTransferProgress = proc(tag: cstring): clonglong {.cdecl, gcsafe.}
  FnCancelTransfer = proc(tag: cstring) {.cdecl, gcsafe.}
  FnReagirStatus = proc(id, autor, statusId, emoji: cstring): pointer {.cdecl, gcsafe.}
  FnEnviarStatus = proc(id: cstring, msg: pointer, size: cint, destinatarios: cstring): pointer {.cdecl, gcsafe.}
  FnSetCallCb = proc(cb: FnCallCb) {.cdecl, gcsafe.}
  FnCallStart = proc(id, target: cstring, video: bool): pointer {.cdecl, gcsafe.}
  FnCallId = proc(id, callId: cstring): pointer {.cdecl, gcsafe.}
  FnCallMute = proc(id, callId: cstring, muted: bool): pointer {.cdecl, gcsafe.}
  FnCallVideoOn = proc(id, callId: cstring, enabled: cint): pointer {.cdecl, gcsafe.}
  FnCallPedirQuadroChave = proc(id, callId: cstring): cint {.cdecl, gcsafe.}
  FnCallSendVideo = proc(id, callId: cstring, data: pointer, length: cint): cint {.cdecl, gcsafe.}
  FnVideoCb* = proc(uuid, callId: cstring, data: pointer, length: cint) {.cdecl, gcsafe.}
  FnSetVideoCb = proc(cb: FnVideoCb) {.cdecl, gcsafe.}
  FnCallAdd = proc(id, callId, target: cstring): pointer {.cdecl, gcsafe.}
  FnCallJoin = proc(id, callId: cstring): pointer {.cdecl, gcsafe.}
  FnCallLinkCreate = proc(id: cstring, video: bool): pointer {.cdecl, gcsafe.}
  FnCallLinkPreview = proc(id, link: cstring, video: bool): pointer {.cdecl, gcsafe.}
  FnTextoDeTexto = proc(id, texto: cstring): pointer {.cdecl, gcsafe.}
  FnCallLinkJoin = proc(id, link: cstring, video: bool, aprovacao: cint): pointer {.cdecl, gcsafe.}
  FnCallWaitingAdmit = proc(id, callId, user: cstring, admit: bool): pointer {.cdecl, gcsafe.}
  FnCallModerate = proc(id, callId, user, acao: cstring): pointer {.cdecl, gcsafe.}
  FnSomPcIniciar = proc(id, callId: cstring): cint {.cdecl, gcsafe.}
  FnSomPcEnviar* = proc(alca: cint, dados: ptr float32, n: cint): cint {.cdecl, gcsafe.}
  FnSomPcParar = proc(alca: cint) {.cdecl, gcsafe.}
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
    19'u8,  # ChatPresenceEv (digitando / gravando áudio)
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
    55'u8,  # AppStateEv (trancar/destrancar conversa no celular: índice "lock")
    56'u8,  # AppStateSyncCompleteEv
    58'u8,  # ContactSyncEv
    59'u8,  # PushNameEv
    100'u8, # LiteZapp: mensagem agendada que o servidor publicou (litezapp_agendar.go)
    101'u8  # LiteZapp: chave de uma mensagem agendada por outra pessoa (litezapp_agendar.go)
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
proc winSetEvent(hEvent: pointer): int32
  {.stdcall, dynlib: "kernel32", importc: "SetEvent".}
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
  fnRecarregarAppState: FnStrStr   ## RecarregarAppStateComEventos (litezapp_trancadas.go); nil em DLL antiga
  fnSendPeerMessage: FnGetBytesPayload
  fnBuildEdit: FnBuildEdit
  fnSubscribePresence: FnSendAppState
  fnChatPresence: FnChatPresence
  fnSendPresence: FnStrStr
  fnPutContactName: FnPutContactName
  fnRemoverContato: FnRemoverContato                 ## litezapp_contatos.go
  fnPutPinned: FnPutPinned
  fnUpdateBlocklist: FnUpdateBlocklist
  fnGetBlocklist: FnGetBlocklist
  fnDownloadAny: FnGetBytesPayload
  fnUploadFile: FnUploadFile
  fnDownloadToPath: FnDownloadToPath
  fnTransferProgress: FnTransferProgress
  fnCancelTransfer: FnCancelTransfer
  fnReagirStatus: FnReagirStatus   ## LiteZapp: curtida de Status só para o autor (litezapp_meustatus.go)
  fnEnviarStatus: FnEnviarStatus   ## LiteZapp: publicar/apagar Status para a lista de privacidade escolhida
  fnFreeBytesStruct: FnFreeBytes
  fnFreeString: FnFreePtr
  fnGetVersion: FnGetVersion
  fnGetUserInfo: FnGetBytesPayload
  fnGetGroupInfo: FnGetBytesPayload
  fnCreateGroup: FnGetBytesPayload
  fnLinkGroup: FnLinkGroup
  fnGruposDaComunidade, fnSairComunidade: FnLzCom1   ## LiteZapp (litezapp_comunidade.go)
  fnEntrarGrupoComunidade: FnLzCom2
  fnAgendarMensagem: FnLzAgendar
  fnDesagendarMensagem: FnLzDesagendar
  fnAbrirAgendada: FnLzAbrirAgendada
  fnCanaisSeguidos: FnGetBytesStr                    ## GetSubscribedNewsletters
  fnCanalAtualizacoes: FnCanalMsgs                   ## GetNewsletterMessages
  fnSeguirCanal, fnDeixarCanal: FnSendAppState       ## FollowNewsletter / UnfollowNewsletter
  fnSilenciarCanal: FnJidBool                        ## NewsletterToggleMute
  fnReagirCanal: FnCanalReagir                       ## NewsletterSendReaction
  fnCanalPeloConvite: FnBytesDeTexto                 ## GetNewsletterInfoWithInvite
  fnCriarEnquete: FnCriarEnquete                     ## BuildPollVoteCreation
  fnVotarEnquete: FnVotarEnquete                     ## BuildPollVote
  fnAbrirVoto: FnAbrirVoto                           ## DecryptPollVote
  fnLeaveGroup: FnSendAppState
  fnSetGroupName, fnSetGroupMemberAddMode: FnJidStr
  fnSetGroupAnnounce, fnSetGroupLocked, fnSetGroupJoinApproval: FnJidBool
  fnSetGroupTopic: FnSetGroupTopic
  fnUpdateGroupParticipants: FnUpdateParticipants
  fnSetDisappearingTimer: FnSetDisappearing
  fnGetGroupInviteLink: FnJidBoolBytes
  fnGetProfilePicture: FnJidBytes
  fnSetCallCallback: FnSetCallCb
  fnCallStart: FnCallStart
  fnCallAnswer, fnCallHangup: FnCallId
  fnCallSetMute: FnCallMute
  fnCallStartVideo, fnCallAcceptVideo, fnCallStopVideo: FnCallId
  fnCallSetVideoEnabled: FnCallVideoOn
  fnCallSendVideo: FnCallSendVideo
  fnSetVideoCallback: FnSetVideoCb
  fnCallAddParticipant: FnCallAdd
  fnCallMostrarVideoDe: FnCallAdd
  fnCallPedirQuadroChave: FnCallPedirQuadroChave
  fnCallJoin: FnCallJoin
  fnCallLinkCreate: FnCallLinkCreate
  fnCallLinkPreview: FnCallLinkPreview      ## LiteZapp: prévia do link de chamada recebido
  fnGroupLinkPreview: FnTextoDeTexto        ## LiteZapp: dados do grupo pelo convite
  fnGroupLinkJoin: FnTextoDeTexto           ## LiteZapp: entrar no grupo pelo convite
  fnCallLinkJoin: FnCallLinkJoin
  fnCallWaitingAdmit: FnCallWaitingAdmit
  fnCallModerate: FnCallModerate
  fnCallSetHandRaised: FnCallMute
  fnSomPcIniciar: FnSomPcIniciar
  fnSomPcEnviar: FnSomPcEnviar
  fnSomPcParar: FnSomPcParar

  filaCs: CriticalSection
  csIniciado = false
  filaHead, filaTail: PNeonizeEvNode
  chHead, chTail: PNeonizeEvNode        ## eventos de ligação: fila própria, esvaziada pela janela da ligação
  avisoChHwnd: pointer                  ## janela avisada (PostMessage) a cada evento de ligação
  avisoChMsg: uint32
  eventoWpp: pointer                    ## evento Win32 que acorda threadWpp sem esperar polling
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
  if no != nil:
    anexarNo(filaHead, filaTail, no)
    if eventoWpp != nil: discard winSetEvent(eventoWpp)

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
    erro = t("DLL neonize-windows-amd64.dll não encontrada na pasta bin.", "The neonize-windows-amd64.dll file wasn't found in the bin folder.", "No se encontró el archivo neonize-windows-amd64.dll en la carpeta bin.")
    return false
  dllHandle = winLoadLibEx(newWideCString(caminho), nil, LOAD_WITH_ALTERED_SEARCH_PATH)
  if dllHandle == nil:
    erro = t("Falha ao carregar neonize-windows-amd64.dll.", "Couldn't load neonize-windows-amd64.dll.", "No se pudo cargar neonize-windows-amd64.dll.")
    return false

  template pega(dest: untyped, T: typedesc, nome: string) =
    let p = winGetProcAddress(dllHandle, cstring(nome))
    if p == nil:
      erro = t("Símbolo ausente na DLL Neonize: ", "Missing symbol in the Neonize DLL: ", "Falta un símbolo en la DLL de Neonize: ") & nome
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
  fnRecarregarAppState = cast[FnStrStr](winGetProcAddress(dllHandle, cstring("RecarregarAppStateComEventos")))
  fnSendPeerMessage = cast[FnGetBytesPayload](winGetProcAddress(dllHandle, cstring("SendPeerMessage")))
  fnBuildEdit = cast[FnBuildEdit](winGetProcAddress(dllHandle, cstring("BuildEdit")))
  fnSubscribePresence = cast[FnSendAppState](winGetProcAddress(dllHandle, cstring("SubscribePresence")))
  fnChatPresence = cast[FnChatPresence](winGetProcAddress(dllHandle, cstring("SendChatPresence")))
  fnSendPresence = cast[FnStrStr](winGetProcAddress(dllHandle, cstring("SendPresence")))
  fnPutContactName = cast[FnPutContactName](winGetProcAddress(dllHandle, cstring("PutContactName")))
  fnRemoverContato = cast[FnRemoverContato](winGetProcAddress(dllHandle, cstring("RemoverContato")))
  fnPutPinned = cast[FnPutPinned](winGetProcAddress(dllHandle, cstring("PutPinned")))
  fnUpdateBlocklist = cast[FnUpdateBlocklist](winGetProcAddress(dllHandle, cstring("UpdateBlocklist")))
  fnGetBlocklist = cast[FnGetBlocklist](winGetProcAddress(dllHandle, cstring("GetBlocklist")))
  fnDownloadAny = cast[FnGetBytesPayload](winGetProcAddress(dllHandle, cstring("DownloadAny")))
  fnGetUserInfo = cast[FnGetBytesPayload](winGetProcAddress(dllHandle, cstring("GetUserInfo")))
  # Grupos, temporárias e foto do perfil: opcionais, uma DLL sem eles só avisa "indisponível".
  fnGetGroupInfo = cast[FnGetBytesPayload](winGetProcAddress(dllHandle, cstring("GetGroupInfo")))
  fnCreateGroup = cast[FnGetBytesPayload](winGetProcAddress(dllHandle, cstring("CreateGroup")))
  fnLinkGroup = cast[FnLinkGroup](winGetProcAddress(dllHandle, cstring("LinkGroup")))
  fnGruposDaComunidade = cast[FnLzCom1](winGetProcAddress(dllHandle, cstring("LzGruposDaComunidade")))
  fnSairComunidade = cast[FnLzCom1](winGetProcAddress(dllHandle, cstring("LzSairComunidade")))
  fnEntrarGrupoComunidade = cast[FnLzCom2](winGetProcAddress(dllHandle, cstring("LzEntrarGrupoComunidade")))
  fnAgendarMensagem = cast[FnLzAgendar](winGetProcAddress(dllHandle, cstring("LzAgendarMensagem")))
  fnAbrirAgendada = cast[FnLzAbrirAgendada](winGetProcAddress(dllHandle, cstring("LzAbrirAgendada")))
  fnDesagendarMensagem = cast[FnLzDesagendar](winGetProcAddress(dllHandle, cstring("LzDesagendarMensagem")))
  fnLeaveGroup = cast[FnSendAppState](winGetProcAddress(dllHandle, cstring("LeaveGroup")))
  fnCanaisSeguidos = cast[FnGetBytesStr](winGetProcAddress(dllHandle, cstring("GetSubscribedNewsletters")))
  fnCanalAtualizacoes = cast[FnCanalMsgs](winGetProcAddress(dllHandle, cstring("GetNewsletterMessages")))
  fnSeguirCanal = cast[FnSendAppState](winGetProcAddress(dllHandle, cstring("FollowNewsletter")))
  fnDeixarCanal = cast[FnSendAppState](winGetProcAddress(dllHandle, cstring("UnfollowNewsletter")))
  fnSilenciarCanal = cast[FnJidBool](winGetProcAddress(dllHandle, cstring("NewsletterToggleMute")))
  fnReagirCanal = cast[FnCanalReagir](winGetProcAddress(dllHandle, cstring("NewsletterSendReaction")))
  fnCanalPeloConvite = cast[FnBytesDeTexto](winGetProcAddress(dllHandle, cstring("GetNewsletterInfoWithInvite")))
  fnCriarEnquete = cast[FnCriarEnquete](winGetProcAddress(dllHandle, cstring("BuildPollVoteCreation")))
  fnVotarEnquete = cast[FnVotarEnquete](winGetProcAddress(dllHandle, cstring("BuildPollVote")))
  fnAbrirVoto = cast[FnAbrirVoto](winGetProcAddress(dllHandle, cstring("DecryptPollVote")))
  fnSetGroupName = cast[FnJidStr](winGetProcAddress(dllHandle, cstring("SetGroupName")))
  fnSetGroupMemberAddMode = cast[FnJidStr](winGetProcAddress(dllHandle, cstring("SetGroupMemberAddMode")))
  fnSetGroupAnnounce = cast[FnJidBool](winGetProcAddress(dllHandle, cstring("SetGroupAnnounce")))
  fnSetGroupLocked = cast[FnJidBool](winGetProcAddress(dllHandle, cstring("SetGroupLocked")))
  fnSetGroupJoinApproval = cast[FnJidBool](winGetProcAddress(dllHandle, cstring("SetGroupJoinApprovalMode")))
  fnSetGroupTopic = cast[FnSetGroupTopic](winGetProcAddress(dllHandle, cstring("SetGroupTopic")))
  fnUpdateGroupParticipants = cast[FnUpdateParticipants](winGetProcAddress(dllHandle, cstring("UpdateGroupParticipants")))
  fnSetDisappearingTimer = cast[FnSetDisappearing](winGetProcAddress(dllHandle, cstring("SetDisappearingTimer")))
  fnGetGroupInviteLink = cast[FnJidBoolBytes](winGetProcAddress(dllHandle, cstring("GetGroupInviteLink")))
  fnGetProfilePicture = cast[FnJidBytes](winGetProcAddress(dllHandle, cstring("GetProfilePicture")))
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
  # Chamada em grupo: convidar mais alguém (opcional, uma DLL antiga só fica sem o botão).
  fnCallAddParticipant = cast[FnCallAdd](winGetProcAddress(dllHandle, cstring("CallAddParticipant")))
  fnCallMostrarVideoDe = cast[FnCallAdd](winGetProcAddress(dllHandle, cstring("CallMostrarVideoDe")))
  fnCallPedirQuadroChave = cast[FnCallPedirQuadroChave](winGetProcAddress(dllHandle, cstring("CallPedirQuadroChave")))
  fnCallJoin = cast[FnCallJoin](winGetProcAddress(dllHandle, cstring("CallJoin")))
  # Chamada por link, sala de espera e mão levantada (litezapp_linkchamada.go): opcionais.
  fnCallLinkCreate = cast[FnCallLinkCreate](winGetProcAddress(dllHandle, cstring("CallLinkCreate")))
  fnCallLinkPreview = cast[FnCallLinkPreview](winGetProcAddress(dllHandle, cstring("CallLinkPreview")))
  fnGroupLinkPreview = cast[FnTextoDeTexto](winGetProcAddress(dllHandle, cstring("GroupLinkPreview")))
  fnGroupLinkJoin = cast[FnTextoDeTexto](winGetProcAddress(dllHandle, cstring("GroupLinkJoin")))
  fnCallLinkJoin = cast[FnCallLinkJoin](winGetProcAddress(dllHandle, cstring("CallLinkJoin")))
  fnCallWaitingAdmit = cast[FnCallWaitingAdmit](winGetProcAddress(dllHandle, cstring("CallWaitingAdmit")))
  fnCallModerate = cast[FnCallModerate](winGetProcAddress(dllHandle, cstring("CallModerate")))
  fnCallSetHandRaised = cast[FnCallMute](winGetProcAddress(dllHandle, cstring("CallSetHandRaised")))
  # Som do PC na ligação (litezapp_somdopc.go): opcional, uma DLL antiga só fica sem o botão.
  fnSomPcIniciar = cast[FnSomPcIniciar](winGetProcAddress(dllHandle, cstring("LzSomPcIniciar")))
  fnSomPcEnviar = cast[FnSomPcEnviar](winGetProcAddress(dllHandle, cstring("LzSomPcEnviar")))
  fnSomPcParar = cast[FnSomPcParar](winGetProcAddress(dllHandle, cstring("LzSomPcParar")))
  # Mídia por arquivo (streaming, com progresso e cancelamento): opcionais, sem elas usa a memória.
  fnUploadFile = cast[FnUploadFile](winGetProcAddress(dllHandle, cstring("UploadFile")))
  fnDownloadToPath = cast[FnDownloadToPath](winGetProcAddress(dllHandle, cstring("DownloadToPath")))
  fnTransferProgress = cast[FnTransferProgress](winGetProcAddress(dllHandle, cstring("TransferProgress")))
  fnCancelTransfer = cast[FnCancelTransfer](winGetProcAddress(dllHandle, cstring("CancelTransfer")))
  fnReagirStatus = cast[FnReagirStatus](winGetProcAddress(dllHandle, cstring("LzReagirStatus")))
  fnEnviarStatus = cast[FnEnviarStatus](winGetProcAddress(dllHandle, cstring("LzEnviarStatus")))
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
template SEM_LIGACAO_NA_DLL: string =
  ## chamadas.nim recognizes this text by the markers "não faz ligações", "doesn't support calls" and "no hace llamadas".
  t("Esta versão do Neonize não faz ligações. Atualize a DLL da pasta bin.",
    "This version of Neonize doesn't support calls. Update the DLL in the bin folder.",
    "Esta versión de Neonize no hace llamadas. Actualiza la DLL de la carpeta bin.")

proc erroDaDll(r: string): string =
  ## As funções de ligação devolvem NULL (ok) ou "ERR: motivo".
  if r.startsWith("ERR:"): r[4 .. ^1].strip() else: ""

proc neonizeLigacoesDisponiveis*(): bool = fnCallStart != nil and fnCallHangup != nil

proc winCoInitEx(reservado: pointer, modelo: uint32): int32
  {.stdcall, dynlib: "ole32", importc: "CoInitializeEx".}

type
  TipoPedidoCall = enum pcStart, pcAnswer, pcHangup, pcMute, pcLink
  PedidoCall = object
    tipo: TipoPedidoCall
    alvo: cstring
    flag: bool
    aprovacao: cint   ## pcLink: 1 exige aprovação, 0 não, -1 não mexe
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
  of pcLink: p.ret = fnCallLinkJoin(cstring(GO_UUID), p.alvo, p.flag, p.aprovacao)

proc pedirCallEmMta(tipo: TipoPedidoCall, alvo: string, flag = false, aprovacao = -1): string =
  ## Executa o pedido de ligação numa thread MTA e espera a resposta (quem chama já esperaria a DLL).
  var ped = PedidoCall(tipo: tipo, alvo: cstring(alvo), flag: flag, aprovacao: cint(aprovacao))
  var thr: Thread[ptr PedidoCall]
  createThread(thr, threadPedidoCall, addr ped)
  joinThread(thr)
  lerCStrEFree(ped.ret)

proc neonizeCallStart*(alvo: string, video: bool): tuple[id, erro: string] =
  ## Bloqueia até a oferta sair (até 20 s, na DLL). Devolve o id da ligação.
  if dllHandle == nil or fnCallStart == nil: return ("", SEM_LIGACAO_NA_DLL)
  let r = pedirCallEmMta(pcStart, alvo, video)
  let erro = erroDaDll(r)
  if erro.len > 0 or r.startsWith("ERR:"): return ("", (if erro.len > 0: erro else: t("falha", "failed", "falló")))
  if r.strip().len == 0: return ("", t("a ligação não começou", "the call didn't start", "la llamada no empezó"))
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
  if dllHandle == nil or not neonizeVideoDisponivel(): return t("Esta versão do Neonize não faz vídeo.", "This version of Neonize doesn't support video.", "Esta versión de Neonize no admite video.")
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

proc neonizePedirQuadroChave*(uuid, callId: cstring) {.gcsafe.} =
  ## Pede ao outro lado um quadro-chave (a DLL limita a repetição). Roda dentro do callback de vídeo: não aloca.
  if fnCallPedirQuadroChave != nil: discard fnCallPedirQuadroChave(uuid, callId)

proc neonizeSelecionarVideoDisponivel*(): bool = fnCallMostrarVideoDe != nil

proc neonizeCallMostrarVideoDe*(callId, participante: string): string =
  ## Escolhe qual participante da chamada em grupo terá o vídeo enviado ao palco ("" = automático no 1º IDR).
  if dllHandle == nil or fnCallMostrarVideoDe == nil: return t("Esta versão da DLL não seleciona vídeo por participante.", "This version of the DLL can't pick video by participant.", "Esta versión de la DLL no selecciona el video por participante.")
  erroDaDll(lerCStrEFree(fnCallMostrarVideoDe(cstring(GO_UUID), cstring(callId), cstring(participante))))

# ---- Chamada em grupo ----
proc neonizeAdicionarParticipanteDisponivel*(): bool = fnCallAddParticipant != nil

proc neonizeCallAddParticipant*(callId, alvo: string): string =
  ## Convida `alvo` (número ou JID) para a ligação já atendida; numa 1:1 ela vira chamada em grupo.
  ## Bloqueia até o convite sair (até 20 s, na DLL): rodar na thread do WhatsApp. Sem dispositivo de som.
  if dllHandle == nil or fnCallAddParticipant == nil: return SEM_LIGACAO_NA_DLL
  erroDaDll(lerCStrEFree(fnCallAddParticipant(cstring(GO_UUID), cstring(callId), cstring(alvo))))

proc neonizeEntrarEmChamadaDisponivel*(): bool = fnCallJoin != nil

proc neonizeCallJoin*(callId: string): string =
  ## Entra de novo numa chamada em grupo em andamento (evento "joinable"), com o mesmo id. Bloqueia até o
  ## pedido sair (até 20 s, na DLL): rodar na thread do WhatsApp. "" = entrando; senão, o erro.
  if dllHandle == nil or fnCallJoin == nil: return SEM_LIGACAO_NA_DLL
  erroDaDll(lerCStrEFree(fnCallJoin(cstring(GO_UUID), cstring(callId))))

# ---- Chamada por link (litezapp_linkchamada.go) ----
proc neonizeLinkChamadaDisponivel*(): bool = fnCallLinkCreate != nil and fnCallLinkJoin != nil

proc neonizeCallLinkCreate*(video: bool): tuple[url, erro: string] =
  ## Cria um link de chamada reutilizável (até 20 s, na DLL): rodar na thread do WhatsApp. Sem dispositivo de som.
  if dllHandle == nil or fnCallLinkCreate == nil: return ("", SEM_LIGACAO_NA_DLL)
  let r = lerCStrEFree(fnCallLinkCreate(cstring(GO_UUID), video))
  let erro = erroDaDll(r)
  if erro.len > 0 or r.startsWith("ERR:"): return ("", (if erro.len > 0: erro else: t("falha", "failed", "falló")))
  if r.strip().len == 0: return ("", t("o servidor não devolveu o link", "the server didn't return the link", "el servidor no devolvió el enlace"))
  (r.strip(), "")

proc textoOuErro(r, falta: string): tuple[texto, erro: string] =
  ## Retorno "texto" ou "ERR: ..." das funções LiteZapp de convite.
  let erro = erroDaDll(r)
  if erro.len > 0 or r.startsWith("ERR:"): return ("", (if erro.len > 0: erro else: r[4 .. ^1].strip()))
  if r.strip().len == 0: return ("", falta)
  (r, "")

proc neonizeConvitesDisponivel*(): bool =
  ## DLL que mostra o convite de grupo e o link de chamada antes de entrar.
  fnGroupLinkPreview != nil and fnGroupLinkJoin != nil and fnCallLinkPreview != nil

proc neonizeCallLinkPreview*(link: string, video: bool): tuple[texto, erro: string] =
  ## Quem criou o link de chamada, vídeo e aprovação, sem entrar (até 20 s): rodar na thread do WhatsApp.
  ## texto = vídeo SEP_CAMPO aprovação SEP_CAMPO host SEP_CAMPO criador SEP_CAMPO telefone do criador.
  if dllHandle == nil or fnCallLinkPreview == nil: return ("", SEM_LIGACAO_NA_DLL)
  textoOuErro(lerCStrEFree(fnCallLinkPreview(cstring(GO_UUID), cstring(link), video)), t("o servidor não devolveu o link", "the server didn't return the link", "el servidor no devolvió el enlace"))

proc neonizeGroupLinkPreview*(codigo: string): tuple[texto, erro: string] =
  ## Dados do grupo pelo convite, sem entrar (até 20 s). Campos em litezapp_convites.go (textoPreviaGrupo).
  if dllHandle == nil or fnGroupLinkPreview == nil: return ("", t("GroupLinkPreview indisponível nesta versão da DLL Neonize.", "GroupLinkPreview unavailable in this version of the Neonize DLL.", "GroupLinkPreview no disponible en esta versión de la DLL de Neonize."))
  textoOuErro(lerCStrEFree(fnGroupLinkPreview(cstring(GO_UUID), cstring(codigo))), t("grupo não encontrado", "group not found", "grupo no encontrado"))

proc neonizeGroupLinkJoin*(codigo: string): tuple[jid, erro: string] =
  ## Entra no grupo pelo convite; num grupo que pede aprovação, manda o pedido aos admins. Devolve o jid.
  if dllHandle == nil or fnGroupLinkJoin == nil: return ("", t("GroupLinkJoin indisponível nesta versão da DLL Neonize.", "GroupLinkJoin unavailable in this version of the Neonize DLL.", "GroupLinkJoin no disponible en esta versión de la DLL de Neonize."))
  let r = textoOuErro(lerCStrEFree(fnGroupLinkJoin(cstring(GO_UUID), cstring(codigo))), t("o servidor não devolveu o grupo", "the server didn't return the group", "el servidor no devolvió el grupo"))
  (r.texto.strip(), r.erro)

proc neonizeCallLinkJoin*(link: string, video: bool, aprovacao: int): tuple[id, erro: string, naEspera: bool] =
  ## Entra na chamada do link (como host, se você o criou). `aprovacao`: 1 exige aprovação, 0 deixa entrar
  ## direto, -1 não mexe. Abre microfone e alto-falante: vai pela thread MTA, como neonizeCallStart.
  ## `naEspera`: você ficou na sala de espera do link de outra pessoa (aguarda o criador aprovar).
  if dllHandle == nil or fnCallLinkJoin == nil: return ("", SEM_LIGACAO_NA_DLL, false)
  let r = pedirCallEmMta(pcLink, link, video, aprovacao)
  let erro = erroDaDll(r)
  if erro.len > 0 or r.startsWith("ERR:"): return ("", (if erro.len > 0: erro else: t("falha", "failed", "falló")), false)
  let f = r.strip().split('\x1f')            # "id" (DLL anterior) ou "id SEP_CAMPO espera"
  if f[0].len == 0: return ("", t("a ligação não começou", "the call didn't start", "la llamada no empezó"), false)
  (f[0], "", f.len > 1 and f[1] == "1")

proc neonizeCallWaitingAdmit*(callId, usuario: string, aprovar: bool): string =
  ## Aprova ou recusa quem está na sala de espera. Rodar na thread do WhatsApp (até 20 s, na DLL).
  if dllHandle == nil or fnCallWaitingAdmit == nil: return SEM_LIGACAO_NA_DLL
  erroDaDll(lerCStrEFree(fnCallWaitingAdmit(cstring(GO_UUID), cstring(callId), cstring(usuario), aprovar)))

proc neonizeMaoLevantadaDisponivel*(): bool = fnCallSetHandRaised != nil

proc neonizeCallModerar*(callId, usuario, acao: string): string =
  ## Administrador da chamada: "mute" pede ao aparelho da pessoa que desligue o microfone; "remove" tira a pessoa
  ## da chamada. A resposta do servidor volta como evento "moderation_ok" / "moderation_failed".
  if dllHandle == nil or fnCallModerate == nil: return SEM_LIGACAO_NA_DLL
  erroDaDll(lerCStrEFree(fnCallModerate(cstring(GO_UUID), cstring(callId), cstring(usuario), cstring(acao))))

proc neonizeCallSetHandRaised*(callId: string, levantada: bool): string =
  if dllHandle == nil or fnCallSetHandRaised == nil: return SEM_LIGACAO_NA_DLL
  erroDaDll(lerCStrEFree(fnCallSetHandRaised(cstring(GO_UUID), cstring(callId), levantada)))

# ---- Som do PC na ligação (a mistura com o microfone fica na DLL; a captura, em somdopc.nim) ----
proc neonizeSomPcDisponivel*(): bool = fnSomPcIniciar != nil and fnSomPcEnviar != nil and fnSomPcParar != nil

proc neonizeSomPcIniciar*(callId: string): int32 =
  ## Liga a mistura na ligação. Devolve a alça (> 0) para o envio, ou 0 se a ligação não tem áudio aberto.
  ## Não abre dispositivo: pode rodar na thread da interface.
  if dllHandle == nil or not neonizeSomPcDisponivel(): return 0
  int32(fnSomPcIniciar(cstring(GO_UUID), cstring(callId)))

proc neonizeSomPcEnvio*(): FnSomPcEnviar = fnSomPcEnviar
  ## Chamado direto pela thread de áudio da captura (C), sem passar pelo Nim.

proc neonizeSomPcParar*(alca: int32) =
  if alca > 0 and fnSomPcParar != nil: fnSomPcParar(cint(alca))

proc workerNeonize(dbCstr: cstring) {.thread.} =
  {.gcsafe.}:
    let devProps = codificarDeviceProps("LiteZapp", 7'i32)   # 7 = DESKTOP: o celular mostra o nome (0 = "Outro dispositivo")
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
  if dllHandle == nil or fnLogout == nil: return t("Neonize não carregada.", "Neonize isn't loaded.", "Neonize no está cargada.")
  lerCStrEFree(fnLogout(cstring(GO_UUID)))

proc neonizeParearTelefone*(fone: string, showPush: bool = true): PbPairPhoneRet =
  if dllHandle == nil or fnPairPhone == nil:
    return PbPairPhoneRet(erro: t("Neonize não carregada.", "Neonize isn't loaded.", "Neonize no está cargada."))
  let limpa = fone.multiReplace(("+", ""), (" ", ""), ("-", ""), ("(", ""), (")", ""))
  let params = codificarPairPhoneParams(limpa, showPush, 9'i32, "liteZapp (Windows)")
  let pParams = if params.len > 0: unsafeAddr params[0] else: nil
  let raw = lerBytesRet(fnPairPhone(cstring(GO_UUID), pParams, cint(params.len)))
  if raw.len == 0:
    return PbPairPhoneRet(erro: t("Resposta vazia ao solicitar código de pareamento.", "Empty response when requesting the pairing code.", "Respuesta vacía al solicitar el código de vinculación."))
  decodificarPairPhoneRet(raw)

proc neonizeGetMe*(): (bool, PbDevice) =
  var dev: PbDevice
  if dllHandle == nil or fnGetMe == nil: return (false, dev)
  let raw = lerBytesRet(fnGetMe(cstring(GO_UUID)))
  if raw.len == 0: return (false, dev)
  (true, decodificarDevice(raw))

proc neonizeGetAllContacts*(): PbContactsRet =
  if dllHandle == nil or fnGetAllContacts == nil:
    return PbContactsRet(erro: t("Neonize não carregada.", "Neonize isn't loaded.", "Neonize no está cargada."))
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
    return PbSendMessageRet(erro: t("Neonize não carregada.", "Neonize isn't loaded.", "Neonize no está cargada."))
  let jidObj = parsearJidString(destinoJid)
  let jidBytes = codificarJid(jidObj)
  let pJid = if jidBytes.len > 0: unsafeAddr jidBytes[0] else: nil
  let pMsg = if msgBytes.len > 0: unsafeAddr msgBytes[0] else: nil
  let raw = lerBytesRet(fnSendMessage(cstring(GO_UUID), pJid, cint(jidBytes.len), pMsg, cint(msgBytes.len)))
  if raw.len == 0:
    return PbSendMessageRet(erro: t("Resposta vazia ao enviar mensagem.", "Empty response when sending the message.", "Respuesta vacía al enviar el mensaje."))
  decodificarSendMessageRet(raw)

proc neonizeSendMessage*(destinoJid, texto: string, quotedId: string = "",
                         quotedTexto: string = "", quotedParticipant: string = "",
                         mentionedJids: seq[string] = @[], quotedMsgRaw: string = "",
                         quotedRemoteJid: string = ""): PbSendMessageRet =
  let msgBytes = codificarMensagemTexto(texto, quotedId, quotedTexto, quotedParticipant, quotedRemoteJid, mentionedJids, quotedMsgRaw)
  neonizeSendRawMessage(destinoJid, msgBytes)

proc neonizeMontarRevoke*(chatJid, senderJid, msgId: string): tuple[msgBytes, erro: string] =
  ## Só monta a mensagem de "apagar para todos" (BuildRevoke); quem chama decide para onde enviar.
  if dllHandle == nil or fnBuildRevoke == nil or fnSendMessage == nil:
    return ("", t("BuildRevoke indisponível na DLL.", "BuildRevoke unavailable in the DLL.", "BuildRevoke no disponible en la DLL."))
  if chatJid.len == 0 or msgId.len == 0:
    return ("", t("Parâmetros insuficientes para revogar mensagem.", "Not enough parameters to delete the message.", "Parámetros insuficientes para eliminar el mensaje."))
  let cBytes = codificarJid(parsearJidString(chatJid))
  let sBytes = if senderJid.len > 0: codificarJid(parsearJidString(senderJid))
               else: codificarJid(PbJid(isEmpty: true))
  let pC = if cBytes.len > 0: unsafeAddr cBytes[0] else: nil
  let pS = if sBytes.len > 0: unsafeAddr sBytes[0] else: nil
  let rawBuilt = lerBytesRet(fnBuildRevoke(cstring(GO_UUID), pC, cint(cBytes.len), pS, cint(sBytes.len), cstring(msgId)))
  if rawBuilt.len == 0:
    return ("", t("Resposta vazia em BuildRevoke.", "Empty response from BuildRevoke.", "Respuesta vacía de BuildRevoke."))
  let built = decodificarBuildMessageRet(rawBuilt)
  if built.erro.len > 0:
    return ("", built.erro)
  if built.msgBytes.len == 0:
    return ("", t("Mensagem de revogação vazia.", "The delete message is empty.", "El mensaje de eliminación está vacío."))
  (built.msgBytes, "")

proc neonizeRevokeMessage*(chatJid, senderJid, msgId: string): PbSendMessageRet =
  ## Apaga para todos (BuildRevoke + SendMessage).
  let m = neonizeMontarRevoke(chatJid, senderJid, msgId)
  if m.erro.len > 0: return PbSendMessageRet(erro: m.erro)
  neonizeSendRawMessage(chatJid, m.msgBytes)

proc neonizeEditMessage*(chatJid, msgId, novoTexto: string): PbSendMessageRet =
  ## Edição de mensagem própria (BuildEdit + SendMessage). O WhatsApp só aceita até 15 min após o envio.
  if dllHandle == nil or fnBuildEdit == nil or fnSendMessage == nil:
    return PbSendMessageRet(erro: t("BuildEdit indisponível na DLL.", "BuildEdit unavailable in the DLL.", "BuildEdit no disponible en la DLL."))
  if chatJid.len == 0 or msgId.len == 0 or novoTexto.len == 0:
    return PbSendMessageRet(erro: t("Parâmetros insuficientes para editar mensagem.", "Not enough parameters to edit the message.", "Parámetros insuficientes para editar el mensaje."))
  let cBytes = codificarJid(parsearJidString(chatJid))
  let novo = codificarMensagemTexto(novoTexto)
  let pC = if cBytes.len > 0: unsafeAddr cBytes[0] else: nil
  let pN = if novo.len > 0: unsafeAddr novo[0] else: nil
  let rawBuilt = lerBytesRet(fnBuildEdit(cstring(GO_UUID), pC, cint(cBytes.len), cstring(msgId), pN, cint(novo.len)))
  if rawBuilt.len == 0:
    return PbSendMessageRet(erro: t("Resposta vazia em BuildEdit.", "Empty response from BuildEdit.", "Respuesta vacía de BuildEdit."))
  let built = decodificarBuildMessageRet(rawBuilt)
  if built.erro.len > 0:
    return PbSendMessageRet(erro: built.erro)
  if built.msgBytes.len == 0:
    return PbSendMessageRet(erro: t("Mensagem de edição vazia.", "The edit message is empty.", "El mensaje de edición está vacío."))
  neonizeSendRawMessage(chatJid, built.msgBytes)

proc neonizeSendPresence*(disponivel: bool): string =
  ## "available" é exigido pelo WhatsApp para receber a presença dos contatos assinados.
  if dllHandle == nil or fnSendPresence == nil: return t("SendPresence indisponível na DLL.", "SendPresence unavailable in the DLL.", "SendPresence no disponible en la DLL.")
  lerCStrEFree(fnSendPresence(cstring(GO_UUID), cstring(if disponivel: "available" else: "unavailable")))

proc neonizeChatPresence*(jid: string, estado, midia: int): string =
  ## Mostra para a conversa que eu estou digitando ou gravando. estado: 0 digitando, 1 parou; midia: 0 texto, 1 áudio.
  if dllHandle == nil or fnChatPresence == nil: return t("SendChatPresence indisponível na DLL.", "SendChatPresence unavailable in the DLL.", "SendChatPresence no disponible en la DLL.")
  let b = codificarJid(parsearJidString(jid))
  if b.len == 0: return t("JID inválido.", "Invalid JID.", "JID no válido.")
  lerCStrEFree(fnChatPresence(cstring(GO_UUID), unsafeAddr b[0], cint(b.len), cint(estado), cint(midia)))

proc neonizeSubscribePresence*(jid: string): string =
  ## Pede ao servidor o evento 20 (Presence) deste contato. A assinatura expira: refazer periodicamente.
  if dllHandle == nil or fnSubscribePresence == nil: return t("SubscribePresence indisponível na DLL.", "SubscribePresence unavailable in the DLL.", "SubscribePresence no disponible en la DLL.")
  let b = codificarJid(parsearJidString(jid))
  if b.len == 0: return t("JID inválido.", "Invalid JID.", "JID no válido.")
  lerCStrEFree(fnSubscribePresence(cstring(GO_UUID), unsafeAddr b[0], cint(b.len)))

const NEONIZE_MIDIA_AUDIO* = 2   ## índice de whatsmeow.MediaAudio em utils.MediaType (goneonize)

proc neonizeUpload*(dados: string, tipoMidia: int): PbUploadRet =
  ## Criptografa e envia a mídia ao servidor do WhatsApp; devolve URL, chave e hashes para a mensagem.
  if dllHandle == nil or fnUpload == nil:
    return PbUploadRet(erro: t("Upload indisponível na DLL.", "Upload unavailable in the DLL.", "Subida no disponible en la DLL."))
  if dados.len == 0:
    return PbUploadRet(erro: t("Arquivo vazio.", "Empty file.", "Archivo vacío."))
  let raw = lerBytesRet(fnUpload(cstring(GO_UUID), unsafeAddr dados[0], cint(dados.len), cint(tipoMidia)))
  if raw.len == 0:
    return PbUploadRet(erro: t("Resposta vazia do Upload.", "Empty upload response.", "Respuesta vacía de la subida."))
  result = decodificarUploadRet(raw)
  if result.erro.len == 0 and (result.url.len == 0 or result.mediaKey.len == 0):
    result.erro = t("Upload sem URL ou chave da mídia.", "The upload returned no URL or media key.", "La subida no devolvió la URL ni la clave del archivo.")

const
  NEONIZE_MIDIA_IMAGEM* = 0
  NEONIZE_MIDIA_VIDEO* = 1
  NEONIZE_MIDIA_DOCUMENTO* = 3

proc neonizeTransfPorArquivo*(): bool =
  fnUploadFile != nil and fnDownloadToPath != nil and fnTransferProgress != nil and fnCancelTransfer != nil

proc neonizeUploadArquivo*(caminho: string, tipoMidia: int, tag: string): PbUploadRet =
  ## Cifra e envia lendo o arquivo do disco aos pedaços (nada do arquivo fica inteiro na memória).
  if dllHandle == nil or fnUploadFile == nil:
    return PbUploadRet(erro: t("Upload por arquivo indisponível na DLL.", "File upload unavailable in the DLL.", "Subida de archivos no disponible en la DLL."))
  let raw = lerBytesRet(fnUploadFile(cstring(GO_UUID), cstring(caminho), cint(tipoMidia), cstring(tag)))
  if raw.len == 0:
    return PbUploadRet(erro: t("Resposta vazia do Upload.", "Empty upload response.", "Respuesta vacía de la subida."))
  result = decodificarUploadRet(raw)
  if result.erro.len == 0 and (result.url.len == 0 or result.mediaKey.len == 0):
    result.erro = t("Upload sem URL ou chave da mídia.", "The upload returned no URL or media key.", "La subida no devolvió la URL ni la clave del archivo.")

proc neonizeBaixarParaArquivo*(msgBytes, caminho, tag: string): string =
  ## Baixa e decifra direto no disco. Devolve "" se deu certo, senão o erro (o arquivo parcial é apagado).
  if dllHandle == nil or fnDownloadToPath == nil: return t("Download por arquivo indisponível na DLL.", "File download unavailable in the DLL.", "Descarga de archivos no disponible en la DLL.")
  if msgBytes.len == 0: return t("Conteúdo da mensagem ausente para download.", "The message content is missing for the download.", "Falta el contenido del mensaje para la descarga.")
  lerCStrEFree(fnDownloadToPath(cstring(GO_UUID), unsafeAddr msgBytes[0], cint(msgBytes.len),
                                cstring(caminho), cstring(tag)))

proc neonizeBytesTransferidos*(tag: string): int64 =
  ## Bytes que já passaram pela rede na transferência `tag` (-1 = não está em andamento).
  if fnTransferProgress == nil: return -1
  int64(fnTransferProgress(cstring(tag)))

proc neonizeCancelarTransferencia*(tag: string) =
  if fnCancelTransfer != nil and tag.len > 0: fnCancelTransfer(cstring(tag))

proc neonizeReagirStatus*(autor, statusId, emoji: string): string =
  ## Curtida de Status como no app oficial: reação ao próprio Status, por status@broadcast, só para o autor
  ## (nada na conversa particular). emoji vazio tira a curtida. Devolve "" se deu certo, senão o erro.
  if dllHandle == nil or fnReagirStatus == nil:
    return t("Curtida de Status indisponível nesta DLL do Neonize.", "Liking a status isn't available in this Neonize DLL.", "Dar me gusta a un estado no está disponible en esta DLL de Neonize.")
  if autor.len == 0 or statusId.len == 0: return t("Status inválido para curtir.", "Invalid status to like.", "Estado no válido para dar me gusta.")
  lerCStrEFree(fnReagirStatus(cstring(GO_UUID), cstring(autor), cstring(statusId), cstring(emoji)))

proc neonizeEnviarStatus*(msgBytes: string, destinatarios: seq[string]): PbSendMessageRet =
  ## Publica (ou apaga, com a mensagem de revogação) um Status por status@broadcast, cifrado só para
  ## `destinatarios` (e os meus aparelhos). Lista vazia = a privacidade do Status guardada no servidor.
  ## A DLL atual não exporta LzEnviarStatus: o envio cai em SendMessage para status@broadcast,
  ## a rota documentada. A privacidade usada é a que já está salva na conta.
  if dllHandle == nil or fnSendMessage == nil:
    return PbSendMessageRet(erro: t("Publicar Status indisponível nesta DLL do Neonize. Atualize a pasta bin.", "Posting a status isn't available in this Neonize DLL. Update the bin folder.", "Publicar un estado no está disponible en esta DLL de Neonize. Actualiza la carpeta bin."))
  if msgBytes.len == 0: return PbSendMessageRet(erro: t("Status vazio.", "Empty status.", "Estado vacío."))
  if fnEnviarStatus == nil:
    return neonizeSendRawMessage("status@broadcast", msgBytes)
  let bruto = lerCStrEFree(fnEnviarStatus(cstring(GO_UUID), unsafeAddr msgBytes[0], cint(msgBytes.len),
                                          cstring(destinatarios.join(","))))
  try:
    let j = parseJson(bruto)
    result = PbSendMessageRet(erro: j{"erro"}.getStr(), id: j{"id"}.getStr(), timestamp: j{"t"}.getBiggestInt(0))
  except CatchableError:
    result = PbSendMessageRet(erro: t("Resposta inválida ao publicar o Status.", "Invalid response when posting the status.", "Respuesta no válida al publicar el estado."))
  if result.erro.len == 0 and result.id.len == 0: result.erro = t("O WhatsApp não confirmou o Status.", "WhatsApp didn't confirm the status.", "WhatsApp no confirmó el estado.")

proc neonizeReactMessage*(chatJid, senderJid, msgId, emoji: string): PbSendMessageRet =
  ## senderJid vazio = mensagem minha (como no BuildRevoke). emoji vazio remove a reação.
  if dllHandle == nil or fnBuildReaction == nil or fnSendMessage == nil:
    return PbSendMessageRet(erro: t("BuildReaction indisponível na DLL.", "BuildReaction unavailable in the DLL.", "BuildReaction no disponible en la DLL."))
  if chatJid.len == 0 or msgId.len == 0:
    return PbSendMessageRet(erro: t("Parâmetros insuficientes para reagir.", "Not enough parameters to react.", "Parámetros insuficientes para reaccionar."))
  let cBytes = codificarJid(parsearJidString(chatJid))
  let sBytes = if senderJid.len > 0: codificarJid(parsearJidString(senderJid))
               else: codificarJid(PbJid(isEmpty: true))
  let pC = if cBytes.len > 0: unsafeAddr cBytes[0] else: nil
  let pS = if sBytes.len > 0: unsafeAddr sBytes[0] else: nil
  let rawBuilt = lerBytesRet(fnBuildReaction(cstring(GO_UUID), pC, cint(cBytes.len), pS, cint(sBytes.len),
                                             cstring(msgId), cstring(emoji)))
  if rawBuilt.len == 0:
    return PbSendMessageRet(erro: t("Resposta vazia em BuildReaction.", "Empty response from BuildReaction.", "Respuesta vacía de BuildReaction."))
  let built = decodificarBuildMessageRet(rawBuilt)
  if built.erro.len > 0:
    return PbSendMessageRet(erro: built.erro)
  if built.msgBytes.len == 0:
    return PbSendMessageRet(erro: t("Mensagem de reação vazia.", "The reaction message is empty.", "El mensaje de reacción está vacío."))
  neonizeSendRawMessage(chatJid, built.msgBytes)

proc neonizeRecarregarAppStateDisponivel*(): bool = dllHandle != nil and fnRecarregarAppState != nil

proc neonizeRecarregarAppState*(colecao: string): string =
  ## Busca de novo, do zero, a coleção do app state (ex.: "regular_low") e emite um AppState (55) por item.
  if not neonizeRecarregarAppStateDisponivel(): return "RecarregarAppStateComEventos indisponível na DLL."
  lerCStrEFree(fnRecarregarAppState(cstring(GO_UUID), cstring(colecao)))

proc neonizeSendAppState*(patchBytes: string): string =
  if dllHandle == nil or fnSendAppState == nil:
    return t("SendAppState indisponível na DLL.", "SendAppState unavailable in the DLL.", "SendAppState no disponible en la DLL.")
  if patchBytes.len == 0:
    return t("Patch AppState vazio.", "Empty AppState patch.", "Parche de AppState vacío.")
  lerCStrEFree(fnSendAppState(cstring(GO_UUID), unsafeAddr patchBytes[0], cint(patchBytes.len)))

proc neonizePedirRecuperacaoAppState*(colecao: string, agoraSeg: int64): string =
  ## Pede ao celular a cópia completa da coleção (ex.: "critical_unblock_low", a agenda) quando ela falha na
  ## verificação ("mismatching LTHash"). Vai por SendPeerMessage, que garante a sessão com o celular
  ## (enviarPeerLz). "" = enviado; senão o erro. A agenda chega depois (AppStateSyncComplete / ContactSync).
  if dllHandle == nil or fnSendPeerMessage == nil: return t("SendPeerMessage indisponível na DLL.", "SendPeerMessage unavailable in the DLL.", "SendPeerMessage no disponible en la DLL.")
  let msg = codificarPedidoRecuperacaoAppState(colecao, agoraSeg)
  let raw = lerBytesRet(fnSendPeerMessage(cstring(GO_UUID), unsafeAddr msg[0], cint(msg.len)))
  if raw.len == 0: return t("Resposta vazia ao pedir a recuperação.", "Empty response when requesting the recovery.", "Respuesta vacía al pedir la recuperación.")
  decodificarSendMessageRet(raw).erro

proc neonizePutPinned*(jid: string, fixada: bool): string =
  ## Grava fixada/desafixada no banco local do whatsmeow (whatsmeow_chat_settings), que é lido ao abrir.
  ## O celular é avisado à parte, pelo patch de AppState (neonizeSendAppState).
  if dllHandle == nil or fnPutPinned == nil: return t("PutPinned indisponível na DLL.", "PutPinned unavailable in the DLL.", "PutPinned no disponible en la DLL.")
  let b = codificarJid(parsearJidString(jid))
  if b.len == 0: return t("JID inválido.", "Invalid JID.", "JID no válido.")
  lerCStrEFree(fnPutPinned(cstring(GO_UUID), unsafeAddr b[0], cint(b.len), fixada))

proc neonizeRemoverContato*(jids: openArray[string]): string =
  ## Exclui o contato da agenda do WhatsApp (servidor e celular). jids: formas da mesma pessoa. "" = excluído.
  if dllHandle == nil or fnRemoverContato == nil: return t("RemoverContato indisponível na DLL.", "RemoverContato unavailable in the DLL.", "RemoverContato no disponible en la DLL.")
  var lista: seq[string]
  for j in jids:
    let w = jidParaWhatsAppString(j)
    if w.len > 0 and w notin lista: lista.add w
  lerCStrEFree(fnRemoverContato(cstring(GO_UUID), cstring(lista.join(","))))

proc neonizePutContactName*(jid, nomeCompleto, primeiroNome: string): string =
  ## Grava o nome na base local do whatsmeow (de onde GetAllContacts lê). Nomes vazios = deixa de ser salvo.
  if dllHandle == nil or fnPutContactName == nil: return t("PutContactName indisponível na DLL.", "PutContactName unavailable in the DLL.", "PutContactName no disponible en la DLL.")
  let b = codificarJid(parsearJidString(jid))
  if b.len == 0: return t("JID inválido.", "Invalid JID.", "JID no válido.")
  lerCStrEFree(fnPutContactName(cstring(GO_UUID), unsafeAddr b[0], cint(b.len),
                                cstring(nomeCompleto), cstring(primeiroNome)))

proc neonizeUpdateBlocklist*(jid: string, bloquear: bool): tuple[jids: seq[string], erro: string] =
  if dllHandle == nil or fnUpdateBlocklist == nil: return (@[], t("UpdateBlocklist indisponível na DLL.", "UpdateBlocklist unavailable in the DLL.", "UpdateBlocklist no disponible en la DLL."))
  let b = codificarJid(parsearJidString(jid))
  if b.len == 0: return (@[], t("JID inválido.", "Invalid JID.", "JID no válido."))
  let raw = lerBytesRet(fnUpdateBlocklist(cstring(GO_UUID), unsafeAddr b[0], cint(b.len),
                                          cstring(if bloquear: "block" else: "unblock"), cstring("")))
  if raw.len == 0: return (@[], "")
  decodificarBlocklistRet(raw)

proc neonizeGetBlocklist*(): tuple[jids: seq[string], erro: string] =
  if dllHandle == nil or fnGetBlocklist == nil: return (@[], t("GetBlocklist indisponível na DLL.", "GetBlocklist unavailable in the DLL.", "GetBlocklist no disponible en la DLL."))
  let raw = lerBytesRet(fnGetBlocklist(cstring(GO_UUID), cstring("")))
  if raw.len == 0: return (@[], t("Resposta vazia em GetBlocklist.", "Empty response from GetBlocklist.", "Respuesta vacía de GetBlocklist."))
  decodificarBlocklistRet(raw)

proc neonizeGetPrivacySettings*(forcarServidor: bool = false): PbPrivacySettings =
  if dllHandle == nil:
    return PbPrivacySettings(erro: t("Neonize não carregada.", "Neonize isn't loaded.", "Neonize no está cargada."))
  if fnTryFetchPrivacySettings != nil:
    let raw = lerBytesRet(fnTryFetchPrivacySettings(cstring(GO_UUID), forcarServidor))
    if raw.len > 0:
      return decodificarTryFetchPrivacySettingsRet(raw)
  if fnGetPrivacySettings != nil:
    let raw = lerBytesRet(fnGetPrivacySettings(cstring(GO_UUID)))
    if raw.len > 0:
      return decodificarPrivacySettings(raw)
  PbPrivacySettings(erro: t("GetPrivacySettings indisponível.", "GetPrivacySettings unavailable.", "GetPrivacySettings no disponible."))

proc neonizeDownloadAny*(msgBytes: string): PbDownloadRet =
  if dllHandle == nil or fnDownloadAny == nil:
    return PbDownloadRet(erro: t("DownloadAny indisponível na DLL.", "DownloadAny unavailable in the DLL.", "DownloadAny no disponible en la DLL."))
  if msgBytes.len == 0:
    return PbDownloadRet(erro: t("Conteúdo da mensagem ausente para download.", "The message content is missing for the download.", "Falta el contenido del mensaje para la descarga."))
  let raw = lerBytesRet(fnDownloadAny(cstring(GO_UUID), unsafeAddr msgBytes[0], cint(msgBytes.len)))
  if raw.len == 0:
    return PbDownloadRet(erro: t("Resposta vazia ao baixar mídia.", "Empty response when downloading the media.", "Respuesta vacía al descargar el archivo."))
  decodificarDownloadRet(raw)

proc neonizeGetJoinedGroups*(): PbJoinedGroupsRet =
  if dllHandle == nil or fnGetJoinedGroups == nil:
    return PbJoinedGroupsRet(erro: t("Neonize não carregada.", "Neonize isn't loaded.", "Neonize no está cargada."))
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
    return PbSendMessageRet(erro: t("RequestHistorySync indisponível na DLL.", "RequestHistorySync unavailable in the DLL.", "RequestHistorySync no disponible en la DLL."))
  if chatJid.len == 0 or oldestMsgId.len == 0 or timestamp <= 0:
    return PbSendMessageRet(erro: t("Parâmetros insuficientes para histórico.", "Not enough parameters for the history.", "Parámetros insuficientes para el historial."))
  let cBytes = codificarJid(parsearJidString(chatJid))
  let pC = if cBytes.len > 0: unsafeAddr cBytes[0] else: nil
  let raw = lerBytesRet(fnRequestHistorySync(
    cstring(GO_UUID), pC, cint(cBytes.len),
    cstring(oldestMsgId), cint(if fromMe: 1 else: 0), timestamp, cint(max(1, count))
  ))
  if raw.len == 0:
    return PbSendMessageRet(erro: t("Resposta vazia em RequestHistorySync.", "Empty response from RequestHistorySync.", "Respuesta vacía de RequestHistorySync."))
  decodificarSendMessageRet(raw)

# ---------------------------------------------------------------------------------------------
# Grupos, recado, foto do perfil e mensagens temporárias. Rodam no thread do WPP (bloqueiam só ele).
# Retorno "" = deu certo; senão o texto do erro (para o log; a tela fala uma frase própria).
# ---------------------------------------------------------------------------------------------
template SEM_FUNCAO: string = t(" indisponível nesta versão da DLL Neonize.", " unavailable in this version of the Neonize DLL.", " no disponible en esta versión de la DLL de Neonize.")

proc jidBytes(jid: string): string =
  ## JID para a DLL: "c.us" vira "s.whatsapp.net"; vazio fica vazio (quem chama confere).
  if jid.strip().len == 0: "" else: codificarJid(parsearJidString(jid))

proc neonizeGetGroupInfo*(grupo: string): tuple[info: PbGroupInfo, erro: string] =
  ## Só um grupo (mais leve que GetJoinedGroups): nome, descrição, permissões, temporárias e participantes.
  if dllHandle == nil or fnGetGroupInfo == nil: return (PbGroupInfo(), "GetGroupInfo" & SEM_FUNCAO)
  let b = jidBytes(grupo)
  if b.len == 0: return (PbGroupInfo(), t("JID inválido.", "Invalid JID.", "JID no válido."))
  let raw = lerBytesRet(fnGetGroupInfo(cstring(GO_UUID), unsafeAddr b[0], cint(b.len)))
  if raw.len == 0: return (PbGroupInfo(), t("Resposta vazia em GetGroupInfo.", "Empty response from GetGroupInfo.", "Respuesta vacía de GetGroupInfo."))
  decodificarGetGroupInfoRet(raw)

proc neonizeCriarGrupo*(nome: string, jids: seq[string], comunidade = false): tuple[info: PbGroupInfo, erro: string] =
  ## Cria um grupo (com os participantes) ou uma comunidade (sem participantes; o WhatsApp cria junto o grupo
  ## de avisos). Devolve o grupo como o servidor o registrou.
  if dllHandle == nil or fnCreateGroup == nil: return (PbGroupInfo(), "CreateGroup" & SEM_FUNCAO)
  var lista: seq[PbJid]
  for j in jids:
    if j.strip().len > 0: lista.add parsearJidString(j)
  let b = codificarReqCreateGroup(nome, lista, comunidade)
  let raw = lerBytesRet(fnCreateGroup(cstring(GO_UUID), unsafeAddr b[0], cint(b.len)))
  if raw.len == 0: return (PbGroupInfo(), t("Resposta vazia em CreateGroup.", "Empty response from CreateGroup.", "Respuesta vacía de CreateGroup."))
  decodificarGetGroupInfoRet(raw)

proc neonizeVincularGrupo*(comunidade, grupo: string): string =
  ## Põe um grupo existente (do qual sou admin) dentro da comunidade.
  if dllHandle == nil or fnLinkGroup == nil: return "LinkGroup" & SEM_FUNCAO
  let p = jidBytes(comunidade)
  let f = jidBytes(grupo)
  if p.len == 0 or f.len == 0: return t("JID inválido.", "Invalid JID.", "JID no válido.")
  lerCStrEFree(fnLinkGroup(cstring(GO_UUID), unsafeAddr p[0], cint(p.len), unsafeAddr f[0], cint(f.len)))

type GrupoDaComunidade* = tuple[jid, nome: string, avisos: bool]

proc neonizeGruposDaComunidade*(comunidade: string): tuple[grupos: seq[GrupoDaComunidade], erro: string] =
  ## Todos os grupos da comunidade (os que participo e os que posso pedir para entrar), com o de avisos marcado.
  if dllHandle == nil or fnGruposDaComunidade == nil: return (@[], "LzGruposDaComunidade" & SEM_FUNCAO)
  let bruto = lerCStrEFree(fnGruposDaComunidade(cstring(GO_UUID), cstring(comunidade)))
  if bruto.startsWith("ERRO\x1f"): return (@[], bruto[5 .. ^1])
  for reg in bruto.split('\x1e'):
    let f = reg.split('\x1f')
    if f.len >= 3 and f[0].len > 0: result.grupos.add (jid: f[0], nome: f[1], avisos: f[2] == "1")

proc neonizeEntrarGrupoComunidade*(comunidade, grupo: string): tuple[resultado, detalhe: string] =
  ## Como tocar num grupo da comunidade no app oficial: resultado "entrou", "pedido" (aguarda um admin) ou
  ## "erro"; detalhe = resposta do servidor (para o log).
  if dllHandle == nil or fnEntrarGrupoComunidade == nil: return ("erro", "LzEntrarGrupoComunidade" & SEM_FUNCAO)
  let bruto = lerCStrEFree(fnEntrarGrupoComunidade(cstring(GO_UUID), cstring(comunidade), cstring(grupo)))
  let i = bruto.find('\x1f')
  let cab = if i < 0: bruto else: bruto[0 ..< i]
  let det = if i < 0: "" else: bruto[i + 1 .. ^1]
  result = ((if cab in ["entrou", "pedido"]: cab else: "erro"), det)

proc neonizeSairComunidade*(comunidade: string): string =
  ## Sai da comunidade e de todos os grupos dela. Devolve "" se deu certo, senão o erro.
  if dllHandle == nil or fnSairComunidade == nil: return "LzSairComunidade" & SEM_FUNCAO
  lerCStrEFree(fnSairComunidade(cstring(GO_UUID), cstring(comunidade)))

# ---- Mensagem agendada pelo servidor do WhatsApp (litezapp_agendar.go). Rodam no thread do WPP. ----

proc neonizeAgendaNoServidor*(): bool = dllHandle != nil and fnAgendarMensagem != nil

proc neonizeAgendarMensagem*(chat, texto: string, quando: int64): tuple[msgId, rkid, erro: string] =
  ## O servidor do WhatsApp guarda a mensagem trancada e libera na hora (de 10 min a 14 dias à frente).
  if not neonizeAgendaNoServidor(): return ("", "", "LzAgendarMensagem" & SEM_FUNCAO)
  let r = lerCStrEFree(fnAgendarMensagem(cstring(GO_UUID), cstring(chat), cstring(texto), clonglong(quando)))
  let f = r.split('\x1f')
  if f.len == 3 and f[0] == "OK": return (f[1], f[2], "")
  ("", "", (if r.startsWith("ERR:"): r[4 .. ^1].strip() else: r))

proc neonizeAbrirAgendada*(eventoB64, chave: string, quando: int64): tuple[eventoB64, erro: string] =
  ## Mensagem agendada recebida + a chave dela -> o mesmo evento com a mensagem aberta, na hora marcada. Sem rede.
  if dllHandle == nil or fnAbrirAgendada == nil: return ("", "LzAbrirAgendada" & SEM_FUNCAO)
  let r = lerCStrEFree(fnAbrirAgendada(cstring(eventoB64), cstring(chave), clonglong(quando)))
  if r.startsWith("OK\x1f"): return (r[3 .. ^1], "")
  ("", (if r.startsWith("ERR:"): r[4 .. ^1].strip() else: r))

proc neonizeDesagendarMensagem*(chat, msgId, rkid: string): string =
  ## Cancela no servidor. Devolve "" se deu certo, senão o erro.
  if dllHandle == nil or fnDesagendarMensagem == nil: return "LzDesagendarMensagem" & SEM_FUNCAO
  let r = lerCStrEFree(fnDesagendarMensagem(cstring(GO_UUID), cstring(chat), cstring(msgId), cstring(rkid)))
  if r.startsWith("ERR:"): r[4 .. ^1].strip() else: r

# ---- Canais (newsletters). Rodam no thread do WPP. ----

proc neonizeCanaisSeguidos*(): tuple[canais: seq[PbCanal], erro: string] =
  ## Os canais que a conta segue (e os que ela administra).
  if dllHandle == nil or fnCanaisSeguidos == nil: return (@[], "GetSubscribedNewsletters" & SEM_FUNCAO)
  let raw = lerBytesRet(fnCanaisSeguidos(cstring(GO_UUID)))
  if raw.len == 0: return (@[], "")
  decodificarCanaisRet(raw)

proc neonizeAtualizacoesDoCanal*(canal: string, quantas: int, antesDe = 0): tuple[itens: seq[PbAtualizacaoCanal], erro: string] =
  ## As atualizações mais recentes do canal (antesDe = id do servidor da mais antiga já lida, para as anteriores).
  if dllHandle == nil or fnCanalAtualizacoes == nil: return (@[], "GetNewsletterMessages" & SEM_FUNCAO)
  let b = jidBytes(canal)
  if b.len == 0: return (@[], t("JID inválido.", "Invalid JID.", "JID no válido."))
  let raw = lerBytesRet(fnCanalAtualizacoes(cstring(GO_UUID), unsafeAddr b[0], cint(b.len), cint(quantas), cint(antesDe)))
  if raw.len == 0: return (@[], "")
  decodificarAtualizacoesCanalRet(raw)

proc neonizeSeguirCanal*(canal: string, seguir: bool): string =
  ## Seguir (true) ou deixar de seguir (false). "" = deu certo.
  let f = if seguir: fnSeguirCanal else: fnDeixarCanal
  if dllHandle == nil or f == nil: return (if seguir: "FollowNewsletter" else: "UnfollowNewsletter") & SEM_FUNCAO
  let b = jidBytes(canal)
  if b.len == 0: return t("JID inválido.", "Invalid JID.", "JID no válido.")
  lerCStrEFree(f(cstring(GO_UUID), unsafeAddr b[0], cint(b.len)))

proc neonizeSilenciarCanal*(canal: string, silenciar: bool): string =
  if dllHandle == nil or fnSilenciarCanal == nil: return "NewsletterToggleMute" & SEM_FUNCAO
  let b = jidBytes(canal)
  if b.len == 0: return t("JID inválido.", "Invalid JID.", "JID no válido.")
  lerCStrEFree(fnSilenciarCanal(cstring(GO_UUID), unsafeAddr b[0], cint(b.len), silenciar))

proc neonizeReagirCanal*(canal: string, serverId: int64, emoji: string): string =
  ## Reação a uma atualização do canal. Emoji vazio tira a reação.
  if dllHandle == nil or fnReagirCanal == nil: return "NewsletterSendReaction" & SEM_FUNCAO
  let b = jidBytes(canal)
  if b.len == 0: return t("JID inválido.", "Invalid JID.", "JID no válido.")
  lerCStrEFree(fnReagirCanal(cstring(GO_UUID), unsafeAddr b[0], cint(b.len), cint(serverId), cstring(emoji), cstring("")))

proc neonizeCanalPeloConvite*(codigo: string): tuple[canal: PbCanal, erro: string] =
  ## Dados do canal pelo código do link (whatsapp.com/channel/CODIGO).
  if dllHandle == nil or fnCanalPeloConvite == nil: return (PbCanal(), "GetNewsletterInfoWithInvite" & SEM_FUNCAO)
  let raw = lerBytesRet(fnCanalPeloConvite(cstring(GO_UUID), cstring(codigo)))
  if raw.len == 0: return (PbCanal(), t("Resposta vazia.", "Empty response.", "Respuesta vacía."))
  decodificarCanalRet(raw)

proc neonizeMontarEnquete*(pergunta: string, opcoes: seq[string], umaResposta: bool): PbBuildMessageRet =
  ## Monta a mensagem de enquete (com o segredo que cifra os votos); quem chama envia.
  if dllHandle == nil or fnCriarEnquete == nil:
    return PbBuildMessageRet(erro: "BuildPollVoteCreation" & SEM_FUNCAO)
  let ops = codificarArrayString(opcoes)
  let p = if ops.len > 0: unsafeAddr ops[0] else: nil
  let raw = lerBytesRet(fnCriarEnquete(cstring(GO_UUID), cstring(pergunta), p, cint(ops.len),
                                       cint(if umaResposta: 1 else: 0)))
  if raw.len == 0: return PbBuildMessageRet(erro: t("Resposta vazia em BuildPollVoteCreation.", "Empty response from BuildPollVoteCreation.", "Respuesta vacía de BuildPollVoteCreation."))
  decodificarBuildMessageRet(raw)

proc neonizeMontarVoto*(infoEnquete: string, opcoes: seq[string]): PbBuildMessageRet =
  ## Monta o voto (cifrado) nas opções dadas pelo nome; lista vazia tira o voto. Quem chama envia.
  if dllHandle == nil or fnVotarEnquete == nil:
    return PbBuildMessageRet(erro: "BuildPollVote" & SEM_FUNCAO)
  let info = infoEnquete
  let ops = codificarArrayString(opcoes)
  let pInfo = if info.len > 0: unsafeAddr info[0] else: nil
  let pOps = if ops.len > 0: unsafeAddr ops[0] else: nil
  let raw = lerBytesRet(fnVotarEnquete(cstring(GO_UUID), pInfo, cint(info.len), pOps, cint(ops.len)))
  if raw.len == 0: return PbBuildMessageRet(erro: t("Resposta vazia em BuildPollVote.", "Empty response from BuildPollVote.", "Respuesta vacía de BuildPollVote."))
  decodificarVotoMontadoRet(raw)

proc neonizeAbrirVoto*(mensagemNeonize: string): tuple[erro: string, opcoes: seq[string]] =
  ## Decifra um voto recebido (a mensagem do evento, como veio). Devolve o SHA-256 de cada opção escolhida.
  if dllHandle == nil or fnAbrirVoto == nil: return ("DecryptPollVote" & SEM_FUNCAO, @[])
  let m = mensagemNeonize
  if m.len == 0: return (t("Mensagem vazia.", "Empty message.", "Mensaje vacío."), @[])
  let raw = lerBytesRet(fnAbrirVoto(cstring(GO_UUID), unsafeAddr m[0], cint(m.len)))
  if raw.len == 0: return (t("Resposta vazia em DecryptPollVote.", "Empty response from DecryptPollVote.", "Respuesta vacía de DecryptPollVote."), @[])
  decodificarVotoAbertoRet(raw)

proc neonizeSairDoGrupo*(grupo: string): string =
  if dllHandle == nil or fnLeaveGroup == nil: return "LeaveGroup" & SEM_FUNCAO
  let b = jidBytes(grupo)
  if b.len == 0: return t("JID inválido.", "Invalid JID.", "JID no válido.")
  lerCStrEFree(fnLeaveGroup(cstring(GO_UUID), unsafeAddr b[0], cint(b.len)))

proc neonizeNomeDoGrupo*(grupo, nome: string): string =
  if dllHandle == nil or fnSetGroupName == nil: return "SetGroupName" & SEM_FUNCAO
  let b = jidBytes(grupo)
  if b.len == 0: return t("JID inválido.", "Invalid JID.", "JID no válido.")
  lerCStrEFree(fnSetGroupName(cstring(GO_UUID), unsafeAddr b[0], cint(b.len), cstring(nome)))

proc neonizeDescricaoDoGrupo*(grupo, idAnterior, texto: string): string =
  ## idAnterior = topicId atual (vazio se não houver); o novo id a DLL gera sozinha.
  if dllHandle == nil or fnSetGroupTopic == nil: return "SetGroupTopic" & SEM_FUNCAO
  let b = jidBytes(grupo)
  if b.len == 0: return t("JID inválido.", "Invalid JID.", "JID no válido.")
  lerCStrEFree(fnSetGroupTopic(cstring(GO_UUID), unsafeAddr b[0], cint(b.len), cstring(idAnterior),
                               cstring(""), cstring(texto)))

type ConfigGrupo* = enum
  cgSoAdminsEnviam      ## SetGroupAnnounce
  cgSoAdminsEditam      ## SetGroupLocked
  cgAprovarNovos        ## SetGroupJoinApprovalMode
  cgSoAdminsAdicionam   ## SetGroupMemberAddMode ("admin_add" / "all_member_add")

proc neonizeConfigDoGrupo*(grupo: string, cfg: ConfigGrupo, ligar: bool): string =
  let b = jidBytes(grupo)
  if dllHandle == nil: return t("Neonize não carregada.", "Neonize isn't loaded.", "Neonize no está cargada.")
  if b.len == 0: return t("JID inválido.", "Invalid JID.", "JID no válido.")
  let p = unsafeAddr b[0]
  case cfg
  of cgSoAdminsEnviam:
    if fnSetGroupAnnounce == nil: return "SetGroupAnnounce" & SEM_FUNCAO
    lerCStrEFree(fnSetGroupAnnounce(cstring(GO_UUID), p, cint(b.len), ligar))
  of cgSoAdminsEditam:
    if fnSetGroupLocked == nil: return "SetGroupLocked" & SEM_FUNCAO
    lerCStrEFree(fnSetGroupLocked(cstring(GO_UUID), p, cint(b.len), ligar))
  of cgAprovarNovos:
    if fnSetGroupJoinApproval == nil: return "SetGroupJoinApprovalMode" & SEM_FUNCAO
    lerCStrEFree(fnSetGroupJoinApproval(cstring(GO_UUID), p, cint(b.len), ligar))
  of cgSoAdminsAdicionam:
    if fnSetGroupMemberAddMode == nil: return "SetGroupMemberAddMode" & SEM_FUNCAO
    lerCStrEFree(fnSetGroupMemberAddMode(cstring(GO_UUID), p, cint(b.len),
                                         cstring(if ligar: "admin_add" else: "all_member_add")))

proc neonizeMembrosDoGrupo*(grupo: string, jids: seq[string], acao: string): tuple[falhas: seq[tuple[jid: string, codigo: int]], erro: string] =
  ## acao: "add", "remove", "promote" ou "demote". `falhas` = quem não mudou (com o código do servidor).
  if dllHandle == nil or fnUpdateGroupParticipants == nil:
    result.erro = "UpdateGroupParticipants" & SEM_FUNCAO
    return
  let b = jidBytes(grupo)
  var lista: seq[PbJid]
  for j in jids:
    if j.strip().len > 0: lista.add parsearJidString(j)
  if b.len == 0 or lista.len == 0:
    result.erro = t("Parâmetros inválidos.", "Invalid parameters.", "Parámetros no válidos.")
    return
  let arr = codificarJidArray(lista)
  let raw = lerBytesRet(fnUpdateGroupParticipants(cstring(GO_UUID), unsafeAddr b[0], cint(b.len),
                                                  unsafeAddr arr[0], cint(arr.len), cstring(acao)))
  if raw.len == 0:
    result.erro = t("Resposta vazia em UpdateGroupParticipants.", "Empty response from UpdateGroupParticipants.", "Respuesta vacía de UpdateGroupParticipants.")
    return
  let r = decodificarUpdateParticipantsRet(raw)
  result.erro = r.erro
  for f in r.falhas: result.falhas.add (jid: jidParaString(f.jid), codigo: f.codigo)

proc neonizeTemporarias*(chat: string, segundos: int64): string =
  ## Mensagens temporárias da conversa (0, 86400, 604800 ou 7776000). A DLL recebe time.Duration (nanossegundos).
  if dllHandle == nil or fnSetDisappearingTimer == nil: return "SetDisappearingTimer" & SEM_FUNCAO
  let b = jidBytes(chat)
  if b.len == 0: return t("JID inválido.", "Invalid JID.", "JID no válido.")
  lerCStrEFree(fnSetDisappearingTimer(cstring(GO_UUID), unsafeAddr b[0], cint(b.len),
                                      segundos * 1_000_000_000'i64, 0'i64))

proc neonizeLinkDoGrupo*(grupo: string, revogar = false): tuple[texto, erro: string] =
  if dllHandle == nil or fnGetGroupInviteLink == nil: return ("", "GetGroupInviteLink" & SEM_FUNCAO)
  let b = jidBytes(grupo)
  if b.len == 0: return ("", t("JID inválido.", "Invalid JID.", "JID no válido."))
  let raw = lerBytesRet(fnGetGroupInviteLink(cstring(GO_UUID), unsafeAddr b[0], cint(b.len), revogar))
  if raw.len == 0: return ("", t("Resposta vazia em GetGroupInviteLink.", "Empty response from GetGroupInviteLink.", "Respuesta vacía de GetGroupInviteLink."))
  decodificarStrErro(raw, 1, 2)

proc neonizeFotoDoPerfil*(jid: string): tuple[url, erro: string] =
  ## Endereço da foto em tamanho real. Sem foto (ou escondida pela privacidade): url vazia.
  if dllHandle == nil or fnGetProfilePicture == nil: return ("", "GetProfilePicture" & SEM_FUNCAO)
  let b = jidBytes(jid)
  if b.len == 0: return ("", t("JID inválido.", "Invalid JID.", "JID no válido."))
  let params = codificarProfilePictureParams(false)
  let raw = lerBytesRet(fnGetProfilePicture(cstring(GO_UUID), unsafeAddr b[0], cint(b.len),
                                            unsafeAddr params[0], cint(params.len)))
  if raw.len == 0: return ("", "")
  decodificarProfilePictureRet(raw)

proc neonizeRecados*(jids: seq[string]): seq[tuple[jid, recado: string]] =
  ## GetUserInfo: o recado ("sobre") de cada contato. Quem esconde o recado vem com texto vazio.
  if dllHandle == nil or fnGetUserInfo == nil or jids.len == 0: return
  var lista: seq[PbJid]
  for s in jids:
    var j = parsearJidString(s)
    if j.user.len > 0: lista.add j
  if lista.len == 0: return
  let req = codificarJidArray(lista)
  let raw = lerBytesRet(fnGetUserInfo(cstring(GO_UUID), unsafeAddr req[0], cint(req.len)))
  if raw.len == 0: return
  for r in decodificarRecados(raw): result.add (jid: jidParaString(r.jid), recado: r.recado)
