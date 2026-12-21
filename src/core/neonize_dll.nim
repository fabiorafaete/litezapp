## Loads bin/neonize-windows-amd64.dll (Go / whatsmeow), finds its functions and reads what they return.

import std/[os, strutils, json]
import protobuf_mini, i18n, neonize_events

type
  BytesReturn* {.bycopy.} = object
    data*: pointer
    size*: csize_t
  FnQrCb = proc(uuid: pointer, qrPtr: pointer) {.cdecl, gcsafe.}
  FnLoginCb = proc(uuid: pointer, status: cstring) {.cdecl, gcsafe.}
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
  FnSendWithId = proc(id: cstring, jidBuf: pointer, jidLen: cint, msgBuf: pointer, msgLen: cint, msgId: cstring, expiration: cuint): ptr BytesReturn {.cdecl, gcsafe.}
  FnDownloadOrPhone = proc(id: cstring, msgBuf: pointer, msgLen: cint, path, tag, chat, sender, msgId: cstring, fromMe: bool): cstring {.cdecl, gcsafe.}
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

  FnUpdateParticipants* = proc(id: cstring, buf: pointer, size: cint, parts: pointer, partsLen: cint,
                              acao: cstring): ptr BytesReturn {.cdecl, gcsafe.}
  FnJidRet = proc(id: cstring, buf: pointer, size: cint): ptr BytesReturn {.cdecl, gcsafe.}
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
  FnSetVideoCb = proc(cb: FnVideoCb) {.cdecl, gcsafe.}
  FnCallAdd = proc(id, callId, target: cstring): pointer {.cdecl, gcsafe.}
  FnCallJoin = proc(id, callId: cstring): pointer {.cdecl, gcsafe.}
  FnCallLinkCreate = proc(id: cstring, video: bool): pointer {.cdecl, gcsafe.}
  FnCallLinkPreview = proc(id, link: cstring, video: bool): pointer {.cdecl, gcsafe.}
  FnTextoDeTexto = proc(id, texto: cstring): pointer {.cdecl, gcsafe.}
  FnCallLinkJoin = proc(id, link: cstring, video: bool, aprovacao: cint): pointer {.cdecl, gcsafe.}
  FnCallWaitingAdmit = proc(id, callId, user: cstring, admit: bool): pointer {.cdecl, gcsafe.}
  FnCallModerate = proc(id, callId, user, acao: cstring): pointer {.cdecl, gcsafe.}
  FnCallLogRegister = proc(id, callId, peer: cstring, inicio, duracao: int64, recebida, video: bool,
                           resultado: cstring): pointer {.cdecl, gcsafe.}
  FnSomPcIniciar = proc(id, callId: cstring): cint {.cdecl, gcsafe.}
  FnSomPcEnviar* = proc(alca: cint, dados: ptr float32, n: cint): cint {.cdecl, gcsafe.}
  FnSomPcParar = proc(alca: cint) {.cdecl, gcsafe.}
  FnFreeBytes = proc(p: ptr BytesReturn) {.cdecl, gcsafe.}
  FnFreePtr = proc(p: pointer) {.cdecl, gcsafe.}

const
  LOAD_WITH_ALTERED_SEARCH_PATH = 0x00000008'u32

proc winLoadLibEx(lpFileName: WideCString, hFile: pointer, dwFlags: uint32): pointer
  {.stdcall, dynlib: "kernel32", importc: "LoadLibraryExW".}

proc winGetProcAddress(hMod: pointer, name: cstring): pointer
  {.stdcall, dynlib: "kernel32", importc: "GetProcAddress".}

