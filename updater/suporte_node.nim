## suporte_node.nim - Base compartilhada para preparação de módulos e atualização da API:
## busca de pasta/Node, ambiente filho isolado, execução oculta, progresso e cancelamento seguro.
import std/[os, osproc, strutils, times, math, tables, algorithm, locks]
import winim/lean
import wppapi

const
  TAM_PIPE = 256 * 1024
  TAM_LEITURA = 16 * 1024

type
  CallbackLinha* = proc(linha: string, pct: var int) {.gcsafe.}

var
  lockProc: Lock
  trabalhoEmAndamento* {.volatile.} = false
  cancelando* {.volatile.} = false
  progressoVisivel* {.volatile.} = false
  pidFilho {.volatile.}: DWORD = 0
  hJobFilho {.volatile.}: HANDLE = 0
  atualizacaoUnificada* = false
  ultimoPct = 0
  ultimaDezena = -1

initLock(lockProc)

proc matarArvore*(pid: DWORD) =
  if pid == 0: return
  try: discard execCmdEx("taskkill /PID " & $pid & " /T /F", {poUsePath, poDaemon})
  except Exception: discard

proc interromperFilho(sincrono: bool) =
  var pid: DWORD = 0
  var matouJob = false
  acquire(lockProc)
  try:
    if hJobFilho != 0:
      discard TerminateJobObject(hJobFilho, 1)
      matouJob = true
    pid = pidFilho
  finally:
    release(lockProc)
  if not matouJob and pid != 0:
    if sincrono:
      matarArvore(pid)
    else:
      let hp = OpenProcess(PROCESS_TERMINATE, FALSE, pid)
      if hp != 0:
        discard TerminateProcess(hp, 1)
        discard CloseHandle(hp)

proc cancelarOperacao*(aguardar = true) =
  ## Cancela a preparação/atualização em andamento (Alt+F4) e encerra o processo filho.
  cancelando = true
  interromperFilho(false)
  if aguardar:
    let limite = epochTime() + 4.0
    while trabalhoEmAndamento and epochTime() < limite:
      sleep(50)

proc reiniciarProgresso*(unificado = false) =
  {.cast(gcsafe).}:
    if cancelando: return
    ultimoPct = 0
    ultimaDezena = -1
    atualizacaoUnificada = unificado
    progressoVisivel = true
    enviarEvento(EV_ATU_INICIO)

proc reportarProgresso*(pct: int) =
  {.cast(gcsafe).}:
    if cancelando: return
    let p = max(ultimoPct, clamp(pct, 1, 100))
    if p == ultimoPct: return
    let primeiro = ultimoPct == 0
    ultimoPct = p
    let dez = p div 10
    let falarAgora = primeiro or dez != ultimaDezena or p == 100
    ultimaDezena = dez
    enviarEvento(EV_ATU_PROGRESSO, (if falarAgora: "1" else: "0") & SEP_CAMPO & $p & SEP_CAMPO &
                 "Preparando o programa " & $p & "%")

proc finalizarProgresso*(aguardarFechar = false) =
  {.cast(gcsafe).}:
    atualizacaoUnificada = false
    enviarEvento(EV_ATU_FIM)
    if aguardarFechar:
      let limite = epochTime() + 1.0
      while progressoVisivel and epochTime() < limite:
        sleep(15)

proc acharPastaServidor*(exigirPackageJson = true): string =
  let appDir = getAppDir()
  if not exigirPackageJson and
     (fileExists(appDir / "dist" / "server.js") or fileExists(appDir / "dist" / "index.js")):
    return appDir
  for base in [appDir, parentDir(appDir)]:
    if base.len == 0: continue
    var cands = @[base / "wppconnect-server", base / "wppconnect-server-main"]
    try:
      for k, p in walkDir(base):
        if k == pcDir and "wppconnect" in extractFilename(p).toLowerAscii(): cands.add(p)
    except Exception: discard
    for c in cands:
      if fileExists(c / "package.json"): return c
    if not exigirPackageJson:
      for c in cands:
        if dirExists(c): return c
  if exigirPackageJson: "" else: appDir

proc contemNoPath(pathEnv, dir: string): bool =
  let alvo = normalizedPath(dir).toLowerAscii()
  for seg in pathEnv.split(';'):
    if seg.len > 0 and normalizedPath(seg).toLowerAscii() == alvo: return true
  false

