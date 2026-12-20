# Text of each kind of message.
# Part of wppapi.nim: included by it, does not compile alone. The order of the includes matters.

proc normalizarTempoSeg(t: int64): int64 {.inline.} =
  if t > 9999999999'i64: t div 1000 else: t

proc textoContatos(em: PbE2EMessage): string =
  ## "Contato: Ana" ou "Contatos: Ana, Bia e Caio". Os números saem do vCard guardado (contatosDaMensagem).
  var nomes: seq[string]
  for c in em.contatos:
    let nome = lerVcard(c.vcard, c.nome).nome
    if nome.len > 0: nomes.add nome
  if nomes.len == 0: t("Contato", "Contact", "Contacto")
  elif nomes.len == 1: t("Contato: ", "Contact: ", "Contacto: ") & nomes[0]
  else: t("Contatos: ", "Contacts: ", "Contactos: ") & listaFalada(nomes)

proc textoDeE2E(em: PbE2EMessage, ehAudio: var bool, duracao: var int): string =
  let k = em.kind.toLowerAscii()
  let leg = if em.caption.strip().len > 0: ": " & em.caption.strip() else: ""
  duracao = em.seconds
  ehAudio = k in ["ptt", "audio", "audio_sticker", "video"] or (em.seconds > 0 and k != "call")
  case k
  of "chat": em.text
  of "image": "Imagem" & leg   # i18n-ok: stored label
  of "video": "Vídeo" & leg   # i18n-ok: stored label
  of "ptt": "Mensagem de voz"   # i18n-ok: stored label
  of "audio": "Áudio" & leg   # i18n-ok: stored label
  of "audio_sticker": "Figurinha de áudio" & leg   # i18n-ok: stored label
  of "document":
    var s = "Documento"   # i18n-ok: stored label
    if em.filename.strip().len > 0: s.add " " & em.filename.strip()
    if em.fileLength > 0'u64: s.add " (" & formatFileSize(int64(em.fileLength)) & ")"
    s & leg
  of "sticker": "Figurinha"   # i18n-ok: stored label
  of "location", "live_location", "event", "invite", "product", "order", "album", "unavailable", "view_once", "unsupported":
    storedText(k, em.text)
  of "contact": textoContatos(em)
  of "poll":
    if em.text.strip().len == 0: "Enquete"   # i18n-ok: stored label
    else:
      var s = "Enquete: " & em.text.strip()   # i18n-ok: stored label
      if em.pollOpcoes.len > 0: s.add ". Opções: " & em.pollOpcoes.join(", ")   # i18n-ok: stored label
      s
  of "call": "Ligação"   # i18n-ok: stored label
  of "protocol_revoke": TXT_APAGADA
  of "protocol_edit": em.text
  else:
    if em.text.len > 0: em.text
    elif em.caption.len > 0: em.caption
    else: ""
