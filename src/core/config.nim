## LiteZapp — configurações gerais do app (aba "Configurações").
## Mesmo padrão de core/sounds.nim: arquivo texto chave=valor, sem lib de ini. Cada setter grava na
## hora (sem botão "Salvar"); só "Restaurar padrões" volta tudo de uma vez.
## Módulo puro (sem Windows): pode ser importado por qualquer outro módulo sem gerar ciclo.
import std/[os, strutils]
import app_data
import app_log
import app_version, media_queue, media_storage, semver

when defined(windows):
  proc getUserDefaultLocaleName(buf: ptr uint16, cch: int32): int32
    {.stdcall, dynlib: "kernel32", importc: "GetUserDefaultLocaleName".}

const VELOCIDADES_AUDIO* = [1.0, 1.25, 1.5, 1.75, 2.0]   ## passos de V / Shift+V nas mensagens de áudio e vídeo

type
  Idioma* = enum
    idPt, idEn, idEs

  Tema* = enum
    temClaro, temEscuro, temSistema

const
  IDIOMA_CHAVES: array[Idioma, string] = ["pt", "en", "es"]
  TEMA_CHAVES: array[Tema, string] = ["claro", "escuro", "sistema"]

proc localeDoSistema*(): string =
  ## Idioma e país do Windows em minúsculas, como "pt-br" ou "en-us". Vazio se não der para ler.
  when defined(windows):
    var buf: array[85, uint16]
    let n = getUserDefaultLocaleName(addr buf[0], buf.len.int32)
    if n <= 1: return
    for i in 0 ..< (n - 1):
      if buf[i] == 0 or buf[i] > 127: break
      result.add chr(buf[i])
    result = result.toLowerAscii()

proc windowsDoBrasil*(): bool =
  ## Verdadeiro se o Windows está configurado no Brasil (ou se não deu para saber o país).
  let cod = localeDoSistema()
  cod.len == 0 or cod.endsWith("-br") or not cod.contains('-')

proc idiomaDoSistema(): Idioma =
  ## Inglês, espanhol ou português, conforme o idioma da interface do Windows.
  ## Qualquer outro idioma fica em português, que é o padrão do LiteZapp.
  result = idPt
  let cod = localeDoSistema()
  if cod.startsWith("en"): result = idEn
  elif cod.startsWith("es"): result = idEs
  elif cod.startsWith("pt"): result = idPt

const CHANNEL_KEYS: array[ReleaseChannel, string] = ["stable", "alpha"]

type
  Config = object
    idioma: Idioma
    minimizarBandejaAoFechar: bool
    confirmarAntesSair: bool
    tema: Tema
    verificarAtualizacoesAuto: bool
    updateChannel: ReleaseChannel
    mostrarNotificacaoMensagem: bool
    baixarMidiasAuto: bool
    autoDownloadSkip: set[CategoriaMidia]   ## kinds that do not download by themselves
    videoNaConversa: bool        ## chave geral do vídeo de link tocado dentro da conversa
    dispositivoSaidaId: string
    dispositivoEntradaId: string
    velocidadeAudio: float       ## mensagens de voz
    velocidadeMidia: float       ## arquivos de áudio e vídeos da conversa
    atalhoMostrarMods: int       ## RegisterHotKey: 1 Alt, 2 Ctrl, 4 Shift, 8 Win. 0 = nenhum.
    atalhoMostrarTecla: int      ## código virtual. 0 = atalho para mostrar a janela desligado.

var
  cfg: Config
  carregada = false
  currentPolicy: DownloadPolicy    ## cópia sem memória do GC: a thread do WhatsApp só lê esta
  ouvinteVideo: proc () {.closure.}  ## a conversa aberta: mostra ou tira os botões de vídeo na hora
  idiomaUi* = 0                    ## 0 pt, 1 en, 2 es. Inteiro, para a tradução ser lida fora da thread da interface.

proc arquivoConfig(): string = dirDados() / "config.cfg"

proc padroes(): Config =
  Config(
    idioma: idiomaDoSistema(),
    minimizarBandejaAoFechar: true,
    confirmarAntesSair: false,
    tema: temSistema,
    verificarAtualizacoesAuto: true,
    updateChannel: defaultChannel(VERSAO_APP),
    mostrarNotificacaoMensagem: true,
    baixarMidiasAuto: false,
    autoDownloadSkip: DEFAULT_SKIP,
    videoNaConversa: false,
    dispositivoSaidaId: "",
    dispositivoEntradaId: "",
    velocidadeAudio: 1.0,
    velocidadeMidia: 1.0)

