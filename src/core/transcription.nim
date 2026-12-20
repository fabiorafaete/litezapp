## Motor assíncrono de transcrição de voz via FFI da whisper.dll (whisper.cpp 1.9.6).
## Worker thread única sequencial (Channel + PostMessage), decodificação PCM 16 kHz em RAM e SQLCipher.
import winim/lean
import std/[os, osproc, strutils, unicode, sets, math, atomics]
import audio, database, config_rules, transcription_model, opus_decoder, app_log, i18n, online_transcription

when not defined(cpu64):
  {.error: "Os deslocamentos binários da whisper.dll exigem compilação 64 bits.".}   # i18n-ok: erro de compilação

const
  WM_TRANSCRICAO_MSG* = WM_APP + 103
  LOAD_WITH_ALTERED_SEARCH_PATH_FLAG = 0x00000008.DWORD

  # Deslocamentos da whisper.dll 1.9.6 (Win64) validados via *_default_params_by_ref()
  OFF_CTX_USE_GPU = 0
  OFF_CTX_FLASH_ATTN = 1

  OFF_FULL_STRATEGY = 0
  OFF_FULL_N_THREADS = 4
  OFF_FULL_MAX_TOKENS = 48
  OFF_FULL_AUDIO_CTX = 56
  OFF_FULL_TRANSLATE = 20
  OFF_FULL_NO_CONTEXT = 21
  OFF_FULL_NO_TIMESTAMPS = 22
  OFF_FULL_SINGLE_SEGMENT = 23
  OFF_FULL_PRINT_SPECIAL = 24
  OFF_FULL_PRINT_PROGRESS = 25
  OFF_FULL_PRINT_REALTIME = 26
  OFF_FULL_PRINT_TIMESTAMPS = 27
  OFF_FULL_INITIAL_PROMPT = 72
  OFF_FULL_CARRY_INITIAL_PROMPT = 80
  OFF_FULL_LANGUAGE = 104
  OFF_FULL_DETECT_LANGUAGE = 112
  OFF_FULL_SUPPRESS_BLANK = 113
  OFF_FULL_SUPPRESS_NST = 114
  OFF_FULL_TEMPERATURE_INC = 128
  OFF_FULL_NO_SPEECH_THOLD = 140
  OFF_FULL_GREEDY_BEST_OF = 144
  OFF_FULL_ABORT_CALLBACK = 208

  # ---- Regras de desempenho dos modelos (um lugar só) ----
  TAXA_AMOSTRAS = 16000          ## o Whisper trabalha em 16 kHz mono
  THREADS_MAX_WHISPER = 8        ## teto geral: acima disso o ganho é pequeno e a CPU fica ocupada à toa
  AUDIO_CTX_COMPLETO = 1500      ## janela inteira do Whisper (30 s; 50 posições por segundo)
  SEG_MAX_JANELA_REDUZIDA = 28.0 ## áudio maior que isso usa a janela inteira (mais de uma janela)
  TOKENS_POR_SEG = 8.0           ## fala rápida em português fica perto de 6 tokens/s, mais as marcas de tempo
  TOKENS_FOLGA = 24              ## o limite corta laços de repetição ("E aí E aí...") sem cortar fala real

  LIMITE_RAM_BAIXA_MB = 4608
  LIMITE_RAM_LIVRE_BAIXA_MB = 900
  LIMITE_RAM_LIVRE_CRITICO_MB = 450
  OCIOSO_RAM_BAIXA_MS = 45_000'u64
  OCIOSO_RAM_NORMAL_MS = 300_000'u64

type
  PerfilWhisper = object
    ## Ajuste fino por modelo (mesma ordem de MODELOS_TRANSCRICAO).
    threadsMax: int          ## o small não escala além de ~6 núcleos; o turbo aproveita até 8
    ctxMin: int              ## janela mínima do encoder em áudio curto (menor = mais rápido)
    folgaCtx: float          ## margem sobre a duração real (evita cortar o fim da fala)
    temperaturaInc: float32  ## passo das novas tentativas quando o resultado sai ruim
    noSpeechThold: float32   ## acima disso o trecho é considerado silêncio

const PERFIS_WHISPER: array[2, PerfilWhisper] = [
  PerfilWhisper(threadsMax: 6, ctxMin: 384, folgaCtx: 1.15, temperaturaInc: 0.4, noSpeechThold: 0.65),
  PerfilWhisper(threadsMax: 8, ctxMin: 512, folgaCtx: 1.25, temperaturaInc: 0.4, noSpeechThold: 0.6)
]

