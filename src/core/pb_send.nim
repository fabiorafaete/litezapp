## Messages to send: text, voice, media, contacts, forwarded messages and pins.

import std/strutils
import ../utils/media_look
import attachment_rules, link_previews, pb_jid, pb_message, pb_replies, pb_wire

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

proc quoteContext*(quotedId, quotedText, quotedParticipant, quotedRemoteJid, quotedMsgRaw: string): string =
  ## ContextInfo of a reply; "" when nothing is quoted. The last two are explained in codificarMensagemTexto.
  if quotedId.len == 0: return
  addStr(result, 1, quotedId)
  if quotedParticipant.len > 0: addStr(result, 2, jidParaWhatsAppString(quotedParticipant))
  if quotedMsgRaw.len > 0: addMsgField(result, 3, quotedMsgRaw)
  else:
    var plain = ""
    addStr(plain, 1, quotedText)
    addMsgField(result, 3, plain)
  if quotedRemoteJid.len > 0: addStr(result, 4, jidParaWhatsAppString(quotedRemoteJid))

proc codificarMensagemTexto*(texto: string, quotedId: string = "",
                             quotedTexto: string = "",
                             quotedParticipant: string = "",
                             quotedRemoteJid: string = "",
                             mentionedJids: seq[string] = @[],
                             quotedMsgRaw: string = "",
                             preview = LinkPreview()): string =
  ## Codifica `waE2E.Message` como texto simples (`conversation=1`) ou com resposta/menções (`extendedTextMessage=6`).
  ## quotedMsgRaw: a mensagem citada original (mídia com prévia, legenda, duração); senão vai só o texto.
  ## quotedRemoteJid: só quando a citada é de OUTRA conversa (ex.: responder em particular a um grupo).
  result = ""
  let hasPreview = preview.title.len > 0 and preview.matched in texto
  if quotedId.len == 0 and mentionedJids.len == 0 and not hasPreview:
    addStr(result, 1, texto)
    return

  var ctx = quoteContext(quotedId, quotedTexto, quotedParticipant, quotedRemoteJid, quotedMsgRaw)
  for m in mentionedJids:
    let jw = jidParaWhatsAppString(m)
    if jw.len > 0:
      addStr(ctx, 15, jw)

  var ext = ""
  addStr(ext, 1, texto)
  if hasPreview:
    addStr(ext, 2, preview.matched)
    if preview.description.len > 0: addStr(ext, 5, preview.description)
    addStr(ext, 6, preview.title)
    if preview.thumbnail.len > 0: addStr(ext, 16, preview.thumbnail)
  if ctx.len > 0:
    addTag(ext, 17, 2)
    addVarint(ext, uint64(ctx.len))
    ext.add ctx

  addTag(result, 6, 2)
  addVarint(result, uint64(ext.len))
  result.add ext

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
                             mediaKeyTs: int64, seconds = 0, look = MediaLook()): string =
  ## seconds: only for audio, 0 = unknown.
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
    if look.width > 0 and look.height > 0:
      addU32(a, 6, uint32(look.height))
      addU32(a, 7, uint32(look.width))
    addStr(a, 8, up.mediaKey)
    addStr(a, 9, up.fileEncSha256)
    addStr(a, 11, up.directPath)
    addI64(a, 12, mediaKeyTs)
    if look.thumbnail.len > 0: addStr(a, 16, look.thumbnail)
    addMsgField(result, 3, a)
  of 1:
    addStr(a, 3, up.fileSha256)
    addTag(a, 4, 0); addVarint(a, up.fileLength)
    if look.seconds > 0: addU32(a, 5, uint32(look.seconds))
    addStr(a, 6, up.mediaKey)
    if legenda.len > 0: addStr(a, 7, legenda)
    if look.width > 0 and look.height > 0:
      addU32(a, 9, uint32(look.height))
      addU32(a, 10, uint32(look.width))
    addStr(a, 11, up.fileEncSha256)
    addStr(a, 13, up.directPath)
    addI64(a, 14, mediaKeyTs)
    if look.thumbnail.len > 0: addStr(a, 16, look.thumbnail)
    if up.sidecar.len > 0: addStr(a, 18, up.sidecar)
    addMsgField(result, 9, a)
  of 2:
    addStr(a, 3, up.fileSha256)
    addTag(a, 4, 0); addVarint(a, up.fileLength)
    if seconds > 0: addU32(a, 5, uint32(seconds))
    addTag(a, 6, 0); addVarint(a, 0)     # PTT: false has to be written. An audio file, not a voice message.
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
    elif campo == 53 and wt == 2:          # documentWithCaptionMessage { message = 1 }: the document is inside
      let wrapper = lerSlice(raw, pos)
      var p2 = 0
      var c2, w2: int
      var inner = ""
      while lerTag(wrapper, p2, c2, w2):
        if c2 == 1 and w2 == 2: addMsgField(inner, 1, refazerContexto(lerSlice(wrapper, p2), ctxNovo))
        else: pularCampo(wrapper, p2, w2)
      addMsgField(result, 53, inner)
    else:
      pularCampo(raw, pos, wt)
      result.add raw[inicio ..< pos]

