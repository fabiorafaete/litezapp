## Configuração do servidor WPPConnect.
## A sessão do WhatsApp (cookies, tokens, dados do Chromium) é guardada pelo próprio
## WPPConnect Server (pastas "tokens/" e "userDataDir/"). Aqui só lemos/gravamos o ".env"
## oficial do servidor, que fica na pasta raiz dele. Nada é salvo ao lado do .exe.
import std/[os, strutils, sysrand, random, times]

const
  hostPadrao = "http://localhost"
  portaPadrao = "21465"
  sessaoPadrao = "zapacessivel"
  segredoPadraoServidor = "THISISMYSECURETOKEN"  ## valor de fábrica do WPPConnect: trocado por uma chave própria
  tamanhoSegredo = 32
  alfabetoSegredo = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789"

type
  Config* = object
    servidor*: string   ## ex.: http://localhost:21465  (sem barra no final) - montado de HOST + PORT do .env
    sessao*: string     ## nome da sessão (letras/números/_)
    segredo*: string    ## SECRET_KEY do .env do servidor WPPConnect
    token*: string      ## gerado automaticamente pelo app; fica só na memória (o servidor guarda a sessão)
    pastaServidor*: string ## pasta do wppconnect-server onde está o .env (vazio = ainda não encontrada)

# ------------------------------------------------------------------------------
# Chave secreta
# ------------------------------------------------------------------------------
proc gerarSegredo(): string =
  ## 32 caracteres (letras e números) vindos do gerador seguro do sistema.
  ## Descarta bytes >= 248 para que os 62 símbolos tenham a mesma chance (sem viés).
  result = newStringOfCap(tamanhoSegredo)
  var tentativas = 0
  while result.len < tamanhoSegredo and tentativas < 8:
    inc tentativas
    var buf: array[64, byte]
    var ok = false
    try: ok = urandom(buf)
    except CatchableError: ok = false
    if not ok: break
    for b in buf:
      if result.len >= tamanhoSegredo: break
      if int(b) < 248: result.add alfabetoSegredo[int(b) mod alfabetoSegredo.len]
  if result.len < tamanhoSegredo:
    # Último recurso (o gerador do sistema falhou): nunca devolve chave curta.
    var r = initRand(int64(epochTime() * 1_000_000) xor int64(getCurrentProcessId()))
    while result.len < tamanhoSegredo:
      result.add r.sample(alfabetoSegredo)

# ------------------------------------------------------------------------------
# Leitura e gravação do .env
# ------------------------------------------------------------------------------
proc valorEnv(linhas: seq[string], chave: string): string =
  ## Primeira ocorrência da chave (como o dotenv). Aceita valor entre aspas.
  for l in linhas:
    let t = l.strip()
    if t.len == 0 or t[0] == '#': continue
    let i = t.find('=')
    if i <= 0: continue
    if t[0 ..< i].strip() == chave:
      result = t[i + 1 .. ^1].strip()
      if result.len >= 2 and result[0] in {'"', '\''} and result[^1] == result[0]:
        result = result[1 ..< ^1]
      return

proc gravarChaveEnv(pasta, chave, valor: string) =
  ## Troca (ou acrescenta) uma única chave no .env, preservando todas as outras linhas.
  let p = pasta / ".env"
  let tmp = p & ".tmp"
  try:
    var linhas: seq[string]
    if fileExists(p): linhas = readFile(p).splitLines()
    var novas: seq[string]
    var achou = false
    for l in linhas:
      let t = l.strip()
      let i = t.find('=')
      if t.len > 0 and t[0] != '#' and i > 0 and t[0 ..< i].strip() == chave:
        if not achou:
          novas.add chave & "=" & valor
          achou = true
        # repetições da mesma chave são descartadas
      else:
        novas.add l
    if not achou: novas.add chave & "=" & valor
    while novas.len > 0 and novas[^1].strip().len == 0:
      novas.setLen(novas.len - 1)
    # Grava num temporário e troca no final: nunca deixa o .env cortado pela metade.
    writeFile(tmp, novas.join("\r\n") & "\r\n")
    moveFile(tmp, p)
  except CatchableError:
    try:
      if fileExists(tmp): removeFile(tmp)
    except CatchableError: discard

