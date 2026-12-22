## Content of a message (waE2E.Message): text, media, quotes, reactions, polls, contacts and more.

import std/strutils
import pb_message_text, pb_shared_content, pb_wire

type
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

proc sharedContent(kind: string, content: SharedContent): PbE2EMessage =
  result.kind = kind
  result.text = content.text
  if content.context.len > 0: result.ctx = decodificarContextInfo(content.context)

proc decodificarMessageKey*(buf: string): tuple[remoteJid: string, fromMe: bool, id: string, participant: string] =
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
    of 3, 135:   # 135: photo taken and sent at once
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
    of 5:
      if wt == 2: result = sharedContent("location", locationContent(lerSlice(buf, pos)))
      else: pularCampo(buf, pos, wt)
    of 18:
      if wt == 2: result = sharedContent("live_location", liveLocationContent(lerSlice(buf, pos)))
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
    of 9, 66, 140:   # 66 and 140: video messages recorded in the chat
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
    of 37, 40, 53, 55, 58, 59, 62, 67, 74, 77, 85, 87, 90, 91, 92, 93, 96, 99, 100, 101, 103, 104, 106, 118, 131, 134, 137:
      # Another message inside. 67/100/104/131/137: mensagens de robô (Meta IA / Muse); 77: comment; 93: poll.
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
    of 28:
      if wt == 2: result = sharedContent("invite", inviteContent(lerSlice(buf, pos)))
      else: pularCampo(buf, pos, wt)
    of 30:
      if wt == 2: result = sharedContent("product", productContent(lerSlice(buf, pos)))
      else: pularCampo(buf, pos, wt)
    of 38:
      if wt == 2: result = sharedContent("order", orderContent(lerSlice(buf, pos)))
      else: pularCampo(buf, pos, wt)
    of 83:
      if wt == 2: result.kind = "album"
      pularCampo(buf, pos, wt)
    of 61, 122, 129:
      # Scheduled call, invite to an event and music: there is something to see, and only the phone shows it.
      if wt == 2 and result.kind.len == 0: result.kind = "unsupported"
      pularCampo(buf, pos, wt)
    of 97:
      # Resposta da Meta IA (richResponseMessage): texto, código e tabelas viram texto simples.
      if wt == 2:
        let t = textoRespostaIA(lerSlice(buf, pos))
        if t.len > 0:
          result.kind = "chat"
          result.text = t
      else: pularCampo(buf, pos, wt)
    of 75:
      if wt == 2: result = sharedContent("event", eventContent(lerSlice(buf, pos)))
      else: pularCampo(buf, pos, wt)
    else:
      pularCampo(buf, pos, wt)

const DUAL_UPLOAD_TYPES = {5, 10, 19, 21, 22, 23, 24}
  ## MessageAssociation types of the HD, HEVC, AV1 or original copy of a photo or video that was already sent.

proc isDualUploadCopy*(buf: string): bool {.gcsafe.} =
  ## WhatsApp sends a photo or video twice: the normal one, then a better copy that points to it
  ## (MessageContextInfo 35 -> messageAssociation 10 -> associationType 1). The official app shows only one of them.
  for ctx in [campoBytes(buf, 35), campoBytes(subMsg(campoBytes(buf, 91), 1), 35)]:
    let association = campoBytes(ctx, 10)
    if association.len > 0 and int(readNumber(association, 1)) in DUAL_UPLOAD_TYPES: return true
