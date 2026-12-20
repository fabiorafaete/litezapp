## Transcrição de mensagens de voz por IA online (Gemini, OpenAI e Grok).
## As chaves de API ficam protegidas pelo Windows (DPAPI, db_key.nim) em transcricao_ia.dat;
## a chamada HTTP roda na thread da transcrição (transcription.nim), nunca na interface.
import std/[os, strutils, json, base64]
import app_data, db_key, i18n, saved_names, win_http

const
  TIMEOUT_ONLINE_MS = 120_000
  MAX_BYTES_GEMINI = 14 * 1024 * 1024   ## 20 MB por pedido, já contando o aumento do base64
  MAX_BYTES_OPENAI = 25 * 1024 * 1024

  URL_GEMINI = "https://generativelanguage.googleapis.com/v1beta/models/gemini-transcribe-1:generateContent"
  URL_OPENAI = "https://api.openai.com/v1/audio/transcriptions"
  URL_GROK = "https://api.x.ai/v1/stt"
  MODELO_OPENAI = "gpt-transcribe"
  MODELO_GROK = "grok-voice-transcribe-2.0"

# ---------------------------------------------------------------- chaves de API

var caminhoChavesPersonalizado*: string = ""   ## usado por testes automatizados

proc arquivoChaves(): string =
  if caminhoChavesPersonalizado.len > 0: caminhoChavesPersonalizado else: savedPath(dirDados(), TRANSCRIPTION_KEYS_FILE)

proc lerTodasChaves(): seq[tuple[motor, hexa: string]] =
  try:
    if not fileExists(arquivoChaves()): return
    for linha in readFile(arquivoChaves()).splitLines():
      let par = linha.strip().split('=', 1)
      if par.len == 2 and par[0].len > 0 and par[1].len > 0:
        result.add (par[0].strip().toLowerAscii(), par[1].strip())
  except CatchableError:
    discard

proc lerChaveIa*(motor: string): string =
  ## Chave salva para o motor ("gemini", "openai", "grok"); "" se não houver ou não abrir.
  let m = motor.toLowerAscii()
  for (mm, hexa) in lerTodasChaves():
    if mm == m:
      try: return desprotegerDados(parseHexStr(hexa)).strip()
      except CatchableError: return ""
  ""

proc temChaveIa*(motor: string): bool =
  lerChaveIa(motor).len > 0

proc salvarChaveIa*(motor, chave: string): bool =
  ## Chave vazia apaga a do motor.
  let m = motor.toLowerAscii()
  var linhas: seq[string]
  for (mm, hexa) in lerTodasChaves():
    if mm != m: linhas.add mm & "=" & hexa
  let c = chave.strip()
  if c.len > 0:
    let protegida = protegerDados(c)
    if protegida.len == 0: return false
    linhas.add m & "=" & toHex(protegida)
  try:
    createDir(parentDir(arquivoChaves()))
    let tmp = arquivoChaves() & ".tmp"
    writeFile(tmp, linhas.join("\n") & "\n")
    moveFile(tmp, arquivoChaves())
    true
  except CatchableError:
    false

proc siteDaChave*(motor: string): string =
  case motor.toLowerAscii()
  of "gemini": "aistudio.google.com/apikey"
  of "openai": "platform.openai.com/api-keys"
  of "grok": "console.x.ai"
  else: ""

# ---------------------------------------------------------------- chamadas

proc mensagemDeErroHttp(codigo: int, corpo: string): string {.gcsafe.} =
  var detalhe = ""
  try:
    let j = parseJson(corpo)
    if j.kind == JObject and j.hasKey("error"):
      let e = j["error"]
      if e.kind == JObject and e.hasKey("message"): detalhe = e["message"].getStr()
      elif e.kind == JString: detalhe = e.getStr()
  except CatchableError:
    discard
  let chaveRuim = "api key" in detalhe.toLowerAscii() or "api_key" in detalhe.toLowerAscii()
  let base =
    if chaveRuim and codigo in [400, 401, 403]:
      t("Chave de API inválida ou sem permissão.", "Invalid API key or no permission.", "Clave de API no válida o sin permiso.")
    else:
     case codigo
     of 400: t("O serviço recusou o áudio.", "The service rejected the audio.", "El servicio rechazó el audio.")
     of 401, 403: t("Chave de API inválida ou sem permissão.", "Invalid API key or no permission.", "Clave de API no válida o sin permiso.")
     of 404: t("Modelo de transcrição não encontrado no serviço.", "Transcription model not found on the service.", "Modelo de transcripción no encontrado en el servicio.")
     of 413: t("Áudio grande demais para o serviço.", "Audio too large for the service.", "Audio demasiado grande para el servicio.")
     of 429: t("Limite de uso ou créditos do serviço esgotados.", "Service usage limit or credits exhausted.", "Límite de uso o créditos del servicio agotados.")
     elif codigo >= 500: t("O serviço está com problema. Tente mais tarde.", "The service is having trouble. Try later.", "El servicio tiene problemas. Inténtalo más tarde.")
     else: t("Erro do serviço (código ", "Service error (code ", "Error del servicio (código ") & $codigo & ")."
  if detalhe.len > 0 and detalhe.len <= 200: base & " " & detalhe else: base

