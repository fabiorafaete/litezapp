## LiteZapp — configurações gerais do app (aba "Configurações").
## Mesmo padrão de core/sons.nim: arquivo texto chave=valor, sem lib de ini. Cada setter grava na
## hora (sem botão "Salvar"); só "Restaurar padrões" volta tudo de uma vez.
## Módulo puro (sem Windows): pode ser importado por qualquer outro módulo sem gerar ciclo.
import std/[os, strutils]
import dados
import registro

type
  Idioma* = enum
    idPt, idEn, idEs

  Tema* = enum
    temClaro, temEscuro, temSistema

const
  IDIOMA_CHAVES: array[Idioma, string] = ["pt", "en", "es"]
  TEMA_CHAVES: array[Tema, string] = ["claro", "escuro", "sistema"]
  VELOCIDADES_AUDIO* = [1.0, 1.25, 1.5, 1.75, 2.0]  ## passos de V / Shift+V nas mensagens de áudio

type
  Config = object
    idioma: Idioma
    minimizarBandejaAoFechar: bool
    confirmarAntesSair: bool
    tema: Tema
    verificarAtualizacoesAuto: bool
    mostrarNotificacaoMensagem: bool
    dispositivoSaidaId: string
    dispositivoEntradaId: string
    velocidadeAudio: float

var
  cfg: Config
  carregada = false

proc arquivoConfig(): string = dirDados() / "config.cfg"

proc padroes(): Config =
  Config(
    idioma: idPt,
    minimizarBandejaAoFechar: true,
    confirmarAntesSair: false,
    tema: temSistema,
    verificarAtualizacoesAuto: true,
    mostrarNotificacaoMensagem: true,
    dispositivoSaidaId: "",
    dispositivoEntradaId: "",
    velocidadeAudio: 1.0)

proc salvarConfig*() =
  ## Grava config.cfg. Nunca levanta erro: falha só vai para o log.
  try:
    createDir(dirDados())
    var t = "# LiteZapp - configurações gerais.\n"
    t.add "idioma=" & IDIOMA_CHAVES[cfg.idioma] & "\n"
    t.add "minimizar_bandeja_ao_fechar=" & (if cfg.minimizarBandejaAoFechar: "1" else: "0") & "\n"
    t.add "confirmar_antes_sair=" & (if cfg.confirmarAntesSair: "1" else: "0") & "\n"
    t.add "tema=" & TEMA_CHAVES[cfg.tema] & "\n"
    t.add "verificar_atualizacoes_auto=" & (if cfg.verificarAtualizacoesAuto: "1" else: "0") & "\n"
    t.add "mostrar_notificacao_mensagem=" & (if cfg.mostrarNotificacaoMensagem: "1" else: "0") & "\n"
    t.add "dispositivo_saida_id=" & cfg.dispositivoSaidaId & "\n"
    t.add "dispositivo_entrada_id=" & cfg.dispositivoEntradaId & "\n"
    t.add "velocidade_audio=" & formatFloat(cfg.velocidadeAudio, ffDecimal, 2) & "\n"
    writeFile(arquivoConfig(), t)
  except Exception:
    registrarExcecao("Erro ao salvar config.cfg")

proc carregarConfig*() =
  ## Lê config.cfg; se não existe, cria com os padrões. Chamar uma vez na inicialização.
  carregada = true
  cfg = padroes()
  try:
    createDir(dirDados())
    if not fileExists(arquivoConfig()):
      salvarConfig()
      return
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
      of "minimizar_bandeja_ao_fechar": cfg.minimizarBandejaAoFechar = valor != "0"
      of "confirmar_antes_sair": cfg.confirmarAntesSair = valor != "0"
      of "tema":
        for i in Tema:
          if TEMA_CHAVES[i] == valor: cfg.tema = i
      of "verificar_atualizacoes_auto": cfg.verificarAtualizacoesAuto = valor != "0"
      of "mostrar_notificacao_mensagem": cfg.mostrarNotificacaoMensagem = valor != "0"
      of "dispositivo_saida_id": cfg.dispositivoSaidaId = valor
      of "dispositivo_entrada_id": cfg.dispositivoEntradaId = valor
      of "velocidade_audio":
        try: cfg.velocidadeAudio = parseFloat(valor)
        except ValueError: discard
      else: discard
  except Exception:
    registrarExcecao("Erro ao ler config.cfg")

proc indiceVelocidade*(v: float): int =
  ## Passo de VELOCIDADES_AUDIO mais próximo de v (valor estranho no arquivo vira o passo mais perto).
  result = 0
  for i, p in VELOCIDADES_AUDIO:
    if abs(p - v) < abs(VELOCIDADES_AUDIO[result] - v): result = i

proc proximaVelocidade*(atual: float, passo: int): float =
  ## Sobe (passo > 0) ou desce (passo < 0) um passo; para nas pontas (1x e 2x), sem dar a volta.
  VELOCIDADES_AUDIO[clamp(indiceVelocidade(atual) + passo, 0, VELOCIDADES_AUDIO.high)]

proc textoVelocidade*(v: float): string =
  ## Para o leitor de tela: "1x", "1,25x", "1,5x", "2x" (vírgula decimal, como se fala em português).
  var t = formatFloat(v, ffDecimal, 2)
  t.trimZeros()
  t.replace('.', ',') & "x"

proc garantirConfig() =
  if not carregada: carregarConfig()

proc restaurarPadroes*() =
  cfg = padroes()
  salvarConfig()

# ---- Leitura --------------------------------------------------------------------------------------

proc idioma*(): Idioma =
  garantirConfig()
  cfg.idioma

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

proc mostrarNotificacaoMensagem*(): bool =
  garantirConfig()
  cfg.mostrarNotificacaoMensagem

proc dispositivoSaidaId*(): string =
  garantirConfig()
  cfg.dispositivoSaidaId

proc dispositivoEntradaId*(): string =
  garantirConfig()
  cfg.dispositivoEntradaId

proc velocidadeAudio*(): float =
  ## Última velocidade escolhida com V / Shift+V; vale para os próximos áudios e depois de reabrir o app.
  garantirConfig()
  VELOCIDADES_AUDIO[indiceVelocidade(cfg.velocidadeAudio)]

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

proc definirMostrarNotificacaoMensagem*(v: bool) =
  garantirConfig()
  cfg.mostrarNotificacaoMensagem = v
  salvarConfig()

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
  cfg.velocidadeAudio = VELOCIDADES_AUDIO[indiceVelocidade(v)]
  salvarConfig()
