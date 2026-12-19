## Codificador e decodificador protobuf wire-format mínimo para o contrato FFI da Neonize.
## Sem dependências externas; implementa apenas as mensagens usadas em sessão, pareamento e contatos.

import std/[strutils, tables]

type
  PbJid* = object
    user*: string
    rawAgent*: uint32
    device*: uint32
    integrator*: uint32
    server*: string
    isEmpty*: bool

  PbPairStatus* = object
    id*: PbJid
    status*: int32  ## 1 = ERROR, 2 = SUCCESS
    erro*: string

  PbDevice* = object
    jid*: PbJid
    lid*: PbJid
    platform*: string
    businessName*: string
    pushName*: string
    initialized*: bool

  PbContactInfo* = object
    found*: bool
    firstName*: string
    fullName*: string
    pushName*: string
    businessName*: string
    redactedPhone*: string

  PbContact* = object
    jid*: PbJid
    info*: PbContactInfo

  PbContactsRet* = object
    contacts*: seq[PbContact]
    erro*: string

  PbGetJidRet* = object
    erro*: string
    jid*: PbJid

  PbPairPhoneRet* = object
    code*: string
    erro*: string

  PbMessageSource* = object
    chat*: PbJid
    sender*: PbJid
    isFromMe*: bool
    isGroup*: bool
    senderAlt*: PbJid
    recipientAlt*: PbJid

  PbMessageInfo* = object
    source*: PbMessageSource
    id*: string
    pushname*: string
    timestamp*: int64
    msgType*: string
    mediaType*: string
    verifiedName*: string  ## nome verificado de conta comercial (ex.: "Amazon Brasil")

  PbQuotedCtx* = object
    stanzaId*: string
    participant*: string
    quotedKind*: string
    quotedText*: string
    mentionedJids*: seq[string]
    expiracao*: uint32       ## ContextInfo.expiration: mensagens temporárias ligadas na conversa (segundos; 0 = não informado)

  PbContato* = object
    nome*: string            ## ContactMessage.displayName
    vcard*: string

  PbE2EMessage* = object
    kind*: string          ## chat, image, video, ptt, audio, audio_sticker, document, sticker, location, contact, poll, reaction, agendada (trancada; targetId = id da chave), protocol_revoke, protocol_edit, call
    text*: string
    caption*: string
    filename*: string
    mimetype*: string
    fileLength*: uint64
    seconds*: int
    ptt*: bool
    gif*: bool             ## vídeo com gifPlayback (GIF / figurinha animada): toca em loop
    targetId*: string
    targetFromMe*: bool
    targetChat*: string
    audioMsgRaw*: string
    ctx*: PbQuotedCtx
    pinTipo*: int          ## kind "pin": 1 = fixou, 2 = desafixou (PinInChatMessage.type)
    pinTsMs*: int64        ## quando foi fixada (senderTimestampMS)
    pinSegundos*: int64    ## prazo da fixação (MessageContextInfo.messageAddOnDurationInSecs); 0 = não informado
    ehTemporarias*: bool   ## ProtocolMessage EPHEMERAL_SETTING: mudaram as mensagens temporárias da conversa
    temporariasSeg*: int64 ## novo prazo (segundos; 0 = desativadas)
    temporariasTs*: int64  ## quando a mudança foi feita (ephemeralSettingTimestamp); 0 = não informado
    pollOpcoes*: seq[string] ## kind "poll": nomes das opções (a pergunta fica em `text`)
    pollMax*: int          ## kind "poll": selectableOptionsCount (1 = uma resposta; 0 = várias)
    tituloLink*: string    ## título da prévia do link (ExtendedTextMessage.title)
    contatos*: seq[PbContato] ## kind "contact": o contato (ContactMessage) ou a lista (ContactsArrayMessage)

  PbNeonizeMessage* = object
    info*: PbMessageInfo
    msg*: PbE2EMessage
    isEdit*: bool
    rawE2E*: string

  PbReceipt* = object
    source*: PbMessageSource
    messageIds*: seq[string]
    timestamp*: int64
    receiptType*: int32    ## 1=DELIVERED, 4=READ, 5=READ_SELF, 6=PLAYED, 7=PLAYED_SELF

  PbPrivacySettings* = object
    groupAdd*: int32
    lastSeen*: int32
    status*: int32
    profile*: int32
    readReceipts*: int32   ## 1=UNDEFINED, 2=ALL, 3=CONTACTS, ..., 7=NONE
    callAdd*: int32
    online*: int32
    erro*: string

  PbPrivacySettingsEv* = object
    settings*: PbPrivacySettings
    readReceiptsChanged*: bool

  PbBuildMessageRet* = object
    erro*: string
    msgBytes*: string

  PbDownloadRet* = object
    dados*: string
    erro*: string

  PbChatEstadoEv* = object
    jid*: PbJid
    flag*: bool            ## archived / pinned / muted / read
    muteEndTimestamp*: int64
    doSyncCompleto*: bool  ## FromFullSync (4): veio de uma sincronização completa, não de uma mudança agora

  PbMsgDeleteForMe* = object
    chatJid*: PbJid
    msgId*: string

  PbSendMessageRet* = object
    erro*: string
    id*: string
    timestamp*: int64

  PbVotoHistorico* = object
    ## WebMessageInfo.pollUpdates (45): um voto que já vem decifrado no histórico.
    remoteJid*, participant*: string
    fromMe*: bool
    opcoes*: seq[string]   ## SHA-256 do nome de cada opção escolhida

  PbWebMessage* = object
    remoteJid*: string
    fromMe*: bool
    id*: string
    participant*: string
    timestamp*: int64
    status*: int32         ## 0=ERROR, 1=PENDING, 2=SERVER_ACK, 3=DELIVERY_ACK, 4=READ, 5=PLAYED
    hasStatus*: bool
    pushname*: string
    verifiedBizName*: string  ## WebMessageInfo.verifiedBizName (37): nome da conta comercial
    statusVisto*: bool        ## Status já visto: ignore (16, o que o celular manda no pareamento), statusAlreadyViewed (48) ou userReceipt (40) com leitura
    msg*: PbE2EMessage
    rawE2E*: string
    pollVotos*: seq[PbVotoHistorico]

  PbConversation* = object
    id*: string
    messages*: seq[PbWebMessage]
    lastMsgTimestamp*: uint64
    unreadCount*: uint32
    markedAsUnread*: bool
    conversationTimestamp*: uint64
    name*: string
    archived*: bool
    pinned*: uint32
    muteEndTime*: uint64
    ephemeralExpiration*: uint32       ## mensagens temporárias da conversa (segundos; 0 = desativadas)
    ephemeralSettingTimestamp*: int64  ## quando foram mudadas (0 = não informado)
    isParentGroup*: bool
    isDefaultSubgroup*: bool
    parentGroupId*: string
    displayName*: string
    pnJid*: string
    lidJid*: string
    locked*: bool

  PbGroupParticipant* = object
    jid*: PbJid
    lid*: PbJid
    phoneNumber*: PbJid
    isAdmin*: bool
    isSuperAdmin*: bool
    displayName*: string
    erro*: int                   ## Error: ao criar o grupo, != 0 = não entrou (403 privacidade, 404 sem WhatsApp...)

  PbGroupInfo* = object
    jid*: PbJid
    name*: string
    topic*: string               ## descrição do grupo (GroupTopic.Topic)
    topicId*: string             ## id da descrição atual: SetGroupTopic pede como "previousID"
    temTopico*: bool             ## o servidor mandou o GroupTopic (descrição conhecida, mesmo vazia)
    ephemeralTimer*: uint32      ## mensagens temporárias em segundos (0 = desativadas)
    isLocked*: bool
    isAnnounce*: bool
    isParent*: bool
    linkedParentJid*: PbJid
    isDefaultSubGroup*: bool
    participants*: seq[PbGroupParticipant]

  PbJoinedGroupsRet* = object
    groups*: seq[PbGroupInfo]
    erro*: string
    lidJid*: string

  PbPushname* = object
    id*: string
    pushname*: string

  PbPnLidMap* = object
    pnJid*: string
    lidJid*: string

  PbInlineContact* = object
    pnJid*: string
    lidJid*: string
    fullName*: string
    firstName*: string

  PbHistorySync* = object
    syncType*: int32
    chunkOrder*: uint32
    progress*: uint32
    hasProgress*: bool
    conversations*: seq[PbConversation]
    statusMsgs*: seq[PbWebMessage]   ## HistorySync.statusV3Messages: Status ativos dos contatos
    pushnames*: seq[PbPushname]
    pnToLidMappings*: seq[PbPnLidMap]
    inlineContacts*: seq[PbInlineContact]

# ===================== Escrita (wire format) =====================