proc updatePolicy() =
  currentPolicy = DownloadPolicy(everything: cfg.baixarMidiasAuto, skip: cfg.autoDownloadSkip)

proc skipToText(skip: set[CategoriaMidia]): string =
  for c in skip:
    if result.len > 0: result.add ","
    result.add nomePasta(c)

proc textToSkip(text: string): set[CategoriaMidia] =
  for part in text.split(','):
    for c in CategoriaMidia:
      if nomePasta(c) == part.strip(): result.incl c

proc salvarConfig*() =
  ## Grava config.cfg. Nunca levanta erro: falha só vai para o log.
  try:
    createDir(dirDados())
    var t = "# LiteZapp - configurações gerais.\n"   # i18n-ok: cabeçalho do arquivo config.cfg
    t.add "idioma=" & IDIOMA_CHAVES[cfg.idioma] & "\n"
    t.add "idioma_escolhido=1\n"
    t.add "minimizar_bandeja_ao_fechar=" & (if cfg.minimizarBandejaAoFechar: "1" else: "0") & "\n"
    t.add "confirmar_antes_sair=" & (if cfg.confirmarAntesSair: "1" else: "0") & "\n"
    t.add "tema=" & TEMA_CHAVES[cfg.tema] & "\n"
    t.add "verificar_atualizacoes_auto=" & (if cfg.verificarAtualizacoesAuto: "1" else: "0") & "\n"
    t.add "update_channel=" & CHANNEL_KEYS[cfg.updateChannel] & "\n"
    t.add "mostrar_notificacao_mensagem=" & (if cfg.mostrarNotificacaoMensagem: "1" else: "0") & "\n"
    t.add "baixar_midias_auto=" & (if cfg.baixarMidiasAuto: "1" else: "0") & "\n"
    t.add "auto_download_skip=" & skipToText(cfg.autoDownloadSkip) & "\n"
    t.add "audio_split=1\n"   # the list above knows audio files apart from voice messages
    t.add "video_na_conversa=" & (if cfg.videoNaConversa: "1" else: "0") & "\n"
    t.add "dispositivo_saida_id=" & cfg.dispositivoSaidaId & "\n"
    t.add "dispositivo_entrada_id=" & cfg.dispositivoEntradaId & "\n"
    t.add "velocidade_audio=" & formatFloat(cfg.velocidadeAudio, ffDecimal, 2) & "\n"
    t.add "velocidade_midia=" & formatFloat(cfg.velocidadeMidia, ffDecimal, 2) & "\n"
    if cfg.atalhoMostrarTecla > 0:
      t.add "atalho_mostrar=" & $cfg.atalhoMostrarMods & "," & $cfg.atalhoMostrarTecla & "\n"
    writeFile(arquivoConfig(), t)
    updatePolicy()
    idiomaUi = cfg.idioma.ord
  except Exception:
    registrarExcecao("Erro ao salvar config.cfg")

