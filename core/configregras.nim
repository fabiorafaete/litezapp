## Regras e persistência das preferências da tela de Configurações do LiteZapp.
## Módulo puro (sem Win32): armazena apenas estado e serialização atômica em disco.
import std/[os, strutils]
import dados

type
  ModoTranscricao* = enum
    mtNunca = "nunca"
    mtManualmente = "manualmente"

  MotorTranscricao* = enum
    ## Onde a mensagem de voz é transcrita: no computador (Whisper) ou num serviço online com chave de API.
    moLocal = "local"
    moGemini = "gemini"
    moOpenAI = "openai"
    moGroq = "groq"

  IdiomaTranscricao* = object
    nome*: string
    codigo*: string

  ConfigNotifGrupo* = object
    sons*: bool
    alertas*: bool
    previas*: bool

  ConfigLiteZapp* = object
    transcricaoModo*: ModoTranscricao
    transcricaoIdioma*: string
    transcricaoMotor*: MotorTranscricao
    notifMensagens*: ConfigNotifGrupo
    notifGrupos*: ConfigNotifGrupo

const
  IDIOMAS_TRANSCRICAO*: array[16, IdiomaTranscricao] = [
    IdiomaTranscricao(nome: "Português", codigo: "pt"),
    IdiomaTranscricao(nome: "English", codigo: "en"),
    IdiomaTranscricao(nome: "Español", codigo: "es"),
    IdiomaTranscricao(nome: "Français", codigo: "fr"),
    IdiomaTranscricao(nome: "Deutsch", codigo: "de"),
    IdiomaTranscricao(nome: "Italiano", codigo: "it"),
    IdiomaTranscricao(nome: "Nederlands", codigo: "nl"),
    IdiomaTranscricao(nome: "Polski", codigo: "pl"),
    IdiomaTranscricao(nome: "Русский", codigo: "ru"),
    IdiomaTranscricao(nome: "Українська", codigo: "uk"),
    IdiomaTranscricao(nome: "Türkçe", codigo: "tr"),
    IdiomaTranscricao(nome: "العربية", codigo: "ar"),
    IdiomaTranscricao(nome: "हिन्दी", codigo: "hi"),
    IdiomaTranscricao(nome: "日本語", codigo: "ja"),
    IdiomaTranscricao(nome: "한국어", codigo: "ko"),
    IdiomaTranscricao(nome: "中文", codigo: "zh")
  ]

var
  caminhoConfigPersonalizado*: string = ""   ## usado por testes automatizados
  configCache: ConfigLiteZapp
  configCarregada = false

proc configPadrao*(): ConfigLiteZapp =
  ConfigLiteZapp(
    transcricaoModo: mtNunca,
    transcricaoIdioma: "pt",
    transcricaoMotor: moLocal,
    notifMensagens: ConfigNotifGrupo(sons: true, alertas: true, previas: true),
    notifGrupos: ConfigNotifGrupo(sons: true, alertas: true, previas: true)
  )

proc arquivoConfigApp*(): string =
  if caminhoConfigPersonalizado.len > 0: return caminhoConfigPersonalizado
  dirDados() / "config.cfg"

proc indiceIdiomaPorCodigo*(codigo: string): int =
  let c = codigo.strip().toLowerAscii()
  for i, item in IDIOMAS_TRANSCRICAO:
    if item.codigo == c: return i
  0

proc nomeIdiomaPorCodigo*(codigo: string): string =
  IDIOMAS_TRANSCRICAO[indiceIdiomaPorCodigo(codigo)].nome

proc codigoIdiomaValido*(codigo: string): string =
  IDIOMAS_TRANSCRICAO[indiceIdiomaPorCodigo(codigo)].codigo

proc rotuloModoTranscricao*(modo: ModoTranscricao): string =
  case modo
  of mtNunca: "Nunca"
  of mtManualmente: "Manualmente"

proc rotuloMotorTranscricao*(motor: MotorTranscricao): string =
  case motor
  of moLocal: "Offline, no computador (Whisper)"
  of moGemini: "Online: Google Gemini"
  of moOpenAI: "Online: OpenAI"
  of moGroq: "Online: Groq"

proc motorOnline*(motor: MotorTranscricao): bool = motor != moLocal

proc resumoTranscricao*(cfg: ConfigLiteZapp): string =
  rotuloModoTranscricao(cfg.transcricaoModo) & " · " & nomeIdiomaPorCodigo(cfg.transcricaoIdioma) &
    " · " & rotuloMotorTranscricao(cfg.transcricaoMotor)

