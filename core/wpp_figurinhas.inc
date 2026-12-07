# LiteZapp — Figurinhas com som (recurso do WhatsApp de novembro de 2026): tocar o som de uma figurinha.
# Parte do wppapi.nim: é incluído por ele (include) e não compila sozinho. A ordem dos includes importa.
#
# A rota sticker-audio vem do patch updater/patchfigurinha.nim: acha o áudio ligado à figurinha, baixa e
# decifra. O arquivo fica no cache de voz (tocar de novo não baixa outra vez) e vai à tela em EV_FIGURINHA_SOM.

const ROTA_FIGURINHA_SOM = "/sticker-audio"

proc arquivoSomFigurinha(msgId, mime: string): string =
  var seguro = ""
  for c in msgId:
    seguro.add(if c in {'a'..'z', 'A'..'Z', '0'..'9', '_', '-'}: c else: '_')
  if seguro.len > 120: seguro = seguro[^120 .. ^1]
  let m = mime.toLowerAscii()
  let ext = if "mp4" in m or "m4a" in m or "aac" in m: ".m4a"
            elif "mpeg" in m or "mp3" in m: ".mp3"
            elif "wav" in m: ".wav"
            else: ".ogg"
  pastaCategoria(cmVoz) / ("figsom_" & seguro & ext)

proc somFigurinhaEmCache(msgId: string): string =
  for ext in [".ogg", ".m4a", ".mp3", ".wav"]:
    let p = arquivoSomFigurinha(msgId, "").changeFileExt(ext)
    if fileExists(p) and getFileSize(p) > 0: return p
  ""

proc cmdFigurinhaSom(e: var Estado, msgId: string) =
  ## Payload: msgId. Responde EV_FIGURINHA_SOM (msgId SEP_CAMPO arquivo SEP_CAMPO descrição) ou EV_ERRO falado.
  let id = msgId.strip()
  if id.len == 0: return
  let cache = somFigurinhaEmCache(id)
  if cache.len > 0:
    enviarEvento(EV_FIGURINHA_SOM, id & SEP_CAMPO & cache & SEP_CAMPO & "")
    return
  if offlineAgora(e): return
  # "fav:<filehash>" = figurinha favorita (janela de favoritas); senão, id de mensagem.
  let corpo = if id.startsWith("fav:"): %* {"filehash": id[4 .. ^1]} else: %* {"msgId": id}
  let r = api(e, HttpPost, rotaBase(e) & ROTA_FIGURINHA_SOM, $corpo, 30000)
  if not respostaOk(r):
    logarFalhaServidor("FIGURINHA_SOM", ROTA_FIGURINHA_SOM, corpo, r)
    enviarEvento(EV_ERRO, erroFalado(r, "Não foi possível tocar o som da figurinha."))
    return
  var resp: JsonNode = nil
  try: resp = parseJson(r.corpo){"response"}
  except CatchableError: discard
  if resp.isNil or not resp{"ok"}.getBool:
    let codigo = if resp.isNil: "" else: resp{"codigo"}.getStr
    if codigo == "sem_campos":
      # Formato novo do WhatsApp que a rota ainda não entende: o log guarda os nomes dos campos para ajustar.
      escreverLog("FIGURINHA_SOM: áudio sem chave/caminho; campos = " & $resp{"chaves"})
    let rotulo = if resp.isNil: "" else: resp{"rotulo"}.getStr
    enviarEvento(EV_ERRO, case codigo
      of "sem_som": "Esta figurinha não tem som." & (if rotulo.len > 0: " " & rotulo & "." else: "")
      of "sem_mensagem": "A figurinha ainda não carregou no WhatsApp. Tente de novo em instantes."
      else: "Não foi possível tocar o som da figurinha.")
    return
  var dados = ""
  try: dados = decode(resp{"base64"}.getStr)
  except CatchableError: discard
  if dados.len == 0:
    enviarEvento(EV_ERRO, "Não foi possível tocar o som da figurinha.")
    return
  let arq = arquivoSomFigurinha(id, resp{"mime"}.getStr)
  try: writeFile(arq, dados)
  except CatchableError:
    enviarEvento(EV_ERRO, "Não foi possível salvar o som da figurinha.")
    return
  enviarEvento(EV_FIGURINHA_SOM, id & SEP_CAMPO & arq & SEP_CAMPO & resp{"rotulo"}.getStr.replace($SEP_CAMPO, " "))

# ---------------------------------------------------------------------------------------------
# Favoritas (as do próprio WhatsApp, sincronizadas com o celular) + nomes dados no LiteZapp
# ---------------------------------------------------------------------------------------------

const
  ROTA_FIG_FAVORITAR = "/sticker-favorite"
  ROTA_FIG_FAVORITAS = "/sticker-favorites"
  ROTA_FIG_ENVIAR = "/sticker-send"

proc arquivoNomesFigurinhas(): string = dirDados() / "figurinhas_nomes.json"