proc localizarPastaServidor(): string =
  ## Mesmo critério de busca que o wppapi.nim usa para achar o wppconnect-server.
  let appDir = getAppDir()
  let parent = parentDir(appDir)
  for base in [appDir, parent]:
    if base.len == 0: continue
    var cands = @[base, base / "wppconnect-server", base / "wppconnect-server-main"]
    try:
      for k, p in walkDir(base):
        if k == pcDir and "wppconnect" in extractFilename(p).toLowerAscii(): cands.add(p)
    except Exception: discard
    for c in cands:
      if (fileExists(c / "dist" / "server.js") or fileExists(c / "dist" / "index.js")) and
         dirExists(c / "node_modules"):
        return c
  ""

# ------------------------------------------------------------------------------
# API do módulo
# ------------------------------------------------------------------------------
proc salvarConfig*(c: Config) =
  ## Garante que o SECRET_KEY do .env do servidor é o mesmo que o app está usando.
  ## O token não é gravado: se ficar inválido, o app pede outro ao servidor sozinho.
  if c.pastaServidor.len == 0 or c.segredo.len == 0: return
  try:
    let p = c.pastaServidor / ".env"
    if fileExists(p) and valorEnv(readFile(p).splitLines(), "SECRET_KEY") == c.segredo:
      return
    gravarChaveEnv(c.pastaServidor, "SECRET_KEY", c.segredo)
  except CatchableError:
    discard

proc temSessaoSalva*(c: Config): bool =
  ## true quando o WPPConnect Server já tem uma sessão gravada para este app (tokens/<sessão>.data.json,
  ## criado na primeira tentativa de conexão). É isto que diz, ao abrir o programa, se vale tentar
  ## reconectar sozinho ou se deve mostrar direto a tela de conexão.
  if c.pastaServidor.len == 0: return false
  try:
    result = fileExists(c.pastaServidor / "tokens" / (c.sessao & ".data.json"))
  except CatchableError:
    result = false

proc carregarConfig*(): Config =
  result = Config(sessao: sessaoPadrao, token: "")
  var host = hostPadrao
  var porta = portaPadrao
  var segredo = ""
  try:
    result.pastaServidor = localizarPastaServidor()
    if result.pastaServidor.len > 0:
      let p = result.pastaServidor / ".env"
      if fileExists(p):
        let linhas = readFile(p).splitLines()
        segredo = valorEnv(linhas, "SECRET_KEY")
        let h = valorEnv(linhas, "HOST")
        if h.startsWith("http://") or h.startsWith("https://"): host = h
        let pt = valorEnv(linhas, "PORT")
        if pt.len > 0 and pt.allCharsInSet(Digits): porta = pt
  except CatchableError:
    discard

  while host.len > 0 and host[^1] == '/':
    host.setLen(host.len - 1)
  # Se o HOST já traz a porta (http://servidor:1234), usa como está.
  let semEsquema = host[host.find("://") + 3 .. ^1]
  result.servidor = if ':' in semEsquema: host else: host & ":" & porta

  # .env novo, sem chave, vazio ou com a chave de fábrica (ex.: depois de uma atualização do servidor):
  # gera uma chave própria de 32 caracteres e grava no .env. A sessão do WhatsApp não depende dela.
  if segredo.len == 0 or segredo == segredoPadraoServidor:
    segredo = gerarSegredo()
    result.segredo = segredo
    salvarConfig(result)   # sem pasta do servidor ainda: fica na memória e o wppapi grava ao iniciar o servidor
  else:
    result.segredo = segredo
