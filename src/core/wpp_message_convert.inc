# From the WhatsApp message to the one shown and saved here.
# Part of wppapi.nim: included by it, does not compile alone. The order of the includes matters.

proc guardarTituloDaPrevia(em: PbE2EMessage) =
  ## A prévia do WhatsApp já trouxe o título do link: o botão "Reproduzir vídeo" usa, sem buscar na internet.
  if em.tituloLink.len == 0: return
  try:
    let titulo = limparTitulo(em.tituloLink)
    if titulo.len == 0: return
    for l in extrairLinks(em.text):
      var v: InfoVideo
      if analisarVideo(l.url, v):      # a prévia é do primeiro link
        guardarTituloVideo(v.urlPagina, titulo)
      return
  except Exception: registrarExcecao("Título da prévia do link")

proc pbMsgParaMsgInfo(e: Estado, chatIdCanon, msgId, senderJid: string, euMesmo: bool,
                      rawTs: int64, ack: int, pushName: string, em: PbE2EMessage): MsgInfo =
  var ehAudio = false
  var dur = 0
  let txt = textoDeE2E(em, ehAudio, dur)
  if txt.len == 0: return
  guardarTituloDaPrevia(em)
  let ts = normalizarTempoSeg(rawTs)
  var menc: seq[string]
  for mj in em.ctx.mentionedJids:
    let mn = normalizarJid(mj)
    if mn.len > 0 and mn notin menc: menc.add mn

  var citAutor, citTexto, citTipo = ""
  var citEu = false
  if em.ctx.stanzaId.len > 0:
    citTipo = if em.ctx.quotedKind.len > 0: em.ctx.quotedKind else: "chat"
    citTexto = em.ctx.quotedText.strip()
    if citTipo == "contact":
      citTexto = t("Contato", "Contact", "Contacto") & (if citTexto.len > 0: ": " & citTexto else: "")
    if citTexto.len == 0:
      citTexto = case citTipo
        of "image": "Foto"   # i18n-ok: stored label
        of "video": "Vídeo"   # i18n-ok: stored label
        of "ptt": "Mensagem de voz"   # i18n-ok: stored label
        of "audio": "Áudio"   # i18n-ok: stored label
        of "audio_sticker": "Figurinha de áudio"   # i18n-ok: stored label
        of "document": "Documento"   # i18n-ok: stored label
        of "sticker": "Figurinha"   # i18n-ok: stored label
        else: "Mensagem"   # i18n-ok: stored label
    let pNorm = normalizarJid(em.ctx.participant)
    citEu = pNorm.len > 0 and ehMeuContato(e, pNorm)
    citAutor = if citEu: "Você"   # i18n-ok: stored; screens use citEu
               elif pNorm.len > 0: resolverNomeContatoMsg(e, pNorm, "")
               else: resolverNomeContatoMsg(e, chatIdCanon, pushName)

  let rem = if euMesmo: "Eu"
            else: resolverNomeContatoMsg(e, (if senderJid.len > 0: senderJid else: chatIdCanon), pushName)
  # Nome de cada mencionado, resolvido aqui (agenda, perfil, @lid -> telefone) e guardado com a mensagem:
  # sem isso a tela só tinha os dígitos do "@xxx" e mostrava os do @lid como se fossem telefone.
  var nomesMenc: seq[string]
  for mn in menc:
    if ehMeuContato(e, mn): continue
    let nm = resolverNomeContatoMsg(e, mn, "")
    if nm.len > 0 and nm != NOME_LID_DESCONHECIDO:
      nomesMenc.add mn & "=" & nm.multiReplace(("\x1c", " "), ("=", " "))
  MsgInfo(
    id: msgId,
    remetente: rem,
    texto: txt,
    hora: (if ts > 0: horaLocalCurta(ts) else: ""),
    euMesmo: euMesmo,
    ehAudio: ehAudio,
    t: ts,
    ack: ack,
    tAck: (if euMesmo and ack >= ACK_ENVIADA: ts else: 0'i64),
    duracao: dur,
    tipo: (if em.kind.len > 0: em.kind else: "chat"),
    mime: em.mimetype,
    mencionados: menc,
    mencoesNomes: nomesMenc.join("\x1c"),
    citAutor: citAutor,
    citTexto: citTexto,
    citTipo: citTipo,
    citEu: citEu,
    remJid: (if euMesmo: "" else: normalizarJid(if senderJid.len > 0: senderJid else: chatIdCanon)),
    citJid: (if citTipo.len > 0 and not citEu: normalizarJid(em.ctx.participant) else: ""),
    citId: em.ctx.stanzaId
  )

proc mapearStatusWebMsg(st: int32, hasStatus: bool): int =
  if not hasStatus: return ACK_DESCONHECIDO
  case st
  of 0: ACK_FALHA
  of 1: ACK_PENDENTE
  of 2: ACK_ENVIADA
  of 3: ACK_ENTREGUE
  of 4: ACK_LIDA
  of 5: ACK_REPRODUZIDA
  else: ACK_ENVIADA