proc addVarint(buf: var string, v: uint64) =
  var x = v
  while x >= 0x80'u64:
    buf.add char((x and 0x7F'u64) or 0x80'u64)
    x = x shr 7
  buf.add char(x and 0x7F'u64)

proc addTag(buf: var string, campo, wireType: int) {.inline.} =
  addVarint(buf, uint64((campo shl 3) or (wireType and 7)))

proc addStr(buf: var string, campo: int, s: string) =
  addTag(buf, campo, 2)
  addVarint(buf, uint64(s.len))
  if s.len > 0:
    buf.add s

proc addU32(buf: var string, campo: int, v: uint32) =
  addTag(buf, campo, 0)
  addVarint(buf, uint64(v))

proc addI32(buf: var string, campo: int, v: int32) =
  addTag(buf, campo, 0)
  addVarint(buf, cast[uint64](int64(v)))

proc addI64(buf: var string, campo: int, v: int64) =
  addTag(buf, campo, 0)
  addVarint(buf, cast[uint64](v))

proc addFixed32(buf: var string, campo: int, v: uint32) =
  addTag(buf, campo, 5)
  for i in 0 .. 3: buf.add char((v shr (8 * i)) and 0xFF)

proc addMsgField(buf: var string, campo: int, payload: string) =
  addTag(buf, campo, 2)
  addVarint(buf, uint64(payload.len))
  if payload.len > 0:
    buf.add payload

proc addBool(buf: var string, campo: int, v: bool) =
  addTag(buf, campo, 0)
  addVarint(buf, if v: 1'u64 else: 0'u64)

proc codificarJid*(j: PbJid): string =
  ## Proto2 JID exige os 5 campos obrigatórios preenchidos explicitamente.
  result = ""
  addStr(result, 1, j.user)
  addU32(result, 2, j.rawAgent)
  addU32(result, 3, j.device)
  addU32(result, 4, j.integrator)
  addStr(result, 5, j.server)
  if j.isEmpty:
    addBool(result, 6, true)

proc codificarReqCreateGroup*(nome: string, participantes: seq[PbJid], comunidade: bool): string =
  ## Neonize.ReqCreateGroup: name = 1, Participants = 2 (JID), CreateKey = 3 (obrigatório no proto2; a
  ## whatsmeow gera a sua), GroupParent = 4 {IsParent = 1, DefaultMembershipApprovalMode = 2}: comunidade.
  addStr(result, 1, nome)
  for p in participantes: addMsgField(result, 2, codificarJid(p))
  addStr(result, 3, "")
  if comunidade:
    var pai = ""
    addBool(pai, 1, true)
    addStr(pai, 2, "request_required")   # como no WhatsApp: entrar nos grupos da comunidade pede aprovação
    addMsgField(result, 4, pai)

proc jidParaString*(j: PbJid): string =
  if j.user.len == 0 and j.server.len == 0:
    return ""
  if j.server.len == 0:
    return j.user
  j.user & "@" & j.server

proc parsearJidString*(s: string): PbJid =
  let limpa = s.strip()
  if limpa.len == 0:
    return PbJid(isEmpty: true)
  let arroba = limpa.find('@')
  if arroba < 0:
    return PbJid(user: limpa, server: "s.whatsapp.net")
  var user = limpa[0 ..< arroba]
  var server = limpa[arroba + 1 .. ^1]
  if server == "c.us": server = "s.whatsapp.net"
  let doisPts = user.find(':')
  if doisPts >= 0:
    user = user[0 ..< doisPts]
  PbJid(user: user, rawAgent: 0'u32, device: 0'u32, integrator: 0'u32, server: server)

proc jidParaWhatsAppString*(s: string): string =
  if s.len == 0: return ""
  let j = parsearJidString(s)
  jidParaString(j)

proc codificarDeviceProps*(osNome: string = "liteZapp", platformType: int32 = 0): string =
  ## DeviceProps: 1=os, 3=platformType (0 = UNKNOWN/app customizado), 4=requireFullSync, 5=historySyncConfig
  result = ""
  addStr(result, 1, osNome)
  addI32(result, 3, platformType)
  addBool(result, 4, true)
  var hsc = ""
  addU32(hsc, 1, 1095'u32)  # fullSyncDaysLimit
  addU32(hsc, 2, 1024'u32)  # fullSyncSizeMbLimit
  addU32(hsc, 3, 2048'u32)  # storageQuotaMb
  addBool(hsc, 4, true)     # inlineInitialPayloadInE2EeMsg
  addU32(hsc, 5, 90'u32)    # recentSyncDaysLimit
  addBool(hsc, 6, true)     # supportCallLogHistory
  addBool(hsc, 8, true)     # supportCagReactionsAndPolls
  addBool(hsc, 11, true)    # supportHostedGroupMsg
  addStr(result, 5, hsc)

proc codificarPairPhoneParams*(fone: string, showPush: bool = true,
                               clientType: int32 = 3,
                               clientDisplayName: string = "Firefox (Linux)"): string =
  result = ""
  addStr(result, 1, fone)
  addBool(result, 2, showPush)
  addI32(result, 3, clientType)
  addStr(result, 4, clientDisplayName)

# ===================== Leitura (wire format) =====================

proc lerVarint(buf: string, pos: var int): uint64 =
  var shift = 0
  while pos < buf.len:
    let b = uint64(ord(buf[pos]))
    inc pos
    result = result or ((b and 0x7F'u64) shl shift)
    if (b and 0x80'u64) == 0:
      return result
    shift += 7
    if shift >= 64:
      break

proc lerSlice(buf: string, pos: var int): string =
  let tamanho = int(lerVarint(buf, pos))
  if tamanho <= 0 or pos + tamanho > buf.len:
    pos = min(buf.len, pos + max(0, tamanho))
    return ""
  result = buf[pos ..< pos + tamanho]
  pos += tamanho

proc pularCampo(buf: string, pos: var int, wireType: int) =
  case wireType
  of 0: discard lerVarint(buf, pos)
  of 1: pos = min(buf.len, pos + 8)
  of 2:
    let n = int(lerVarint(buf, pos))
    pos = min(buf.len, pos + max(0, n))
  of 5: pos = min(buf.len, pos + 4)
  else: pos = buf.len

proc lerTag(buf: string, pos: var int, campo, wireType: var int): bool =
  if pos >= buf.len: return false
  let tag = lerVarint(buf, pos)
  campo = int(tag shr 3)
  wireType = int(tag and 7'u64)
  campo > 0

proc decodificarJid*(buf: string): PbJid =
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt == 2: result.user = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    of 2:
      if wt == 0: result.rawAgent = uint32(lerVarint(buf, pos)) else: pularCampo(buf, pos, wt)
    of 3:
      if wt == 0: result.device = uint32(lerVarint(buf, pos)) else: pularCampo(buf, pos, wt)
    of 4:
      if wt == 0: result.integrator = uint32(lerVarint(buf, pos)) else: pularCampo(buf, pos, wt)
    of 5:
      if wt == 2: result.server = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    of 6:
      if wt == 0: result.isEmpty = lerVarint(buf, pos) != 0 else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

proc decodificarPairStatus*(buf: string): PbPairStatus =
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt == 2: result.id = decodificarJid(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt)
    of 4:
      if wt == 0: result.status = int32(lerVarint(buf, pos)) else: pularCampo(buf, pos, wt)
    of 5:
      if wt == 2: result.erro = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

proc decodificarPairPhoneRet*(buf: string): PbPairPhoneRet =
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt == 2: result.code = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    of 2:
      if wt == 2: result.erro = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

proc decodificarDevice*(buf: string): PbDevice =
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt == 2: result.jid = decodificarJid(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt)
    of 2:
      if wt == 2: result.lid = decodificarJid(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt)
    of 3:
      if wt == 2: result.platform = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    of 4:
      if wt == 2: result.businessName = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    of 5:
      if wt == 2: result.pushName = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    of 6:
      if wt == 0: result.initialized = lerVarint(buf, pos) != 0 else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

proc decodificarContactInfo(buf: string): PbContactInfo =
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt == 0: result.found = lerVarint(buf, pos) != 0 else: pularCampo(buf, pos, wt)
    of 2:
      if wt == 2: result.firstName = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    of 3:
      if wt == 2: result.fullName = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    of 4:
      if wt == 2: result.pushName = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    of 5:
      if wt == 2: result.businessName = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    of 6:
      if wt == 2: result.redactedPhone = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

proc decodificarContact(buf: string): PbContact =
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt == 2: result.jid = decodificarJid(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt)
    of 2:
      if wt == 2: result.info = decodificarContactInfo(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

proc decodificarAllContactsRet*(buf: string): PbContactsRet =
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt == 2: result.contacts.add decodificarContact(lerSlice(buf, pos))
      else: pularCampo(buf, pos, wt)
    of 2:
      if wt == 2: result.erro = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

proc decodificarGetJidRet*(buf: string): PbGetJidRet =
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt == 2: result.erro = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    of 2:
      if wt == 2: result.jid = decodificarJid(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

proc decodificarE2EMessage*(buf: string): PbE2EMessage {.gcsafe.}

proc decodificarContextInfo(buf: string): PbQuotedCtx =
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt == 2: result.stanzaId = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    of 2:
      if wt == 2: result.participant = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    of 3:
      if wt == 2:
        let q = decodificarE2EMessage(lerSlice(buf, pos))
        result.quotedKind = q.kind
        result.quotedText = if q.text.len > 0: q.text else: q.caption
      else: pularCampo(buf, pos, wt)
    of 15:
      if wt == 2: result.mentionedJids.add lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    of 25:
      if wt == 0: result.expiracao = uint32(lerVarint(buf, pos)) else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

proc decodificarMessageKey(buf: string): tuple[remoteJid: string, fromMe: bool, id: string, participant: string] =
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt == 2: result.remoteJid = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    of 2:
      if wt == 0: result.fromMe = lerVarint(buf, pos) != 0 else: pularCampo(buf, pos, wt)
    of 3:
      if wt == 2: result.id = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    of 4:
      if wt == 2: result.participant = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

proc decodificarFutureProof(buf: string): PbE2EMessage =
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt == 2: return decodificarE2EMessage(lerSlice(buf, pos))
      else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

proc decodificarDeviceSent(buf: string): PbE2EMessage =
  ## DeviceSentMessage: campo 1 = destinationJID, campo 2 = message (waE2E.Message)
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 2:
      if wt == 2: return decodificarE2EMessage(lerSlice(buf, pos))
      else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

proc decodificarMediaCampos(buf: string, res: var PbE2EMessage, campoMime, campoCap, campoLen, campoSeg, campoPtt, campoNome, campoCtx: int,
                            campoGif = 0) =
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    if campo == campoMime and wt == 2: res.mimetype = lerSlice(buf, pos)
    elif campoCap > 0 and campo == campoCap and wt == 2: res.caption = lerSlice(buf, pos)
    elif campoLen > 0 and campo == campoLen and wt == 0: res.fileLength = lerVarint(buf, pos)
    elif campoSeg > 0 and campo == campoSeg and wt == 0: res.seconds = int(lerVarint(buf, pos))
    elif campoPtt > 0 and campo == campoPtt and wt == 0: res.ptt = lerVarint(buf, pos) != 0
    elif campoGif > 0 and campo == campoGif and wt == 0: res.gif = lerVarint(buf, pos) != 0
    elif campoNome > 0 and campo == campoNome and wt == 2:
      let s = lerSlice(buf, pos)
      if res.filename.len == 0 or campo == 8: res.filename = s
    elif campoCtx > 0 and campo == campoCtx and wt == 2: res.ctx = decodificarContextInfo(lerSlice(buf, pos))
    else: pularCampo(buf, pos, wt)

proc decodificarSticker(buf: string): PbE2EMessage =
  ## StickerMessage (campo 26): 5=mimetype, 17=contextInfo, 22=accessibilityLabel, 26=audioMessage.
  var mime, acessLab, audSlice = ""
  var ctx: PbQuotedCtx
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 5:
      if wt == 2: mime = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    of 17:
      if wt == 2: ctx = decodificarContextInfo(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt)
    of 22:
      if wt == 2: acessLab = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    of 26:
      if wt == 2: audSlice = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)
  if audSlice.len > 0:
    decodificarMediaCampos(audSlice, result, 2, 0, 4, 5, 6, 0, 17)
    result.kind = "audio_sticker"
    if result.mimetype.len == 0: result.mimetype = "audio/ogg; codecs=opus"
    if acessLab.len > 0: result.caption = acessLab
    addMsgField(result.audioMsgRaw, 8, audSlice)
  else:
    result.kind = "sticker"
    result.mimetype = if mime.len > 0: mime else: "image/webp"
  result.ctx = ctx

proc decodificarExtendedText(buf: string): PbE2EMessage =
  result.kind = "chat"
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt == 2: result.text = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    of 6:
      if wt == 2: result.tituloLink = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    of 17:
      if wt == 2: result.ctx = decodificarContextInfo(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

proc decodificarReaction(buf: string): PbE2EMessage =
  result.kind = "reaction"
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt == 2:
        let k = decodificarMessageKey(lerSlice(buf, pos))
        result.targetId = k.id
        result.targetFromMe = k.fromMe
        result.targetChat = k.remoteJid
      else: pularCampo(buf, pos, wt)
    of 2:
      if wt == 2: result.text = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

proc decodificarPinInChat(buf: string, res: var PbE2EMessage) =
  ## PinInChatMessage: 1 key, 2 type (1 PIN_FOR_ALL / 2 UNPIN_FOR_ALL), 3 senderTimestampMS.
  res.kind = "pin"
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt == 2:
        let k = decodificarMessageKey(lerSlice(buf, pos))
        res.targetId = k.id
        res.targetFromMe = k.fromMe
        res.targetChat = k.remoteJid
      else: pularCampo(buf, pos, wt)
    of 2:
      if wt == 0: res.pinTipo = int(lerVarint(buf, pos)) else: pularCampo(buf, pos, wt)
    of 3:
      if wt == 0: res.pinTsMs = int64(lerVarint(buf, pos)) else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

proc duracaoAddOn(buf: string): int64 =
  ## MessageContextInfo.messageAddOnDurationInSecs (campo 5).
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    if campo == 5 and wt == 0: result = int64(lerVarint(buf, pos))
    else: pularCampo(buf, pos, wt)

proc decodificarProtocol(buf: string): PbE2EMessage =
  var protoType = -1
  var kId, kRemote: string
  var kFromMe = false
  var editedText = ""
  var tempSeg, tempTs: int64
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 4:
      if wt == 0: tempSeg = int64(lerVarint(buf, pos)) else: pularCampo(buf, pos, wt)
    of 5:
      if wt == 0: tempTs = cast[int64](lerVarint(buf, pos)) else: pularCampo(buf, pos, wt)
    of 1:
      if wt == 2:
        let k = decodificarMessageKey(lerSlice(buf, pos))
        kId = k.id; kRemote = k.remoteJid; kFromMe = k.fromMe
      else: pularCampo(buf, pos, wt)
    of 2:
      if wt == 0: protoType = int(lerVarint(buf, pos)) else: pularCampo(buf, pos, wt)
    of 14:
      if wt == 2:
        let em = decodificarE2EMessage(lerSlice(buf, pos))
        editedText = if em.text.len > 0: em.text else: em.caption
      else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)
  if protoType == 0:
    result.kind = "protocol_revoke"
    result.targetId = kId; result.targetChat = kRemote; result.targetFromMe = kFromMe
  elif protoType == 14:
    result.kind = "protocol_edit"
    result.targetId = kId; result.targetChat = kRemote; result.targetFromMe = kFromMe
    result.text = editedText
  else:
    result.kind = "protocol"
    if protoType == 3:            # EPHEMERAL_SETTING
      result.ehTemporarias = true
      result.temporariasSeg = tempSeg
      result.temporariasTs = tempTs

proc textoCampos(buf: string, campos: openArray[int]): seq[string] =
  ## Strings (wire 2) dos campos pedidos, na ordem da lista.
  var achados = initTable[int, string]()
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    if wt == 2 and campo in campos and not achados.hasKey(campo):
      achados[campo] = lerSlice(buf, pos)
    else: pularCampo(buf, pos, wt)
  for c in campos:
    let s = achados.getOrDefault(c, "").strip()
    if s.len > 0: result.add s

proc subMsg(buf: string, alvo: int): string =
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    if campo == alvo and wt == 2: return lerSlice(buf, pos)
    pularCampo(buf, pos, wt)

proc textoHsm(buf: string): string =
  ## HighlyStructuredMessage: hydratedHsm = 9 (TemplateMessage); fallbackLg = 4 não é texto útil.
  let hyd = subMsg(buf, 9)
  if hyd.len > 0:
    let h4 = subMsg(hyd, 2)
    if h4.len > 0: return textoCampos(h4, [2, 6, 7]).join("\n")
  ""

proc textoInterativo(buf: string): string =
  ## InteractiveMessage: header(1).title(1), body(2).text(1), footer(3).text(1).
  var partes: seq[string]
  for (c, sub) in [(1, 1), (2, 1), (3, 1)]:
    let m = subMsg(buf, c)
    if m.len > 0: partes.add textoCampos(m, [sub])
  partes.join("\n")

proc textoTemplate(buf: string): string =
  ## TemplateMessage: hydratedFourRowTemplate = 2 (título 2, conteúdo 6, rodapé 7),
  ## fourRowTemplate = 1 (conteúdo 6 = HSM), interactiveMessageTemplate = 5.
  let h4 = subMsg(buf, 2)
  if h4.len > 0:
    let t = textoCampos(h4, [2, 6, 7]).join("\n")
    if t.len > 0: return t
  let f4 = subMsg(buf, 1)
  if f4.len > 0:
    let c = subMsg(f4, 6)
    if c.len > 0:
      let t = textoHsm(c)
      if t.len > 0: return t
  let im = subMsg(buf, 5)
  if im.len > 0: return textoInterativo(im)
  ""

proc textoRespostaIA*(buf: string): string =
  ## AIRichResponseMessage (resposta da Meta IA): submessages = 2, cada uma com texto (3), imagem com
  ## legenda (4 → 2), código (5 → blocos 2 → conteúdo 2) ou tabela (6 → título 2, linhas 1 → itens 1).
  ## Vira texto simples, na ordem, para o leitor de tela ler como qualquer mensagem.
  var partes: seq[string]
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    if campo != 2 or wt != 2:
      pularCampo(buf, pos, wt)
      continue
    let sub = lerSlice(buf, pos)
    var p2 = 0
    var c2, w2: int
    while lerTag(sub, p2, c2, w2):
      if w2 != 2:
        pularCampo(sub, p2, w2)
        continue
      let corpo = lerSlice(sub, p2)
      case c2
      of 3: partes.add corpo
      of 4: partes.add textoCampos(corpo, [2])
      of 5:
        var p3 = 0
        var c3, w3: int
        while lerTag(corpo, p3, c3, w3):
          if c3 == 2 and w3 == 2: partes.add textoCampos(lerSlice(corpo, p3), [2])
          else: pularCampo(corpo, p3, w3)
      of 6:
        var p3 = 0
        var c3, w3: int
        while lerTag(corpo, p3, c3, w3):
          if c3 == 2 and w3 == 2: partes.add lerSlice(corpo, p3)
          elif c3 == 1 and w3 == 2:
            let linha = lerSlice(corpo, p3)
            var itens: seq[string]
            var p4 = 0
            var c4, w4: int
            while lerTag(linha, p4, c4, w4):
              if c4 == 1 and w4 == 2: itens.add lerSlice(linha, p4)
              else: pularCampo(linha, p4, w4)
            partes.add itens.join(" | ")
          else: pularCampo(corpo, p3, w3)
      else: discard
  var limpas: seq[string]
  for p in partes:
    let t = p.strip()
    if t.len > 0: limpas.add t
  limpas.join("\n")

proc decodificarCriacaoEnquete(buf: string, res: var PbE2EMessage) =
  ## PollCreationMessage: name (2), options (3, com optionName 1) e selectableOptionsCount (4; 0 = várias).
  var pos = 0
  var campo, wt: int
  res.pollOpcoes = @[]
  while lerTag(buf, pos, campo, wt):
    case campo
    of 2:
      if wt == 2: res.text = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    of 3:
      if wt == 2:
        let sub = lerSlice(buf, pos)
        var p2 = 0
        var c2, w2: int
        var nome = ""
        while lerTag(sub, p2, c2, w2):
          if c2 == 1 and w2 == 2: nome = lerSlice(sub, p2)
          else: pularCampo(sub, p2, w2)
        res.pollOpcoes.add nome
      else: pularCampo(buf, pos, wt)
    of 4:
      if wt == 0: res.pollMax = int(lerVarint(buf, pos)) else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

proc decodificarContato(buf: string): PbContato =
  ## ContactMessage: displayName (1) e vcard (16).
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    if campo == 1 and wt == 2: result.nome = lerSlice(buf, pos)
    elif campo == 16 and wt == 2: result.vcard = lerSlice(buf, pos)
    else: pularCampo(buf, pos, wt)

proc decodificarContatos(buf: string, varios: bool, res: var PbE2EMessage) =
  ## ContactMessage ou, com `varios`, ContactsArrayMessage (contacts = 2).
  res.contatos = @[]
  res.ctx = PbQuotedCtx()
  if not varios: res.contatos.add decodificarContato(buf)
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    if varios and campo == 2 and wt == 2: res.contatos.add decodificarContato(lerSlice(buf, pos))
    elif campo == 17 and wt == 2: res.ctx = decodificarContextInfo(lerSlice(buf, pos))
    else: pularCampo(buf, pos, wt)
  var nomes: seq[string]
  for c in res.contatos:
    if c.nome.strip().len > 0: nomes.add c.nome.strip()
  res.text = nomes.join(", ")

proc decodificarIdChaveAgendada(buf: string): string =
  ## ConditionalRevealMessage: revealKeyID = 4 (o conteúdo, cifrado, quem abre é a DLL).
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    if campo == 4 and wt == 2: result = lerSlice(buf, pos)
    else: pularCampo(buf, pos, wt)

proc decodificarE2EMessage*(buf: string): PbE2EMessage {.gcsafe.} =
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt == 2:
        result.kind = "chat"
        result.text = lerSlice(buf, pos)
      else: pularCampo(buf, pos, wt)
    of 3:
      if wt == 2:
        result.kind = "image"
        decodificarMediaCampos(lerSlice(buf, pos), result, 2, 3, 5, 0, 0, 0, 17)
      else: pularCampo(buf, pos, wt)
    of 120:
      if wt == 2:
        result.kind = "agendada"
        result.targetId = decodificarIdChaveAgendada(lerSlice(buf, pos))
      else: pularCampo(buf, pos, wt)
    of 4, 13:
      if wt == 2:
        result.kind = "contact"
        decodificarContatos(lerSlice(buf, pos), campo == 13, result)
      else: pularCampo(buf, pos, wt)
    of 5, 18:
      if wt == 2:
        result.kind = "location"
        pularCampo(buf, pos, wt)
      else: pularCampo(buf, pos, wt)
    of 6:
      if wt == 2: result = decodificarExtendedText(lerSlice(buf, pos))
      else: pularCampo(buf, pos, wt)
    of 7:
      if wt == 2:
        result.kind = "document"
        decodificarMediaCampos(lerSlice(buf, pos), result, 2, 20, 5, 0, 0, 8, 17)
      else: pularCampo(buf, pos, wt)
    of 8:
      if wt == 2:
        decodificarMediaCampos(lerSlice(buf, pos), result, 2, 0, 4, 5, 6, 0, 17)
        result.kind = if result.ptt: "ptt" else: "audio"
      else: pularCampo(buf, pos, wt)
    of 9, 66:
      if wt == 2:
        result.kind = "video"
        decodificarMediaCampos(lerSlice(buf, pos), result, 2, 7, 4, 5, 0, 0, 17, campoGif = 8)  # 8 = gifPlayback
      else: pularCampo(buf, pos, wt)
    of 10:
      if wt == 2:
        result.kind = "call"
        pularCampo(buf, pos, wt)
      else: pularCampo(buf, pos, wt)
    of 12:
      if wt == 2: result = decodificarProtocol(lerSlice(buf, pos))
      else: pularCampo(buf, pos, wt)
    of 26:
      if wt == 2: result = decodificarSticker(lerSlice(buf, pos))
      else: pularCampo(buf, pos, wt)
    of 86:
      if wt == 2:
        result.kind = "sticker"
        result.mimetype = "image/webp"
        pularCampo(buf, pos, wt)
      else: pularCampo(buf, pos, wt)
    of 31:
      if wt == 2:
        let inner = decodificarDeviceSent(lerSlice(buf, pos))
        if inner.kind.len > 0 or inner.text.len > 0 or inner.caption.len > 0:
          result = inner
      else: pularCampo(buf, pos, wt)
    of 37, 40, 53, 55, 58, 59, 62, 67, 74, 104, 118, 134:   # 67/104: mensagens de robô (Meta IA)
      if wt == 2:
        let inner = decodificarFutureProof(lerSlice(buf, pos))
        if inner.kind.len > 0 or inner.text.len > 0 or inner.caption.len > 0:
          result = inner
      else: pularCampo(buf, pos, wt)
    of 46:
      if wt == 2: result = decodificarReaction(lerSlice(buf, pos))
      else: pularCampo(buf, pos, wt)
    of 63:
      # Sem `result = ...`: o prazo (campo 35) pode vir antes e não pode se perder.
      if wt == 2: decodificarPinInChat(lerSlice(buf, pos), result)
      else: pularCampo(buf, pos, wt)
    of 35:
      if wt == 2: result.pinSegundos = duracaoAddOn(lerSlice(buf, pos))
      else: pularCampo(buf, pos, wt)
    of 49, 60, 64, 111, 119:
      # PollCreationMessage (as versões 1, 2, 3, 5 e 6 têm o mesmo formato).
      if wt == 2:
        result.kind = "poll"
        decodificarCriacaoEnquete(lerSlice(buf, pos), result)
      else: pularCampo(buf, pos, wt)
    of 93:
      if wt == 2:
        result.kind = "poll"
        pularCampo(buf, pos, wt)
      else: pularCampo(buf, pos, wt)
    of 50:
      # PollUpdateMessage: um voto (cifrado). targetId = a enquete votada (pollCreationMessageKey).
      if wt == 2:
        result.kind = "poll_vote"
        let sub = lerSlice(buf, pos)
        var p2 = 0
        var c2, w2: int
        while lerTag(sub, p2, c2, w2):
          if c2 == 1 and w2 == 2:
            let k = decodificarMessageKey(lerSlice(sub, p2))
            result.targetId = k.id
            result.targetChat = k.remoteJid
            result.targetFromMe = k.fromMe
          else: pularCampo(sub, p2, w2)
      else: pularCampo(buf, pos, wt)
    of 14, 25, 36, 42, 45:
      # Mensagens de contas comerciais: HSM (14), template (25), lista (36), botões (42), interativa (45).
      if wt == 2:
        let sub = lerSlice(buf, pos)
        let t = case campo
                of 14: textoHsm(sub)
                of 25: textoTemplate(sub)
                of 36: textoCampos(sub, [1, 2, 7]).join("\n")
                of 42: textoCampos(sub, [1, 6, 7]).join("\n")
                else: textoInterativo(sub)
        result.kind = "chat"
        if t.len > 0: result.text = t
        elif result.text.len == 0: result.text = "Mensagem interativa"   # i18n-ok: canonical marker stored in the database
      else: pularCampo(buf, pos, wt)
    of 29, 39, 43, 48:
      if wt == 2:
        let sub = lerSlice(buf, pos)
        let t = case campo
                of 39: textoCampos(sub, [1, 5]).join("\n")
                of 48: (let b = subMsg(sub, 1); if b.len > 0: textoCampos(b, [1]).join("") else: "")
                else: textoCampos(sub, [2]).join("")
        result.kind = "chat"
        if t.len > 0: result.text = t
        elif result.text.len == 0: result.text = "Resposta selecionada"
      else: pularCampo(buf, pos, wt)
    of 28, 30, 38:
      if wt == 2:
        result.kind = "chat"
        if result.text.len == 0:
          result.text = case campo
                        of 28: "Convite para grupo"   # i18n-ok: canonical marker stored in the database
                        of 30: "Produto"
                        else: "Pedido"
        pularCampo(buf, pos, wt)
      else: pularCampo(buf, pos, wt)
    of 83:
      if wt == 2:
        result.kind = "chat"
        if result.text.len == 0: result.text = "Álbum de mídia"
        pularCampo(buf, pos, wt)
      else: pularCampo(buf, pos, wt)
    of 97:
      # Resposta da Meta IA (richResponseMessage): texto, código e tabelas viram texto simples.
      if wt == 2:
        let t = textoRespostaIA(lerSlice(buf, pos))
        if t.len > 0:
          result.kind = "chat"
          result.text = t
      else: pularCampo(buf, pos, wt)
    of 75:
      if wt == 2:
        result.kind = "chat"
        result.text = "Evento"
        pularCampo(buf, pos, wt)
      else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

proc extrairRawMidia(msg: PbE2EMessage, slice: string): string =
  if msg.kind == "audio_sticker" and msg.audioMsgRaw.len > 0:
    msg.audioMsgRaw
  elif msg.kind in ["ptt", "audio", "image", "video", "document", "sticker", "contact"]:
    slice
  else:
    ""

proc reciboComLeitura(buf: string): bool =
  ## UserReceipt: readTimestamp (3) ou playedTimestamp (4) preenchido = lida/reproduzida.
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    if campo in [3, 4] and wt == 0:
      if lerVarint(buf, pos) > 0'u64: return true
    else: pularCampo(buf, pos, wt)


proc decodificarVotoHistorico*(buf: string): PbVotoHistorico =
  ## PollUpdate: pollUpdateMessageKey (1, quem votou) e vote (2: PollVoteMessage, selectedOptions 1).
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt == 2:
        let k = decodificarMessageKey(lerSlice(buf, pos))
        result.remoteJid = k.remoteJid
        result.participant = k.participant
        result.fromMe = k.fromMe
      else: pularCampo(buf, pos, wt)
    of 2:
      if wt == 2:
        let sub = lerSlice(buf, pos)
        var p2 = 0
        var c2, w2: int
        while lerTag(sub, p2, c2, w2):
          if c2 == 1 and w2 == 2: result.opcoes.add lerSlice(sub, p2)
          else: pularCampo(sub, p2, w2)
      else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

proc decodificarWebMessage(buf: string): PbWebMessage =
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 45:
      if wt == 2: result.pollVotos.add decodificarVotoHistorico(lerSlice(buf, pos))
      else: pularCampo(buf, pos, wt)
    of 1:
      if wt == 2:
        let k = decodificarMessageKey(lerSlice(buf, pos))
        result.remoteJid = k.remoteJid
        result.fromMe = k.fromMe
        result.id = k.id
        result.participant = k.participant
      else: pularCampo(buf, pos, wt)
    of 2:
      if wt == 2:
        let slice = lerSlice(buf, pos)
        result.msg = decodificarE2EMessage(slice)
        result.rawE2E = extrairRawMidia(result.msg, slice)
      else: pularCampo(buf, pos, wt)
    of 3:
      if wt == 0: result.timestamp = int64(lerVarint(buf, pos))
      else: pularCampo(buf, pos, wt)
    of 4:
      if wt == 0:
        result.status = int32(lerVarint(buf, pos))
        result.hasStatus = true
      else: pularCampo(buf, pos, wt)
    of 5:
      if wt == 2 and result.participant.len == 0: result.participant = lerSlice(buf, pos)
      else: pularCampo(buf, pos, wt)
    of 6:
      if wt == 0:
        let ts2 = int64(lerVarint(buf, pos))
        if result.timestamp == 0 and ts2 > 0: result.timestamp = ts2
      else: pularCampo(buf, pos, wt)
    of 19:
      if wt == 2: result.pushname = lerSlice(buf, pos)
      else: pularCampo(buf, pos, wt)
    of 37:
      if wt == 2: result.verifiedBizName = lerSlice(buf, pos)
      else: pularCampo(buf, pos, wt)
    of 16:
      # ignore: no lote INITIAL_STATUS_V3 do pareamento é o único sinal de Status já visto no celular.
      if wt == 0: result.statusVisto = result.statusVisto or lerVarint(buf, pos) != 0
      else: pularCampo(buf, pos, wt)
    of 48:
      if wt == 0: result.statusVisto = result.statusVisto or lerVarint(buf, pos) != 0
      else: pularCampo(buf, pos, wt)
    of 40:
      if wt == 2:
        if reciboComLeitura(lerSlice(buf, pos)): result.statusVisto = true
      else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

proc decodificarHistorySyncMsg(buf: string): PbWebMessage =
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt == 2: return decodificarWebMessage(lerSlice(buf, pos))
      else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

proc decodificarConversation(buf: string): PbConversation =
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt == 2: result.id = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    of 2:
      if wt == 2: result.messages.add decodificarHistorySyncMsg(lerSlice(buf, pos))
      else: pularCampo(buf, pos, wt)
    of 5:
      if wt == 0: result.lastMsgTimestamp = lerVarint(buf, pos) else: pularCampo(buf, pos, wt)
    of 6:
      if wt == 0: result.unreadCount = uint32(lerVarint(buf, pos)) else: pularCampo(buf, pos, wt)
    of 9:
      if wt == 0: result.ephemeralExpiration = uint32(lerVarint(buf, pos)) else: pularCampo(buf, pos, wt)
    of 10:
      if wt == 0: result.ephemeralSettingTimestamp = cast[int64](lerVarint(buf, pos)) else: pularCampo(buf, pos, wt)
    of 12:
      if wt == 0: result.conversationTimestamp = lerVarint(buf, pos) else: pularCampo(buf, pos, wt)
    of 13:
      if wt == 2: result.name = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    of 16:
      if wt == 0: result.archived = lerVarint(buf, pos) != 0 else: pularCampo(buf, pos, wt)
    of 19:
      if wt == 0: result.markedAsUnread = lerVarint(buf, pos) != 0 else: pularCampo(buf, pos, wt)
    of 24:
      if wt == 0: result.pinned = uint32(lerVarint(buf, pos)) else: pularCampo(buf, pos, wt)
    of 25:
      if wt == 0: result.muteEndTime = lerVarint(buf, pos) else: pularCampo(buf, pos, wt)
    of 35:
      if wt == 0: result.isParentGroup = lerVarint(buf, pos) != 0 else: pularCampo(buf, pos, wt)
    of 36:
      if wt == 0: result.isDefaultSubgroup = lerVarint(buf, pos) != 0 else: pularCampo(buf, pos, wt)
    of 37:
      if wt == 2: result.parentGroupId = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    of 38:
      if wt == 2: result.displayName = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    of 39:
      if wt == 2: result.pnJid = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    of 42:
      if wt == 2: result.lidJid = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    of 46:
      if wt == 0: result.locked = lerVarint(buf, pos) != 0 else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

proc decodificarPushname(buf: string): PbPushname =
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt == 2: result.id = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    of 2:
      if wt == 2: result.pushname = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

proc decodificarPnLidMap(buf: string): PbPnLidMap =
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt == 2: result.pnJid = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    of 2:
      if wt == 2: result.lidJid = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

proc decodificarInlineContact(buf: string): PbInlineContact =
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt == 2: result.pnJid = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    of 2:
      if wt == 2: result.lidJid = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    of 3:
      if wt == 2: result.fullName = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    of 4:
      if wt == 2: result.firstName = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

proc decodificarHistorySyncInner(buf: string): PbHistorySync =
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt == 0: result.syncType = int32(lerVarint(buf, pos)) else: pularCampo(buf, pos, wt)
    of 2:
      if wt == 2: result.conversations.add decodificarConversation(lerSlice(buf, pos))
      else: pularCampo(buf, pos, wt)
    of 3:
      if wt == 2: result.statusMsgs.add decodificarWebMessage(lerSlice(buf, pos))
      else: pularCampo(buf, pos, wt)
    of 5:
      if wt == 0: result.chunkOrder = uint32(lerVarint(buf, pos))
      else: pularCampo(buf, pos, wt)
    of 6:
      if wt == 0:
        result.progress = uint32(lerVarint(buf, pos))
        result.hasProgress = true
      else: pularCampo(buf, pos, wt)
    of 7:
      if wt == 2: result.pushnames.add decodificarPushname(lerSlice(buf, pos))
      else: pularCampo(buf, pos, wt)
    of 15:
      if wt == 2: result.pnToLidMappings.add decodificarPnLidMap(lerSlice(buf, pos))
      else: pularCampo(buf, pos, wt)
    of 20:
      if wt == 2: result.inlineContacts.add decodificarInlineContact(lerSlice(buf, pos))
      else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

proc decodificarHistorySyncEvent*(buf: string): PbHistorySync =
  ## HistorySync (Neonize event wrapper): campo 1 = Data (WAWebProtobufsHistorySync.HistorySync)
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt == 2: return decodificarHistorySyncInner(lerSlice(buf, pos))
      else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

proc decodificarMessageSource(buf: string): PbMessageSource =
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt == 2: result.chat = decodificarJid(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt)
    of 2:
      if wt == 2: result.sender = decodificarJid(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt)
    of 3:
      if wt == 0: result.isFromMe = lerVarint(buf, pos) != 0 else: pularCampo(buf, pos, wt)
    of 4:
      if wt == 0: result.isGroup = lerVarint(buf, pos) != 0 else: pularCampo(buf, pos, wt)
    of 6:
      if wt == 2: result.senderAlt = decodificarJid(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt)
    of 7:
      if wt == 2: result.recipientAlt = decodificarJid(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

proc nomeDeVnameDetails(buf: string): string =
  ## VerifiedNameCertificate.Details: verifiedName = campo 4.
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    if campo == 4 and wt == 2: result = lerSlice(buf, pos)
    else: pularCampo(buf, pos, wt)

proc decodificarVerifiedName(buf: string): string =
  ## Neonize VerifiedName: Certificate = 1 (details em bytes no campo 1), Details = 2.
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    if campo == 2 and wt == 2:
      let n = nomeDeVnameDetails(lerSlice(buf, pos))
      if n.len > 0: result = n
    elif campo == 1 and wt == 2:
      let cert = lerSlice(buf, pos)
      var p2 = 0
      var c2, w2: int
      while lerTag(cert, p2, c2, w2):
        if c2 == 1 and w2 == 2:
          let n = nomeDeVnameDetails(lerSlice(cert, p2))
          if n.len > 0 and result.len == 0: result = n
        else: pularCampo(cert, p2, w2)
    else: pularCampo(buf, pos, wt)

proc codificarJidArray*(jids: openArray[PbJid]): string =
  ## Neonize JIDArray: repeated JID JIDS = 1.
  for j in jids: addMsgField(result, 1, codificarJid(j))

proc decodificarStrCampoN(buf: string, alvo: int): string =
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    if campo == alvo and wt == 2: return lerSlice(buf, pos)
    pularCampo(buf, pos, wt)

proc decodificarNomesVerificados*(buf: string): seq[(PbJid, string)] =
  ## GetUserInfoReturnFunction: UsersInfo = 1 (JID = 1, UserInfo = 2 → VerifiedName = 1).
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    if campo == 1 and wt == 2:
      let item = lerSlice(buf, pos)
      var jid: PbJid
      var nome = ""
      var p2 = 0
      var c2, w2: int
      while lerTag(item, p2, c2, w2):
        if c2 == 1 and w2 == 2: jid = decodificarJid(lerSlice(item, p2))
        elif c2 == 2 and w2 == 2:
          let vn = subMsg(lerSlice(item, p2), 1)
          if vn.len > 0: nome = decodificarVerifiedName(vn).strip()
        else: pularCampo(item, p2, w2)
      if jid.user.len > 0 and nome.len > 0: result.add (jid, nome)
    else: pularCampo(buf, pos, wt)

proc decodificarRecados*(buf: string): seq[tuple[jid: PbJid, recado: string]] =
  ## GetUserInfoReturnFunction: UsersInfo = 1 (JID = 1, UserInfo = 2 → Status = 2, o recado/"sobre").
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    if campo == 1 and wt == 2:
      let item = lerSlice(buf, pos)
      var jid: PbJid
      var recado = ""
      var p2 = 0
      var c2, w2: int
      while lerTag(item, p2, c2, w2):
        if c2 == 1 and w2 == 2: jid = decodificarJid(lerSlice(item, p2))
        elif c2 == 2 and w2 == 2: recado = decodificarStrCampoN(lerSlice(item, p2), 2).strip()
        else: pularCampo(item, p2, w2)
      if jid.user.len > 0: result.add (jid: jid, recado: recado)
    else: pularCampo(buf, pos, wt)

proc decodificarMessageInfo(buf: string): PbMessageInfo =
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt == 2: result.source = decodificarMessageSource(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt)
    of 2:
      if wt == 2: result.id = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    of 4:
      if wt == 2: result.msgType = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    of 5:
      if wt == 2: result.pushname = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    of 6:
      if wt == 0: result.timestamp = cast[int64](lerVarint(buf, pos)) else: pularCampo(buf, pos, wt)
    of 9:
      if wt == 2: result.mediaType = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    of 11:
      if wt == 2: result.verifiedName = decodificarVerifiedName(lerSlice(buf, pos)).strip()
      else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

proc decodificarNeonizeMessage*(buf: string): PbNeonizeMessage =
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt == 2: result.info = decodificarMessageInfo(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt)
    of 2:
      if wt == 2:
        let slice = lerSlice(buf, pos)
        result.msg = decodificarE2EMessage(slice)
        result.rawE2E = extrairRawMidia(result.msg, slice)
      else: pularCampo(buf, pos, wt)
    of 9:
      if wt == 0: result.isEdit = lerVarint(buf, pos) != 0 else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

proc decodificarReceipt*(buf: string): PbReceipt =
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt == 2: result.source = decodificarMessageSource(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt)
    of 2:
      if wt == 2: result.messageIds.add lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    of 3:
      if wt == 0: result.timestamp = cast[int64](lerVarint(buf, pos)) else: pularCampo(buf, pos, wt)
    of 4:
      if wt == 0: result.receiptType = int32(lerVarint(buf, pos)) else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

proc midiaTemEndereco*(raw: string, prof = 0): bool =
  ## waE2E.Message com mídia: true se a mídia tem url (1) ou directPath. Sem os dois a DLL responde
  ## "no url present" e nenhuma nova tentativa resolve (o WhatsApp nunca mandou o endereço).
  ## Sem mídia reconhecida devolve true: quem decide é a DLL.
  if prof > 4: return true
  var pos = 0
  var campo, wt: int
  while lerTag(raw, pos, campo, wt):
    if wt != 2:
      pularCampo(raw, pos, wt)
      continue
    let dp = case campo
             of 3: 11          # imageMessage
             of 7: 10          # documentMessage
             of 8: 9           # audioMessage
             of 9, 66: 13      # videoMessage / ptvMessage
             of 26: 8          # stickerMessage
             else: 0
    let sub = lerSlice(raw, pos)
    if dp > 0:
      var p2 = 0
      var c2, w2: int
      while lerTag(sub, p2, c2, w2):
        if w2 == 2 and (c2 == 1 or c2 == dp):
          if lerSlice(sub, p2).len > 0: return true
        else: pularCampo(sub, p2, w2)
      return false
    if campo in [37, 40, 53, 55, 58, 59, 62, 74, 118, 134]:   # FutureProofMessage { message = 1 }
      var p2 = 0
      var c2, w2: int
      while lerTag(sub, p2, c2, w2):
        if c2 == 1 and w2 == 2: return midiaTemEndereco(lerSlice(sub, p2), prof + 1)
        pularCampo(sub, p2, w2)
  true

type PbChatPresence* = object
  chat*, remetente*: PbJid
  deMim*: bool
  estado*: int              ## 1 = escrevendo (COMPOSING), 2 = parou (PAUSED)
  midia*: int               ## 1 = texto, 2 = áudio

proc decodificarChatPresence*(buf: string): PbChatPresence =
  ## Neonize.ChatPresence (evento 19): MessageSource=1 (Chat=1, Sender=2, IsFromMe=3), State=2, Media=3.
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt != 2:
        pularCampo(buf, pos, wt)
        continue
      let src = lerSlice(buf, pos)
      var p2 = 0
      var c2, w2: int
      while lerTag(src, p2, c2, w2):
        case c2
        of 1:
          if w2 == 2: result.chat = decodificarJid(lerSlice(src, p2)) else: pularCampo(src, p2, w2)
        of 2:
          if w2 == 2: result.remetente = decodificarJid(lerSlice(src, p2)) else: pularCampo(src, p2, w2)
        of 3:
          if w2 == 0: result.deMim = lerVarint(src, p2) != 0 else: pularCampo(src, p2, w2)
        else: pularCampo(src, p2, w2)
    of 2:
      if wt == 0: result.estado = int(lerVarint(buf, pos)) else: pularCampo(buf, pos, wt)
    of 3:
      if wt == 0: result.midia = int(lerVarint(buf, pos)) else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

type PbPresence* = object
  de*: PbJid
  indisponivel*: bool
  lastSeen*: int64          ## Unix (s); 0 quando online ou escondido pela privacidade

proc decodificarAvisoAgendada*(buf: string): tuple[rkid, erro: string] =
  ## Evento 100 (litezapp_agendar.go): StringValue "rkid \x1f erro"; erro vazio = a agendada saiu.
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    if campo == 1 and wt == 2:
      let f = lerSlice(buf, pos).split('\x1f', 1)
      result.rkid = f[0]
      if f.len > 1: result.erro = f[1]
    else: pularCampo(buf, pos, wt)

proc decodificarAgendadaRevelada*(buf: string): tuple[rkid, chave: string, quando: int64] =
  ## Evento 101 (litezapp_agendar.go): StringValue "rkid \x1f chave em base64 \x1f hora unix".
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    if campo == 1 and wt == 2:
      let f = lerSlice(buf, pos).split('\x1f')
      if f.len == 3: result = (f[0], f[1], (try: parseBiggestInt(f[2]).int64 except ValueError: 0'i64))
    else: pularCampo(buf, pos, wt)

proc decodificarPresence*(buf: string): PbPresence =
  ## Neonize.Presence (evento 20): From=1, Unavailable=2, LastSeen=3.
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt == 2: result.de = decodificarJid(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt)
    of 2:
      if wt == 0: result.indisponivel = lerVarint(buf, pos) != 0 else: pularCampo(buf, pos, wt)
    of 3:
      if wt == 0: result.lastSeen = cast[int64](lerVarint(buf, pos)) else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

proc decodificarJidCampo1*(buf: string): PbJid =
  ## ChatDelete (51) e ChatClear (54) têm campo 1 = JID.
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    if campo == 1 and wt == 2: return decodificarJid(lerSlice(buf, pos))
    else: pularCampo(buf, pos, wt)

proc decodificarActionBool(buf: string): tuple[flag: bool, ts: int64] =
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt == 0: result.flag = lerVarint(buf, pos) != 0 else: pularCampo(buf, pos, wt)
    of 2:
      if wt == 0: result.ts = cast[int64](lerVarint(buf, pos)) else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

proc decodificarChatEstadoEv*(buf: string): PbChatEstadoEv =
  ## ChatArchive (46), ChatPin (47), ChatMute (48), ChatMarkAsRead (49): 1=JID, 3=Action.
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt == 2: result.jid = decodificarJid(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt)
    of 3:
      if wt == 2:
        let a = decodificarActionBool(lerSlice(buf, pos))
        result.flag = a.flag
        result.muteEndTimestamp = a.ts
      else: pularCampo(buf, pos, wt)
    of 4:
      if wt == 0: result.doSyncCompleto = lerVarint(buf, pos) != 0 else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

proc decodificarMsgDeleteForMe*(buf: string): PbMsgDeleteForMe =
  ## MessageDeleteForMe (52): 1=ChatJID, 4=MessageID.
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt == 2: result.chatJid = decodificarJid(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt)
    of 4:
      if wt == 2: result.msgId = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

proc decodificarBoolCampo1(buf: string): bool =
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    if campo == 1 and wt == 0: result = lerVarint(buf, pos) != 0
    else: pularCampo(buf, pos, wt)

proc decodificarStrCampo1(buf: string): string =
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    if campo == 1 and wt == 2: return lerSlice(buf, pos)
    else: pularCampo(buf, pos, wt)

proc decodificarGroupParticipant(buf: string): PbGroupParticipant =
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt == 2: result.jid = decodificarJid(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt)
    of 2:
      if wt == 2: result.lid = decodificarJid(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt)
    of 3:
      if wt == 2: result.phoneNumber = decodificarJid(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt)
    of 4:
      if wt == 0: result.isAdmin = lerVarint(buf, pos) != 0 else: pularCampo(buf, pos, wt)
    of 5:
      if wt == 0: result.isSuperAdmin = lerVarint(buf, pos) != 0 else: pularCampo(buf, pos, wt)
    of 6:
      if wt == 2: result.displayName = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    of 7:
      if wt == 0: result.erro = int(cast[int32](uint32(lerVarint(buf, pos) and 0xFFFFFFFF'u64))) else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

proc decodificarGroupTopic(buf: string): tuple[texto, id: string] =
  ## GroupTopic: Topic = 1, TopicID = 2 (TopicDeleted = 5 vem junto do texto vazio).
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    if campo == 1 and wt == 2: result.texto = lerSlice(buf, pos)
    elif campo == 2 and wt == 2: result.id = lerSlice(buf, pos)
    else: pularCampo(buf, pos, wt)

proc decodificarEphemeral(buf: string): uint32 =
  ## GroupEphemeral: IsEphemeral = 1, DisappearingTimer = 2 (segundos).
  var pos = 0
  var campo, wt: int
  var ativo = false
  var timer = 0'u32
  while lerTag(buf, pos, campo, wt):
    if campo == 1 and wt == 0: ativo = lerVarint(buf, pos) != 0
    elif campo == 2 and wt == 0: timer = uint32(lerVarint(buf, pos))
    else: pularCampo(buf, pos, wt)
  if ativo: timer else: 0'u32

proc decodificarGroupInfo(buf: string): PbGroupInfo =
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt == 2: result.jid = decodificarJid(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt)
    of 4:
      if wt == 2: result.name = decodificarStrCampo1(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt)
    of 5:
      if wt == 2:
        let t = decodificarGroupTopic(lerSlice(buf, pos))
        result.topic = t.texto
        result.topicId = t.id
        result.temTopico = true
      else: pularCampo(buf, pos, wt)
    of 8:
      if wt == 2: result.ephemeralTimer = decodificarEphemeral(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt)
    of 6:
      if wt == 2: result.isLocked = decodificarBoolCampo1(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt)
    of 7:
      if wt == 2: result.isAnnounce = decodificarBoolCampo1(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt)
    of 10:
      if wt == 2: result.isParent = decodificarBoolCampo1(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt)
    of 11:
      if wt == 2: result.linkedParentJid = decodificarJid(decodificarStrCampo1(lerSlice(buf, pos))) else: pularCampo(buf, pos, wt)
    of 12:
      if wt == 2: result.isDefaultSubGroup = decodificarBoolCampo1(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt)
    of 15:
      if wt == 2: result.participants.add decodificarGroupParticipant(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

proc decodificarJoinedGroupsRet*(buf: string): PbJoinedGroupsRet =
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt == 2: result.groups.add decodificarGroupInfo(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt)
    of 2:
      if wt == 2: result.erro = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

proc decodificarGetGroupInfoRet*(buf: string): tuple[info: PbGroupInfo, erro: string] =
  ## GetGroupInfoReturnFunction: GroupInfo = 1, Error = 2.
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    if campo == 1 and wt == 2: result.info = decodificarGroupInfo(lerSlice(buf, pos))
    elif campo == 2 and wt == 2: result.erro = lerSlice(buf, pos)
    else: pularCampo(buf, pos, wt)

proc decodificarUpdateParticipantsRet*(buf: string): tuple[falhas: seq[tuple[jid: PbJid, codigo: int]], erro: string] =
  ## UpdateGroupParticipantsReturnFunction: Error = 1, participants = 2 (GroupParticipant: JID = 1,
  ## PhoneNumber = 3, Error = 7). Error != 0 num participante = a mudança não valeu para ele (403 privacidade,
  ## 408 saiu há pouco, 409 já está no grupo...).
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    if campo == 1 and wt == 2: result.erro = lerSlice(buf, pos)
    elif campo == 2 and wt == 2:
      let item = lerSlice(buf, pos)
      var jid, fone: PbJid
      var codigo = 0
      var p2 = 0
      var c2, w2: int
      while lerTag(item, p2, c2, w2):
        if c2 == 1 and w2 == 2: jid = decodificarJid(lerSlice(item, p2))
        elif c2 == 3 and w2 == 2: fone = decodificarJid(lerSlice(item, p2))
        elif c2 == 7 and w2 == 0: codigo = int(cast[int32](uint32(lerVarint(item, p2) and 0xFFFFFFFF'u64)))
        else: pularCampo(item, p2, w2)
      if codigo != 0: result.falhas.add (jid: (if fone.user.len > 0: fone else: jid), codigo: codigo)
    else: pularCampo(buf, pos, wt)

proc decodificarStrErro*(buf: string, campoTexto, campoErro: int): tuple[texto, erro: string] =
  ## Retornos simples "texto + erro" (GetGroupInviteLinkReturnFunction: InviteLink = 1, Error = 2).
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    if campo == campoTexto and wt == 2: result.texto = lerSlice(buf, pos)
    elif campo == campoErro and wt == 2: result.erro = lerSlice(buf, pos)
    else: pularCampo(buf, pos, wt)

proc decodificarProfilePictureRet*(buf: string): tuple[url, erro: string] =
  ## GetProfilePictureReturnFunction: Picture = 1 (ProfilePictureInfo: URL = 1), Error = 2.
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    if campo == 1 and wt == 2: result.url = decodificarStrCampo1(lerSlice(buf, pos))
    elif campo == 2 and wt == 2: result.erro = lerSlice(buf, pos)
    else: pularCampo(buf, pos, wt)

proc codificarProfilePictureParams*(previa: bool): string =
  ## GetProfilePictureParams: Preview = 1 (false = foto em tamanho real).
  addBool(result, 1, previa)

proc codificarMensagemTexto*(texto: string, quotedId: string = "",
                             quotedTexto: string = "",
                             quotedParticipant: string = "",
                             quotedRemoteJid: string = "",
                             mentionedJids: seq[string] = @[],
                             quotedMsgRaw: string = ""): string =
  ## Codifica `waE2E.Message` como texto simples (`conversation=1`) ou com resposta/menções (`extendedTextMessage=6`).
  ## quotedMsgRaw: a mensagem citada original (mídia com prévia, legenda, duração); senão vai só o texto.
  ## quotedRemoteJid: só quando a citada é de OUTRA conversa (ex.: responder em particular a um grupo).
  result = ""
  if quotedId.len == 0 and mentionedJids.len == 0:
    addStr(result, 1, texto)
    return

  var ctx = ""
  if quotedId.len > 0:
    addStr(ctx, 1, quotedId)
    if quotedParticipant.len > 0:
      addStr(ctx, 2, jidParaWhatsAppString(quotedParticipant))
    if quotedMsgRaw.len > 0:
      addMsgField(ctx, 3, quotedMsgRaw)
    else:
      var qMsg = ""
      addStr(qMsg, 1, quotedTexto)
      addMsgField(ctx, 3, qMsg)
    if quotedRemoteJid.len > 0:
      addStr(ctx, 4, jidParaWhatsAppString(quotedRemoteJid))
  for m in mentionedJids:
    let jw = jidParaWhatsAppString(m)
    if jw.len > 0:
      addStr(ctx, 15, jw)

  var ext = ""
  addStr(ext, 1, texto)
  addTag(ext, 17, 2)
  addVarint(ext, uint64(ctx.len))
  ext.add ctx

  addTag(result, 6, 2)
  addVarint(result, uint64(ext.len))
  result.add ext

type
  PbUploadRet* = object
    erro*, url*, directPath*, mediaKey*, fileEncSha256*, fileSha256*, sidecar*: string
    fileLength*: uint64

proc decodificarUploadRet*(buf: string): PbUploadRet =
  ## UploadReturnFunction: 1 = UploadResponse, 2 = Error.
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    if campo == 2 and wt == 2: result.erro = lerSlice(buf, pos)
    elif campo == 1 and wt == 2:
      let ur = lerSlice(buf, pos)
      var p2 = 0
      var c2, w2: int
      while lerTag(ur, p2, c2, w2):
        if w2 == 2 and c2 in [1, 2, 4, 5, 6, 8]:
          let v = lerSlice(ur, p2)
          case c2
          of 1: result.url = v
          of 2: result.directPath = v
          of 4: result.mediaKey = v
          of 5: result.fileEncSha256 = v
          of 8: result.sidecar = v
          else: result.fileSha256 = v
        elif c2 == 7 and w2 == 0: result.fileLength = lerVarint(ur, p2)
        else: pularCampo(ur, p2, w2)
    else: pularCampo(buf, pos, wt)

proc codificarStatusTexto*(texto: string, fundoArgb, textoArgb: uint32, fonte: int32): string =
  ## Status de texto: waE2E.Message{extendedTextMessage(6){text 1, textArgb 7, backgroundArgb 8, font 9}}.
  var t = ""
  addStr(t, 1, texto)
  addFixed32(t, 7, textoArgb)
  addFixed32(t, 8, fundoArgb)
  addI32(t, 9, fonte)
  addMsgField(result, 6, t)

proc codificarMensagemVoz*(up: PbUploadRet, segundos: int, waveform: string, mediaKeyTs: int64,
                           fundoArgb = 0'u32): string =
  ## waE2E.Message{audioMessage(8)} como mensagem de voz (PTT), com a mídia já enviada ao servidor.
  ## fundoArgb (campo 20): só no Status de voz, a cor de fundo que o WhatsApp mostra.
  var a = ""
  addStr(a, 1, up.url)
  addStr(a, 2, "audio/ogg; codecs=opus")
  addStr(a, 3, up.fileSha256)
  addTag(a, 4, 0)
  addVarint(a, up.fileLength)
  addU32(a, 5, uint32(max(0, segundos)))
  addBool(a, 6, true)
  addStr(a, 7, up.mediaKey)
  addStr(a, 8, up.fileEncSha256)
  addStr(a, 9, up.directPath)
  addI64(a, 10, mediaKeyTs)
  if waveform.len > 0: addStr(a, 19, waveform)
  if fundoArgb != 0: addFixed32(a, 20, fundoArgb)
  addMsgField(result, 8, a)

proc codificarMensagemMidia*(up: PbUploadRet, tipoMidia: int, mime, nomeArq, legenda: string,
                             mediaKeyTs: int64): string =
  ## waE2E.Message com a mídia já enviada. tipoMidia: 0 imagem, 1 vídeo, 2 áudio, 3 documento (o mesmo
  ## índice do Upload). Documento com legenda vai dentro de documentWithCaptionMessage, como no app oficial.
  var a = ""
  addStr(a, 1, up.url)
  addStr(a, 2, mime)
  case tipoMidia
  of 0:
    if legenda.len > 0: addStr(a, 3, legenda)
    addStr(a, 4, up.fileSha256)
    addTag(a, 5, 0); addVarint(a, up.fileLength)
    addStr(a, 8, up.mediaKey)
    addStr(a, 9, up.fileEncSha256)
    addStr(a, 11, up.directPath)
    addI64(a, 12, mediaKeyTs)
    addMsgField(result, 3, a)
  of 1:
    addStr(a, 3, up.fileSha256)
    addTag(a, 4, 0); addVarint(a, up.fileLength)
    addStr(a, 6, up.mediaKey)
    if legenda.len > 0: addStr(a, 7, legenda)
    addStr(a, 11, up.fileEncSha256)
    addStr(a, 13, up.directPath)
    addI64(a, 14, mediaKeyTs)
    if up.sidecar.len > 0: addStr(a, 18, up.sidecar)
    addMsgField(result, 9, a)
  of 2:
    addStr(a, 3, up.fileSha256)
    addTag(a, 4, 0); addVarint(a, up.fileLength)
    addStr(a, 7, up.mediaKey)
    addStr(a, 8, up.fileEncSha256)
    addStr(a, 9, up.directPath)
    addI64(a, 10, mediaKeyTs)
    addMsgField(result, 8, a)
  else:
    addStr(a, 3, nomeArq)
    addStr(a, 4, up.fileSha256)
    addTag(a, 5, 0); addVarint(a, up.fileLength)
    addStr(a, 7, up.mediaKey)
    addStr(a, 8, nomeArq)
    addStr(a, 9, up.fileEncSha256)
    addStr(a, 10, up.directPath)
    addI64(a, 11, mediaKeyTs)
    if legenda.len > 0:
      addStr(a, 20, legenda)
      var interna = ""
      addMsgField(interna, 7, a)
      var futuro = ""
      addMsgField(futuro, 1, interna)
      addMsgField(result, 53, futuro)
    else:
      addMsgField(result, 7, a)

proc codificarMensagemContatos*(contatos: openArray[PbContato], nomeLista: string): string =
  ## Contatos como o WhatsApp manda: 1 = ContactMessage (4); vários = ContactsArrayMessage (13), com o
  ## `nomeLista` no displayName.
  proc um(c: PbContato): string =
    addStr(result, 1, c.nome)
    addStr(result, 16, c.vcard)
  if contatos.len == 0: return
  if contatos.len == 1:
    addMsgField(result, 4, um(contatos[0]))
    return
  var lista = ""
  addStr(lista, 1, nomeLista)
  for c in contatos: addMsgField(lista, 2, um(c))
  addMsgField(result, 13, lista)

proc contextoEncaminhada(): string =
  addU32(result, 21, 1)      # ContextInfo.forwardingScore
  addBool(result, 22, true)  # ContextInfo.isForwarded

proc codificarTextoEncaminhado*(texto: string): string =
  var ext = ""
  addStr(ext, 1, texto)
  addMsgField(ext, 17, contextoEncaminhada())
  addMsgField(result, 6, ext)

proc refazerContexto(raw, ctxNovo: string): string =
  ## Cópia da mensagem sem a citação/menções antigas (contextInfo) e sem o messageContextInfo da original;
  ## ctxNovo (se houver) entra no lugar. Texto simples só vira extendedText quando há contexto novo.
  const comContexto = [3, 4, 5, 6, 7, 8, 9, 13, 26]   # image, contact, location, extText, document, audio, video, contacts, sticker
  var pos = 0
  var campo, wt: int
  while pos < raw.len:
    let inicio = pos
    if not lerTag(raw, pos, campo, wt): break
    if campo == 1 and wt == 2 and ctxNovo.len > 0:
      var ext = ""
      addStr(ext, 1, lerSlice(raw, pos))
      addMsgField(ext, 17, ctxNovo)
      addMsgField(result, 6, ext)
    elif campo == 35:
      pularCampo(raw, pos, wt)
    elif wt == 2 and campo in comContexto:
      let interno = lerSlice(raw, pos)
      var novo = ""
      var p2 = 0
      var c2, w2: int
      while p2 < interno.len:
        let i2 = p2
        if not lerTag(interno, p2, c2, w2): break
        pularCampo(interno, p2, w2)
        if c2 != 17: novo.add interno[i2 ..< p2]
      if ctxNovo.len > 0: addMsgField(novo, 17, ctxNovo)
      addMsgField(result, campo, novo)
    else:
      pularCampo(raw, pos, wt)
      result.add raw[inicio ..< pos]

proc codificarEncaminhada*(raw: string): string =
  ## Mesma mensagem (a mídia continua no servidor: sem baixar nem reenviar o arquivo), marcada como encaminhada.
  refazerContexto(raw, contextoEncaminhada())

proc mensagemParaCitacao*(raw: string): string =
  ## A mensagem original como vai dentro da resposta (quotedMessage): sem o contexto dela.
  refazerContexto(raw, "")

proc decodificarSendResponse(buf: string): tuple[ts: int64, id: string] =
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt == 0: result.ts = cast[int64](lerVarint(buf, pos)) else: pularCampo(buf, pos, wt)
    of 2:
      if wt == 2: result.id = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

proc decodificarSendMessageRet*(buf: string): PbSendMessageRet =
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt == 2: result.erro = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    of 2:
      if wt == 2:
        let sr = decodificarSendResponse(lerSlice(buf, pos))
        result.timestamp = sr.ts
        result.id = sr.id
      else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

proc decodificarPrivacySettings*(buf: string): PbPrivacySettings =
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt == 0: result.groupAdd = int32(lerVarint(buf, pos)) else: pularCampo(buf, pos, wt)
    of 2:
      if wt == 0: result.lastSeen = int32(lerVarint(buf, pos)) else: pularCampo(buf, pos, wt)
    of 3:
      if wt == 0: result.status = int32(lerVarint(buf, pos)) else: pularCampo(buf, pos, wt)
    of 4:
      if wt == 0: result.profile = int32(lerVarint(buf, pos)) else: pularCampo(buf, pos, wt)
    of 5:
      if wt == 0: result.readReceipts = int32(lerVarint(buf, pos)) else: pularCampo(buf, pos, wt)
    of 6:
      if wt == 0: result.callAdd = int32(lerVarint(buf, pos)) else: pularCampo(buf, pos, wt)
    of 7:
      if wt == 0: result.online = int32(lerVarint(buf, pos)) else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

proc decodificarTryFetchPrivacySettingsRet*(buf: string): PbPrivacySettings =
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt == 2: result = decodificarPrivacySettings(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt)
    of 2:
      if wt == 2: result.erro = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

proc decodificarPrivacySettingsEv*(buf: string): PbPrivacySettingsEv =
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt == 2: result.settings = decodificarPrivacySettings(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt)
    of 6:
      if wt == 0: result.readReceiptsChanged = lerVarint(buf, pos) != 0 else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

proc decodificarBuildMessageRet*(buf: string): PbBuildMessageRet =
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt == 2: result.erro = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    of 2:
      if wt == 2: result.msgBytes = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

proc decodificarDownloadRet*(buf: string): PbDownloadRet =
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt == 2: result.dados = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    of 2:
      if wt == 2: result.erro = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

type MutacaoApp = tuple[indices: seq[string], version: int32, valor: string]

proc codificarPatchInfoN(patchType: int32, mutacoes: openArray[MutacaoApp], tsMs: int64): string =
  ## Neonize PatchInfo: 1 timestamp, 2 tipo (1 CRITICAL_BLOCK, 2 CRITICAL_UNBLOCK_LOW, 3 REGULAR_LOW,
  ## 4 REGULAR_HIGH, 5 REGULAR), 3 MutationInfo repetido {1 índice, 2 versão, 3 SyncActionValue}.
  result = ""
  addI64(result, 1, tsMs)
  addI32(result, 2, patchType)
  for m in mutacoes:
    var mut = ""
    for idx in m.indices:
      addStr(mut, 1, idx)
    addI32(mut, 2, m.version)
    addMsgField(mut, 3, m.valor)
    addMsgField(result, 3, mut)

proc codificarPatchInfo(patchType: int32, indices: seq[string], version: int32,
                        syncActionValue: string, tsMs: int64): string =
  codificarPatchInfoN(patchType, [(indices, version, syncActionValue)], tsMs)

proc codificarIntervaloMsgs(chatJid, lastMsgId: string, lastFromMe: bool, lastParticipantJid: string,
                            lastMsgTsSec: int64): string =
  ## SyncActionMessageRange: 1 lastMessageTimestamp, 2 lastSystemMessageTimestamp, 3 messages {1 key, 2 timestamp}.
  result = ""
  addI64(result, 1, lastMsgTsSec)
  addI64(result, 2, lastMsgTsSec)
  if lastMsgId.len > 0:
    var mk = ""
    addStr(mk, 1, jidParaWhatsAppString(chatJid))
    addBool(mk, 2, lastFromMe)
    addStr(mk, 3, lastMsgId)
    if lastParticipantJid.len > 0:
      addStr(mk, 4, jidParaWhatsAppString(lastParticipantJid))
    var sm = ""
    addMsgField(sm, 1, mk)
    addI64(sm, 2, lastMsgTsSec)
    addMsgField(result, 3, sm)

proc valorPinConversa(fixar: bool, agoraMs: int64): string =
  var act = ""
  addBool(act, 1, fixar)
  result = ""
  addI64(result, 1, agoraMs)
  addMsgField(result, 5, act)

proc codificarPatchArquivar*(chatJid: string, arquivar: bool, lastMsgId: string, lastFromMe: bool,
                             lastParticipantJid: string, lastMsgTsSec: int64, agoraMs: int64): string =
  ## appstate.BuildArchive (whatsmeow): REGULAR_LOW, ["archive", jid] versão 3 com archiveChatAction (17)
  ## {1 archived, 2 messageRange}; arquivar também desafixa (["pin_v1", jid], como no WhatsApp).
  let chatWa = jidParaWhatsAppString(chatJid)
  var act = ""
  addBool(act, 1, arquivar)
  addMsgField(act, 2, codificarIntervaloMsgs(chatJid, lastMsgId, lastFromMe, lastParticipantJid, lastMsgTsSec))
  var val = ""
  addI64(val, 1, agoraMs)
  addMsgField(val, 17, act)
  var muts: seq[MutacaoApp] = @[(@["archive", chatWa], 3'i32, val)]
  if arquivar: muts.add((@["pin_v1", chatWa], 5'i32, valorPinConversa(false, agoraMs)))
  codificarPatchInfoN(3'i32, muts, agoraMs)

type ConversaParaLimpar* = tuple[chatJid, lastMsgId: string, lastFromMe: bool, lastParticipantJid: string,
                                  lastMsgTsSec: int64, apagar: bool]
  ## A conversa, a última mensagem dela (o WhatsApp pede) e o que fazer: apagar = sai da lista (deleteChat);
  ## senão só as mensagens saem (clearChat).

proc mutacaoConversa(c: ConversaParaLimpar, deleteMedia: bool, agoraMs: int64): MutacaoApp =
  ## appstate.BuildDeleteChat / BuildClearChat (whatsmeow), versão 6: deleteChatAction (22) ou
  ## clearChatAction (21), as duas com {1 messageRange}.
  var act = ""
  addMsgField(act, 1, codificarIntervaloMsgs(c.chatJid, c.lastMsgId, c.lastFromMe, c.lastParticipantJid,
                                             c.lastMsgTsSec))
  var val = ""
  addI64(val, 1, agoraMs)
  let chatWa = jidParaWhatsAppString(c.chatJid)
  let delStr = if deleteMedia: "1" else: "0"
  if c.apagar:
    addMsgField(val, 22, act)
    (@["deleteChat", chatWa, delStr], 6'i32, val)
  else:
    addMsgField(val, 21, act)
    (@["clearChat", chatWa, delStr, "0"], 6'i32, val)

proc codificarPatchConversasN*(conversas: openArray[ConversaParaLimpar], deleteMedia: bool,
                               agoraMs: int64 = 0): string =
  ## Limpar ou apagar conversas via AppStateSync (REGULAR_HIGH = 4): uma mutação por conversa, todas no mesmo
  ## envio (é assim que "Limpar todas as conversas" vai de uma vez).
  var muts: seq[MutacaoApp]
  for c in conversas: muts.add mutacaoConversa(c, deleteMedia, agoraMs)
  codificarPatchInfoN(4'i32, muts, agoraMs)

proc codificarPatchApagarConversa*(chatJid: string, lastMsgId: string, lastFromMe: bool,
                                   lastParticipantJid: string, lastMsgTsSec: int64,
                                   deleteMedia: bool, agoraMs: int64): string =
  ## Apagar uma conversa só (deleteChat).
  codificarPatchConversasN([(chatJid, lastMsgId, lastFromMe, lastParticipantJid, lastMsgTsSec, true)],
                           deleteMedia, agoraMs)

proc codificarPatchContato*(jid, nomeCompleto, primeiroNome, lidJid: string, agoraMs: int64): string =
  ## Salva/edita na agenda do celular: CRITICAL_UNBLOCK_LOW (2), ["contact", jid] versão 2 com
  ## contactAction (3) {1 fullName, 2 firstName, 3 lidJID, 4 saveOnPrimaryAddressbook}.
  var act = ""
  addStr(act, 1, nomeCompleto)
  addStr(act, 2, primeiroNome)
  if lidJid.len > 0: addStr(act, 3, lidJid)
  addBool(act, 4, true)
  var val = ""
  addI64(val, 1, agoraMs)
  addMsgField(val, 3, act)
  codificarPatchInfo(2'i32, @["contact", jidParaWhatsAppString(jid)], 2'i32, val, agoraMs)

proc codificarPedidoRecuperacaoAppState*(colecao: string, agoraSeg: int64): string =
  ## waE2E.Message pedindo ao celular uma cópia completa de uma coleção de AppState que falhou na verificação
  ## (LTHash), como o WhatsApp Web faz (whatsmeow BuildAppStateRecoveryRequest):
  ## Message.protocolMessage (12) { type (2) = PEER_DATA_OPERATION_REQUEST_MESSAGE (16),
  ##   peerDataOperationRequestMessage (16) { peerDataOperationRequestType (1) = COMPANION_SYNCD_SNAPSHOT_FATAL_RECOVERY (8),
  ##     syncdCollectionFatalRecoveryRequest (7) { collectionName (1), timestamp (2) } } }
  ## A resposta chega como mensagem para o próprio aparelho e o whatsmeow a aplica sozinho (handleAppStateRecovery).
  var req = ""
  addStr(req, 1, colecao)
  addI64(req, 2, agoraSeg)
  var pedido = ""
  addI32(pedido, 1, 8'i32)
  addMsgField(pedido, 7, req)
  var proto = ""
  addI32(proto, 2, 16'i32)
  addMsgField(proto, 16, pedido)
  addMsgField(result, 12, proto)

proc decodificarBlocklistRet*(buf: string): tuple[jids: seq[string], erro: string] =
  ## GetBlocklistReturnFunction: 1 Blocklist {1 DHash, 2 JIDs, 4 Items {1 LID, 2 PN, 3 Active}}, 2 Error.
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    if campo == 1 and wt == 2:
      let bl = lerSlice(buf, pos)
      var p2 = 0
      var c2, w2: int
      while lerTag(bl, p2, c2, w2):
        if c2 == 2 and w2 == 2:
          let j = jidParaString(decodificarJid(lerSlice(bl, p2)))
          if j.len > 0 and j notin result.jids: result.jids.add j
        elif c2 == 4 and w2 == 2:
          let it = lerSlice(bl, p2)
          var p3 = 0
          var c3, w3: int
          while lerTag(it, p3, c3, w3):
            if (c3 == 1 or c3 == 2) and w3 == 2:
              let j = jidParaString(decodificarJid(lerSlice(it, p3)))
              if j.len > 0 and '@' in j and j.split('@')[0].len > 0 and j notin result.jids: result.jids.add j
            else: pularCampo(it, p3, w3)
        else: pularCampo(bl, p2, w2)
    elif campo == 2 and wt == 2:
      result.erro = lerSlice(buf, pos)
    else:
      pularCampo(buf, pos, wt)

proc codificarPinMensagem*(chatJid: string, fromMe: bool, msgId, participanteJid: string,
                           fixar: bool, segundos: int64, agoraMs: int64): string =
  ## waE2E.Message com PinInChatMessage (63) — fixar (1) ou desafixar (2) para todos — e, ao fixar,
  ## o prazo em MessageContextInfo (35: 5 = segundos, 9 = STATIC). A chave segue o BuildMessageKey do
  ## whatsmeow: participante só em grupo e quando a mensagem não é minha.
  var chave = ""
  addStr(chave, 1, jidParaWhatsAppString(chatJid))
  addBool(chave, 2, fromMe)
  addStr(chave, 3, msgId)
  if participanteJid.len > 0: addStr(chave, 4, jidParaWhatsAppString(participanteJid))
  var pin = ""
  addMsgField(pin, 1, chave)
  addI32(pin, 2, (if fixar: 1'i32 else: 2'i32))
  addI64(pin, 3, agoraMs)
  result = ""
  if fixar:
    var ctx = ""
    addU32(ctx, 5, uint32(segundos))
    addI32(ctx, 9, 1'i32)
    addMsgField(result, 35, ctx)
  addMsgField(result, 63, pin)

# Silêncio de conversa no LiteZapp: 0 = não silenciada; -1 = para sempre; senão até quando (segundos Unix).
# Em PbConversation.muteEndTime (uint64) o -1 fica guardado como cast (o maior valor): "para sempre" ganha
# de qualquer prazo ao juntar as fontes pelo maior valor.

proc silencioParaPb*(silencio: int64): uint64 {.inline.} = cast[uint64](silencio)
proc silencioDePb*(muteEndTime: uint64): int64 {.inline.} = cast[int64](muteEndTime)

proc silencioDeMuteAction*(muted: bool, muteEndMs: int64): int64 =
  ## MuteAction do WhatsApp (evento 48): o fim vem em milissegundos e -1 (ou ausente) = para sempre.
  if not muted: 0'i64
  elif muteEndMs > 0: muteEndMs div 1000
  else: -1'i64

proc codificarPatchSilenciar*(chatJid: string, silencio: int64, agoraMs: int64): string =
  ## PatchInfo de appstate.BuildMute (whatsmeow): REGULAR_HIGH (4), índice ["mute", jid], versão 2,
  ## SyncActionValue.muteAction (4) {1 muted, 2 muteEndTimestamp em ms; -1 = para sempre}.
  var act = ""
  addBool(act, 1, silencio != 0)
  if silencio != 0:
    addI64(act, 2, (if silencio < 0: -1'i64 else: silencio * 1000))
  var val = ""
  addI64(val, 1, agoraMs)
  addMsgField(val, 4, act)
  codificarPatchInfo(4'i32, @["mute", jidParaWhatsAppString(chatJid)], 2'i32, val, agoraMs)

proc codificarPatchTrancar*(chatJid: string, trancar: bool, agoraMs: int64): string =
  ## Trancar conversa (WAWebLockChatSync): REGULAR_LOW (3), índice ["lock", jid], versão 7,
  ## SyncActionValue {1 timestamp, 50 lockChatAction {1 locked}}.
  var act = ""
  addBool(act, 1, trancar)
  var val = ""
  addI64(val, 1, agoraMs)
  addMsgField(val, 50, act)
  codificarPatchInfo(3'i32, @["lock", jidParaWhatsAppString(chatJid)], 7'i32, val, agoraMs)

proc decodificarTravaAppState*(buf: string): tuple[ok: bool, jid: string, trancada: bool] =
  ## Evento AppState (55) da Neonize: 1 = índice (repetido), 2 = SyncActionValue. Só interessa o
  ## índice ["lock", jid] com lockChatAction (50) {1 locked}; sem o valor, é ignorado (como no WhatsApp Web).
  var pos = 0
  var campo, wt: int
  var indice: seq[string]
  var valor = ""
  while lerTag(buf, pos, campo, wt):
    if campo == 1 and wt == 2: indice.add lerSlice(buf, pos)
    elif campo == 2 and wt == 2: valor = lerSlice(buf, pos)
    else: pularCampo(buf, pos, wt)
  if indice.len < 2 or indice[0] != "lock" or valor.len == 0: return
  var acao = ""
  var temAcao = false
  pos = 0
  while lerTag(valor, pos, campo, wt):
    if campo == 50 and wt == 2:
      acao = lerSlice(valor, pos)
      temAcao = true
    else: pularCampo(valor, pos, wt)
  if not temAcao: return
  pos = 0
  while lerTag(acao, pos, campo, wt):
    if campo == 1 and wt == 0:
      result = (true, indice[1], lerVarint(acao, pos) != 0)
    else: pularCampo(acao, pos, wt)

type
  PbSenhaUsuario* = object      ## waUserPassword.UserPassword (o código secreto, já transformado)
    transformador*: int         ## 0 nenhum, 1 PBKDF2-HMAC-SHA512, 2 PBKDF2-HMAC-SHA384
    sal*: string                ## argumento em bytes (asBlob)
    iteracoes*: int             ## argumento numérico (asUnsignedInteger)
    dado*: string               ## transformedData

proc decodificarSenhaUsuario*(buf: string): PbSenhaUsuario =
  ## 1 encoding, 2 transformer, 3 transformerArg {1 key, 2 value {1 asBlob, 2 asUnsignedInteger}}, 4 dado.
  ## Os nomes dos argumentos não importam: o de bytes é o sal e o numérico é o número de iterações.
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    if campo == 2 and wt == 0: result.transformador = int(lerVarint(buf, pos))
    elif campo == 4 and wt == 2: result.dado = lerSlice(buf, pos)
    elif campo == 3 and wt == 2:
      let arg = lerSlice(buf, pos)
      var p2 = 0
      while lerTag(arg, p2, campo, wt):
        if campo == 2 and wt == 2:
          let v = lerSlice(arg, p2)
          var p3 = 0
          while lerTag(v, p3, campo, wt):
            if campo == 1 and wt == 2: result.sal = lerSlice(v, p3)
            elif campo == 2 and wt == 0: result.iteracoes = int(lerVarint(v, p3))
            else: pularCampo(v, p3, wt)
        else: pularCampo(arg, p2, wt)
    else: pularCampo(buf, pos, wt)

proc decodificarCodigoTrancadasAppState*(buf: string): tuple[ok: bool, codigo: string] =
  ## Evento AppState (55) com índice ["setting_chatLock"]: SyncActionValue.chatLockSettings (51)
  ## {1 hideLockedChats, 2 secretCode (UserPassword)}. codigo = bytes do UserPassword; vazio = sem código.
  var pos = 0
  var campo, wt: int
  var indice: seq[string]
  var valor = ""
  while lerTag(buf, pos, campo, wt):
    if campo == 1 and wt == 2: indice.add lerSlice(buf, pos)
    elif campo == 2 and wt == 2: valor = lerSlice(buf, pos)
    else: pularCampo(buf, pos, wt)
  if indice.len < 1 or indice[0] != "setting_chatLock": return
  var ajustes = ""
  var tem = false
  pos = 0
  while lerTag(valor, pos, campo, wt):
    if campo == 51 and wt == 2:
      ajustes = lerSlice(valor, pos)
      tem = true
    else: pularCampo(valor, pos, wt)
  if not tem: return
  result.ok = true
  pos = 0
  while lerTag(ajustes, pos, campo, wt):
    if campo == 2 and wt == 2: result.codigo = lerSlice(ajustes, pos)
    else: pularCampo(ajustes, pos, wt)

proc codificarPatchFixarConversa*(chatJid: string, fixar: bool, agoraMs: int64): string =
  ## PatchInfo de appstate.BuildPin (whatsmeow): REGULAR_LOW (3), índice ["pin_v1", jid], versão 5,
  ## SyncActionValue.pinAction (5) {pinned}.
  codificarPatchInfo(3'i32, @["pin_v1", jidParaWhatsAppString(chatJid)], 5'i32,
                     valorPinConversa(fixar, agoraMs), agoraMs)

proc codificarPatchDeleteMessageForMe*(chatJid, msgId: string, fromMe: bool,
                                       participantJid: string, msgTsSec: int64,
                                       deleteMedia: bool = true,
                                       agoraMs: int64 = 0): string =
  ## Constrói `PatchInfo` (`REGULAR_HIGH=4`) para apagar mensagem "para mim" via AppStateSync.
  let chatWa = jidParaWhatsAppString(chatJid)
  let partWa = if participantJid.len > 0: jidParaWhatsAppString(participantJid) else: "0"
  let fromStr = if fromMe: "1" else: "0"
  var act = ""
  addBool(act, 1, deleteMedia)
  addI64(act, 2, msgTsSec)
  var val = ""
  addI64(val, 1, agoraMs)
  addMsgField(val, 18, act)
  codificarPatchInfo(4'i32, @["deleteMessageForMe", chatWa, msgId, fromStr, partWa],
                     3'i32, val, agoraMs)

proc codificarPatchClearChat*(chatJid: string, lastMsgId: string, lastFromMe: bool,
                              lastParticipantJid: string, lastMsgTsSec: int64,
                              deleteMedia: bool, agoraMs: int64 = 0): string =
  ## Limpar uma conversa só (clearChat).
  codificarPatchConversasN([(chatJid, lastMsgId, lastFromMe, lastParticipantJid, lastMsgTsSec, false)],
                           deleteMedia, agoraMs)

# ---------------------------------------------------------------------------------------------
# Canais (newsletters). Formatos de Neonize.proto: GetSubscribedNewslettersReturnFunction (Newsletter = 1,
# Error = 2), CreateNewsLetterReturnFunction (NewsletterMetadata = 1, Error = 2) e
# GetNewsletterMessageUpdateReturnFunction (NewsletterMessage = 1, Error = 2).
# ---------------------------------------------------------------------------------------------
type
  PbCanal* = object
    id*: string            ## 123@newsletter
    nome*, descricao*, convite*: string
    seguidores*: int64
    verificado*: bool
    silenciado*: bool      ## NewsletterViewerMetadata.Mute = ON
    papel*: int            ## 1 seguidor, 2 convidado, 3 admin, 4 dono (0 = não informado)
    suspenso*: bool        ## WrappedNewsletterState diferente de ACTIVE

  PbReacaoCanal* = tuple[emoji: string, quantos: int64]

  PbAtualizacaoCanal* = object
    serverId*: int64
    visualizacoes*: int64
    reacoes*: seq[PbReacaoCanal]
    msg*: PbE2EMessage
    temMsg*: bool

proc textoDoCanal(buf: string): string =
  ## NewsletterText: Text = 1.
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    if campo == 1 and wt == 2: result = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)

proc decodificarMetaCanal(buf: string, c: var PbCanal) =
  ## NewsletterThreadMetadata: InviteCode = 2, Name = 3, Description = 4, SubscriberCount = 5, VerificationState = 6.
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 2: (if wt == 2: c.convite = lerSlice(buf, pos) else: pularCampo(buf, pos, wt))
    of 3: (if wt == 2: c.nome = textoDoCanal(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt))
    of 4: (if wt == 2: c.descricao = textoDoCanal(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt))
    of 5: (if wt == 0: c.seguidores = int64(lerVarint(buf, pos)) else: pularCampo(buf, pos, wt))
    of 6: (if wt == 0: c.verificado = lerVarint(buf, pos) == 1 else: pularCampo(buf, pos, wt))
    else: pularCampo(buf, pos, wt)

proc decodificarVisaoCanal(buf: string, c: var PbCanal) =
  ## NewsletterViewerMetadata: Mute = 1 (1 = ON), Role = 2.
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1: (if wt == 0: c.silenciado = lerVarint(buf, pos) == 1 else: pularCampo(buf, pos, wt))
    of 2: (if wt == 0: c.papel = int(lerVarint(buf, pos)) else: pularCampo(buf, pos, wt))
    else: pularCampo(buf, pos, wt)

proc decodificarEstadoCanal(buf: string): bool =
  ## WrappedNewsletterState: Type = 1 (1 = ACTIVE). Devolve true se o canal está suspenso.
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    if campo == 1 and wt == 0: result = lerVarint(buf, pos) != 1 else: pularCampo(buf, pos, wt)

proc decodificarCanal*(buf: string): PbCanal =
  ## NewsletterMetadata: ID = 1, State = 2, ThreadMeta = 3, ViewerMeta = 4.
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1: (if wt == 2: result.id = jidParaString(decodificarJid(lerSlice(buf, pos))) else: pularCampo(buf, pos, wt))
    of 2: (if wt == 2: result.suspenso = decodificarEstadoCanal(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt))
    of 3: (if wt == 2: decodificarMetaCanal(lerSlice(buf, pos), result) else: pularCampo(buf, pos, wt))
    of 4: (if wt == 2: decodificarVisaoCanal(lerSlice(buf, pos), result) else: pularCampo(buf, pos, wt))
    else: pularCampo(buf, pos, wt)

proc decodificarCanaisRet*(buf: string): tuple[canais: seq[PbCanal], erro: string] =
  ## GetSubscribedNewslettersReturnFunction.
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1: (if wt == 2: result.canais.add decodificarCanal(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt))
    of 2: (if wt == 2: result.erro = lerSlice(buf, pos) else: pularCampo(buf, pos, wt))
    else: pularCampo(buf, pos, wt)

proc decodificarCanalRet*(buf: string): tuple[canal: PbCanal, erro: string] =
  ## CreateNewsLetterReturnFunction (também a resposta de GetNewsletterInfo e GetNewsletterInfoWithInvite).
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1: (if wt == 2: result.canal = decodificarCanal(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt))
    of 2: (if wt == 2: result.erro = lerSlice(buf, pos) else: pularCampo(buf, pos, wt))
    else: pularCampo(buf, pos, wt)

proc decodificarReacaoCanal(buf: string): PbReacaoCanal =
  ## Reaction: type = 1, count = 2.
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1: (if wt == 2: result.emoji = lerSlice(buf, pos) else: pularCampo(buf, pos, wt))
    of 2: (if wt == 0: result.quantos = int64(lerVarint(buf, pos)) else: pularCampo(buf, pos, wt))
    else: pularCampo(buf, pos, wt)

proc decodificarAtualizacaoCanal(buf: string): PbAtualizacaoCanal =
  ## NewsletterMessage: MessageServerID = 1, ViewsCount = 2, ReactionCounts = 3, Message = 4.
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1: (if wt == 0: result.serverId = int64(lerVarint(buf, pos)) else: pularCampo(buf, pos, wt))
    of 2: (if wt == 0: result.visualizacoes = int64(lerVarint(buf, pos)) else: pularCampo(buf, pos, wt))
    of 3: (if wt == 2: result.reacoes.add decodificarReacaoCanal(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt))
    of 4:
      if wt == 2:
        result.msg = decodificarE2EMessage(lerSlice(buf, pos))
        result.temMsg = true
      else: pularCampo(buf, pos, wt)
    else: pularCampo(buf, pos, wt)

proc decodificarAtualizacoesCanalRet*(buf: string): tuple[itens: seq[PbAtualizacaoCanal], erro: string] =
  ## GetNewsletterMessageUpdateReturnFunction (também a resposta de GetNewsletterMessages).
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1: (if wt == 2: result.itens.add decodificarAtualizacaoCanal(lerSlice(buf, pos)) else: pularCampo(buf, pos, wt))
    of 2: (if wt == 2: result.erro = lerSlice(buf, pos) else: pularCampo(buf, pos, wt))
    else: pularCampo(buf, pos, wt)

# --- Enquetes ------------------------------------------------------------------------------------

proc campoBytes*(buf: string, alvo: int): string =
  ## Os bytes do primeiro campo `alvo` (tipo 2) de uma mensagem protobuf; "" se não houver.
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    if campo == alvo and wt == 2: return lerSlice(buf, pos)
    pularCampo(buf, pos, wt)

proc codificarArrayString*(xs: seq[string]): string =
  ## Neonize ArrayString: data (1, repetido).
  result = ""
  for x in xs: addStr(result, 1, x)

proc codificarMessageInfoMinima*(chat, sender: string, fromMe, grupo: bool, id: string): string =
  ## MessageInfo com todos os campos obrigatórios (proto2) preenchidos: só chat, autor e id importam
  ## para montar o voto de uma enquete (BuildPollVote). Usada quando não se tem o MessageInfo original.
  let vazio = codificarJid(PbJid())
  var src = ""
  addMsgField(src, 1, codificarJid(parsearJidString(chat)))
  addMsgField(src, 2, (if sender.len > 0: codificarJid(parsearJidString(sender)) else: vazio))
  addBool(src, 3, fromMe)
  addBool(src, 4, grupo)
  addMsgField(src, 6, vazio)
  addMsgField(src, 7, vazio)
  addMsgField(src, 8, vazio)
  result = ""
  addMsgField(result, 1, src)
  addStr(result, 2, id)
  addI64(result, 3, 0)
  addStr(result, 4, "")
  addStr(result, 5, "")
  addI64(result, 6, 0)
  addStr(result, 7, "")
  addBool(result, 8, false)
  addStr(result, 9, "")
  addStr(result, 10, "")

proc decodificarVotoAbertoRet*(buf: string): tuple[erro: string, opcoes: seq[string]] =
  ## ReturnFunctionWithError de DecryptPollVote: Error (1) e PollVoteMessage (3) com selectedOptions (1):
  ## o SHA-256 do nome de cada opção escolhida. Nenhuma = a pessoa tirou o voto.
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt == 2: result.erro = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    of 3:
      if wt == 2:
        let sub = lerSlice(buf, pos)
        var p2 = 0
        var c2, w2: int
        while lerTag(sub, p2, c2, w2):
          if c2 == 1 and w2 == 2: result.opcoes.add lerSlice(sub, p2)
          else: pularCampo(sub, p2, w2)
      else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

proc decodificarVotoMontadoRet*(buf: string): PbBuildMessageRet =
  ## BuildPollVoteReturnFunction: PollVote (1, a mensagem pronta para enviar) e Error (2).
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 1:
      if wt == 2: result.msgBytes = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    of 2:
      if wt == 2: result.erro = lerSlice(buf, pos) else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)
