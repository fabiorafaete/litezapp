## baixar_modulos.nim - Verificação e instalação sob demanda das dependências do wppconnect-server.
import std/[os, strutils, json]
import wppapi, suporte_node

const
  PACOTE_WPP = "@wppconnect-team/wppconnect"
  SCRIPTS_RAIZ = ["preinstall", "install", "postinstall", "prepublish",
                  "preprepare", "prepare", "postprepare"]
  DEPS_SERVIDOR = ["express", "socket.io", "winston", "axios"]

proc pastaPacote(pasta: string): string =
  pasta / "node_modules" / "@wppconnect-team" / "wppconnect"

proc pacoteCompleto(pasta: string): bool =
  let pkg = pastaPacote(pasta)
  dirExists(pkg) and fileExists(pkg / "package.json") and fileExists(pkg / "dist" / "index.js")

proc ehTempArborist(nome: string): bool =
  nome == ".staging" or (nome.startsWith(".") and nome notin [".bin", ".cache"] and '-' in nome)

proc listarTempsNpm(pasta: string): seq[string] =
  let nm = pasta / "node_modules"
  if not dirExists(nm): return
  try:
    for k, p in walkDir(nm):
      if k != pcDir: continue
      let nome = extractFilename(p)
      if ehTempArborist(nome): result.add(p)
      elif nome.startsWith("@"):
        for k2, p2 in walkDir(p):
          if k2 == pcDir and ehTempArborist(extractFilename(p2)): result.add(p2)
  except Exception: discard

proc modulosProntos*(pasta: string): bool =
  if not pacoteCompleto(pasta) or listarTempsNpm(pasta).len > 0: return false
  let srvPkg = pasta / "package.json"
  if fileExists(srvPkg):
    try:
      if "\"express\"" in readFile(srvPkg):
        for dep in DEPS_SERVIDOR:
          if not dirExists(pasta / "node_modules" / dep): return false
    except Exception: discard
  true

proc limparInstalacaoParcial(pasta: string) =
  var alvos = listarTempsNpm(pasta)
  let pkg = pastaPacote(pasta)
  if dirExists(pkg) and (alvos.len > 0 or not pacoteCompleto(pasta)):
    alvos.add(pkg)
  for alvo in alvos:
    try: removeDir(alvo)
    except Exception: registrarExcecao("MODULOS: falha ao limpar " & alvo)

proc podeOmitirDev(pasta: string): bool =
  ## Só omite devDependencies sem src/ e sem scripts raiz (garantirPatchLocal compila via tsc/babel).
  if dirExists(pasta / "src"): return false
  let p = pasta / "package.json"
  if not fileExists(p): return false
  try:
    let j = parseJson(readFile(p))
    if j.kind != JObject or not j.hasKey("devDependencies"): return false
    if j.hasKey("scripts") and j["scripts"].kind == JObject:
      for k in SCRIPTS_RAIZ:
        if j["scripts"].hasKey(k): return false
    true
  except Exception: false

proc estimarPacotes(pasta: string, omitirDev: bool): int =
  result = 300
  let lock = pasta / "package-lock.json"
  if fileExists(lock):
    try:
      let txt = readFile(lock)
      var n = txt.count("\"node_modules/")
      if omitirDev: n -= txt.count("\"dev\": true")
      if n >= 20: result = n
    except Exception: discard

proc montarArgsNpm(pasta: string, omitirDev: bool): string =
  var pacote = PACOTE_WPP
  try:
    let p = pasta / "package.json"
    if fileExists(p) and PACOTE_WPP in readFile(p): pacote = ""
  except Exception: discard
  let alvo = if pacote.len > 0: "install " & pacote else: "install"
  result = alvo & " --no-save --no-audit --no-fund --no-update-notifier --progress=false" &
           " --prefer-offline --loglevel=http"
  if omitirDev: result.add(" --omit=dev")

proc proporcao(piso, teto, feitos, total: int): int =
  piso + ((teto - piso) * feitos) div (max(total, feitos) + 1)

proc falhar(logMsg, userMsg: string): tuple[ok, baixou: bool] =
  escreverLog("MODULOS: " & logMsg)
  enviarEvento(EV_ERRO, userMsg)
  (false, false)

proc garantirModulosWpp*(manterUnificado = true): tuple[ok, baixou: bool] {.gcsafe.} =
  ## Verifica e instala módulos ausentes antes de qualquer checagem de atualização da API.
  {.cast(gcsafe).}:
    let pasta = acharPastaServidor(exigirPackageJson = false)
    if modulosProntos(pasta): return (true, false)
    if cancelando: return (false, false)

    trabalhoEmAndamento = true
    reiniciarProgresso(unificado = true)
    var manteveAberto = false
    try:
      reportarProgresso(1)
      let (okTools, nodeExe, npmCmd, npmCli, errTools) = resolverNodeENpm()
      if not okTools: return falhar(errTools, errTools)

      if not dirExists(pasta): createDir(pasta)
      limparInstalacaoParcial(pasta)
      let pkgJson = pasta / "package.json"
      if not fileExists(pkgJson): writeFile(pkgJson, "{\n  \"private\": true\n}\n")

      let omitirDev = podeOmitirDev(pasta)
      let total = estimarPacotes(pasta, omitirDev)
      let ate = if manterUnificado: 75 else: 96
      var metadados, tarballs = 0
      var cauda: seq[string]
      reportarProgresso(4)

      proc aoLinha(linha: string, pct: var int) {.gcsafe.} =
        let s = linha.toLowerAscii()
        if "http fetch" in s:
          if "/-/" in s:
            inc tarballs
            pct = max(pct, proporcao(32, ate - 10, tarballs, total))
          else:
            inc metadados
            pct = max(pct, proporcao(6, 31, metadados, total))
        elif "info run " in s or s.startsWith("added ") or s.startsWith("changed ") or
             s.startsWith("removed ") or s.startsWith("up to date"):
          pct = max(pct, clamp(pct + 3, ate - 9, ate - 1))
        cauda.add(linha)
        if cauda.len > 15: cauda.delete(0)

      let cmd = comandoNpm(nodeExe, npmCmd, npmCli, montarArgsNpm(pasta, omitirDev))
      let rc = executarProcesso(cmd, pasta, 4, ate, 25.0, parentDir(nodeExe), onLinha = aoLinha)
      if rc == -2 or cancelando: return (false, false)
      if rc != 0:
        return falhar("npm install falhou (codigo " & $rc & "):\n" & cauda.join("\n"),
                      "Não foi possível preparar os componentes do programa (código " & $rc & "). Verifique a internet e tente novamente.")

      if not modulosProntos(pasta):
        return falhar("diretório do pacote inválido após npm install em " & pastaPacote(pasta),
                      "Os componentes do programa ficaram incompletos. Abra o programa novamente para retomar.")

      if manterUnificado:
        manteveAberto = true
        return (true, true)
      reportarProgresso(100)
      (true, true)
    except Exception:
      if not cancelando:
        registrarExcecao("MODULOS: erro ao baixar módulos")
        enviarEvento(EV_ERRO, "Erro ao preparar o programa. Abra novamente para tentar de novo.")
      (false, false)
    finally:
      if not manteveAberto:
        finalizarProgresso(aguardarFechar = true)
        trabalhoEmAndamento = false
