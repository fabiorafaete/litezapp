# LiteZapp — Servidor Node/Chromium: iniciar, parar, vigiar; entrar/retomar o modo conectado.
# Parte do wppapi.nim: é incluído por ele (include) e não compila sozinho. A ordem dos includes importa.

proc wininetConectado(flags: ptr DWORD, reservado: DWORD): int32
  {.stdcall, dynlib: "wininet.dll", importc: "InternetGetConnectedState".}

proc temInternet(): bool =
  var f: DWORD = 0
  wininetConectado(addr f, 0) != 0

proc armarOuvintesLigacao(e: var Estado) =
  ## A 1ª consulta faz o navegador escutar o fim e o microfone das ligações; assim nada se perde se alguém ligar já.
  discard api(e, HttpPost, rotaBase(e) & "/call-state", "{}", 8000)

proc atualizarAgendaContatos(e: var Estado, forcar: bool = false) {.gcsafe.}
proc atualizarContatosBloqueados(e: var Estado) {.gcsafe.}
proc resetarSyncStatus() {.gcsafe.}

proc entrarConectado(e: var Estado) =
  esquecerMemoriaChat()
  resetarSyncStatus()
  ultimaRetomadaEm = epochTime()
  chatsAusentes.clear()
  ausentesMsg.clear()
  e.modo = mConectado
  e.ultimoChats = 0
  e.ultimoMsgs = 0
  e.ultimoPresenca = 0
  e.ultimoCheck = epochTime()
  e.primeiraLista = true
  e.falhas = 0
  e.naoLidas = initTable[string, int]()
  e.reconInicial = false
  e.reconAvisou = false
  e.syncPendente = true
  e.syncJaRodou = false
  e.histIniciado = false
  e.chatsAplicadas = false
  e.syncAvisaFim = true
  enviarEvento(EV_CONECTADO, if temInternet(): "1" else: "0")
  garantirMeusIdsWpp(e)
  atualizarAgendaContatos(e)
  atualizarContatosBloqueados(e)
  armarOuvintesLigacao(e)
  if e.chatId.len > 0 and ehGrupo(e.chatId):
    cmdParticipantesGrupo(e, e.chatId)
  e.ultimoChats = epochTime()
  if bancoPrecisaBootstrap():
    var concluiu = false
    for tentativa in 1 .. 5:
      try:
        concluiu = executarBootstrap(e)
      except Exception:
        registrarExcecao("Sincronização inicial falhou")
      if concluiu or e.chatsAplicadas or encerrandoApp or haComandoPendente(): break
      for _ in 1 .. 8:
        if encerrandoApp or haComandoPendente(): break
        sleep(500)
      if encerrandoApp or haComandoPendente(): break
    enviarEvento(EV_BOOT_FIM, if concluiu: "1" else: "0")
    e.ultimoChats = 0
  if not e.chatsAplicadas:
    e.ultimoChats = epochTime()
    atualizarChats(e)
  if e.chatId.len > 0 and ehGrupo(e.chatId):
    cmdParticipantesGrupo(e, e.chatId)

proc retomarConectado(e: var Estado) =
  resetarSyncStatus()
  ultimaRetomadaEm = epochTime()
  chatsAusentes.clear()
  ausentesMsg.clear()
  e.emitirMsgsPendente = true          # a conversa aberta recebe a lista atualizada assim que reconectar
  e.modo = mConectado
  e.falhas = 0
  e.ultimoCheck = epochTime()
  e.ultimoChats = 0
  e.ultimoMsgs = 0
  e.presencaChat = ""
  e.presencaProx = 0
  e.setOnlineFeito = false
  e.syncPendente = true
  e.syncJaRodou = false
  e.histIniciado = false
  garantirMeusIdsWpp(e)
  atualizarAgendaContatos(e)
  atualizarContatosBloqueados(e)
  armarOuvintesLigacao(e)
  if e.chatId.len > 0 and ehGrupo(e.chatId):
    cmdParticipantesGrupo(e, e.chatId)

