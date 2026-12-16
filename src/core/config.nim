## LiteZapp — configurações gerais do app (aba "Configurações").
## Mesmo padrão de core/sons.nim: arquivo texto chave=valor, sem lib de ini. Cada setter grava na
## hora (sem botão "Salvar"); só "Restaurar padrões" volta tudo de uma vez.
## Módulo puro (sem Windows): pode ser importado por qualquer outro módulo sem gerar ciclo.
import std/[os, strutils]
import dados
import registro

when defined(windows):
  proc getUserDefaultLocaleName(buf: ptr uint16, cch: int32): int32
    {.stdcall, dynlib: "kernel32", importc: "GetUserDefaultLocaleName".}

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

type
  Config = object
    idioma: Idioma
    minimizarBandejaAoFechar: bool
    confirmarAntesSair: bool
    tema: Tema
    verificarAtualizacoesAuto: bool
    mostrarNotificacaoMensagem: bool
    baixarMidiasAuto: bool
    dispositivoSaidaId: string
    dispositivoEntradaId: string
    atalhoMostrarMods: int       ## RegisterHotKey: 1 Alt, 2 Ctrl, 4 Shift, 8 Win. 0 = nenhum.
    atalhoMostrarTecla: int      ## código virtual. 0 = atalho para mostrar a janela desligado.

var
  cfg: Config
  carregada = false
  baixarMidiasAutoLigado = false   ## cópia sem memória do GC: a thread do WhatsApp só lê este bool
  idiomaUi* = 0                    ## 0 pt, 1 en, 2 es. Inteiro, para a tradução ser lida fora da thread da interface.

proc arquivoConfig(): string = dirDados() / "config.cfg"

proc padroes(): Config =
  Config(
    idioma: idiomaDoSistema(),
    minimizarBandejaAoFechar: true,
    confirmarAntesSair: false,
    tema: temSistema,
    verificarAtualizacoesAuto: true,
    mostrarNotificacaoMensagem: true,
    baixarMidiasAuto: false,
    dispositivoSaidaId: "",
    dispositivoEntradaId: "")

proc salvarConfig*() =
  ## Grava config.cfg. Nunca levanta erro: falha só vai para o log.
  try:
    createDir(dirDados())
    var t = "# LiteZapp - configurações gerais.\n"
    t.add "idioma=" & IDIOMA_CHAVES[cfg.idioma] & "\n"
    t.add "idioma_escolhido=1\n"
    t.add "minimizar_bandeja_ao_fechar=" & (if cfg.minimizarBandejaAoFechar: "1" else: "0") & "\n"
    t.add "confirmar_antes_sair=" & (if cfg.confirmarAntesSair: "1" else: "0") & "\n"
    t.add "tema=" & TEMA_CHAVES[cfg.tema] & "\n"
    t.add "verificar_atualizacoes_auto=" & (if cfg.verificarAtualizacoesAuto: "1" else: "0") & "\n"
    t.add "mostrar_notificacao_mensagem=" & (if cfg.mostrarNotificacaoMensagem: "1" else: "0") & "\n"
    t.add "baixar_midias_auto=" & (if cfg.baixarMidiasAuto: "1" else: "0") & "\n"
    t.add "dispositivo_saida_id=" & cfg.dispositivoSaidaId & "\n"
    t.add "dispositivo_entrada_id=" & cfg.dispositivoEntradaId & "\n"
    if cfg.atalhoMostrarTecla > 0:
      t.add "atalho_mostrar=" & $cfg.atalhoMostrarMods & "," & $cfg.atalhoMostrarTecla & "\n"
    writeFile(arquivoConfig(), t)
    baixarMidiasAutoLigado = cfg.baixarMidiasAuto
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
    var jaEscolheu = false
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
      of "mostrar_notificacao_mensagem": cfg.mostrarNotificacaoMensagem = valor != "0"
      of "baixar_midias_auto": cfg.baixarMidiasAuto = valor != "0"
      of "dispositivo_saida_id": cfg.dispositivoSaidaId = valor
      of "dispositivo_entrada_id": cfg.dispositivoEntradaId = valor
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
    if not jaEscolheu:
      cfg.idioma = idiomaDoSistema()
      salvarConfig()
      return
    baixarMidiasAutoLigado = cfg.baixarMidiasAuto
    idiomaUi = cfg.idioma.ord
  except Exception:
    registrarExcecao("Erro ao ler config.cfg")

proc garantirConfig() =
  if not carregada: carregarConfig()

proc restaurarPadroes*() =
  cfg = padroes()
  baixarMidiasAutoLigado = cfg.baixarMidiasAuto
  idiomaUi = cfg.idioma.ord
  salvarConfig()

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

proc mostrarNotificacaoMensagem*(): bool =
  garantirConfig()
  cfg.mostrarNotificacaoMensagem

proc baixarMidiasAuto*(): bool {.gcsafe.} =
  ## Não lê `cfg`: a thread do WhatsApp chama isto dentro de tickMidias.
  baixarMidiasAutoLigado

proc dispositivoSaidaId*(): string =
  garantirConfig()
  cfg.dispositivoSaidaId

proc dispositivoEntradaId*(): string =
  garantirConfig()
  cfg.dispositivoEntradaId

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

proc definirBaixarMidiasAuto*(v: bool) =
  garantirConfig()
  cfg.baixarMidiasAuto = v
  salvarConfig()

proc definirDispositivoSaidaId*(v: string) =
  garantirConfig()
  cfg.dispositivoSaidaId = v
  salvarConfig()

proc definirDispositivoEntradaId*(v: string) =
  garantirConfig()
  cfg.dispositivoEntradaId = v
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
