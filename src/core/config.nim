## LiteZapp — configurações gerais do app (aba "Configurações").
## Mesmo padrão de core/sounds.nim: arquivo texto chave=valor, sem lib de ini. Cada setter grava na
## hora (sem botão "Salvar"); só "Restaurar padrões" volta tudo de uma vez.
## Módulo puro (sem Windows): pode ser importado por qualquer outro módulo sem gerar ciclo.
import std/[os, strutils]
import app_data
import app_log
import app_version, media_queue, media_storage, saved_names, semver, shortcut_rules

when defined(windows):
  proc getUserDefaultLocaleName(buf: ptr uint16, cch: int32): int32
    {.stdcall, dynlib: "kernel32", importc: "GetUserDefaultLocaleName".}
  proc getUserGeoID(geoClass: int32): int32 {.stdcall, dynlib: "kernel32", importc: "GetUserGeoID".}
  proc getGeoInfoW(location, geoType: int32, data: ptr uint16, cch: int32, langId: uint16): int32
    {.stdcall, dynlib: "kernel32", importc: "GetGeoInfoW".}

const VELOCIDADES_AUDIO* = [1.0, 1.25, 1.5, 1.75, 2.0]   ## passos de V / Shift+V nas mensagens de áudio e vídeo

type
  Idioma* = enum
    idPt, idEn, idEs

  Tema* = enum
    temClaro, temEscuro, temSistema

const
  IDIOMA_CHAVES: array[Idioma, string] = ["pt", "en", "es"]
  TEMA_CHAVES: array[Tema, string] = ["light", "dark", "system"]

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

proc windowsCallingCode*(): string =
  ## Country code of the "Country or region" of Windows, as "55". Brazil when it cannot be read, as windowsDoBrasil.
  when defined(windows):
    const GEOCLASS_NATION = 16'i32
    const GEO_DIALINGCODE = 14'i32   # Windows 10 and later
    let geo = getUserGeoID(GEOCLASS_NATION)
    if geo > 0:
      var buf: array[16, uint16]
      let n = getGeoInfoW(geo, GEO_DIALINGCODE, addr buf[0], buf.len.int32, 0)
      for i in 0 ..< max(0, n - 1):
        if buf[i] in 0x30'u16 .. 0x39'u16: result.add chr(buf[i])
      if result.len > 0: return
  if windowsDoBrasil(): "55" else: ""

proc idiomaDoSistema(): Idioma =
  ## Inglês, espanhol ou português, conforme o idioma da interface do Windows.
  ## Qualquer outro idioma fica em português, que é o padrão do LiteZapp.
  result = idPt
  let cod = localeDoSistema()
  if cod.startsWith("en"): result = idEn
  elif cod.startsWith("es"): result = idEs
  elif cod.startsWith("pt"): result = idPt

type UnreadCount* = enum ucMessages, ucChats   ## what the window title, the tray and the shortcut count

const UNREAD_KEYS: array[UnreadCount, string] = ["messages", "chats"]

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
    unreadCount: UnreadCount
    baixarMidiasAuto: bool
    autoDownloadSkip: set[CategoriaMidia]   ## kinds that do not download by themselves
    videoNaConversa: bool        ## chave geral do vídeo de link tocado dentro da conversa
    linkPreviews: bool           ## looks for the title and the image of the links that the person sends
    dispositivoSaidaId: string
    dispositivoEntradaId: string
    velocidadeAudio: float       ## mensagens de voz
    velocidadeMidia: float       ## arquivos de áudio e vídeos da conversa
    shortcuts: Shortcuts