type
  AcaoTranscricao = enum
    atTranscrever, atLiberar, atEncerrar

  PedidoTranscricao = object
    acao: AcaoTranscricao
    msgId: string
    chatId: string
    caminhoAudio: string
    idioma: string
    motor: string                ## "local" ou um serviço online (online_transcription.nim)
    chave: string                ## chave de API do serviço online (lida na thread da interface)
    hwndAlvo: HWND

  ResultadoTranscricao* = object
    msgId*: string
    chatId*: string
    texto*: string
    erro*: string
    ok*: bool

  WhisperLogCb = proc(level: cint, text: cstring, userData: pointer) {.cdecl, gcsafe.}

  WhisperApi* = object
    carregada: bool
    hBase, hGgml, hWhisper: HMODULE
    wLogSet: proc(cb: WhisperLogCb, userData: pointer) {.cdecl, gcsafe.}
    gLogSet: proc(cb: WhisperLogCb, userData: pointer) {.cdecl, gcsafe.}
    gLoadAllFromPath: proc(path: cstring) {.cdecl, gcsafe.}
    wCtxDefParams: proc(): pointer {.cdecl, gcsafe.}
    wFreeCtxParams: proc(p: pointer) {.cdecl, gcsafe.}
    wInitFromFile: proc(path: cstring, params: pointer): pointer {.cdecl, gcsafe.}
    wFree: proc(ctx: pointer) {.cdecl, gcsafe.}
    wFullDefParams: proc(strategy: cint): pointer {.cdecl, gcsafe.}
    wFreeFullParams: proc(p: pointer) {.cdecl, gcsafe.}
    wFull: proc(ctx: pointer, params: pointer, samples: ptr cfloat, nSamples: cint): cint {.cdecl, gcsafe.}
    wNSegments: proc(ctx: pointer): cint {.cdecl, gcsafe.}
    wSegText: proc(ctx: pointer, iSeg: cint): cstring {.cdecl, gcsafe.}
    wSegNoSpeechProb: proc(ctx: pointer, iSeg: cint): cfloat {.cdecl, gcsafe.}
    wFullLangId: proc(ctx: pointer): cint {.cdecl, gcsafe.}
    wLangStr: proc(id: cint): cstring {.cdecl, gcsafe.}

var
  canalPedidos: Channel[PedidoTranscricao]
  canalResultados: Channel[ResultadoTranscricao]
  canaisAbertos = false
  workerIniciado = false
  workerThread: Thread[void]
  stopping: Atomic[bool]         ## the program is closing: gives up the current one and the queue
  workerDone: Atomic[bool]

  # Acessados exclusivamente pela thread da UI
  ativosIds: HashSet[string]
  contextoPodeEstarAtivo = false
  ultimaAtividadeUiMs: uint64 = 0

proc memoriaSistemaMB*(): tuple[totalMB, livreMB: int] {.gcsafe.} =
  var ms: MEMORYSTATUSEX
  ms.dwLength = DWORD(sizeof(MEMORYSTATUSEX))
  if GlobalMemoryStatusEx(ms.addr) != 0:
    return (int(uint64(ms.ullTotalPhys) div (1024'u64 * 1024'u64)),
            int(uint64(ms.ullAvailPhys) div (1024'u64 * 1024'u64)))
  (0, 0)

proc maquinaPoucaMemoria*(): bool {.gcsafe.} =
  let mem = memoriaSistemaMB()
  (mem.totalMB > 0 and mem.totalMB <= LIMITE_RAM_BAIXA_MB) or
    (mem.livreMB > 0 and mem.livreMB < LIMITE_RAM_LIVRE_BAIXA_MB)

proc pastaLibWhisper*(): string =
  let appDir = getAppDir()
  for dir in [appDir / "bin", parentDir(appDir) / "bin", appDir,
              appDir / "services" / "lib", parentDir(appDir) / "services" / "lib"]:
    if fileExists(dir / "whisper.dll"): return dir
  appDir / "bin"

proc nucleosFisicos*(): int {.gcsafe.} =
  ## Núcleos físicos (sem contar Hyper-Threading/SMT). 0 = não deu para consultar.
  var tam: DWORD = 0
  discard GetLogicalProcessorInformation(nil, tam.addr)
  let n = int(tam) div sizeof(SYSTEM_LOGICAL_PROCESSOR_INFORMATION)
  if n <= 0: return 0
  var buf = newSeq[SYSTEM_LOGICAL_PROCESSOR_INFORMATION](n)
  if GetLogicalProcessorInformation(buf[0].addr, tam.addr) == 0: return 0
  for it in buf:
    if it.Relationship == relationProcessorCore: inc result

var nucleosCache: Atomic[int]   ## consultado uma vez (não muda com o programa aberto)

