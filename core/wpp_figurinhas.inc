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
  let corpo = %* {"msgId": id}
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