proc acharPastaServidor(e: Estado): string =
  var cands: seq[string]
  if e.cfg.pastaServidor.len > 0: cands.add(e.cfg.pastaServidor)
  let appDir = getAppDir()
  let parent = parentDir(appDir)
  for base in [appDir, parent]:
    if base.len == 0: continue
    cands.add(base)
    cands.add(base / "wppconnect-server")
    cands.add(base / "wppconnect-server-main")
    try:
      for k, p in walkDir(base):
        if k == pcDir and "wppconnect" in extractFilename(p).toLowerAscii(): cands.add(p)
    except Exception: discard
  for c in cands:
    if (fileExists(c / "dist" / "server.js") or fileExists(c / "dist" / "index.js")) and dirExists(c / "node_modules"):
      return c
  ""

proc matarChromeOrfao(pasta: string) =
  ## Encerra apenas o Chrome órfão desta instância (vinculado ao userDataDir do servidor).
  when defined(windows):
    let dirDados = pasta / "userDataDir"
    if not dirExists(dirDados): return
    let filtro = dirDados.replace("'", "''")
    try:
      discard execCmdEx("powershell -NoProfile -NonInteractive -Command \"Get-CimInstance Win32_Process | Where-Object { $_.Name -match 'chrome|chromium|msedge' -and $_.CommandLine -like '*" & filtro & "*' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }\"",
                        {poStdErrToStdOut, poUsePath, poDaemon})
    except Exception:
      discard

proc fecharSessao(e: var Estado, timeoutMs: int = 15000) =
  discard api(e, HttpPost, rotaBase(e) & "/close-session", "{}", timeoutMs)
  let pastaSrv = acharPastaServidor(e)
  if pastaSrv.len > 0:
    matarChromeOrfao(pastaSrv)
    sleep(400)

proc obterPorta(e: Estado): string =
  if e.cfg.servidor.contains(":"):
    let p = e.cfg.servidor.split(":")[^1].strip()
    if p.len > 0: return p
  "21465"

proc servidorNoAr(e: var Estado, tentativas: int = 1, timeoutMs: int = 2500): bool =
  let rotaTeste = "/api/" & e.cfg.sessao & "/status-session"
  for i in 1 .. max(tentativas, 1):
    if chamar(e.cfg, HttpGet, rotaTeste, "", timeoutMs).recebeu: return true
    if i < tentativas: sleep(500)
  false

proc pidEhNode(pid: string): bool =
  result = false
  when defined(windows):
    try:
      let (s, code) = execCmdEx("tasklist /FI \"PID eq " & pid & "\" /FO CSV /NH",
                                {poStdErrToStdOut, poUsePath, poDaemon})
      result = code == 0 and "node" in s.toLowerAscii()
    except Exception:
      result = false

proc matarServidorNaPorta(porta: string) =
  when defined(windows):
    try:
      let (saida, code) = execCmdEx("netstat -ano -p TCP", {poStdErrToStdOut, poUsePath, poDaemon})
      if code != 0: return
      let meuPid = $GetCurrentProcessId()
      for linha in saida.splitLines():
        let p = linha.strip().splitWhitespace()
        if p.len >= 5 and p[1].endsWith(":" & porta) and p[2].endsWith(":0"):
          let pid = p[^1]
          if pid.len > 0 and pid != "0" and pid != meuPid and pid.allCharsInSet(Digits) and pidEhNode(pid):
            discard execCmdEx("taskkill /PID " & pid & " /T /F", {poStdErrToStdOut, poUsePath, poDaemon})
    except Exception:
      discard

proc portaOcupada(porta: string): bool =
  ## true se algum processo escuta nesta porta; na dúvida (netstat falhou) também devolve true.
  result = true
  when defined(windows):
    try:
      let (saida, code) = execCmdEx("netstat -ano -p TCP", {poStdErrToStdOut, poUsePath, poDaemon})
      if code != 0: return
      result = false
      for linha in saida.splitLines():
        let p = linha.strip().splitWhitespace()
        if p.len >= 5 and p[1].endsWith(":" & porta) and p[2].endsWith(":0"):
          return true
    except Exception:
      result = true