proc threadsWhisperIdeal*(indiceModelo = 0): int {.gcsafe.} =
  ## Só núcleos físicos (threads SMT no mesmo núcleo deixam o whisper mais lento), deixando um livre
  ## para a interface e o leitor de telas, e no máximo o teto do modelo.
  var fisicos = nucleosCache.load
  if fisicos <= 0:
    fisicos = nucleosFisicos()
    if fisicos <= 0:
      let cpus = try: countProcessors() except CatchableError: 2
      fisicos = max(1, cpus div 2)
    nucleosCache.store(fisicos)
  let teto = min(THREADS_MAX_WHISPER, PERFIS_WHISPER[max(0, min(PERFIS_WHISPER.high, indiceModelo))].threadsMax)
  min(teto, max(1, fisicos - 1))

proc bestOfIdeal*(): int {.gcsafe.} =
  ## Em PCs modestos/4 GB evita multiplicar candidatos nas tentativas de fallback com ruído.
  let cpus = try: countProcessors() except CatchableError: 2
  if cpus <= 2 or maquinaPoucaMemoria(): 1 else: 2

proc transcricaoAtivaNasConfigs*(): bool =
  sincronizarQualidadeComConfig()
  carregarConfigApp().transcricaoModo != mtNunca

proc transcreverSozinhoNasConfigs*(chatId: string, grupo: bool): bool =
  ## Configurações, aba Transcrições (e conversas marcadas): a mensagem de voz que chega é transcrita sem pedir?
  transcreveSozinha(carregarConfigApp(), chatId, grupo)

proc modeloTranscricaoExiste*(): bool =
  caminhoModeloAtivo().len > 0

proc transcricaoOnlineEscolhida*(): bool =
  motorOnline(carregarConfigApp().transcricaoMotor)

proc transcricaoDisponivel*(): bool =
  ## Habilita transcrição com a configuração ativada e: no computador, o modelo (médio ou alto) no disco;
  ## online, a chave de API do serviço escolhido.
  if not transcricaoAtivaNasConfigs(): return false
  let motor = carregarConfigApp().transcricaoMotor
  if motorOnline(motor): temChaveIa(motor) else: modeloTranscricaoExiste()

proc transcricaoEmAndamento*(msgId: string): bool =
  msgId.len > 0 and (msgId in ativosIds)

proc proximoResultadoTranscricao*(res: var ResultadoTranscricao): bool =
  if not canaisAbertos: return false
  let tent = canalResultados.tryRecv()
  if not tent.dataAvailable: return false
  res = tent.msg
  ativosIds.excl(res.msgId)
  ultimaAtividadeUiMs = uint64(GetTickCount64())
  true

proc semFala(): string {.gcsafe.} =
  t("Nenhuma fala reconhecida neste áudio.", "No speech recognized in this audio.", "No se reconoció habla en este audio.")

proc escreverByte(p: pointer, off: int, val: uint8) {.inline.} =
  cast[ptr uint8](cast[int](p) + off)[] = val

proc escreverI32(p: pointer, off: int, val: int32) {.inline.} =
  cast[ptr int32](cast[int](p) + off)[] = val

proc escreverF32(p: pointer, off: int, val: float32) {.inline.} =
  cast[ptr float32](cast[int](p) + off)[] = val

proc escreverPtr(p: pointer, off: int, val: pointer) {.inline.} =
  cast[ptr pointer](cast[int](p) + off)[] = val

proc shouldAbort(userData: pointer): bool {.cdecl, gcsafe.} =
  ## Whisper asks this many times while it works.
  stopping.load

proc silenciarLogWhisper(level: cint, text: cstring, userData: pointer) {.cdecl, gcsafe.} =
  discard

proc carregarDll(caminho: string): HMODULE =
  var w = newWideCString(caminho)
  LoadLibraryExW(cast[LPCWSTR](w[0].addr), 0, LOAD_WITH_ALTERED_SEARCH_PATH_FLAG)

proc symWhisper[T](m: HMODULE, nome: string, dst: var T): bool =
  let p = GetProcAddress(m, nome.cstring)
  if p == nil: return false
  dst = cast[T](p)
  true