proc textoDeResposta(corpo: string): string {.gcsafe.} =
  ## OpenAI e Grok: {"text": "..."}. Gemini: candidates[0].content.parts[i].audioTranscription.text (ou .text).
  let j = parseJson(corpo)
  if j.kind != JObject: return ""
  if j.hasKey("text"): return j["text"].getStr().strip()
  if j.hasKey("candidates") and j["candidates"].len > 0:
    let c = j["candidates"][0]
    if c.hasKey("content") and c["content"].hasKey("parts"):
      var partes: seq[string]
      for p in c["content"]["parts"]:
        if p.hasKey("audioTranscription") and p["audioTranscription"].hasKey("text"):
          partes.add p["audioTranscription"]["text"].getStr().strip()
        elif p.hasKey("text"):
          partes.add p["text"].getStr().strip()
      return partes.join(" ").strip()
  ""

proc mimeDoAudio(caminho: string): string {.gcsafe.} =
  case caminho.splitFile.ext.toLowerAscii()
  of ".mp3": "audio/mpeg"
  of ".m4a", ".mp4": "audio/mp4"
  of ".wav": "audio/wav"
  of ".aac": "audio/aac"
  of ".webm": "audio/webm"
  else: "audio/ogg"                    # mensagem de voz do WhatsApp: Ogg/Opus

proc multipartForm*(fields: openArray[(string, string)], fileName, mime, data, boundary: string): string =
  ## The file goes last, as Grok requires.
  for (name, value) in fields:
    result.add "--" & boundary & "\r\nContent-Disposition: form-data; name=\"" & name & "\"\r\n\r\n" & value & "\r\n"
  result.add "--" & boundary & "\r\nContent-Disposition: form-data; name=\"file\"; filename=\"" & fileName &
    "\"\r\nContent-Type: " & mime & "\r\n\r\n"
  result.add data
  result.add "\r\n--" & boundary & "--\r\n"

proc sendForm(url, key: string, fields: openArray[(string, string)], fileName, mime, data: string): HttpAnswer {.gcsafe.} =
  var boundary = "LiteZappFormBoundary"
  while boundary in data: boundary.add "x"
  httpRequest("POST", url, [("Authorization", "Bearer " & key),
                            ("Content-Type", "multipart/form-data; boundary=" & boundary)],
              multipartForm(fields, fileName, mime, data, boundary), TIMEOUT_ONLINE_MS)

proc transcreverOnline*(motor, chave, caminhoAudio, idioma: string,
                        texto, erro: var string): bool {.gcsafe.} =
  ## Envia o arquivo de áudio original (sem converter) ao serviço escolhido.
  texto = ""
  erro = ""
  if chave.len == 0:
    erro = t("Falta a chave de API do serviço de transcrição. Coloque nas configurações de transcrição.",
             "The transcription service API key is missing. Add it in transcription settings.",
             "Falta la clave de API del servicio de transcripción. Agrégala en los ajustes de transcripción.")
    return false
  var dados = ""
  try: dados = readFile(caminhoAudio)
  except CatchableError:
    erro = t("Não foi possível ler o arquivo do áudio.", "Could not read the audio file.", "No se pudo leer el archivo de audio.")
    return false
  let m = motor.toLowerAscii()
  let limite = if m == "gemini": MAX_BYTES_GEMINI else: MAX_BYTES_OPENAI
  if dados.len > limite:
    erro = t("Áudio grande demais para transcrever online.", "Audio too large to transcribe online.", "Audio demasiado grande para transcribir en línea.")
    return false
  let mime = mimeDoAudio(caminhoAudio)
  let nomeArq = "audio" & (if mime == "audio/ogg": ".ogg" else: caminhoAudio.splitFile.ext)

  try:
    var resp: HttpAnswer
    case m
    of "gemini":
      var cfgAudio = %*{}
      if idioma.len > 0: cfgAudio["languageCodes"] = %*[idioma]
      let corpo = %*{
        "contents": [{"parts": [{"inlineData": {"mimeType": mime, "data": encode(dados)}}]}],
        "generationConfig": {"audioTranscriptionConfig": cfgAudio}
      }
      resp = httpRequest("POST", URL_GEMINI, [("x-goog-api-key", chave), ("Content-Type", "application/json")],
                         $corpo, TIMEOUT_ONLINE_MS)
    of "openai":
      var fields = @[("model", MODELO_OPENAI)]
      if idioma.len > 0: fields.add ("languages[]", idioma)
      fields.add ("response_format", "json")
      resp = sendForm(URL_OPENAI, chave, fields, nomeArq, mime, dados)
    of "grok":
      var fields = @[("model", MODELO_GROK)]
      if idioma.len > 0: fields.add ("language", idioma)
      resp = sendForm(URL_GROK, chave, fields, nomeArq, mime, dados)
    else:
      erro = t("Serviço de transcrição desconhecido.", "Unknown transcription service.", "Servicio de transcripción desconocido.")
      return false
    let codigo = resp.status
    let corpoResp = resp.body
    if codigo < 200 or codigo >= 300:
      erro = mensagemDeErroHttp(codigo, corpoResp)
      return false
    texto = textoDeResposta(corpoResp)
    if texto.len == 0:
      erro = t("Nenhuma fala reconhecida neste áudio.", "No speech recognized in this audio.", "No se reconoció habla en este audio.")
      return false
    true
  except CatchableError as e:
    erro = t("Sem conexão com o serviço de transcrição: ", "No connection to the transcription service: ",
             "Sin conexión con el servicio de transcripción: ") & e.msg
    false