var
  proxyPedido = false      ## a última subida do servidor pediu o proxy de medição (LZ_PROXY=1)
  proxyDesligado = false   ## o proxy falhou: fica desligado até reiniciar o aplicativo (o envio segue, sem %)

proc prepararPortaProxy(): bool =
  ## true = a porta está livre e o proxy pode subir. Sobra de um node anterior é encerrada.
  let porta = $PORTA_PROXY
  if not portaOcupada(porta): return true
  matarServidorNaPorta(porta)
  for _ in 1 .. 8:
    sleep(250)
    if not portaOcupada(porta): return true
  false

proc pastaServidorIncompleta(e: Estado): bool =
  ## Existe uma pasta do wppconnect-server (package.json), mas sem dist/ ou node_modules/.
  let appDir = getAppDir()
  for base in [e.cfg.pastaServidor, appDir, parentDir(appDir)]:
    if base.len == 0: continue
    for c in [base, base / "wppconnect-server", base / "wppconnect-server-main"]:
      if fileExists(c / "package.json"): return true
  false

proc nodeDisponivel(): tuple[disponivel: bool, caminhoNode: string] =
  let appDir = getAppDir()
  let parent = parentDir(appDir)
  for cand in [appDir / "node.exe", appDir / "node" / "node.exe",
               parent / "node" / "node.exe", parent / "node.exe"]:
    if fileExists(cand): return (true, cand)
  if findExe("node").len > 0: return (true, "node")
  when defined(windows):
    for base in [getEnv("ProgramFiles"), getEnv("ProgramFiles(x86)"), getEnv("LOCALAPPDATA") / "Programs"]:
      if base.len > 0 and fileExists(base / "nodejs" / "node.exe"):
        return (true, base / "nodejs" / "node.exe")
  (false, "")

proc pararServidor(e: var Estado) =
  if e.srvPid != 0:
    discard execCmdEx("taskkill /PID " & $e.srvPid & " /T /F", {poStdErrToStdOut, poUsePath, poDaemon})
    e.srvPid = 0
  if e.srvHandle != 0:
    discard TerminateProcess(e.srvHandle, 0)
    discard CloseHandle(e.srvHandle)
    e.srvHandle = 0
  matarServidorNaPorta(obterPorta(e))

proc pastaLivre(pasta: string): bool =
  ## Teste de trava: no Windows, renomear uma pasta falha enquanto algum processo mantém arquivo aberto
  ## dentro dela. Se dist/ e node_modules/ renomeiam e voltam, nenhum node/Chromium está segurando a pasta.
  for nome in ["dist", "node_modules"]:
    let d = pasta / nome
    let tmp = pasta / (nome & ".chk")
    try:
      if not dirExists(d) and dirExists(tmp): moveDir(tmp, d)   # sobra de teste interrompido
      if not dirExists(d): continue
      moveDir(d, tmp)
      moveDir(tmp, d)
    except Exception:
      try:
        if not dirExists(d) and dirExists(tmp): moveDir(tmp, d)
      except Exception: discard
      return false
  true

proc garantirServidorParado(e: var Estado): bool =
  ## Encerra TUDO do servidor (sessão, node.exe, Chromium) e só devolve true quando a porta não
  ## responde mais E a pasta do servidor está livre para ser substituída. false = ainda há algo preso.
  if servidorNoAr(e, 1, 800): fecharSessao(e, 3000)
  let pasta = acharPastaServidor(e)
  for i in 1 .. 20:
    pararServidor(e)
    if pasta.len > 0: matarChromeOrfao(pasta)
    if not servidorNoAr(e, 1, 800) and (pasta.len == 0 or pastaLivre(pasta)): return true
    sleep(750)
  false

const
  NOME_DESKTOP_OCULTO = "LiteZappBg"
  ACESSO_DESKTOP_OCULTO = (DESKTOP_READOBJECTS or DESKTOP_CREATEWINDOW or DESKTOP_CREATEMENU or
    DESKTOP_HOOKCONTROL or DESKTOP_ENUMERATE or DESKTOP_WRITEOBJECTS or DESKTOP_SWITCHDESKTOP or
    STANDARD_RIGHTS_REQUIRED).ACCESS_MASK

