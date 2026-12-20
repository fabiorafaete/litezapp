## Events received while connected: messages, receipts, presence and changes to a chat.

import std/strutils
import pb_contacts, pb_history, pb_jid, pb_message, pb_wire

type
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

  PbChatEstadoEv* = object
    jid*: PbJid
    flag*: bool            ## archived / pinned / muted / read
    muteEndTimestamp*: int64
    doSyncCompleto*: bool  ## FromFullSync (4): veio de uma sincronização completa, não de uma mudança agora

  PbMsgDeleteForMe* = object
    chatJid*: PbJid
    msgId*: string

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

proc decodeUndecryptable*(buf: string): tuple[info: PbMessageInfo, hidden, viewOnce: bool] =
  ## UndecryptableMessage: Info 1, DecryptFailMode 3 (2 = the sender says not to show it). 4 is ours: view once.
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    if campo == 1 and wt == 2: result.info = decodificarMessageInfo(lerSlice(buf, pos))
    elif campo == 3 and wt == 0: result.hidden = lerVarint(buf, pos) == 2
    elif campo == 4 and wt == 0: result.viewOnce = lerVarint(buf, pos) != 0
    else: pularCampo(buf, pos, wt)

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

type
  PbChatPresence* = object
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

type
  PbPresence* = object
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