proc garantirApiWhisper(api: var WhisperApi, erro: var string): bool =
  if api.carregada: return true
  let dirLib = pastaLibWhisper()
  let arqBase = dirLib / "ggml-base.dll"
  let arqGgml = dirLib / "ggml.dll"
  let arqWhisp = dirLib / "whisper.dll"
  if not fileExists(arqWhisp) or not fileExists(arqGgml) or not fileExists(arqBase):
    erro = t("Os arquivos da transcrição no computador estão faltando. Reinstale o LiteZapp.", "Local transcription files are missing. Reinstall LiteZapp.", "Faltan los archivos de transcripción local. Reinstala LiteZapp.")
    return false

  var wDir = newWideCString(dirLib)
  discard SetDllDirectoryW(cast[LPCWSTR](wDir[0].addr))
  defer:
    discard SetDllDirectoryW(nil)

  api.hBase = carregarDll(arqBase)
  api.hGgml = carregarDll(arqGgml)
  if api.hBase == 0 or api.hGgml == 0:
    if api.hGgml != 0: discard FreeLibrary(api.hGgml); api.hGgml = 0
    if api.hBase != 0: discard FreeLibrary(api.hBase); api.hBase = 0
    erro = t("Não foi possível iniciar a transcrição no computador.", "Could not start local transcription.", "No se pudo iniciar la transcripción local.")
    return false

  if symWhisper(api.hBase, "ggml_log_set", api.gLogSet) and api.gLogSet != nil:
    api.gLogSet(silenciarLogWhisper, nil)

  if symWhisper(api.hGgml, "ggml_backend_load_all_from_path", api.gLoadAllFromPath) and
     api.gLoadAllFromPath != nil:
    api.gLoadAllFromPath(dirLib.cstring)

  api.hWhisper = carregarDll(arqWhisp)
  if api.hWhisper == 0:
    discard FreeLibrary(api.hGgml); api.hGgml = 0
    discard FreeLibrary(api.hBase); api.hBase = 0
    erro = t("Não foi possível iniciar a transcrição no computador.", "Could not start local transcription.", "No se pudo iniciar la transcripción local.")
    return false

  let okSimb =
    symWhisper(api.hWhisper, "whisper_log_set", api.wLogSet) and
    symWhisper(api.hWhisper, "whisper_context_default_params_by_ref", api.wCtxDefParams) and
    symWhisper(api.hWhisper, "whisper_free_context_params", api.wFreeCtxParams) and
    symWhisper(api.hWhisper, "whisper_init_from_file_with_params", api.wInitFromFile) and
    symWhisper(api.hWhisper, "whisper_free", api.wFree) and
    symWhisper(api.hWhisper, "whisper_full_default_params_by_ref", api.wFullDefParams) and
    symWhisper(api.hWhisper, "whisper_free_params", api.wFreeFullParams) and
    symWhisper(api.hWhisper, "whisper_full", api.wFull) and
    symWhisper(api.hWhisper, "whisper_full_n_segments", api.wNSegments) and
    symWhisper(api.hWhisper, "whisper_full_get_segment_text", api.wSegText)
  if not okSimb:
    discard FreeLibrary(api.hWhisper); api.hWhisper = 0
    discard FreeLibrary(api.hGgml); api.hGgml = 0
    discard FreeLibrary(api.hBase); api.hBase = 0
    erro = t("Os arquivos da transcrição no computador são de outra versão. Reinstale o LiteZapp.", "Local transcription files are from another version. Reinstall LiteZapp.", "Los archivos de transcripción local son de otra versión. Reinstala LiteZapp.")
    return false

  discard symWhisper(api.hWhisper, "whisper_full_get_segment_no_speech_prob", api.wSegNoSpeechProb)
  discard symWhisper(api.hWhisper, "whisper_full_lang_id", api.wFullLangId)
  discard symWhisper(api.hWhisper, "whisper_lang_str", api.wLangStr)

  if api.wLogSet != nil:
    api.wLogSet(silenciarLogWhisper, nil)

  api.carregada = true
  true

var
  arqContexto {.threadvar.}: string     ## modelo carregado em `ctx` (só a thread da transcrição)
  perfilContexto {.threadvar.}: int     ## índice em PERFIS_WHISPER do modelo carregado

proc arquivoModeloParaCarregar(): string {.gcsafe.} =
  ## Qualidade alta com pouca RAM livre: usa o modelo médio (se existir) em vez de travar o PC.
  if qualidadeModelo() == 1 and maquinaPoucaMemoria() and modeloValido(0):
    return caminhoModelo(0)
  caminhoModeloAtivo()

proc garantirContextoWhisper*(api: var WhisperApi, ctx: var pointer, erro: var string): bool =
  let arqModelo = arquivoModeloParaCarregar()
  if ctx != nil:
    if arqModelo.len == 0 or arqModelo == arqContexto: return true
    api.wFree(ctx)                     # a qualidade mudou: troca o modelo carregado
    ctx = nil
  if not garantirApiWhisper(api, erro): return false
  if arqModelo.len == 0:
    erro = t("O modelo de transcrição ainda não foi baixado.", "The transcription model has not been downloaded yet.", "El modelo de transcripción aún no se ha descargado.")
    return false

  let cp = api.wCtxDefParams()
  if cp == nil:
    erro = t("Falha ao preparar a transcrição.", "Failed to prepare the transcription.", "Error al preparar la transcripción.")
    return false
  defer:
    api.wFreeCtxParams(cp)

  escreverByte(cp, OFF_CTX_USE_GPU, 0)
  escreverByte(cp, OFF_CTX_FLASH_ATTN, 1)
  ctx = api.wInitFromFile(arqModelo.cstring, cp)
  if ctx == nil:
    erro = t("Memória insuficiente para carregar o modelo de transcrição.", "Not enough memory to load the transcription model.", "Memoria insuficiente para cargar el modelo de transcripción.")
    return false
  arqContexto = arqModelo
  perfilContexto = 0
  for i, m in MODELOS_TRANSCRICAO:
    if arqModelo.extractFilename == m.arquivo: perfilContexto = i
  true

