## History sync: the chats, messages and names that the phone sends.

import pb_message, pb_wire

type
  PbVotoHistorico* = object
    ## WebMessageInfo.pollUpdates (45): um voto que já vem decifrado no histórico.
    remoteJid*, participant*: string
    fromMe*: bool
    opcoes*: seq[string]   ## SHA-256 do nome de cada opção escolhida

  PbHistoryReaction* = object
    ## WebMessageInfo.reactions (41).
    author*: string      ## "" in a private chat: the other person
    fromMe*: bool
    emoji*: string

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
    reactions*: seq[PbHistoryReaction]
    starred*: bool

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

proc extrairRawMidia*(msg: PbE2EMessage, slice: string): string =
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

proc decodeHistoryReaction(buf: string): PbHistoryReaction =
  ## Reaction: key 1 (of the reaction itself: says who reacted), text 2.
  let k = decodificarMessageKey(campoBytes(buf, 1))
  PbHistoryReaction(author: k.participant, fromMe: k.fromMe, emoji: campoBytes(buf, 2))

proc decodificarWebMessage(buf: string): PbWebMessage =
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    case campo
    of 41:
      if wt == 2: result.reactions.add decodeHistoryReaction(lerSlice(buf, pos))
      else: pularCampo(buf, pos, wt)
    of 17:
      if wt == 0: result.starred = lerVarint(buf, pos) != 0
      else: pularCampo(buf, pos, wt)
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
