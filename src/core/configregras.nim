## Regras e persistência das preferências da tela de Configurações do LiteZapp.
## Módulo puro (sem Win32): armazena apenas estado e serialização atômica em disco.
import std/[os, strutils]
import dados

type
  ModoTranscricao* = enum
    mtNunca = "nunca"
    mtManualmente = "manualmente"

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
    transcricaoQualidade*: string   ## "nenhuma", "media" (small) ou "alta" (large-v3-turbo)
    transcricaoMotor*: string       ## "local" (Whisper no computador), "gemini", "openai" ou "grok"
    transcricaoAuto*: string        ## mensagem de voz que chega, transcrita sozinha: ver AUTO_TRANSCRICAO
    transcreverConversas*: seq[string]  ## conversas marcadas no menu da conversa ("Transcrever áudios automaticamente")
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

  ## Índice - 1 = posição em MODELOS_TRANSCRICAO (modelo_transcricao.nim); "nenhuma" não baixa nada.
  QUALIDADES_TRANSCRICAO*: array[3, IdiomaTranscricao] = [
    IdiomaTranscricao(nome: "Nenhuma", codigo: "nenhuma"),
    IdiomaTranscricao(nome: "Média — leve", codigo: "media"),
    IdiomaTranscricao(nome: "Alta — pesada", codigo: "alta")
  ]

const
  MOTORES_TRANSCRICAO*: array[4, IdiomaTranscricao] = [
    IdiomaTranscricao(nome: "No computador (Whisper, sem internet)", codigo: "local"),
    IdiomaTranscricao(nome: "Gemini (Google, online)", codigo: "gemini"),
    IdiomaTranscricao(nome: "OpenAI (online)", codigo: "openai"),
    IdiomaTranscricao(nome: "Grok (xAI, online)", codigo: "grok")
  ]

const
  ## "Transcrever automaticamente as mensagens de voz de todas as conversas" (aba Transcrições), na ordem da caixa.
  ## As conversas marcadas no menu da conversa transcrevem sozinhas em qualquer caso.
  AUTO_TRANSCRICAO* = ["nao", "todas"]

var
  caminhoConfigPersonalizado*: string = ""   ## usado por testes automatizados
  configCache: ConfigLiteZapp
  configCarregada = false
  qualidadeNoArquivo = false   ## o arquivo já tem uma qualidade escolhida (mesmo "nenhuma")

proc configPadrao*(): ConfigLiteZapp =
  ConfigLiteZapp(
    transcricaoModo: mtNunca,
    transcricaoIdioma: "pt",
    transcricaoQualidade: "nenhuma",
    transcricaoMotor: "local",
    transcricaoAuto: "nao",
    notifMensagens: ConfigNotifGrupo(sons: true, alertas: true, previas: true),
    notifGrupos: ConfigNotifGrupo(sons: true, alertas: true, previas: true)
  )

proc arquivoConfigApp*(): string =
  ## Arquivo próprio: o config.cfg é das configurações gerais (config.nim), que o regravam inteiro
  ## e apagavam a transcrição e as notificações a cada abertura.
  if caminhoConfigPersonalizado.len > 0: return caminhoConfigPersonalizado
  dirDados() / "config_conversas.cfg"

proc arquivoConfigAntigo(): string =
  ## Onde estas configurações ficavam antes: lidas só se o arquivo próprio ainda não existe.
  if caminhoConfigPersonalizado.len > 0: return ""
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

proc indiceQualidadePorCodigo*(codigo: string): int =
  let c = codigo.strip().toLowerAscii()
  for i, item in QUALIDADES_TRANSCRICAO:
    if item.codigo == c: return i
  0

proc indiceMotorPorCodigo*(codigo: string): int =
  let c = codigo.strip().toLowerAscii()
  for i, item in MOTORES_TRANSCRICAO:
    if item.codigo == c: return i
  0

proc motorOnline*(codigo: string): bool =
  indiceMotorPorCodigo(codigo) > 0

proc nomeMotorCurto*(codigo: string): string =
  MOTORES_TRANSCRICAO[indiceMotorPorCodigo(codigo)].nome.split(" (")[0]

proc nomeQualidadeCurto*(codigo: string): string =
  QUALIDADES_TRANSCRICAO[indiceQualidadePorCodigo(codigo)].nome.split(" — ")[0]

proc rotuloModoTranscricao*(modo: ModoTranscricao): string =
  case modo
  of mtNunca: "Nunca"
  of mtManualmente: "Manualmente"

proc resumoTranscricao*(cfg: ConfigLiteZapp): string =
  result = rotuloModoTranscricao(cfg.transcricaoModo) & " · " & nomeIdiomaPorCodigo(cfg.transcricaoIdioma) & " · "
  if motorOnline(cfg.transcricaoMotor): result.add nomeMotorCurto(cfg.transcricaoMotor)
  else: result.add "Qualidade " & nomeQualidadeCurto(cfg.transcricaoQualidade).toLowerAscii()