proc resolverNodeENpm*(): tuple[ok: bool, nodeExe, npmCmd, npmCli, erro: string] =
  let appDir = getAppDir()
  let parent = parentDir(appDir)
  var cands = @[appDir, appDir / "node", appDir / "nodejs", parent, parent / "node"]
  for base in [getEnv("ProgramFiles"), getEnv("ProgramFiles(x86)")]:
    if base.len > 0: cands.add(base / "nodejs")
  let localApp = getEnv("LOCALAPPDATA")
  if localApp.len > 0: cands.add(localApp / "Programs" / "nodejs")

  var nodeExe = ""
  for cand in cands:
    if fileExists(cand / "node.exe"):
      nodeExe = cand / "node.exe"
      break
  if nodeExe.len == 0: nodeExe = findExe("node")
  if nodeExe.len == 0:
    return (false, "", "", "", "Node.js não encontrado no computador. Instale o Node.js ou coloque a pasta node/ ao lado do programa.")

  let dirNode = parentDir(nodeExe)
  let cli = dirNode / "node_modules" / "npm" / "bin" / "npm-cli.js"
  let npmCli = if fileExists(cli): cli else: ""
  var npmCmd = if dirNode.len > 0 and fileExists(dirNode / "npm.cmd"): dirNode / "npm.cmd"
               else: findExe("npm.cmd")
  if npmCmd.len == 0 and npmCli.len > 0: npmCmd = npmCli
  if npmCmd.len == 0:
    return (false, nodeExe, "", "", "npm.cmd não encontrado no computador. Reinstale o Node.js para continuar.")
  (true, nodeExe, npmCmd, npmCli, "")

proc comandoNpm*(nodeExe, npmCmd, npmCli, args: string): string =
  if npmCli.len > 0 and fileExists(npmCli):
    "\"" & nodeExe & "\" \"" & npmCli & "\" " & args
  elif npmCmd.toLowerAscii().endsWith(".js"):
    "\"" & nodeExe & "\" \"" & npmCmd & "\" " & args
  else:
    "\"" & getEnv("ComSpec", "cmd.exe") & "\" /d /c \"\"" & npmCmd & "\" " & args & "\""

proc comandoNpx*(nodeExe, npmCli, args: string): string =
  let npxCli = if npmCli.len > 0: parentDir(npmCli) / "npx-cli.js" else: ""
  if npxCli.len > 0 and fileExists(npxCli):
    "\"" & nodeExe & "\" \"" & npxCli & "\" " & args
  else:
    let npxCmd = findExe("npx.cmd")
    let bin = if npxCmd.len > 0: npxCmd else: "npx.cmd"
    "\"" & getEnv("ComSpec", "cmd.exe") & "\" /d /c \"\"" & bin & "\" " & args & "\""

proc definirEnv(vars: var Table[string, string], nome, valor: string) =
  var antigas: seq[string]
  for k in vars.keys:
    if cmpIgnoreCase(k, nome) == 0: antigas.add(k)
  for k in antigas: vars.del(k)
  vars[nome] = valor

proc montarEnvLeve(dirNode: string, uvPool = ""): string =
  ## Bloco de ambiente isolado para o processo filho, ordenado em maiúsculas (regra Win32).
  var vars = initTable[string, string]()
  for k, v in envPairs():
    if k.len > 0: vars.definirEnv(k, v)
  if dirNode.len > 0:
    let pathAtual = vars.getOrDefault("PATH", vars.getOrDefault("Path", ""))
    if not contemNoPath(pathAtual, dirNode):
      vars.definirEnv("PATH", if pathAtual.len > 0: dirNode & ";" & pathAtual else: dirNode)
  vars.definirEnv("PUPPETEER_SKIP_DOWNLOAD", "true")
  vars.definirEnv("PUPPETEER_SKIP_CHROMIUM_DOWNLOAD", "true")
  vars.definirEnv("HUSKY", "0")
  vars.definirEnv("HUSKY_SKIP_INSTALL", "1")
  vars.definirEnv("npm_config_engine_strict", "false")
  if uvPool.len > 0: vars.definirEnv("UV_THREADPOOL_SIZE", uvPool)
  if getEnv("NODE_OPTIONS").len == 0:
    vars.definirEnv("NODE_OPTIONS", "--max-old-space-size=512")

  var nomes: seq[string]
  for k in vars.keys: nomes.add(k)
  nomes.sort(proc (a, b: string): int = cmp(toUpperAscii(a), toUpperAscii(b)))
  for k in nomes:
    result.add(k & "=" & vars[k] & '\0')
  result.add('\0')

