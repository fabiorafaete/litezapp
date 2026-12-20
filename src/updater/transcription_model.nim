## Download em segundo plano e validação local dos modelos Whisper: qualidade média
## (ggml-small-q8_0.bin) ou alta (ggml-large-v3-turbo-q5_0.bin), conforme a escolha nas Configurações.
import winim/lean
import std/[os, httpclient, atomics, locks, strutils, times]
import app_data, app_log, config_rules, i18n

type
  EspecModelo* = object
    arquivo*: string
    url*: string
    tamanhoMin*: int64        ## abaixo disso o arquivo está incompleto

const
  ## Índice = qualidade (0 média, 1 alta), na mesma ordem de QUALIDADES_TRANSCRICAO (config_rules).
  MODELOS_TRANSCRICAO*: array[2, EspecModelo] = [
    EspecModelo(arquivo: "ggml-small-q8_0.bin",
                url: "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-small-q8_0.bin",
                tamanhoMin: 240_000_000'i64),
    EspecModelo(arquivo: "ggml-large-v3-turbo-q5_0.bin",
                url: "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-large-v3-turbo-q5_0.bin",
                tamanhoMin: 500_000_000'i64)
  ]
  TAMANHO_MIN_MODELO_BYTES* = 240_000_000'i64
  EXT_MODELO_TEMP = ".part"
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
  modelosMigrados: Atomic[bool]
  pastaServicosOk: Atomic[int]       ## 0 = não testada, 1 = gravável, 2 = somente leitura
  qualidadeSel: Atomic[int]          ## modelo escolhido (-1 = nenhum); lido também pelas threads
  cancelarDownloadModelo: Atomic[bool]
  threadIniciada = false
  threadModelo: Thread[HWND]
  lockEstadoModelo: Lock
  lockErroModelo: Lock    ## só o texto do último erro (o worker grava sem depender de lockEstadoModelo)
  lockFimDownload: Lock   ## o worker decide parar e a tela decide começar outro download sem se cruzar
  baixadoVerificado = false
  pastaPersonalizadaBuf: TextoFixo
  ultimoErroBuf: TextoFixo

initLock(lockEstadoModelo)
initLock(lockErroModelo)
initLock(lockFimDownload)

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
  # Sempre `services/models` ao lado do executável. Versões antigas também aceitavam a pasta de cima
  # (`..\services\models`): o que estiver lá é trazido para cá uma vez, sem baixar de novo.
  let appDir = getAppDir()
  let padrao = appDir / "services" / "models"
  # Testa a escrita uma vez só (esta função é chamada a cada verificação do modelo).
  if pastaServicosOk.load == 0:
    pastaServicosOk.store(if pastaGravavel(padrao): 1 else: 2)
  if pastaServicosOk.load == 2:
    return dirDados() / "models"
  if not modelosMigrados.exchange(true):
    let antiga = parentDir(appDir) / "services" / "models"
    for m in MODELOS_TRANSCRICAO:
      let origem = antiga / m.arquivo
      let destino = padrao / m.arquivo
      if fileExists(origem) and not fileExists(destino):
        try:
          moveFile(origem, destino)
          escreverLog("TRANSCRIÇÃO: modelo " & m.arquivo & " movido para " & padrao)
        except CatchableError as e:
          escreverLog("TRANSCRIÇÃO: não foi possível mover " & origem & ": " & e.msg)
  padrao

proc definirQualidadeModelo*(indice: int) =
  ## Índice em MODELOS_TRANSCRICAO; -1 = nenhum modelo escolhido (não baixa, não transcreve).
  qualidadeSel.store(max(-1, min(MODELOS_TRANSCRICAO.high, indice)))

proc qualidadeModelo*(): int {.gcsafe.} = qualidadeSel.load

proc indiceModeloDaQualidade*(codigoQualidade: string): int =
  ## "nenhuma" = -1; "media"/"alta" = posição em MODELOS_TRANSCRICAO.
  indiceQualidadePorCodigo(codigoQualidade) - 1

proc sincronizarQualidadeComConfig*() =
  ## Único lugar que leva a qualidade salva nas Configurações para o motor e o download.
  definirQualidadeModelo(indiceModeloDaQualidade(carregarConfigApp().transcricaoQualidade))

proc caminhoModelo*(indice: int, pasta = ""): string {.gcsafe.} =
  let base = if pasta.len > 0: pasta else: pastaModelosTranscricao()
  base / MODELOS_TRANSCRICAO[max(0, min(MODELOS_TRANSCRICAO.high, indice))].arquivo

proc caminhoModeloPadrao*(pasta = ""): string {.gcsafe.} =
  ## Modelo da qualidade escolhida.
  caminhoModelo(qualidadeModelo(), pasta)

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

proc modeloValido*(indice: int, pasta = ""): bool {.gcsafe.} =
  let i = max(0, min(MODELOS_TRANSCRICAO.high, indice))
  arquivoModeloValido(caminhoModelo(i, pasta), MODELOS_TRANSCRICAO[i].tamanhoMin)

proc temModeloTranscricao*(pasta = ""): bool =
  ## True somente quando o modelo da qualidade escolhida está íntegro no disco.
  qualidadeModelo() >= 0 and modeloValido(qualidadeModelo(), pasta)

proc modeloBaixadoMelhor*(): int =
  ## O melhor modelo já baixado e íntegro (1 = alto, 0 = médio); -1 se nenhum.
  for i in countdown(MODELOS_TRANSCRICAO.high, 0):
    if modeloValido(i): return i
  -1

proc adotarModeloJaBaixado*(): bool =
  ## Qualidade "Nenhuma" mas já existe um modelo no computador (baixado antes ou copiado):
  ## passa a usá-lo sem baixar nada. Confere só uma vez por execução.
  if baixadoVerificado: return false
  baixadoVerificado = true
  var cfg = carregarConfigApp()
  if indiceQualidadePorCodigo(cfg.transcricaoQualidade) != 0: return false
  if qualidadeJaEscolhida(): return false   # "Nenhuma" escolhida de propósito não volta sozinha
  let i = modeloBaixadoMelhor()
  if i < 0: return false
  cfg.transcricaoQualidade = QUALIDADES_TRANSCRICAO[i + 1].codigo
  discard salvarConfigApp(cfg)
  definirQualidadeModelo(i)
  escreverLog("TRANSCRIÇÃO: modelo " & MODELOS_TRANSCRICAO[i].arquivo & " já estava no computador; passou a ser usado.")
  true

proc caminhoModeloAtivo*(): string {.gcsafe.} =
  ## O escolhido; enquanto ele baixa, o outro (se já estiver no disco) para não parar a transcrição.
  let q = qualidadeModelo()
  if q < 0: return ""
  if modeloValido(q): return caminhoModelo(q)
  for i in 0 .. MODELOS_TRANSCRICAO.high:
    if i != q and modeloValido(i): return caminhoModelo(i)
  ""

proc downloadModeloEmAndamento*(): bool =
  baixandoModelo.load

proc ultimoErroDownloadModelo*(): string {.gcsafe.} =
  acquire(lockErroModelo)
  try:
    result = lerTextoFixo(ultimoErroBuf)
  finally:
    release(lockErroModelo)

proc definirUltimoErro(msg: string) {.gcsafe.} =
  acquire(lockErroModelo)
  try:
    gravarTextoFixo(ultimoErroBuf, msg)
  finally:
    release(lockErroModelo)

proc removerSilencioso(caminho: string) =
  try:
    if fileExists(caminho): removeFile(caminho)
  except CatchableError:
    discard

# ---------------------------------------------------------------- download em pedaços paralelos
# O CDN do Hugging Face limita a velocidade por conexão: várias conexões em paralelo, cada uma
# baixando um pedaço (Range), enchem melhor a internet, inclusive a lenta. Cada pedaço pronto é
# gravado no lugar certo do `.part` e anotado em `.progresso`: numa queda, só ele é repetido, e o
# download continua de onde parou na próxima vez (fechar o app ou perder a rede não perde nada).

const
  UA_DOWNLOAD = "LiteZapp-Transcricao"
  TAM_PEDACO = 8'i64 * 1024 * 1024   ## por requisição: o máximo que se perde numa queda
  CONEXOES_DOWNLOAD = 4              ## mais que isso o CDN não acelera e a rede lenta congestiona
  TENTATIVAS_PEDACO = 6              ## por pedaço, esperando 1, 2, 4, 8, 16 s entre elas
  EXT_PROGRESSO = ".progresso"

type ArgPedacos = tuple[url, arqProgresso: string, timeoutMs: int]

var
  dlLock: Lock
  dlArquivo: File                        ## `.part` aberto (gravação protegida por dlLock)
  dlTotal: int64
  dlNumPedacos: int
  dlFeitos: ptr UncheckedArray[bool]     ## pedaços já gravados
  dlProximo: Atomic[int]
  dlFalhou: Atomic[bool]

initLock(dlLock)

proc progressoCancelavel(total, prog, vel: BiggestInt) {.gcsafe.} =
  ## Chamado durante a leitura: interrompe a requisição na hora se o download foi cancelado.
  if cancelarDownloadModelo.load: raise newException(IOError, "cancelado")

proc novoClienteDownload(timeoutMs: int): HttpClient =
  result = newHttpClient(timeout = timeoutMs, maxRedirects = 10, userAgent = UA_DOWNLOAD)
  result.onProgressChanged = progressoCancelavel

proc esperarCancelavel(ms: int) =
  var resta = ms
  while resta > 0 and not cancelarDownloadModelo.load:
    sleep(min(250, resta))
    resta -= 250

proc gravarProgresso(arq: string) =
  ## Chamado com dlLock: "total\n0101..." (1 = pedaço já no disco).
  var mapa = newString(dlNumPedacos)
  for i in 0 ..< dlNumPedacos: mapa[i] = (if dlFeitos[i]: '1' else: '0')
  try: writeFile(arq, $dlTotal & "\n" & mapa)
  except CatchableError: discard

proc baixarPedacos(arg: ArgPedacos) {.thread.} =
  var c = novoClienteDownload(arg.timeoutMs)
  defer:
    try: c.close()
    except CatchableError: discard
  while not dlFalhou.load and not cancelarDownloadModelo.load:
    let i = dlProximo.fetchAdd(1)
    if i >= dlNumPedacos: break
    if dlFeitos[i]: continue
    let ini = int64(i) * TAM_PEDACO
    let fim = min(dlTotal, ini + TAM_PEDACO) - 1
    var ok = false
    var espera = 1000
    var ultimoErro = ""
    for tentativa in 1 .. TENTATIVAS_PEDACO:
      if cancelarDownloadModelo.load or dlFalhou.load: break
      try:
        c.headers = newHttpHeaders({"Range": "bytes=" & $ini & "-" & $fim})
        let r = c.get(arg.url)
        let corpo = r.body
        if r.code == Http206 and corpo.len.int64 == fim - ini + 1:
          acquire(dlLock)
          try:
            dlArquivo.setFilePos(ini)
            if dlArquivo.writeBuffer(unsafeAddr corpo[0], corpo.len) != corpo.len:
              raise newException(IOError, "falha ao gravar no disco")
            dlFeitos[i] = true
            gravarProgresso(arg.arqProgresso)
          finally:
            release(dlLock)
          ok = true
          break
        ultimoErro = r.status & " (" & $corpo.len & " bytes)"
      except CatchableError as e:
        ultimoErro = e.msg
        try: c.close()                  # conexão possivelmente quebrada: abre outra
        except CatchableError: discard
        c = novoClienteDownload(arg.timeoutMs)
      esperarCancelavel(espera)
      espera = min(espera * 2, 16_000)
    if not ok:
      if not cancelarDownloadModelo.load:
        escreverLog("TRANSCRIÇÃO: pedaço " & $i & " do modelo falhou: " & ultimoErro)
        dlFalhou.store(true)
      break

proc tamanhoRemotoComPedacos(url: string, timeoutMs: int): int64 =
  ## Tamanho do arquivo se o servidor aceita pedaços (Range); 0 = baixar de uma vez só.
  var c = novoClienteDownload(timeoutMs)
  defer:
    try: c.close()
    except CatchableError: discard
  let r = c.head(url)
  if r.code != Http200: return 0
  if "bytes" notin r.headers.getOrDefault("accept-ranges").toLowerAscii(): return 0
  try: parseBiggestInt(r.headers.getOrDefault("content-length").strip()).int64
  except ValueError: 0

proc baixarEmPedacos(url, tempArq: string, total: int64, timeoutMs: int): string =
  ## "" = arquivo completo em tempArq; senão a mensagem de erro (o progresso fica para a próxima vez).
  let arqProg = tempArq & EXT_PROGRESSO
  let n = int((total + TAM_PEDACO - 1) div TAM_PEDACO)
  var feitosAntes = newString(0)
  try:
    let linhas = readFile(arqProg).splitLines()
    if linhas.len >= 2 and linhas[0].strip() == $total and linhas[1].len == n and fileExists(tempArq):
      feitosAntes = linhas[1]
  except CatchableError: discard
  if feitosAntes.len == 0:
    removerSilencioso(tempArq)
    removerSilencioso(arqProg)
  let modo = if feitosAntes.len > 0: fmReadWriteExisting else: fmReadWrite
  if not open(dlArquivo, tempArq, modo):
    return "Não foi possível criar o arquivo do modelo em " & tempArq   # i18n-ok: erro só vai para o log (main.nim compara "cancelado")

  dlTotal = total
  dlNumPedacos = n
  dlFeitos = cast[ptr UncheckedArray[bool]](allocShared0(n))
  var jaTinha = 0
  for i in 0 ..< feitosAntes.len:
    if feitosAntes[i] == '1':
      dlFeitos[i] = true
      inc jaTinha
  dlProximo.store(0)
  dlFalhou.store(false)
  if jaTinha > 0:
    escreverLog("TRANSCRIÇÃO: continuando o download do modelo (" & $jaTinha & " de " & $n & " partes já baixadas).")

  var threads: array[CONEXOES_DOWNLOAD, Thread[ArgPedacos]]
  let nThreads = max(1, min(CONEXOES_DOWNLOAD, n - jaTinha))
  for k in 0 ..< nThreads:
    createThread(threads[k], baixarPedacos, (url, arqProg, timeoutMs))
  for k in 0 ..< nThreads:
    joinThread(threads[k])

  var faltam = 0
  for i in 0 ..< n:
    if not dlFeitos[i]: inc faltam
  deallocShared(dlFeitos)
  dlFeitos = nil
  close(dlArquivo)

  if cancelarDownloadModelo.load: return "Download do modelo de transcrição cancelado."   # i18n-ok: erro só vai para o log (main.nim compara "cancelado")
  if faltam > 0:
    return "Falha ao baixar modelo de transcrição (" & $faltam & " partes pendentes). " &   # i18n-ok: só log
           "Na próxima tentativa o download continua de onde parou."
  removerSilencioso(arqProg)
  ""

proc baixarArquivoUnico(url, tempArq: string, timeoutMs: int): string =
  ## Servidor sem suporte a pedaços: uma conexão só, gravando direto no disco.
  removerSilencioso(tempArq)
  var c = novoClienteDownload(timeoutMs)
  defer:
    try: c.close()
    except CatchableError: discard
  try:
    c.downloadFile(url, tempArq)
    ""
  except CatchableError as e:
    removerSilencioso(tempArq)
    if cancelarDownloadModelo.load: "Download do modelo de transcrição cancelado."   # i18n-ok: erro só vai para o log (main.nim compara "cancelado")
    else: "Falha ao baixar modelo de transcrição: " & e.msg   # i18n-ok: erro só vai para o log (main.nim compara "cancelado")

proc baixarModeloSincrono*(indice: int, pasta = "",
                           timeoutMs = TIMEOUT_HTTP_MODELO_MS, urlAlternativa = ""): ResultadoDownloadModelo =
  ## Baixa o modelo para `.part` em streaming no disco e só move para `.bin` após validar.
  ## `urlAlternativa` troca o endereço oficial (usada pelos testes, para não depender da internet).
  let espec = MODELOS_TRANSCRICAO[max(0, min(MODELOS_TRANSCRICAO.high, indice))]
  let url = if urlAlternativa.len > 0: urlAlternativa else: espec.url
  let tamanhoMinBytes = espec.tamanhoMin
  when not defined(ssl):
    if url.toLowerAscii().startsWith("https://"):
      let msg = "Suporte SSL indisponível para baixar o modelo de transcrição (compile com -d:ssl)."   # i18n-ok: só log
      escreverLog("TRANSCRIÇÃO: " & msg)
      return ResultadoDownloadModelo(ok: false, erro: msg)

  let dirModelos = if pasta.len > 0: pasta else: pastaModelosTranscricao()
  try:
    if not dirExists(dirModelos): createDir(dirModelos)
  except CatchableError as e:
    let msg = "Não foi possível criar a pasta de modelos (" & dirModelos & "): " & e.msg   # i18n-ok: só log
    escreverLog("TRANSCRIÇÃO: " & msg)
    return ResultadoDownloadModelo(ok: false, erro: msg)

  let destino = caminhoModelo(indice, dirModelos)
  if arquivoModeloValido(destino, tamanhoMinBytes):
    return ResultadoDownloadModelo(ok: true, caminho: destino, erro: "")

  let tempArq = destino & EXT_MODELO_TEMP
  let t0 = epochTime()
  var total = 0'i64
  try: total = tamanhoRemotoComPedacos(url, timeoutMs)
  except CatchableError as e:
    escreverLog("TRANSCRIÇÃO: não foi possível consultar o tamanho do modelo: " & e.msg)
  let erroDl = if total > 0: baixarEmPedacos(url, tempArq, total, timeoutMs)
               else: baixarArquivoUnico(url, tempArq, timeoutMs)
  if erroDl.len > 0:
    escreverLog("TRANSCRIÇÃO: " & erroDl)
    return ResultadoDownloadModelo(ok: false, erro: erroDl)

  let obtido = try: getFileSize(tempArq) except CatchableError: -1'i64
  if total > 0 and obtido != total:
    removerSilencioso(tempArq)
    let msg = "Download incompleto do modelo de transcrição."   # i18n-ok: só log
    escreverLog("TRANSCRIÇÃO: " & msg)
    return ResultadoDownloadModelo(ok: false, erro: msg)
  let seg = max(0.1, epochTime() - t0)
  escreverLog("TRANSCRIÇÃO: modelo " & espec.arquivo & " baixado (" & $(obtido div (1024 * 1024)) &
              " MB em " & $int(seg) & " s, " & formatFloat(obtido.float / seg / (1024 * 1024), ffDecimal, 1) & " MB/s).")

  if not arquivoModeloValido(tempArq, tamanhoMinBytes):
    removerSilencioso(tempArq)
    let msg = "Arquivo baixado do modelo de transcrição está incompleto ou inválido."   # i18n-ok: só log
    escreverLog("TRANSCRIÇÃO: " & msg)
    return ResultadoDownloadModelo(ok: false, erro: msg)

  try:
    removerSilencioso(destino)
    moveFile(tempArq, destino)
  except CatchableError as e:
    removerSilencioso(tempArq)
    let msg = "Não foi possível salvar o modelo de transcrição: " & e.msg   # i18n-ok: só log
    escreverLog("TRANSCRIÇÃO: " & msg)
    return ResultadoDownloadModelo(ok: false, erro: msg)

  ResultadoDownloadModelo(ok: true, caminho: destino, erro: "")

proc workerDownloadModelo(hwndNotif: HWND) {.thread.} =
  var ok = false
  try:
    # Se a qualidade mudar durante o download, emenda o download da nova escolha.
    while true:
      let idx = qualidadeModelo()
      if idx < 0: break
      let res = baixarModeloSincrono(idx)
      ok = res.ok
      definirUltimoErro(if res.ok: "" else: res.erro)
      # Decide parar junto com a tela: se a qualidade mudar agora, ou o download continua aqui,
      # ou a tela já vê o download como terminado e começa outro (nunca os dois, nunca nenhum).
      acquire(lockFimDownload)
      let parar = not res.ok or cancelarDownloadModelo.load or qualidadeModelo() == idx
      if parar: baixandoModelo.store(false)
      release(lockFimDownload)
      if parar: break
  except CatchableError as e:
    definirUltimoErro(e.msg)
    registrarExcecao("TRANSCRIÇÃO: erro inesperado ao baixar modelo")
  finally:
    baixandoModelo.store(false)   # já falso se parou pelo caminho normal; aqui cobre exceções
    if hwndNotif != 0 and IsWindow(hwndNotif) != 0:
      discard PostMessageW(hwndNotif, WM_MODELO_TRANSCRICAO,
                           (if ok: 1.WPARAM else: 0.WPARAM), 0)

proc avisoBaixando*(): string =
  t("Os componentes da transcrição serão baixados em segundo plano. Logo estará pronto.",
    "Transcription components will be downloaded in the background. It will be ready soon.",
    "Los componentes de transcripción se descargarán en segundo plano. Pronto estará listo.")

proc avisoJaBaixando*(): string =
  t("Os componentes da transcrição já estão sendo baixados em segundo plano. Logo estará pronto.",
    "Transcription components are already downloading in the background. It will be ready soon.",
    "Los componentes de transcripción ya se están descargando en segundo plano. Pronto estará listo.")

proc avisoPronto*(): string =
  t("Os componentes da transcrição já estão prontos.", "Transcription components are ready.",
    "Los componentes de transcripción están listos.")

proc avisoFalhaIniciarDownload(): string =
  t("Não foi possível iniciar o download dos componentes da transcrição.",
    "Could not start downloading the transcription components.",
    "No se pudo iniciar la descarga de los componentes de transcripción.")

proc garantirModeloTranscricao*(hwndNotif: HWND = 0): string =
  ## Verifica se há modelo em `services/models/`. Se não houver, inicia download em segundo plano
  ## e devolve mensagem curta para anunciar ao usuário; se já existir, devolve "".
  if qualidadeModelo() < 0 or temModeloTranscricao():
    return ""
  acquire(lockFimDownload)
  let jaBaixando = baixandoModelo.exchange(true)
  if jaBaixando: cancelarDownloadModelo.store(false)   # desfaz um cancelamento que ainda não parou a thread
  release(lockFimDownload)
  if jaBaixando:
    return avisoJaBaixando()

  definirUltimoErro("")
  cancelarDownloadModelo.store(false)
  acquire(lockEstadoModelo)
  try:
    if threadIniciada:
      joinThread(threadModelo)
      threadIniciada = false
    createThread(threadModelo, workerDownloadModelo, hwndNotif)
    threadIniciada = true
    avisoBaixando()
  except CatchableError as e:
    baixandoModelo.store(false)
    definirUltimoErro(e.msg)
    escreverLog("TRANSCRIÇÃO: não foi possível iniciar thread de download: " & e.msg)
    avisoFalhaIniciarDownload()
  finally:
    release(lockEstadoModelo)

proc cancelarDownloadEmAndamento*() =
  ## Transcrição desligada ou trocada para "Nenhuma"/online: para o download sem esperar a thread.
  ## O que já baixou fica guardado; ao escolher de novo, continua de onde parou.
  if baixandoModelo.load: cancelarDownloadModelo.store(true)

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
