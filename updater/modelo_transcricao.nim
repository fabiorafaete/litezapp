## Download em segundo plano e validação local do modelo Whisper (ggml-small-q8_0.bin).
import winim/lean
import std/[os, httpclient, atomics, locks]
import dados, registro

const
  URL_MODELO_TRANSCRICAO* = "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-small-q8_0.bin"
  NOME_MODELO_TRANSCRICAO* = "ggml-small-q8_0.bin"
  EXT_MODELO_TEMP = ".part"
  TAMANHO_MIN_MODELO_BYTES* = 240_000_000'i64
  TIMEOUT_HTTP_MODELO_MS = 30_000
  WM_MODELO_TRANSCRICAO* = WM_APP + 102
  TAM_BUF_TEXTO = 512

type
  ResultadoDownloadModelo* = object
    ok*: bool
    caminho*: string
    erro*: string

  TextoFixo = object
    tam: int
    dados: array[TAM_BUF_TEXTO, char]

var
  baixandoModelo: Atomic[bool]
  cancelarDownloadModelo: Atomic[bool]
  threadIniciada = false
  threadModelo: Thread[HWND]
  lockEstadoModelo: Lock
  pastaPersonalizadaBuf: TextoFixo
  ultimoErroBuf: TextoFixo

initLock(lockEstadoModelo)

proc gravarTextoFixo(dst: var TextoFixo, s: string) {.inline.} =
  dst.tam = min(s.len, TAM_BUF_TEXTO)
  for i in 0 ..< dst.tam:
    dst.dados[i] = s[i]

proc lerTextoFixo(src: TextoFixo): string {.inline.} =
  result = newString(src.tam)
  for i in 0 ..< src.tam:
    result[i] = src.dados[i]

proc definirPastaModelosPersonalizada*(pasta: string) =
  acquire(lockEstadoModelo)
  try:
    gravarTextoFixo(pastaPersonalizadaBuf, pasta)
  finally:
    release(lockEstadoModelo)

proc pastaGravavel(dir: string): bool =
  try:
    createDir(dir)
    let prova = dir / ".lz_teste_escrita"
    writeFile(prova, "ok")
    removeFile(prova)
    true
  except CatchableError:
    false

proc pastaModelosTranscricao*(): string {.gcsafe.} =
  ## Diretório `services/models` ao lado do executável, com fallback para `dirDados()/models` se somente leitura.
  acquire(lockEstadoModelo)
  try:
    if pastaPersonalizadaBuf.tam > 0:
      return lerTextoFixo(pastaPersonalizadaBuf)
  finally:
    release(lockEstadoModelo)
  let padrao = getAppDir() / "services" / "models"
  if fileExists(padrao / NOME_MODELO_TRANSCRICAO) or pastaGravavel(padrao):
    return padrao
  dirDados() / "models"

proc caminhoModeloPadrao*(pasta = ""): string =
  let base = if pasta.len > 0: pasta else: pastaModelosTranscricao()
  base / NOME_MODELO_TRANSCRICAO

proc cabecalhoGgmlValido(caminho: string): bool =
  ## Confere a assinatura binária GGML nos primeiros 4 bytes.
  try:
    let f = open(caminho, fmRead)
    defer: f.close()
    var cab = newString(4)
    if f.readChars(cab) < 4: return false
    cab in ["lmgg", "ggml", "ggmf", "ggjt"]
  except CatchableError:
    false

proc arquivoModeloValido*(caminho: string, tamanhoMinBytes = TAMANHO_MIN_MODELO_BYTES): bool =
  if caminho.len == 0 or not fileExists(caminho): return false
  try:
    if getFileSize(caminho) < tamanhoMinBytes: return false
  except CatchableError:
    return false
  cabecalhoGgmlValido(caminho)

proc temModeloTranscricao*(pasta = "", tamanhoMinBytes = TAMANHO_MIN_MODELO_BYTES): bool =
  ## True somente quando o modelo esperado (`NOME_MODELO_TRANSCRICAO`) está íntegro no disco.
  arquivoModeloValido(caminhoModeloPadrao(pasta), tamanhoMinBytes)

proc downloadModeloEmAndamento*(): bool =
  baixandoModelo.load

proc ultimoErroDownloadModelo*(): string {.gcsafe.} =
  acquire(lockEstadoModelo)
  try:
    result = lerTextoFixo(ultimoErroBuf)
  finally:
    release(lockEstadoModelo)

proc definirUltimoErro(msg: string) {.gcsafe.} =
  acquire(lockEstadoModelo)
  try:
    gravarTextoFixo(ultimoErroBuf, msg)
  finally:
    release(lockEstadoModelo)

proc removerSilencioso(caminho: string) =
  try:
    if fileExists(caminho): removeFile(caminho)
  except CatchableError:
    discard

