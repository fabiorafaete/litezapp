# Local data the window asks for directly.
# Part of wppapi.nim: included by it, does not compile alone. The order of the includes matters.

proc contatosDaMensagem*(msgId: string): seq[ContatoVcard] =
  ## Contatos de uma mensagem de contato, lidos do vCard guardado (vazio = chegou antes desta versão).
  if leituraLocalBloqueada or not abrirBancoLeitura(): return
  try:
    let mp = carregarMidiaProto(msgId)
    if mp.achou:
      for c in decodificarE2EMessage(mp.proto).contatos:
        let lido = lerVcard(c.vcard, c.nome)
        if lido.nome.len > 0: result.add lido
  except Exception:
    fecharBanco()

proc savedDraftsLocal*(): tuple[ok: bool, json: string] =
  ## JSON written by CMD_SAVE_DRAFTS. Not `ok`: the database could not be read, which is not the same as no drafts.
  if leituraLocalBloqueada or not abrirBancoLeitura(): return
  try: result = (true, metaLer("drafts"))
  except Exception: fecharBanco()

proc mediaFileName(msgId: string, canRead: bool): string =
  ## Nome para a janela Salvar como: o nome original do documento ou, sem ele, tipo + data e hora
  ## ("Imagem_2026-12-08_1530.jpg"). Sem caracteres que o Windows não aceita em nome de arquivo.
  var nome, ext = ""
  var tipo = t("Arquivo", "File", "Archivo")
  if canRead:
    let local = arquivoLocalDaMidia(msgId)
    if local.len > 0: ext = splitFile(local).ext
    let mp = carregarMidiaProto(msgId)
    if mp.achou:
      let em = decodificarE2EMessage(mp.proto)
      nome = em.filename.strip()
      tipo = case em.kind
             of "image", "sticker": t("Imagem", "Image", "Imagen")
             of "video": t("Vídeo", "Video", "Video")
             of "ptt": t("Mensagem de voz", "Voice message", "Mensaje de voz")
             of "audio", "audio_sticker": t("Áudio", "Audio", "Audio")
             of "document": t("Documento", "Document", "Documento")
             else: tipo
      if ext.len == 0:
        let mime = if mp.mime.len > 0: mp.mime else: em.mimetype
        if mime.len > 0 and extensaoDeMime(mime) != ".bin": ext = extensaoDeMime(mime)
  if nome.len == 0: nome = tipo & "_" & now().format("yyyy-MM-dd'_'HHmm") & ext
  elif splitFile(nome).ext.len == 0: nome.add ext
  for c in nome:
    result.add(if c in {'<', '>', ':', '"', '/', '\\', '|', '?', '*'} or ord(c) < 32: '_' else: c)
  result = result.strip(chars = {' ', '.'})
  if result.len == 0: result = t("Arquivo", "File", "Archivo") & ext

proc nomeSugeridoMidia*(msgId: string): string =
  ## For the window, with its own connection to the database.
  if not leituraLocalBloqueada and abrirBancoLeitura():
    try: return mediaFileName(msgId, canRead = true)
    except Exception: fecharBanco()
  mediaFileName(msgId, canRead = false)

proc listaChatsLocal*(): string =
  if leituraLocalBloqueada or not abrirBancoLeitura(): return ""
  try: result = listaChatsSalva()
  except Exception:
    fecharBanco()
    result = ""

proc ligacoesLocal*(): seq[RegistroLigacao] =
  ## Registro das ligações, da mais recente para a mais antiga (aba Ligações).
  if leituraLocalBloqueada or not abrirBancoLeitura(): return
  try: result = listarLigacoesBanco()
  except Exception:
    fecharBanco()
    result = @[]