proc nomesFigurinhas(): JsonNode =
  ## filehash -> nome dado pelo usuário (figurinha é imagem; o nome é o que o leitor de tela lê na lista).
  try:
    let arq = arquivoNomesFigurinhas()
    if fileExists(arq):
      let j = parseJson(readFile(arq))
      if j.kind == JObject: return j
  except CatchableError: discard
  newJObject()

proc salvarNomeFigurinha(filehash, nome: string) =
  if filehash.len == 0: return
  var j = nomesFigurinhas()
  if nome.strip().len == 0: j.delete(filehash) else: j[filehash] = %nome.strip()
  try: writeFile(arquivoNomesFigurinhas(), $j)
  except CatchableError: escreverLog("FIGURINHAS: não foi possível salvar os nomes das favoritas")

proc respostaFig(r: Resp): JsonNode =
  if not respostaOk(r): return nil
  try: parseJson(r.corpo){"response"}
  except CatchableError: nil

proc cmdFigurinhaFavoritar(e: var Estado, payload: string) =
  let f = campos(payload, 3)
  if f.len < 2 or f[0].len == 0 or offlineAgora(e): return
  let favoritar = f[1] == "1"
  if favoritar and f[0].startsWith("fav:"):
    # Já é favorita: só dar (ou trocar) o nome que o LiteZapp mostra na lista.
    salvarNomeFigurinha(f[0][4 .. ^1], if f.len > 2: f[2] else: "")
    enviarEvento(EV_ACAO_OK, "Nome da figurinha salvo.")
    return
  let corpo = if f[0].startsWith("fav:"): %* {"filehash": f[0][4 .. ^1], "favoritar": favoritar}
              else: %* {"msgId": f[0], "favoritar": favoritar}
  let r = api(e, HttpPost, rotaBase(e) & ROTA_FIG_FAVORITAR, $corpo, 20000)
  let resp = respostaFig(r)
  if resp.isNil or not resp{"ok"}.getBool:
    logarFalhaServidor("FIGURINHA_FAVORITAR", ROTA_FIG_FAVORITAR, corpo, r)
    let codigo = if resp.isNil: "" else: resp{"codigo"}.getStr
    enviarEvento(EV_ERRO, case codigo
      of "nao_figurinha": "Esta mensagem não é uma figurinha."
      of "sem_mensagem": "A figurinha ainda não carregou no WhatsApp. Tente de novo em instantes."
      else: erroFalado(r, "Não foi possível mudar as figurinhas favoritas."))
    return
  let fh = resp{"filehash"}.getStr
  if favoritar:
    if f.len > 2: salvarNomeFigurinha(fh, f[2])
    enviarEvento(EV_ACAO_OK, "Figurinha adicionada às favoritas.")
  else:
    salvarNomeFigurinha(fh, "")
    enviarEvento(EV_ACAO_OK, "Figurinha tirada das favoritas.")

proc cmdFigurinhasListar(e: var Estado) =
  if offlineAgora(e): return
  let r = api(e, HttpPost, rotaBase(e) & ROTA_FIG_FAVORITAS, "{}", 20000)
  let resp = respostaFig(r)
  if resp.isNil or not resp{"ok"}.getBool:
    logarFalhaServidor("FIGURINHAS_LISTAR", ROTA_FIG_FAVORITAS, newJObject(), r)
    enviarEvento(EV_ERRO, erroFalado(r, "Não foi possível abrir as figurinhas favoritas."))
    return
  let nomes = nomesFigurinhas()
  var lista = newJArray()
  for fig in resp{"figurinhas"}.getElems:
    let id = fig{"id"}.getStr
    if id.len == 0: continue
    lista.add(%* {"id": id, "som": fig{"som"}.getBool, "rotulo": fig{"rotulo"}.getStr,
                   "nome": nomes{id}.getStr})
  enviarEvento(EV_FIGURINHAS, $lista)

proc cmdFigurinhaEnviar(e: var Estado, payload: string) =
  let f = campos(payload, 2)
  if f.len < 2 or f[0].len == 0 or f[1].len == 0: return
  if e.modo != mConectado:
    enviarEvento(EV_ERRO, "Conecte o WhatsApp antes de enviar uma figurinha.")
    return
  let corpo = %* {"chatId": f[0], "filehash": f[1]}
  let r = api(e, HttpPost, rotaBase(e) & ROTA_FIG_ENVIAR, $corpo, 30000)
  let resp = respostaFig(r)
  if resp.isNil or not resp{"ok"}.getBool:
    logarFalhaServidor("FIGURINHA_ENVIAR", ROTA_FIG_ENVIAR, corpo, r)
    enviarEvento(EV_ERRO, erroFalado(r, "Não foi possível enviar a figurinha."))
    return
  enviarEvento(EV_ACAO_OK, "Figurinha enviada.")
  e.ultimoMsgs = 0