proc carregarConfig*() =
  ## Lê config.cfg. Na primeira vez (ou numa config antiga, de antes da pessoa escolher)
  ## o idioma é o do Windows. Depois disso só muda em Configurações.
  carregada = true
  cfg = padroes()
  try:
    createDir(dirDados())
    if not fileExists(arquivoConfig()):
      salvarConfig()
      return
    var jaEscolheu, audioSplit = false
    for linha in readFile(arquivoConfig()).splitLines():
      let l = linha.strip()
      if l.len == 0 or l[0] == '#': continue
      let p = l.find('=')
      if p <= 0: continue
      let chave = l[0 ..< p].strip().toLowerAscii()
      let valor = l[p + 1 .. ^1].strip()
      case chave
      of "idioma":
        for i in Idioma:
          if IDIOMA_CHAVES[i] == valor: cfg.idioma = i
      of "idioma_escolhido": jaEscolheu = valor == "1"
      of "minimizar_bandeja_ao_fechar": cfg.minimizarBandejaAoFechar = valor != "0"
      of "confirmar_antes_sair": cfg.confirmarAntesSair = valor != "0"
      of "tema":
        for i in Tema:
          if TEMA_CHAVES[i] == valor: cfg.tema = i
      of "verificar_atualizacoes_auto": cfg.verificarAtualizacoesAuto = valor != "0"
      of "update_channel":
        for c in ReleaseChannel:
          if CHANNEL_KEYS[c] == valor: cfg.updateChannel = c
      of "mostrar_notificacao_mensagem": cfg.mostrarNotificacaoMensagem = valor != "0"
      of "baixar_midias_auto": cfg.baixarMidiasAuto = valor != "0"
      of "auto_download_skip": cfg.autoDownloadSkip = textToSkip(valor)
      of "audio_split": audioSplit = valor == "1"
      of "video_na_conversa": cfg.videoNaConversa = valor != "0"
      of "dispositivo_saida_id": cfg.dispositivoSaidaId = valor
      of "dispositivo_entrada_id": cfg.dispositivoEntradaId = valor
      of "velocidade_audio", "velocidade_midia":
        try:
          let v = parseFloat(valor)
          if chave == "velocidade_audio": cfg.velocidadeAudio = v
          else: cfg.velocidadeMidia = v
        except ValueError: discard
      of "atalho_mostrar":
        let partes = valor.split(',')
        if partes.len == 2:
          try:
            let mods = parseInt(partes[0].strip()) and 0x0F
            let tecla = parseInt(partes[1].strip())
            if tecla in 1..254:
              cfg.atalhoMostrarMods = mods
              cfg.atalhoMostrarTecla = tecla
          except ValueError: discard
      else: discard
    cfg.autoDownloadSkip = withAudioSplit(cfg.autoDownloadSkip, audioSplit)
    if not jaEscolheu:
      cfg.idioma = idiomaDoSistema()
      salvarConfig()
      return
    updatePolicy()
    idiomaUi = cfg.idioma.ord
  except Exception:
    registrarExcecao("Erro ao ler config.cfg")

proc garantirConfig() =
  if not carregada: carregarConfig()

proc aoMudarVideoNaConversa*(p: proc () {.closure.}) =
  ouvinteVideo = p

proc avisarVideoNaConversa(antes: bool) =
  if cfg.videoNaConversa != antes and not ouvinteVideo.isNil: ouvinteVideo()

proc restaurarPadroes*() =
  let videoAntes = cfg.videoNaConversa
  cfg = padroes()
  updatePolicy()
  idiomaUi = cfg.idioma.ord
  salvarConfig()
  avisarVideoNaConversa(videoAntes)

# ---- Leitura --------------------------------------------------------------------------------------

proc idioma*(): Idioma =
  garantirConfig()
  cfg.idioma

proc codigoIdioma*(): string =
  garantirConfig()
  IDIOMA_CHAVES[cfg.idioma]

proc minimizarBandejaAoFechar*(): bool =
  garantirConfig()
  cfg.minimizarBandejaAoFechar

proc confirmarAntesSair*(): bool =
  garantirConfig()
  cfg.confirmarAntesSair

proc tema*(): Tema =
  garantirConfig()
  cfg.tema

proc verificarAtualizacoesAuto*(): bool =
  garantirConfig()
  cfg.verificarAtualizacoesAuto

proc updateChannel*(): ReleaseChannel =
  garantirConfig()
  cfg.updateChannel

proc mostrarNotificacaoMensagem*(): bool =
  garantirConfig()
  cfg.mostrarNotificacaoMensagem

proc downloadPolicy*(): DownloadPolicy {.gcsafe.} =
  ## Não lê `cfg`: a thread do WhatsApp chama isto dentro de tickMidias.
  currentPolicy

proc baixarMidiasAuto*(): bool {.gcsafe.} = currentPolicy.everything

proc autoDownloadSkip*(): set[CategoriaMidia] =
  garantirConfig()
  cfg.autoDownloadSkip

proc videoNaConversa*(): bool =
  ## Configurações, categoria Reprodução (video_na_conversa no config.cfg). Desligada, o padrão: sem botão "Reproduzir vídeo", sem busca de título e sem player.
  garantirConfig()
  cfg.videoNaConversa

proc dispositivoSaidaId*(): string =
  garantirConfig()
  cfg.dispositivoSaidaId

proc dispositivoEntradaId*(): string =
  garantirConfig()
  cfg.dispositivoEntradaId