proc indiceAutoTranscricao*(codigo: string): int =
  let c = codigo.strip().toLowerAscii()
  for i, item in AUTO_TRANSCRICAO:
    if item == c: return i
  0

proc autoTranscricaoPesada*(codigo: string): bool =
  ## Todas as conversas: cada mensagem de voz que chega ocupa o computador (ou a cota online).
  AUTO_TRANSCRICAO[indiceAutoTranscricao(codigo)] == "todas"

proc autoCobreTipo*(cfg: ConfigLiteZapp, grupo: bool): bool =
  ## A escolha "Transcrever automaticamente" já vale para esta conversa sem marcar? (`grupo` fica para quando
  ## houver opção por tipo de conversa; hoje só "Todas as conversas" vale sem marcar.)
  discard grupo
  AUTO_TRANSCRICAO[indiceAutoTranscricao(cfg.transcricaoAuto)] == "todas"

proc transcreveSozinha*(cfg: ConfigLiteZapp, chatId: string, grupo: bool): bool =
  ## A mensagem de voz que chega nesta conversa é transcrita sem pedir? Com a transcrição ligada: todas as
  ## conversas (opção da aba Transcrições) ou só as marcadas no menu da conversa.
  cfg.transcricaoModo != mtNunca and (autoCobreTipo(cfg, grupo) or chatId in cfg.transcreverConversas)

proc parseBoolCfg(val: string, padrao: bool): bool =
  let v = val.strip().toLowerAscii()
  if v in ["1", "true", "sim", "on", "ativo"]: return true
  if v in ["0", "false", "nao", "não", "off", "inativo"]: return false
  padrao

proc parseModoCfg(val: string): ModoTranscricao =
  if val.strip().toLowerAscii() == "manualmente": mtManualmente
  else: mtNunca

proc carregarConfigApp*(forcarDisco = false): ConfigLiteZapp =
  if configCarregada and not forcarDisco:
    return configCache
  configCache = configPadrao()
  configCarregada = true
  qualidadeNoArquivo = false
  try:
    var arq = arquivoConfigApp()
    if not fileExists(arq):
      arq = arquivoConfigAntigo()
      if arq.len == 0 or not fileExists(arq): return configCache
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
      of "transcricao.qualidade":
        qualidadeNoArquivo = true
        configCache.transcricaoQualidade = QUALIDADES_TRANSCRICAO[indiceQualidadePorCodigo(v)].codigo
      of "transcricao.motor":
        configCache.transcricaoMotor = MOTORES_TRANSCRICAO[indiceMotorPorCodigo(v)].codigo
      of "transcricao.auto": configCache.transcricaoAuto = AUTO_TRANSCRICAO[indiceAutoTranscricao(v)]
      of "transcricao.auto.conversas":
        configCache.transcreverConversas = @[]
        for id in v.split(','):
          if id.strip().len > 0: configCache.transcreverConversas.add id.strip()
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

proc qualidadeJaEscolhida*(): bool =
  ## true = a qualidade da transcrição já foi gravada alguma vez (inclusive "Nenhuma", escolhida de propósito).
  discard carregarConfigApp()
  qualidadeNoArquivo

proc salvarConfigApp*(cfg: ConfigLiteZapp): bool =
  var normalizada = cfg
  normalizada.transcricaoIdioma = codigoIdiomaValido(cfg.transcricaoIdioma)
  normalizada.transcricaoQualidade = QUALIDADES_TRANSCRICAO[indiceQualidadePorCodigo(cfg.transcricaoQualidade)].codigo
  normalizada.transcricaoMotor = MOTORES_TRANSCRICAO[indiceMotorPorCodigo(cfg.transcricaoMotor)].codigo
  configCache = normalizada
  configCarregada = true
  qualidadeNoArquivo = true
  try:
    let arq = arquivoConfigApp()
    createDir(parentDir(arq))
    let tmp = arq & ".tmp"
    let conteudo =
      "# LiteZapp - configuracoes do aplicativo\n" &
      "transcricao.modo=" & $normalizada.transcricaoModo & "\n" &
      "transcricao.idioma=" & normalizada.transcricaoIdioma & "\n" &
      "transcricao.qualidade=" & normalizada.transcricaoQualidade & "\n" &
      "transcricao.motor=" & normalizada.transcricaoMotor & "\n" &
      "transcricao.auto=" & AUTO_TRANSCRICAO[indiceAutoTranscricao(normalizada.transcricaoAuto)] & "\n" &
      "transcricao.auto.conversas=" & normalizada.transcreverConversas.join(",") & "\n" &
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