var
  jobServidor: HANDLE = 0
  hDesktopOculto: HDESK = 0

proc garantirDesktopOculto(): HDESK =
  ## Isola node.exe/Chrome em um desktop secundário para evitar anúncios de janela no JAWS/NVDA.
  when defined(windows):
    if hDesktopOculto == 0:
      var wNome = newWideCString(NOME_DESKTOP_OCULTO)
      hDesktopOculto = CreateDesktopW(wNome, nil, nil, 0, ACESSO_DESKTOP_OCULTO, nil)
    hDesktopOculto
  else:
    0

proc liberarDesktopOculto() =
  when defined(windows):
    if hDesktopOculto != 0:
      discard CloseDesktop(hDesktopOculto)
      hDesktopOculto = 0

proc criarJobKillOnClose(): HANDLE =
  let h = CreateJobObjectW(nil, nil)
  if h == 0: return 0
  var info: JOBOBJECT_EXTENDED_LIMIT_INFORMATION
  info.BasicLimitInformation.LimitFlags = 0x2000.DWORD
  if SetInformationJobObject(h, cast[JOBOBJECTINFOCLASS](9), info.addr, sizeof(info).DWORD) == 0:
    discard CloseHandle(h)
    return 0
  h

proc soltarServidor(e: var Estado) =
  if jobServidor != 0:
    var info: JOBOBJECT_EXTENDED_LIMIT_INFORMATION
    info.BasicLimitInformation.LimitFlags = 0
    discard SetInformationJobObject(jobServidor, cast[JOBOBJECTINFOCLASS](9), info.addr, sizeof(info).DWORD)
    discard CloseHandle(jobServidor)
    jobServidor = 0
  if e.srvHandle != 0:
    discard CloseHandle(e.srvHandle)
    e.srvHandle = 0
  e.srvPid = 0

proc iniciarNodeOculto(exeNode, entryPoint, pasta: string,
                       outHandle: var HANDLE, outPid: var DWORD): bool =
  var sa: SECURITY_ATTRIBUTES
  sa.nLength = sizeof(sa).DWORD
  sa.bInheritHandle = TRUE
  sa.lpSecurityDescriptor = nil

  var wLog = newWideCString("NUL")
  let hLog = CreateFileW(wLog, GENERIC_WRITE, FILE_SHARE_READ or FILE_SHARE_WRITE, sa.addr, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, 0)
  if hLog == INVALID_HANDLE_VALUE: return false

  var si: STARTUPINFOW
  si.cb = sizeof(si).DWORD
  si.dwFlags = STARTF_USESTDHANDLES or STARTF_USESHOWWINDOW
  si.wShowWindow = SW_HIDE
  si.hStdInput = 0
  si.hStdOutput = hLog
  si.hStdError = hLog
  var wDesk = newWideCString("WinSta0\\" & NOME_DESKTOP_OCULTO)
  if garantirDesktopOculto() != 0:
    si.lpDesktop = wDesk

  var pi: PROCESS_INFORMATION
  var wCmd = newWideCString("\"" & exeNode & "\" \"" & entryPoint & "\"")
  var wDir = newWideCString(pasta)

  let ok = CreateProcessW(nil, wCmd, nil, nil, TRUE, CREATE_NO_WINDOW, nil, wDir, si.addr, pi.addr)
  discard CloseHandle(hLog)
  if ok == 0: return false

  discard CloseHandle(pi.hThread)
  outHandle = pi.hProcess
  outPid = pi.dwProcessId
  if jobServidor == 0: jobServidor = criarJobKillOnClose()
  if jobServidor != 0: discard AssignProcessToJobObject(jobServidor, pi.hProcess)
  true

proc processoVivo(h: HANDLE): bool =
  if h == 0: return false
  var code: DWORD = 0
  if GetExitCodeProcess(h, code.addr) == 0: return false
  code == STILL_ACTIVE