proc indiceVelocidade*(v: float): int =
  ## Passo de VELOCIDADES_AUDIO mais próximo de v (valor estranho no arquivo vira o passo mais perto).
  result = 0
  for i, p in VELOCIDADES_AUDIO:
    if abs(p - v) < abs(VELOCIDADES_AUDIO[result] - v): result = i

proc proximaVelocidade*(atual: float, passo: int): float =
  ## Sobe (passo > 0) ou desce (passo < 0) um passo; para nas pontas (1x e 2x), sem dar a volta.
  VELOCIDADES_AUDIO[clamp(indiceVelocidade(atual) + passo, 0, VELOCIDADES_AUDIO.high)]

proc textoVelocidade*(v: float): string =
  ## "1x", "1,25x", "2x" (em inglês, com ponto: "1.25x").
  result = formatFloat(v, ffDecimal, 2)
  result.trimZeros()
  if idiomaUi != idEn.ord: result = result.replace('.', ',')
  result.add "x"

proc velocidadeAudio*(): float =
  ## Última velocidade escolhida nas mensagens de voz; vale para as próximas e depois de reabrir o programa.
  garantirConfig()
  VELOCIDADES_AUDIO[indiceVelocidade(cfg.velocidadeAudio)]

proc velocidadeMidia*(): float =
  ## O mesmo para arquivos de áudio e vídeos: separada, para a voz acelerada não acelerar a música.
  garantirConfig()
  VELOCIDADES_AUDIO[indiceVelocidade(cfg.velocidadeMidia)]

# ---- Escrita (cada setter persiste na hora) --------------------------------------------------------

proc definirIdioma*(v: Idioma) =
  garantirConfig()
  cfg.idioma = v
  salvarConfig()

proc definirMinimizarBandejaAoFechar*(v: bool) =
  garantirConfig()
  cfg.minimizarBandejaAoFechar = v
  salvarConfig()

proc definirConfirmarAntesSair*(v: bool) =
  garantirConfig()
  cfg.confirmarAntesSair = v
  salvarConfig()

proc definirTema*(v: Tema) =
  garantirConfig()
  cfg.tema = v
  salvarConfig()

proc definirVerificarAtualizacoesAuto*(v: bool) =
  garantirConfig()
  cfg.verificarAtualizacoesAuto = v
  salvarConfig()

proc setUpdateChannel*(channel: ReleaseChannel) =
  garantirConfig()
  cfg.updateChannel = channel
  salvarConfig()

proc definirMostrarNotificacaoMensagem*(v: bool) =
  garantirConfig()
  cfg.mostrarNotificacaoMensagem = v
  salvarConfig()

proc definirBaixarMidiasAuto*(v: bool) =
  garantirConfig()
  cfg.baixarMidiasAuto = v
  salvarConfig()

proc setAutoDownloadSkip*(kinds: set[CategoriaMidia]) =
  garantirConfig()
  cfg.autoDownloadSkip = kinds
  salvarConfig()

proc definirVideoNaConversa*(v: bool) =
  garantirConfig()
  let antes = cfg.videoNaConversa
  cfg.videoNaConversa = v
  salvarConfig()
  avisarVideoNaConversa(antes)

proc definirDispositivoSaidaId*(v: string) =
  garantirConfig()
  cfg.dispositivoSaidaId = v
  salvarConfig()

proc definirDispositivoEntradaId*(v: string) =
  garantirConfig()
  cfg.dispositivoEntradaId = v
  salvarConfig()

proc definirVelocidadeAudio*(v: float) =
  garantirConfig()
  cfg.velocidadeAudio = v
  salvarConfig()

proc definirVelocidadeMidia*(v: float) =
  garantirConfig()
  cfg.velocidadeMidia = v
  salvarConfig()

proc atalhoMostrar*(): tuple[mods, tecla: int] =
  ## Combinação global que traz a janela principal. tecla 0 = nenhuma.
  garantirConfig()
  (cfg.atalhoMostrarMods, cfg.atalhoMostrarTecla)

proc definirAtalhoMostrar*(mods, tecla: int) =
  garantirConfig()
  cfg.atalhoMostrarMods = mods and 0x0F
  cfg.atalhoMostrarTecla = if tecla in 1..254: tecla else: 0
  if cfg.atalhoMostrarTecla == 0: cfg.atalhoMostrarMods = 0
  salvarConfig()