proc changeField(raw: string, field: int, change: proc (value: string): string {.gcsafe.}): string =
  ## The same message, with another value in a field of bytes.
  var pos = 0
  var number, wt: int
  while pos < raw.len:
    let start = pos
    if not lerTag(raw, pos, number, wt): break
    if number == field and wt == 2: addMsgField(result, field, change(lerSlice(raw, pos)))
    else:
      pularCampo(raw, pos, wt)
      result.add raw[start ..< pos]

proc withDocumentMime(raw: string): string =
  ## Older versions sent photos, videos and audio as documents with a generic MIME, and they became ".bin" for the
  ## other person. The name of the file tells the real one.
  let media = decodificarE2EMessage(raw)
  if media.kind != "document" or media.mimetype != GENERIC_MIME: return raw
  let mime = mimeFromExtension(media.filename)
  if mime == GENERIC_MIME: return raw
  proc fix(document: string): string {.gcsafe.} = changeField(document, 2, proc (old: string): string = mime)
  proc inMessage(message: string): string {.gcsafe.} = changeField(message, 7, fix)
  changeField(inMessage(raw), 53, proc (future: string): string = changeField(future, 1, inMessage))

proc isIncompleteAudio*(raw: string): bool =
  ## An audio file of an older version: without the mark that tells it from a voice message (PTT, field 6).
  let audio = campoBytes(raw, 8)
  if audio.len == 0: return false
  var pos = 0
  var number, wt: int
  while lerTag(audio, pos, number, wt):
    if number == 6: return false
    pularCampo(audio, pos, wt)
  true

proc codificarEncaminhada*(raw: string): string =
  ## Mesma mensagem (a mídia continua no servidor: sem baixar nem reenviar o arquivo), marcada como encaminhada.
  refazerContexto(withDocumentMime(raw), contextoEncaminhada())

proc statusFromMedia*(raw: string, voiceColor: uint32, cleanCaption: proc (s: string): string {.gcsafe.}): string =
  ## A photo, video or voice message as a status: the file stays in the server, without the context of the chat
  ## (quote, mentions). "" = it has no such media or it is view once, which is never posted.
  var pos = 0
  var field, wt: int
  while lerTag(raw, pos, field, wt):
    if wt != 2 or field notin [3, 8, 9]:     # image, audio, video
      pularCampo(raw, pos, wt)
      continue
    let media = lerSlice(raw, pos)
    var copy = ""
    var p = 0
    var f, w: int
    while p < media.len:
      let start = p
      if not lerTag(media, p, f, w): break
      let isCaption = (field == 3 and f == 3) or (field == 9 and f == 7)
      let isViewOnce = (field == 3 and f == 25) or (field == 9 and f == 20) or (field == 8 and f == 21)
      if isCaption and w == 2:
        addStr(copy, f, cleanCaption(lerSlice(media, p)))
        continue
      if isViewOnce and w == 0:
        if lerVarint(media, p) != 0: return ""
        continue
      pularCampo(media, p, w)
      if f != 17 and not (field == 8 and f == 20): copy.add media[start ..< p]
    if field == 8: addFixed32(copy, 20, voiceColor)
    result = ""
    addMsgField(result, field, copy)
    return

proc withQuote*(raw, context: string): string =
  ## A voice message or a file as a reply. context comes from quoteContext; "" = it is not a reply.
  if context.len == 0: raw else: refazerContexto(raw, context)

proc mensagemParaCitacao*(raw: string): string =
  ## A mensagem original como vai dentro da resposta (quotedMessage): sem o contexto dela.
  refazerContexto(raw, "")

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