proc liberarApiWhisper*(api: var WhisperApi, ctx: var pointer) =
  if ctx != nil and api.carregada:
    api.wFree(ctx)
    ctx = nil

proc promptInicialParaIdioma*(codigo: string): string {.gcsafe.} =
  ## Prompt curto por idioma para guiar pontuação e ortografia natural sem introduzir alucinações.
  case codigo.toLowerAscii()
  of "pt": "Conversa informal em português do Brasil, com pontuação natural."   # i18n-ok: prompt do whisper
  of "en": "Casual voice message with natural punctuation."
  of "es": "Mensaje de voz informal con puntuación natural."   # i18n-ok: prompt do whisper
  of "fr": "Message vocal naturel et bien ponctué."
  of "de": "Lockere Sprachnachricht mit natürlicher Zeichensetzung."
  of "it": "Messaggio vocale informale con punteggiatura naturale."
  of "nl": "Informeel spraakbericht met natuurlijke interpunctie."
  of "pl": "Swobodna wiadomość głosowa z naturalną interpunkcją."
  of "ru": "Разговорное голосовое сообщение с естественной пунктуацией."
  of "uk": "Розмовне голосове повідомлення з природною пунктуацією."
  of "tr": "Doğal noktalama işaretleriyle günlük sesli mesaj."
  of "ar": "رسالة صوتية طبيعية بعلامات الترقيم الصحيحة."
  of "hi": "स्वाभाविक विराम चिह्नों के साथ अनौपचारिक वॉयस संदेश।"
  of "ja": "自然な句読点を使った話し言葉の音声メッセージ。"
  of "ko": "자연스러운 문장 부호가 있는 일상 음성 메시지."
  of "zh": "自然口语、标点清晰的语音消息。"
  else: ""

proc audioTemFala*(amostras: openArray[float32]): bool {.gcsafe.} =
  ## Evita rodar inferência e alucinar texto quando o áudio é apenas silêncio.
  if amostras.len == 0: return false
  var pico = 0.0'f32
  var energia = 0.0'f64
  for x in amostras:
    let a = abs(x)
    if a > pico: pico = a
    energia += float64(x) * float64(x)
  let rms = float32(sqrt(energia / float64(amostras.len)))
  pico >= 0.003'f32 and rms >= 0.0004'f32

proc removerRepeticoes*(s: string): string {.gcsafe.} =
  ## Laço típico do Whisper em ruído: a mesma palavra/frase (1 a 8 palavras) 3+ vezes seguidas.
  ## Mantém uma ocorrência; repetição dupla ("não, não") é fala normal e fica.
  let palavras = unicode.splitWhitespace(s)
  proc chave(w: string): string = unicode.toLower(w).strip(chars = {',', '.', '!', '?', ';', ':'})
  var saida: seq[string]
  var i = 0
  while i < palavras.len:
    var pulou = false
    for n in 1 .. 8:
      if i + 3 * n > palavras.len: break
      var vezes = 1
      while i + (vezes + 1) * n <= palavras.len:
        var igual = true
        for k in 0 ..< n:
          if chave(palavras[i + k]) != chave(palavras[i + vezes * n + k]):
            igual = false
            break
        if not igual: break
        inc vezes
      if vezes >= 3:
        for k in 0 ..< n: saida.add palavras[i + k]
        i += vezes * n
        pulou = true
        break
    if not pulou:
      saida.add palavras[i]
      inc i
  saida.join(" ")