var
  dllHandle*: pointer
  fnNeonize*: FnNeonize
  fnIsConnected*: FnBoolStr
  fnIsLoggedIn*: FnBoolStr
  fnStop*: FnVoidStr
  fnDisconnect*: FnVoidStr
  fnLogout*: FnPtrStr
  fnGetMe*: FnGetBytesStr
  fnPairPhone*: FnGetBytesPayload
  fnGetAllContacts*: FnGetBytesStr
  fnGetPnFromLid*: FnGetBytesPayload
  fnGetLidFromPn*: FnGetBytesPayload
  fnSendMessage*: FnSendMsg
  fnSendWithId*: FnSendWithId          ## LiteZapp: with the id of the message and the disappearing time
  fnDownloadOrPhone*: FnDownloadOrPhone   ## LiteZapp: asks the phone when the server lost the file
  fnGetJoinedGroups*: FnGetBytesStr
  fnMarkRead*: FnMarkRead
  fnRequestHistorySync*: FnRequestHistorySync
  fnGetPrivacySettings*: FnGetBytesStr
  fnTryFetchPrivacySettings*: FnTryFetchPrivacySettings
  fnBuildRevoke*: FnBuildRevoke
  fnUpload*: FnUpload
  fnBuildReaction*: FnBuildReaction
  fnSendAppState*: FnSendAppState
  fnRecarregarAppState*: FnStrStr   ## RecarregarAppStateComEventos (litezapp_trancadas.go); nil em DLL antiga
  fnSendPeerMessage*: FnGetBytesPayload
  fnBuildEdit*: FnBuildEdit
  fnSubscribePresence*: FnSendAppState
  fnChatPresence*: FnChatPresence
  fnSendPresence*: FnStrStr
  fnPutContactName*: FnPutContactName
  fnRemoverContato*: FnRemoverContato                 ## litezapp_contatos.go
  fnPutPinned*: FnPutPinned
  fnUpdateBlocklist*: FnUpdateBlocklist
  fnGetBlocklist*: FnGetBlocklist
  fnUploadFile*: FnUploadFile
  fnDownloadToPath*: FnDownloadToPath
  fnTransferProgress*: FnTransferProgress
  fnCancelTransfer*: FnCancelTransfer
  fnReagirStatus*: FnReagirStatus   ## LiteZapp: curtida de Status só para o autor (litezapp_meustatus.go)
  fnEnviarStatus*: FnEnviarStatus   ## LiteZapp: publicar/apagar Status para a lista de privacidade escolhida
  fnFreeBytesStruct: FnFreeBytes
  fnFreeString: FnFreePtr
  fnGetUserInfo*: FnGetBytesPayload
  fnGetBotListV2*: FnGetBytesStr
  fnGetBotProfiles*: FnGetBytesPayload
  fnLzHasMuseSecret*: proc (id: cstring): cint {.cdecl, gcsafe.}
  fnLzPrepareMuse*: proc (id: cstring): cstring {.cdecl, gcsafe.}
  fnGetGroupInfo*, fnCommunityMembers*: FnGetBytesPayload
  fnCreateGroup*: FnGetBytesPayload
  fnLinkGroup*: FnLinkGroup
  fnGruposDaComunidade*, fnSairComunidade*: FnLzCom1   ## LiteZapp (litezapp_comunidade.go)
  fnEntrarGrupoComunidade*: FnLzCom2
  fnAgendarMensagem*: FnLzAgendar
  fnDesagendarMensagem*: FnLzDesagendar
  fnAbrirAgendada*: FnLzAbrirAgendada
  fnCanaisSeguidos*: FnGetBytesStr                    ## GetSubscribedNewsletters
  fnCanalAtualizacoes*: FnCanalMsgs                   ## GetNewsletterMessages
  fnSeguirCanal*, fnDeixarCanal*: FnSendAppState       ## FollowNewsletter / UnfollowNewsletter
  fnSilenciarCanal*: FnJidBool                        ## NewsletterToggleMute
  fnReagirCanal*: FnCanalReagir                       ## NewsletterSendReaction
  fnCanalPeloConvite*: FnBytesDeTexto                 ## GetNewsletterInfoWithInvite
  fnCriarEnquete*: FnCriarEnquete                     ## BuildPollVoteCreation
  fnVotarEnquete*: FnVotarEnquete                     ## BuildPollVote
  fnAbrirVoto*: FnAbrirVoto                           ## DecryptPollVote
  fnLeaveGroup*: FnSendAppState
  fnSetGroupName*, fnSetGroupMemberAddMode*: FnJidStr
  fnSetGroupAnnounce*, fnSetGroupLocked*, fnSetGroupJoinApproval*: FnJidBool
  fnSetGroupTopic*: FnSetGroupTopic
  fnUpdateGroupParticipants*, fnAnswerJoinRequests*: FnUpdateParticipants
  fnJoinRequests*: FnJidRet
  fnSetDisappearingTimer*: FnSetDisappearing
  fnGetGroupInviteLink*: FnJidBoolBytes
  fnGetProfilePicture*: FnJidBytes
  fnSetCallCallback: FnSetCallCb
  fnCallStart*: FnCallStart
  fnCallAnswer*, fnCallHangup*: FnCallId
  fnCallSetMute*: FnCallMute
  fnCallStartVideo*, fnCallAcceptVideo*, fnCallStopVideo*: FnCallId
  fnCallSetVideoEnabled*: FnCallVideoOn
  fnCallSendVideo*: FnCallSendVideo
  fnSetVideoCallback*: FnSetVideoCb
  fnCallAddParticipant*: FnCallAdd
  fnCallMostrarVideoDe*: FnCallAdd
  fnCallPedirQuadroChave*: FnCallPedirQuadroChave
  fnCallJoin*: FnCallJoin
  fnCallLinkCreate*: FnCallLinkCreate
  fnCallLinkPreview*: FnCallLinkPreview      ## LiteZapp: prévia do link de chamada recebido
  fnGroupLinkPreview*: FnTextoDeTexto        ## LiteZapp: dados do grupo pelo convite
  fnGroupLinkJoin*: FnTextoDeTexto           ## LiteZapp: entrar no grupo pelo convite
  fnCallLinkJoin*: FnCallLinkJoin
  fnCallWaitingAdmit*: FnCallWaitingAdmit
  fnCallModerate*: FnCallModerate
  fnCallLogRegister*: FnCallLogRegister      ## LiteZapp: ligação feita aqui no registro de ligações do WhatsApp
  fnCallSetHandRaised*: FnCallMute
  fnSomPcIniciar*: FnSomPcIniciar
  fnSomPcEnviar*: FnSomPcEnviar
  fnSomPcParar*: FnSomPcParar