const TEXTO_SEM_PREVIA* = "Nova mensagem"   ## no lugar do texto quando a prévia está desligada

proc regraNotificacao*(cfg: ConfigLiteZapp, grupo: bool): ConfigNotifGrupo =
  if grupo: cfg.notifGrupos else: cfg.notifMensagens

proc textoDaNotificacao*(cfg: ConfigLiteZapp, grupo: bool, texto: string): string =
  ## Prévia desligada: o aviso (falado ou do Windows) diz só que chegou mensagem, sem o conteúdo.
  if regraNotificacao(cfg, grupo).previas: texto else: TEXTO_SEM_PREVIA

proc parseBoolCfg(val: string, padrao: bool): bool =
  let v = val.strip().toLowerAscii()
  if v in ["1", "true", "sim", "on", "ativo"]: return true
  if v in ["0", "false", "nao", "não", "off", "inativo"]: return false
  padrao

proc parseModoCfg(val: string): ModoTranscricao =
  if val.strip().toLowerAscii() == "manualmente": mtManualmente
  else: mtNunca

proc parseMotorCfg(val: string): MotorTranscricao =
  case val.strip().toLowerAscii()
  of "gemini": moGemini
  of "openai": moOpenAI
  of "groq": moGroq
  else: moLocal

proc carregarConfigApp*(forcarDisco = false): ConfigLiteZapp =
  if configCarregada and not forcarDisco:
    return configCache
  configCache = configPadrao()
  configCarregada = true
  try:
    let arq = arquivoConfigApp()
    if not fileExists(arq): return configCache
    for linha in readFile(arq).splitLines():
      let l = linha.strip()
      if l.len == 0 or l.startsWith("#"): continue
      let par = l.split('=', 1)
      if par.len != 2: continue
      let k = par[0].strip().toLowerAscii()
      let v = par[1].strip()
      case k
      of "transcricao.modo": configCache.transcricaoModo = parseModoCfg(v)
      of "transcricao.idioma": configCache.transcricaoIdioma = codigoIdiomaValido(v)
      of "transcricao.motor": configCache.transcricaoMotor = parseMotorCfg(v)
      of "notif.mensagens.sons": configCache.notifMensagens.sons = parseBoolCfg(v, true)
      of "notif.mensagens.alertas": configCache.notifMensagens.alertas = parseBoolCfg(v, true)
      of "notif.mensagens.previas": configCache.notifMensagens.previas = parseBoolCfg(v, true)
      of "notif.grupos.sons": configCache.notifGrupos.sons = parseBoolCfg(v, true)
      of "notif.grupos.alertas": configCache.notifGrupos.alertas = parseBoolCfg(v, true)
      of "notif.grupos.previas": configCache.notifGrupos.previas = parseBoolCfg(v, true)
      else: discard
  except Exception:
    configCache = configPadrao()
  configCache

proc bStr(v: bool): string =
  if v: "1" else: "0"

proc salvarConfigApp*(cfg: ConfigLiteZapp): bool =
  var normalizada = cfg
  normalizada.transcricaoIdioma = codigoIdiomaValido(cfg.transcricaoIdioma)
  configCache = normalizada
  configCarregada = true
  try:
    let arq = arquivoConfigApp()
    createDir(parentDir(arq))
    let tmp = arq & ".tmp"
    let conteudo =
      "# LiteZapp - configuracoes do aplicativo\n" &
      "transcricao.modo=" & $normalizada.transcricaoModo & "\n" &
      "transcricao.idioma=" & normalizada.transcricaoIdioma & "\n" &
      "transcricao.motor=" & $normalizada.transcricaoMotor & "\n" &
      "notif.mensagens.sons=" & bStr(normalizada.notifMensagens.sons) & "\n" &
      "notif.mensagens.alertas=" & bStr(normalizada.notifMensagens.alertas) & "\n" &
      "notif.mensagens.previas=" & bStr(normalizada.notifMensagens.previas) & "\n" &
      "notif.grupos.sons=" & bStr(normalizada.notifGrupos.sons) & "\n" &
      "notif.grupos.alertas=" & bStr(normalizada.notifGrupos.alertas) & "\n" &
      "notif.grupos.previas=" & bStr(normalizada.notifGrupos.previas) & "\n"
    writeFile(tmp, conteudo)
    moveFile(tmp, arq)
    true
  except Exception:
    false