proc limparTextoTranscricao*(s: string): string {.gcsafe.} =
  ## Remove artefatos comuns do Whisper ([Música], [Silêncio], quebras) e ajusta espaços/capitalização.
  var limpo = ""
  var i = 0
  while i < s.len:
    if s[i] in {'[', '('}:
      let fecho = if s[i] == '[': ']' else: ')'
      let fim = s.find(fecho, i + 1)
      if fim > i:
        let tag = s[i + 1 ..< fim].strip().toLowerAscii()
        if tag in ["música", "musica", "music", "silêncio", "silencio", "silence",   # i18n-ok: marcas do whisper
                   "aplausos", "applause", "risos", "laughter", "inaudível", "inaudivel",
                   "inaudible", "barulho", "noise", "sem áudio", "blank_audio"]:   # i18n-ok: marcas do whisper
          i = fim + 1
          continue
    limpo.add s[i]
    inc i

  var colapsado = newStringOfCap(limpo.len)
  var espaco = false
  for c in limpo:
    if c in {'\r', '\n', '\t', ' '}:
      if colapsado.len > 0 and not espaco:
        colapsado.add ' '
        espaco = true
    else:
      if c in {',', '.', '!', '?', ';', ':'} and colapsado.len > 0 and colapsado[^1] == ' ':
        colapsado.setLen(colapsado.len - 1)
      colapsado.add c
      espaco = false
  result = colapsado.strip()
  if result.len > 0:
    var pos = 0
    var r: Rune
    fastRuneAt(result, pos, r, true)
    let up = r.toUpper()
    if up != r:
      result = $up & result[pos .. ^1]

proc janelaEncoder(perfil: PerfilWhisper, nAmostras: int): int {.gcsafe.} =
  ## Áudio curto não precisa da janela inteira de 30 s: o encoder (a parte mais pesada) fica
  ## proporcional à fala. 0 = padrão do Whisper (janela inteira).
  let seg = nAmostras.float / TAXA_AMOSTRAS.float
  if seg > SEG_MAX_JANELA_REDUZIDA: return 0
  let ctx = int(ceil(seg * 50.0 * perfil.folgaCtx)) + 64
  if ctx >= AUDIO_CTX_COMPLETO: 0 else: max(perfil.ctxMin, ctx)

proc limiteTokens(nAmostras: int): int {.gcsafe.} =
  ## Teto de tokens por janela de 30 s, proporcional à fala: em ruído ou áudio curto o modelo pode
  ## repetir a mesma frase até o fim da janela (lento e sem sentido).
  let seg = min(30.0, nAmostras.float / TAXA_AMOSTRAS.float)
  int(ceil(seg * TOKENS_POR_SEG)) + TOKENS_FOLGA

proc configurarParametrosWhisper(fp: pointer, idiomaC, promptC: cstring,
                                 perfilIdx, nAmostras: int) {.gcsafe.} =
  let perfil = PERFIS_WHISPER[max(0, min(PERFIS_WHISPER.high, perfilIdx))]
  escreverI32(fp, OFF_FULL_STRATEGY, 0)
  escreverI32(fp, OFF_FULL_N_THREADS, int32(threadsWhisperIdeal(perfilIdx)))
  escreverI32(fp, OFF_FULL_AUDIO_CTX, int32(janelaEncoder(perfil, nAmostras)))
  escreverI32(fp, OFF_FULL_MAX_TOKENS, int32(limiteTokens(nAmostras)))
  escreverByte(fp, OFF_FULL_TRANSLATE, 0)
  escreverByte(fp, OFF_FULL_NO_CONTEXT, 1)
  # With the time marks Whisper goes on from where the speech stopped. Without them it jumped to the next 30 seconds,
  # and everything after a longer pause was lost.
  escreverByte(fp, OFF_FULL_NO_TIMESTAMPS, 0)
  escreverByte(fp, OFF_FULL_SINGLE_SEGMENT, 0)
  escreverByte(fp, OFF_FULL_PRINT_SPECIAL, 0)
  escreverByte(fp, OFF_FULL_PRINT_PROGRESS, 0)
  escreverByte(fp, OFF_FULL_PRINT_REALTIME, 0)
  escreverByte(fp, OFF_FULL_PRINT_TIMESTAMPS, 0)
  if promptC != nil:
    escreverPtr(fp, OFF_FULL_INITIAL_PROMPT, cast[pointer](promptC))
    escreverByte(fp, OFF_FULL_CARRY_INITIAL_PROMPT, 1)
  escreverPtr(fp, OFF_FULL_LANGUAGE, cast[pointer](idiomaC))
  escreverByte(fp, OFF_FULL_DETECT_LANGUAGE, 0)
  escreverByte(fp, OFF_FULL_SUPPRESS_BLANK, 1)
  escreverByte(fp, OFF_FULL_SUPPRESS_NST, 1)
  escreverF32(fp, OFF_FULL_TEMPERATURE_INC, perfil.temperaturaInc)
  escreverF32(fp, OFF_FULL_NO_SPEECH_THOLD, perfil.noSpeechThold)
  escreverI32(fp, OFF_FULL_GREEDY_BEST_OF, int32(bestOfIdeal()))
  escreverPtr(fp, OFF_FULL_ABORT_CALLBACK, cast[pointer](shouldAbort))