const
  GO_UUID* = "litezapp_sessao_01"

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
  fnSendWithId = cast[FnSendWithId](winGetProcAddress(dllHandle, cstring("LzSendMessage")))
  fnDownloadOrPhone = cast[FnDownloadOrPhone](winGetProcAddress(dllHandle, cstring("DownloadToPathOrPhone")))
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
  fnGetUserInfo = cast[FnGetBytesPayload](winGetProcAddress(dllHandle, cstring("GetUserInfo")))
  fnGetBotListV2 = cast[FnGetBytesStr](winGetProcAddress(dllHandle, cstring("GetBotListV2")))
  fnGetBotProfiles = cast[FnGetBytesPayload](winGetProcAddress(dllHandle, cstring("GetBotProfiles")))
  fnLzHasMuseSecret = cast[proc (id: cstring): cint {.cdecl, gcsafe.}](winGetProcAddress(dllHandle, cstring("LzHasMuseSecret")))
  fnLzPrepareMuse = cast[proc (id: cstring): cstring {.cdecl, gcsafe.}](winGetProcAddress(dllHandle, cstring("LzPrepareMuse")))
  # Grupos, temporárias e foto do perfil: opcionais, uma DLL sem eles só avisa "indisponível".
  fnGetGroupInfo = cast[FnGetBytesPayload](winGetProcAddress(dllHandle, cstring("GetGroupInfo")))
  fnCommunityMembers = cast[FnGetBytesPayload](winGetProcAddress(dllHandle, cstring("GetLinkedGroupsParticipants")))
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
  fnAnswerJoinRequests = cast[FnUpdateParticipants](winGetProcAddress(dllHandle, cstring("UpdateGroupRequestParticipants")))
  fnJoinRequests = cast[FnJidRet](winGetProcAddress(dllHandle, cstring("GetGroupRequestParticipants")))
  fnSetDisappearingTimer = cast[FnSetDisappearing](winGetProcAddress(dllHandle, cstring("SetDisappearingTimer")))
  fnGetGroupInviteLink = cast[FnJidBoolBytes](winGetProcAddress(dllHandle, cstring("GetGroupInviteLink")))
  fnGetProfilePicture = cast[FnJidBytes](winGetProcAddress(dllHandle, cstring("GetProfilePicture")))
  pega(fnFreeBytesStruct, FnFreeBytes, "FreeBytesStruct")
  pega(fnFreeString, FnFreePtr, "FreeString")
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
  fnCallLogRegister = cast[FnCallLogRegister](winGetProcAddress(dllHandle, cstring("CallLogRegister")))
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

proc lerBytesRet*(p: ptr BytesReturn): string =
  if p == nil: return ""
  defer: fnFreeBytesStruct(p)
  if p.data == nil or p.size == 0'u: return ""
  let n = int(p.size)
  result = newString(n)
  copyMem(addr result[0], p.data, n)

proc lerCStrEFree*(p: pointer): string =
  if p == nil: return ""
  defer: fnFreeString(p)
  $cast[cstring](p)

# Grupos, recado, foto do perfil e mensagens temporárias. Rodam no thread do WPP (bloqueiam só ele).
# Retorno "" = deu certo; senão o texto do erro (para o log; a tela fala uma frase própria).
template SEM_FUNCAO*: string = t(" indisponível nesta versão da DLL Neonize.", " unavailable in this version of the Neonize DLL.", " no disponible en esta versión de la DLL de Neonize.")

proc jidBytes*(jid: string): string =
  ## JID para a DLL: "c.us" vira "s.whatsapp.net"; vazio fica vazio (quem chama confere).
  if jid.strip().len == 0: "" else: codificarJid(parsearJidString(jid))