proc baixarModeloSincrono*(url = URL_MODELO_TRANSCRICAO, pasta = "",
                           tamanhoMinBytes = TAMANHO_MIN_MODELO_BYTES,
                           timeoutMs = TIMEOUT_HTTP_MODELO_MS): ResultadoDownloadModelo =
  ## Baixa o modelo para `.part` em streaming no disco e só move para `.bin` após validar.
  when not defined(ssl):
    if url.toLowerAscii().startsWith("https://"):
      let msg = "Suporte SSL indisponível para baixar o modelo de transcrição (compile com -d:ssl)."
      escreverLog("TRANSCRIÇÃO: " & msg)
      return ResultadoDownloadModelo(ok: false, erro: msg)

  let dirModelos = if pasta.len > 0: pasta else: pastaModelosTranscricao()
  try:
    if not dirExists(dirModelos): createDir(dirModelos)
  except CatchableError as e:
    let msg = "Não foi possível criar a pasta de modelos (" & dirModelos & "): " & e.msg
    escreverLog("TRANSCRIÇÃO: " & msg)
    return ResultadoDownloadModelo(ok: false, erro: msg)

  let destino = caminhoModeloPadrao(dirModelos)
  if arquivoModeloValido(destino, tamanhoMinBytes):
    return ResultadoDownloadModelo(ok: true, caminho: destino, erro: "")

  let tempArq = destino & EXT_MODELO_TEMP
  removerSilencioso(tempArq)

  var cliente = newHttpClient(timeout = timeoutMs, maxRedirects = 10,
                              userAgent = "LiteZapp-Transcricao")
  defer:
    try: cliente.close()
    except CatchableError: discard

  var totalEsperado = 0'i64
  cliente.onProgressChanged = proc(total, prog, vel: BiggestInt) =
    if total > 0: totalEsperado = total.int64
    if cancelarDownloadModelo.load:
      try: cliente.close()
      except CatchableError: discard

  try:
    cliente.downloadFile(url, tempArq)
  except CatchableError as e:
    removerSilencioso(tempArq)
    let msg = if cancelarDownloadModelo.load:
      "Download do modelo de transcrição cancelado."
    else:
      "Falha ao baixar modelo de transcrição: " & e.msg
    escreverLog("TRANSCRIÇÃO: " & msg)
    return ResultadoDownloadModelo(ok: false, erro: msg)

  if cancelarDownloadModelo.load:
    removerSilencioso(tempArq)
    return ResultadoDownloadModelo(ok: false, erro: "Download do modelo de transcrição cancelado.")

  if totalEsperado > 0:
    let obtido = try: getFileSize(tempArq) except CatchableError: -1'i64
    if obtido != totalEsperado:
      removerSilencioso(tempArq)
      let msg = "Download incompleto do modelo de transcrição."
      escreverLog("TRANSCRIÇÃO: " & msg)
      return ResultadoDownloadModelo(ok: false, erro: msg)

  if not arquivoModeloValido(tempArq, tamanhoMinBytes):
    removerSilencioso(tempArq)
    let msg = "Arquivo baixado do modelo de transcrição está incompleto ou inválido."
    escreverLog("TRANSCRIÇÃO: " & msg)
    return ResultadoDownloadModelo(ok: false, erro: msg)

  try:
    removerSilencioso(destino)
    moveFile(tempArq, destino)
  except CatchableError as e:
    removerSilencioso(tempArq)
    let msg = "Não foi possível salvar o modelo de transcrição: " & e.msg
    escreverLog("TRANSCRIÇÃO: " & msg)
    return ResultadoDownloadModelo(ok: false, erro: msg)

  ResultadoDownloadModelo(ok: true, caminho: destino, erro: "")

proc workerDownloadModelo(hwndNotif: HWND) {.thread.} =
  var ok = false
  try:
    let res = baixarModeloSincrono()
    ok = res.ok
    definirUltimoErro(if res.ok: "" else: res.erro)
  except CatchableError as e:
    definirUltimoErro(e.msg)
    registrarExcecao("TRANSCRIÇÃO: erro inesperado ao baixar modelo")
  finally:
    baixandoModelo.store(false)
    if hwndNotif != 0 and IsWindow(hwndNotif) != 0:
      discard PostMessageW(hwndNotif, WM_MODELO_TRANSCRICAO,
                           (if ok: 1.WPARAM else: 0.WPARAM), 0)

proc garantirModeloTranscricao*(hwndNotif: HWND = 0): string =
  ## Verifica se há modelo em `services/models/`. Se não houver, inicia download em segundo plano
  ## e devolve mensagem curta para anunciar ao usuário; se já existir, devolve "".
  if temModeloTranscricao():
    return ""
  if baixandoModelo.exchange(true):
    return "Os componentes necessários para a transcrição já estão sendo baixados em segundo plano. Logo estará pronto."

  definirUltimoErro("")
  cancelarDownloadModelo.store(false)
  acquire(lockEstadoModelo)
  try:
    if threadIniciada:
      joinThread(threadModelo)
      threadIniciada = false
    createThread(threadModelo, workerDownloadModelo, hwndNotif)
    threadIniciada = true
    "Os componentes necessários para a transcrição serão baixados em segundo plano. Logo estará pronto."
  except CatchableError as e:
    baixandoModelo.store(false)
    definirUltimoErro(e.msg)
    escreverLog("TRANSCRIÇÃO: não foi possível iniciar thread de download: " & e.msg)
    "Não foi possível iniciar o download dos componentes da transcrição."
  finally:
    release(lockEstadoModelo)

proc encerrarDownloadModelo*() =
  ## Cancela eventual download do modelo e aguarda a thread encerrar com segurança.
  cancelarDownloadModelo.store(true)
  acquire(lockEstadoModelo)
  try:
    if threadIniciada:
      joinThread(threadModelo)
      threadIniciada = false
  except CatchableError:
    discard
  finally:
    release(lockEstadoModelo)