proc coletarSegmentosWhisper(api: WhisperApi, ctx: pointer): string {.gcsafe.} =
  let nSeg = api.wNSegments(ctx)
  var partes: seq[string]
  for i in 0 ..< nSeg:
    let seg = api.wSegText(ctx, cint(i))
    if seg == nil: continue
    let t = ($seg).replace("\r", " ").replace("\n", " ").strip()
    if t.len == 0: continue
    if api.wSegNoSpeechProb != nil and t.len <= 16 and
       api.wSegNoSpeechProb(ctx, cint(i)) >= 0.78'f32:
      continue
    partes.add t
  limparTextoTranscricao(removerRepeticoes(partes.join(" ")))

proc executarWhisper*(api: var WhisperApi, ctx: pointer, amostras: var seq[float32],
                      textoOut, erroOut: var string, idioma = "pt",
                      verificarFala = true): bool {.gcsafe.} =
  textoOut = ""
  erroOut = ""
  if ctx == nil:
    erroOut = t("Modelo de transcrição não carregado.", "Transcription model not loaded.", "Modelo de transcripción no cargado.")
    return false
  if amostras.len == 0:
    erroOut = t("O áudio está vazio.", "The audio is empty.", "El audio está vacío.")
    return false
  if verificarFala and not audioTemFala(amostras):
    erroOut = semFala()
    return false

  var preparadas = apararSilencioBordas(amostras)
  if preparadas.len < TAXA_AMOSTRAS:
    preparadas.setLen(TAXA_AMOSTRAS)     # mínimo de 1 s (completa com silêncio)

  let fp = api.wFullDefParams(0)
  if fp == nil:
    erroOut = t("Falha ao preparar a transcrição.", "Failed to prepare the transcription.", "Error al preparar la transcripción.")
    return false
  defer:
    api.wFreeFullParams(fp)

  let codIdioma = if idioma.len > 0: idioma else: "pt"
  let promptStr = promptInicialParaIdioma(codIdioma)
  configurarParametrosWhisper(fp, codIdioma.cstring,
    (if promptStr.len > 0: promptStr.cstring else: nil), perfilContexto, preparadas.len)

  let rc = api.wFull(ctx, fp, unsafeAddr preparadas[0], cint(preparadas.len))
  if rc != 0:
    erroOut = t("Falha na transcrição (código ", "Transcription failed (code ", "Error en la transcripción (código ") & $rc & ")."
    return false

  textoOut = coletarSegmentosWhisper(api, ctx)
  if textoOut.len == 0:
    erroOut = semFala()
    return false
  true

proc idiomaUsadoWhisper*(api: WhisperApi, ctx: pointer): string {.gcsafe.} =
  if ctx == nil or api.wFullLangId == nil or api.wLangStr == nil: return ""
  let s = api.wLangStr(api.wFullLangId(ctx))
  if s == nil: "" else: $s

proc processarPedidoTranscricao(api: var WhisperApi, ctx: var pointer,
                                pedido: PedidoTranscricao): ResultadoTranscricao {.gcsafe.} =
  result = ResultadoTranscricao(msgId: pedido.msgId, chatId: pedido.chatId)
  try:
    var erro = ""
    var amostras: seq[float32]
    if not decodificarAudioPara16kMono(pedido.caminhoAudio, amostras, erro):
      result.erro = t("Não foi possível abrir o áudio para transcrever.", "Could not open the audio to transcribe.", "No se pudo abrir el audio para transcribir.")
    elif not audioTemFala(amostras):
      result.erro = semFala()
    elif motorOnline(pedido.motor):
      var texto = ""
      if transcreverOnline(pedido.motor, pedido.chave, pedido.caminhoAudio, pedido.idioma, texto, erro):
        result.ok = true
        result.texto = limparTextoTranscricao(texto)
        if not salvarTranscricaoBanco(pedido.msgId, result.texto):
          escreverLog("TRANSCRIÇÃO: não foi possível persistir no SQLite a mensagem " & pedido.msgId)
      else:
        result.erro = erro
    elif not garantirContextoWhisper(api, ctx, erro):
      result.erro = erro
    else:
      var texto = ""                   # executarWhisper já apara o silêncio das bordas
      if executarWhisper(api, ctx, amostras, texto, erro, pedido.idioma, verificarFala = false):
        result.ok = true
        result.texto = texto
        if not salvarTranscricaoBanco(pedido.msgId, texto):
          escreverLog("TRANSCRIÇÃO: não foi possível persistir no SQLite a mensagem " & pedido.msgId)
      else:
        result.erro = erro
  except CatchableError as e:
    result.erro = t("Erro inesperado ao transcrever: ", "Unexpected error while transcribing: ", "Error inesperado al transcribir: ") & e.msg
    registrarExcecao("TRANSCRIÇÃO: falha no worker")