var
  cfg: Config
  carregada = false
  currentPolicy: DownloadPolicy    ## cópia sem memória do GC: a thread do WhatsApp só lê esta
  ouvinteVideo: proc () {.closure.}  ## a conversa aberta: mostra ou tira os botões de vídeo na hora
  shortcutListeners: seq[proc () {.nimcall.}]   ## global hotkeys and menus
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
    linkPreviews: true,
    dispositivoSaidaId: "",
    dispositivoEntradaId: "",
    velocidadeAudio: 1.0,
    velocidadeMidia: 1.0,
    shortcuts: firstShortcuts())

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
    var t = "# LiteZapp - general settings.\n"
    t.add "language=" & IDIOMA_CHAVES[cfg.idioma] & "\n"
    t.add "language_chosen=1\n"
    t.add "close_to_tray=" & (if cfg.minimizarBandejaAoFechar: "1" else: "0") & "\n"
    t.add "confirm_exit=" & (if cfg.confirmarAntesSair: "1" else: "0") & "\n"
    t.add "theme=" & TEMA_CHAVES[cfg.tema] & "\n"
    t.add "auto_check_updates=" & (if cfg.verificarAtualizacoesAuto: "1" else: "0") & "\n"
    t.add "update_channel=" & CHANNEL_KEYS[cfg.updateChannel] & "\n"
    t.add "message_notifications=" & (if cfg.mostrarNotificacaoMensagem: "1" else: "0") & "\n"
    t.add "unread_count=" & UNREAD_KEYS[cfg.unreadCount] & "\n"
    t.add "auto_download_all=" & (if cfg.baixarMidiasAuto: "1" else: "0") & "\n"
    t.add "auto_download_skip=" & skipToText(cfg.autoDownloadSkip) & "\n"
    t.add "audio_split=1\n"   # the list above knows audio files apart from voice messages
    t.add "video_in_chat=" & (if cfg.videoNaConversa: "1" else: "0") & "\n"
    t.add "link_previews=" & (if cfg.linkPreviews: "1" else: "0") & "\n"
    t.add "output_device_id=" & cfg.dispositivoSaidaId & "\n"
    t.add "input_device_id=" & cfg.dispositivoEntradaId & "\n"
    t.add "voice_speed=" & formatFloat(cfg.velocidadeAudio, ffDecimal, 2) & "\n"
    t.add "media_speed=" & formatFloat(cfg.velocidadeMidia, ffDecimal, 2) & "\n"
    for a in ShortcutAction:       # only what the person changed: a new default reaches everyone else
      if cfg.shortcuts[a] != firstCombos(a):
        t.add settingKey(a) & "=" & combosToText(cfg.shortcuts[a]) & "\n"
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
    var chosenShortcuts: set[ShortcutAction]
    for chave, valor in generalSettings(readFile(arquivoConfig())):
      case chave
      of "language":
        for i in Idioma:
          if IDIOMA_CHAVES[i] == valor: cfg.idioma = i
      of "language_chosen": jaEscolheu = valor == "1"
      of "close_to_tray": cfg.minimizarBandejaAoFechar = valor != "0"
      of "confirm_exit": cfg.confirmarAntesSair = valor != "0"
      of "theme":
        for i in Tema:
          if TEMA_CHAVES[i] == valor: cfg.tema = i
      of "auto_check_updates": cfg.verificarAtualizacoesAuto = valor != "0"
      of "update_channel":
        for c in ReleaseChannel:
          if CHANNEL_KEYS[c] == valor: cfg.updateChannel = c
      of "message_notifications": cfg.mostrarNotificacaoMensagem = valor != "0"
      of "unread_count":
        for c in UnreadCount:
          if UNREAD_KEYS[c] == valor: cfg.unreadCount = c
      of "auto_download_all": cfg.baixarMidiasAuto = valor != "0"
      of "auto_download_skip": cfg.autoDownloadSkip = textToSkip(valor)
      of "audio_split": audioSplit = valor == "1"
      of "video_in_chat": cfg.videoNaConversa = valor != "0"
      of "link_previews": cfg.linkPreviews = valor != "0"
      of "output_device_id": cfg.dispositivoSaidaId = valor
      of "input_device_id": cfg.dispositivoEntradaId = valor
      of "voice_speed", "media_speed":
        try:
          let v = parseFloat(valor)
          if chave == "voice_speed": cfg.velocidadeAudio = v
          else: cfg.velocidadeMidia = v
        except ValueError: discard
      else: readShortcut(cfg.shortcuts, chave, valor, chosenShortcuts)
    cfg.shortcuts.keepChosen(chosenShortcuts)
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
  ## Not the shortcuts: their page has its own button for that.
  garantirConfig()
  let videoAntes = cfg.videoNaConversa
  let shortcuts = cfg.shortcuts
  cfg = padroes()
  cfg.shortcuts = shortcuts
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

proc unreadCount*(): UnreadCount =
  garantirConfig()
  cfg.unreadCount

proc downloadPolicy*(): DownloadPolicy {.gcsafe.} =
  ## Não lê `cfg`: a thread do WhatsApp chama isto dentro de tickMidias.
  currentPolicy

proc baixarMidiasAuto*(): bool {.gcsafe.} = currentPolicy.everything

proc autoDownloadSkip*(): set[CategoriaMidia] =
  garantirConfig()
  cfg.autoDownloadSkip

proc videoNaConversa*(): bool =
  ## Configurações, categoria Reprodução (video_in_chat no config.cfg). Desligada, o padrão: sem botão "Reproduzir vídeo", sem busca de título e sem player.
  garantirConfig()
  cfg.videoNaConversa

proc linkPreviews*(): bool =
  garantirConfig()
  cfg.linkPreviews

proc setLinkPreviews*(on: bool) =
  garantirConfig()
  cfg.linkPreviews = on
  salvarConfig()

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

proc setUnreadCount*(count: UnreadCount) =
  garantirConfig()
  cfg.unreadCount = count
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

# ---- Shortcuts -------------------------------------------------------------------------------------

proc shortcutsOf*(a: ShortcutAction): seq[KeyCombo] =
  garantirConfig()
  cfg.shortcuts[a]

proc allShortcuts*(): Shortcuts =
  garantirConfig()
  cfg.shortcuts

proc onShortcutsChanged*(listener: proc () {.nimcall.}) = shortcutListeners.add listener

proc setShortcuts*(shortcuts: Shortcuts) =
  garantirConfig()
  if cfg.shortcuts == shortcuts: return
  cfg.shortcuts = shortcuts
  salvarConfig()
  for listener in shortcutListeners: listener()