proc paraUtf16(s: string): seq[uint16] =
  if s.len == 0: return @[0'u16]
  let n = MultiByteToWideChar(CP_UTF8, 0, cast[LPCSTR](unsafeAddr s[0]), s.len.int32, nil, 0)
  result = newSeq[uint16](n + 1)
  if n > 0:
    discard MultiByteToWideChar(CP_UTF8, 0, cast[LPCSTR](unsafeAddr s[0]), s.len.int32,
                                cast[LPWSTR](addr result[0]), n)

proc drenarPipe(hRead: HANDLE, buf, resto: var string, pct: var int, onLinha: CallbackLinha) =
  var disp: DWORD = 0
  while not cancelando and PeekNamedPipe(hRead, nil, 0, nil, addr disp, nil) != 0 and disp > 0:
    var lidos: DWORD = 0
    if ReadFile(hRead, addr buf[0], min(disp.int, buf.len).DWORD, addr lidos, nil) == 0 or lidos == 0: break
    resto.add(buf[0 ..< lidos.int])
    var ini = 0
    while true:
      let p = resto.find({'\r', '\n'}, ini)
      if p < 0: break
      let linha = resto[ini ..< p].strip()
      if linha.len > 0 and onLinha != nil: onLinha(linha, pct)
      ini = p + 1
    if ini > 0: resto = resto[ini .. ^1]
    if resto.len > 65536: resto.setLen(0)

proc executarProcesso*(cmdLine, pasta: string, de, ate: int, tau: float,
                       dirNode = "", uvPool = "", onLinha: CallbackLinha = nil,
                       silencioso = false): int =
  ## Executa processo oculto em baixa prioridade com Job Object e progresso contínuo (de..ate).
  ## Se `onLinha != nil`, lê stdout/stderr em streaming; senão redireciona para NUL.
  ## Se `silencioso == true`, não emite eventos de progresso.
  {.cast(gcsafe).}:
    if cancelando: return -2
    var sa = SECURITY_ATTRIBUTES(nLength: sizeof(SECURITY_ATTRIBUTES).DWORD, bInheritHandle: TRUE)
    var hRead: HANDLE = 0
    var hWrite: HANDLE = 0
    if onLinha != nil:
      if CreatePipe(addr hRead, addr hWrite, addr sa, TAM_PIPE.DWORD) == 0: return -1
      discard SetHandleInformation(hRead, HANDLE_FLAG_INHERIT, 0)
    else:
      var wNul = newWideCString("NUL")
      hWrite = CreateFileW(wNul, GENERIC_WRITE, FILE_SHARE_READ or FILE_SHARE_WRITE, addr sa,
                           OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, 0)
      if hWrite == INVALID_HANDLE_VALUE: return -1
    defer:
      if hRead != 0: discard CloseHandle(hRead)

    var si = STARTUPINFOW(cb: sizeof(STARTUPINFOW).DWORD,
                          dwFlags: STARTF_USESTDHANDLES or STARTF_USESHOWWINDOW,
                          wShowWindow: SW_HIDE, hStdOutput: hWrite, hStdError: hWrite)
    var pi: PROCESS_INFORMATION
    var wCmd = newWideCString(cmdLine)
    var wDir = newWideCString(pasta)
    var wEnv = paraUtf16(montarEnvLeve(dirNode, uvPool))
    let ok = CreateProcessW(nil, wCmd, nil, nil, TRUE,
                            CREATE_NO_WINDOW or BELOW_NORMAL_PRIORITY_CLASS or
                            CREATE_SUSPENDED or CREATE_UNICODE_ENVIRONMENT,
                            addr wEnv[0], wDir, addr si, addr pi)
    discard CloseHandle(hWrite)
    if ok == 0: return -1
    defer:
      acquire(lockProc)
      pidFilho = 0
      release(lockProc)
      discard CloseHandle(pi.hProcess)
      discard CloseHandle(pi.hThread)

    var hJob = CreateJobObjectW(nil, nil)
    if hJob != 0:
      var info: JOBOBJECT_EXTENDED_LIMIT_INFORMATION
      info.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE.DWORD
      if SetInformationJobObject(hJob, cast[JOBOBJECTINFOCLASS](9), info.addr, sizeof(info).DWORD) == 0:
        discard CloseHandle(hJob)
        hJob = 0
    defer:
      acquire(lockProc)
      let h = hJobFilho
      hJobFilho = 0
      release(lockProc)
      if h != 0: discard CloseHandle(h)

    acquire(lockProc)
    pidFilho = pi.dwProcessId
    if hJob != 0:
      if AssignProcessToJobObject(hJob, pi.hProcess) != 0: hJobFilho = hJob
      else:
        discard CloseHandle(hJob)
        escreverLog("SUPORTE: aviso - falha ao associar processo ao Job Object.")
    release(lockProc)

    if cancelando:
      discard TerminateProcess(pi.hProcess, 1)
      return -2
    discard ResumeThread(pi.hThread)

    let t0 = epochTime()
    var pct = max(de, 1)
    if not silencioso: reportarProgresso(pct)
    var buf = if hRead != 0: newString(TAM_LEITURA) else: ""
    var resto = ""
    let esperaMs = if hRead != 0: 150.DWORD else: 250.DWORD

    while WaitForSingleObject(pi.hProcess, esperaMs) == WAIT_TIMEOUT:
      if cancelando:
        interromperFilho(true)
        discard TerminateProcess(pi.hProcess, 1)
        return -2
      if hRead != 0:
        drenarPipe(hRead, buf, resto, pct, onLinha)
      if not silencioso:
        let pTempo = de + int(float(ate - de - 1) * (1.0 - exp(-(epochTime() - t0) / tau)))
        if pTempo > pct: pct = pTempo
        reportarProgresso(pct)

    if cancelando: return -2
    if hRead != 0:
      drenarPipe(hRead, buf, resto, pct, onLinha)
      let sobra = resto.strip()
      if sobra.len > 0 and onLinha != nil: onLinha(sobra, pct)
      if not silencioso: reportarProgresso(pct)

    var code: DWORD = 1
    discard GetExitCodeProcess(pi.hProcess, addr code)
    if code == 0 and not silencioso: reportarProgresso(ate)
    int(code)