proc workerTranscricao() {.thread.} =
  discard SetThreadPriority(GetCurrentThread(), THREAD_PRIORITY_BELOW_NORMAL)
  var api: WhisperApi
  var ctx: pointer = nil

  while true:
    let pedido = canalPedidos.recv()
    case (if stopping.load: atEncerrar else: pedido.acao)
    of atEncerrar:
      liberarApiWhisper(api, ctx)
      fecharBanco()
      break
    of atLiberar:
      liberarApiWhisper(api, ctx)
    of atTranscrever:
      let res = processarPedidoTranscricao(api, ctx, pedido)
      if stopping.load and not res.ok: continue     # given up: it stays in the list of what is left
      if not res.ok and res.erro.len > 0:
        escreverLog("TRANSCRIÇÃO (" & pedido.msgId & "): " & res.erro)
      canalResultados.send(res)

      if pedido.hwndAlvo != 0 and IsWindow(pedido.hwndAlvo) != 0:
        discard PostMessageW(pedido.hwndAlvo, WM_TRANSCRICAO_MSG, 0, 0)

      let mem = memoriaSistemaMB()
      if mem.livreMB > 0 and mem.livreMB < LIMITE_RAM_LIVRE_CRITICO_MB and canalPedidos.peek() == 0:
        liberarApiWhisper(api, ctx)

proc runWorker() {.thread.} =
  workerTranscricao()
  workerDone.store(true)

proc garantirWorker() =
  if not canaisAbertos:
    open(canalPedidos)
    open(canalResultados)
    canaisAbertos = true
  if not workerIniciado:
    createThread(workerThread, runWorker)
    workerIniciado = true

proc solicitarTranscricao*(msgId, chatId, caminhoAudio: string, hwndAlvo: HWND): bool =
  ## Enfileira a mensagem de voz para a worker thread única. Devolve false se já está em andamento.
  if msgId.len == 0 or caminhoAudio.len == 0: return false
  if msgId in ativosIds: return false
  ativosIds.incl(msgId)
  let cfg = carregarConfigApp()
  let idiomaCfg = codigoIdiomaValido(cfg.transcricaoIdioma)
  let motor = cfg.transcricaoMotor
  let chave = if motorOnline(motor): lerChaveIa(motor) else: ""

  try:
    garantirWorker()
    canalPedidos.send(PedidoTranscricao(
      acao: atTranscrever,
      msgId: msgId,
      chatId: chatId,
      caminhoAudio: caminhoAudio,
      idioma: idiomaCfg,
      motor: motor,
      chave: chave,
      hwndAlvo: hwndAlvo
    ))
    if not motorOnline(motor): contextoPodeEstarAtivo = true
    ultimaAtividadeUiMs = uint64(GetTickCount64())
    true
  except CatchableError as e:
    ativosIds.excl(msgId)
    escreverLog("TRANSCRIÇÃO: falha ao enfileirar pedido: " & e.msg)
    false

proc liberarContextoTranscricao*() =
  ## Solicita `whisper_free` na worker thread caso o usuário desative a transcrição ou fique ocioso.
  contextoPodeEstarAtivo = false
  if not workerIniciado: return
  try:
    canalPedidos.send(PedidoTranscricao(acao: atLiberar))
  except CatchableError:
    discard

proc verificarOciosidadeTranscricao*() =
  ## Libera RAM do modelo quando ocioso (45 s em PCs de 4 GB / pouca RAM; 5 min nos demais).
  if not contextoPodeEstarAtivo or not workerIniciado or ativosIds.len > 0: return
  let limite = if maquinaPoucaMemoria(): OCIOSO_RAM_BAIXA_MS else: OCIOSO_RAM_NORMAL_MS
  if uint64(GetTickCount64()) - ultimaAtividadeUiMs >= limite:
    liberarContextoTranscricao()

proc encerrarTranscricao*(waitMs = 3_000): seq[string] =
  ## The program is closing: gives up the current one right away, frees Whisper and returns the messages that were left.
  ## waitMs: for the thread to stop; an online request may take longer.
  if not workerIniciado: return
  stopping.store(true)
  try: canalPedidos.send(PedidoTranscricao(acao: atEncerrar))
  except CatchableError: discard
  let limit = uint64(GetTickCount64()) + uint64(waitMs)
  while not workerDone.load and uint64(GetTickCount64()) < limit: Sleep(10)
  var ready: ResultadoTranscricao
  while proximoResultadoTranscricao(ready): discard     # already saved: not left
  for id in ativosIds: result.add id
  if not workerDone.load: return     # still in an online request: the end of the process takes the thread
  joinThread(workerThread)
  workerIniciado = false
  close(canalPedidos)
  close(canalResultados)
  canaisAbertos = false