proc garantirServidor(e: var Estado, kind: int, payload: string): bool =
  e.falhaServidor = fsNenhuma
  if servidorNoAr(e, 2): return true
  let pasta = acharPastaServidor(e)
  if pasta.len == 0:
    e.falhaServidor = fsFatal
    enviarEvento(EV_ERRO, if pastaServidorIncompleta(e):
      "O wppconnect-server foi encontrado, mas não está instalado ou compilado. Na pasta dele, execute npm install e depois npm run build."
      else: "Pasta do wppconnect-server não encontrada.")
    return false
  if e.cfg.pastaServidor.len == 0: e.cfg.pastaServidor = pasta
  let nodeInfo = nodeDisponivel()
  if not nodeInfo.disponivel:
    e.falhaServidor = fsFatal
    e.pendCmd = kind
    e.pendPayload = payload
    enviarEvento(EV_PERGUNTA_NODE)
    return false

  let portaStr = obterPorta(e)

  let aindaSubindo = e.srvHandle != 0 and processoVivo(e.srvHandle) and (epochTime() - e.srvIniciadoEm) < 150.0
  if not aindaSubindo:
    enviarEvento(EV_INICIANDO_SERVIDOR)   # a tela decide se fala (só na abertura do app)
    pararServidor(e)
    matarChromeOrfao(pasta)
    sleep(500)
    proxyPedido = (not proxyDesligado) and prepararPortaProxy()
    try:
      writeFile(pasta / ".env", "SECRET_KEY=" & e.cfg.segredo & "\r\nPORT=" & portaStr & "\r\nHOST=http://localhost\r\n" &
                "LZ_PROXY=" & (if proxyPedido: "1" else: "0") & "\r\nLZ_PROXY_PORT=" & $PORTA_PROXY & "\r\n" &
                "WEBHOOK_URL=http://127.0.0.1:" & $PORTA_WEBHOOK & "/wpp\r\n" &
                "WEBHOOK_ALLOWED_URLS=http://127.0.0.1:" & $PORTA_WEBHOOK & "\r\n" &
                "WEBHOOK_AUTO_DOWNLOAD_MAX_SIZE=1\r\n" &
                # Mensagem só vira "lida" no WhatsApp quando o LiteZapp manda isso de propósito
                # (ao abrir a conversa, em cmdAbrir). Sem isto, o próprio wppconnect-server marcava
                # como lida toda mensagem nova assim que o webhook era entregue.
                "WEBHOOK_READ_MESSAGE=false\r\n")
    except Exception: discard

    let entryPoint = if fileExists(pasta / "dist" / "server.js"): "dist" / "server.js"
                     elif fileExists(pasta / "dist" / "index.js"): "dist" / "index.js"
                     else: "server.js"

    let dirNode = parentDir(nodeInfo.caminhoNode)
    if dirNode.len > 0 and dirNode.toLowerAscii() notin getEnv("PATH").toLowerAscii():
      putEnv("PATH", dirNode & ";" & getEnv("PATH"))

    let exeNode = if nodeInfo.caminhoNode == "node": findExe("node") else: nodeInfo.caminhoNode
    if not iniciarNodeOculto(exeNode, entryPoint, pasta, e.srvHandle, e.srvPid):
      e.falhaServidor = fsTransitoria
      return false
    e.srvIniciadoEm = epochTime()

  for i in 1 .. 60:
    if encerrandoApp: return false
    if e.modo == mReconectando and haComandoPendente():
      e.falhaServidor = fsTransitoria
      return false
    sleep(1000)
    if not processoVivo(e.srvHandle):
      if e.srvHandle != 0:
        discard CloseHandle(e.srvHandle)
        e.srvHandle = 0
      e.srvPid = 0
      e.falhaServidor = fsTransitoria
      return false
    if servidorNoAr(e):
      if proxyPedido and not portaOcupada($PORTA_PROXY):
        # O Chromium apontaria para um proxy inexistente: sobe de novo sem ele.
        escreverLog("PROXY: o proxy de medição não ficou escutando na porta " & $PORTA_PROXY & "; reiniciando o servidor sem ele.")
        proxyDesligado = true
        proxyPedido = false
        pararServidor(e)
        e.falhaServidor = fsTransitoria
        return false
      return true

  e.falhaServidor = fsTransitoria
  false
