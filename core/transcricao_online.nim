## Transcrição online das mensagens de voz (Google Gemini, OpenAI e Groq) com a chave de API do usuário.
## Roda na worker thread da transcrição (transcricao.nim). Recebe o áudio já decodificado em 16 kHz mono
## e manda um WAV pequeno, em memória: nada vai para o disco. A chave só vai no cabeçalho do pedido.
import std/[httpclient, json, strutils, base64, net]
import configregras

const
  MODELO_GEMINI* = "gemini-flash-latest"
  MODELO_OPENAI* = "whisper-1"
  MODELO_GROQ* = "whisper-large-v3-turbo"
  URL_GEMINI = "https://generativelanguage.googleapis.com/v1beta/models/" & MODELO_GEMINI & ":generateContent"
  URL_OPENAI = "https://api.openai.com/v1/audio/transcriptions"
  URL_GROQ = "https://api.groq.com/openai/v1/audio/transcriptions"
  TIMEOUT_ONLINE_MS = 90_000
  LIMITE_WAV_BYTES = 19 * 1024 * 1024   ## o menor limite entre os serviços (Gemini: 20 MB por pedido)

proc wavDe16kMono*(amostras: openArray[float32]): string {.gcsafe.} =
  ## WAV PCM 16 bits, 16 kHz, mono.
  let dados = amostras.len * 2
  result = newStringOfCap(44 + dados)
  proc u32(s: var string, v: int) =
    for i in 0 .. 3: s.add char((v shr (8 * i)) and 0xFF)
  proc u16(s: var string, v: int) =
    for i in 0 .. 1: s.add char((v shr (8 * i)) and 0xFF)
  result.add "RIFF"; result.u32(36 + dados); result.add "WAVE"
  result.add "fmt "; result.u32(16); result.u16(1); result.u16(1)
  result.u32(16000); result.u32(32000); result.u16(2); result.u16(16)
  result.add "data"; result.u32(dados)
  for a in amostras:
    let v = int(clamp(a, -1.0'f32, 1.0'f32) * 32767.0'f32)
    result.u16(v and 0xFFFF)

proc mensagemErroHttp(servico: string, codigo: int, corpo: string): string {.gcsafe.} =
  var detalhe = ""
  try:
    let j = parseJson(corpo)
    detalhe = j{"error"}{"message"}.getStr()
  except CatchableError: discard
  result =
    case codigo
    of 400:
      if detalhe.toLowerAscii.contains("api key") or detalhe.toLowerAscii.contains("api_key"):
        "A chave de API do " & servico & " é inválida. Confira a chave em Configurações."
      else: "O " & servico & " recusou o áudio."
    of 401, 403: "A chave de API do " & servico & " foi recusada. Confira a chave em Configurações."
    of 413: "Mensagem de voz longa demais para o " & servico & "."
    of 429: "Limite de uso do " & servico & " atingido. Tente de novo mais tarde."
    else:
      if codigo >= 500: "O " & servico & " está com problema agora. Tente de novo mais tarde."
      else: "O " & servico & " não transcreveu o áudio (código " & $codigo & ")."
  if detalhe.len > 0 and codigo notin [401, 403, 429]:
    result.add " Detalhe: " & detalhe

proc nomeServico*(motor: MotorTranscricao): string {.gcsafe.} =
  case motor
  of moGemini: "Gemini"
  of moOpenAI: "OpenAI"
  of moGroq: "Groq"
  of moLocal: "Whisper"

proc transcreverGemini(cli: HttpClient, chave, wav, idioma: string,
                       textoOut, erroOut: var string): bool {.gcsafe.} =
  let nomeIdioma = nomeIdiomaPorCodigo(idioma)
  let corpo = %*{
    "contents": [{"parts": [
      {"text": "Transcreva fielmente esta mensagem de voz. O idioma esperado é " & nomeIdioma &
               ". Responda somente com o texto falado, sem comentários, títulos ou aspas. " &
               "Se não houver fala, responda com uma linha vazia."},
      {"inline_data": {"mime_type": "audio/wav", "data": encode(wav)}}
    ]}],
    "generationConfig": {"temperature": 0}
  }
  cli.headers = newHttpHeaders({"Content-Type": "application/json", "x-goog-api-key": chave})
  let r = cli.request(URL_GEMINI, httpMethod = HttpPost, body = $corpo)
  if r.code.int >= 400:
    erroOut = mensagemErroHttp("Gemini", r.code.int, r.body)
    return false
  let j = parseJson(r.body)
  for cand in j{"candidates"}.getElems():
    for parte in cand{"content"}{"parts"}.getElems():
      textoOut.add parte{"text"}.getStr()
    break
  true

proc transcreverEstiloOpenAI(cli: HttpClient, servico, url, modelo, chave, wav, idioma: string,
                             textoOut, erroOut: var string): bool {.gcsafe.} =
  var mp = newMultipartData()
  mp.add("file", wav, "mensagem.wav", "audio/wav", useStream = false)
  mp["model"] = modelo
  mp["language"] = idioma
  mp["response_format"] = "json"
  mp["temperature"] = "0"
  cli.headers = newHttpHeaders({"Authorization": "Bearer " & chave})
  let r = cli.request(url, httpMethod = HttpPost, multipart = mp)
  if r.code.int >= 400:
    erroOut = mensagemErroHttp(servico, r.code.int, r.body)
    return false
  textoOut = parseJson(r.body){"text"}.getStr()
  true

proc transcreverOnline*(motor: MotorTranscricao, chave: string, amostras: openArray[float32],
                        idioma: string, textoOut, erroOut: var string): bool {.gcsafe.} =
  ## Texto cru do serviço em textoOut (quem chama limpa); erroOut já vem pronto para falar.
  textoOut = ""
  erroOut = ""
  let servico = nomeServico(motor)
  if not motorOnline(motor):
    erroOut = "Serviço de transcrição online não escolhido."
    return false
  if chave.len == 0:
    erroOut = "Falta a chave de API do " & servico & ". Coloque a chave em Configurações do WhatsApp, Conversas, Transcrições."
    return false
  let wav = wavDe16kMono(amostras)
  if wav.len > LIMITE_WAV_BYTES:
    erroOut = "Mensagem de voz longa demais para a transcrição online (até cerca de 10 minutos)."
    return false
  let codIdioma = codigoIdiomaValido(idioma)
  var cli: HttpClient = nil
  try:
    cli = newHttpClient(timeout = TIMEOUT_ONLINE_MS, userAgent = "LiteZapp-Transcricao")
    result =
      case motor
      of moGemini: transcreverGemini(cli, chave, wav, codIdioma, textoOut, erroOut)
      of moOpenAI: transcreverEstiloOpenAI(cli, servico, URL_OPENAI, MODELO_OPENAI, chave, wav, codIdioma, textoOut, erroOut)
      of moGroq: transcreverEstiloOpenAI(cli, servico, URL_GROQ, MODELO_GROQ, chave, wav, codIdioma, textoOut, erroOut)
      of moLocal: false
  except TimeoutError:
    erroOut = "O " & servico & " demorou demais para responder. Tente de novo."
    result = false
  except CatchableError as e:
    erroOut = "Sem conexão com o " & servico & ". Verifique a internet."
    if e.msg.len > 0: erroOut.add " Detalhe: " & e.msg
    result = false
  finally:
    if cli != nil:
      try: cli.close()
      except CatchableError: discard
  if result and textoOut.strip().len == 0:
    erroOut = "Nenhuma fala reconhecida neste áudio."
    result = false
