## Registro do LiteZapp: um arquivo só, "log/litezapp.log", ao lado do .exe.
##
## Grava os erros (escreverLog/registrarExcecao) e todos os eventos do programa (registrarEvento):
## conexão, comandos da tela, eventos do núcleo e do WhatsApp. Cada abertura do programa começa
## com uma linha de separação. Quando o arquivo passa de 1 MB, ele é apagado e recomeça do zero.
##
## Nunca levanta exceção e nunca mostra nada ao usuário. Pode ser chamado de qualquer thread.
import std/[os, times, locks, hashes]

const
  PASTA_LOG = "log"
  ARQ_LOG = "litezapp.log"
  LIMITE_LOG = 1024 * 1024        ## 1 MB: passou disso, o arquivo recomeça
  INTERVALO_REPETIDO = 10.0      ## o mesmo erro repetido em menos de 10 s não é gravado de novo

var
  lockRegistro: Lock
  ultimoHash = 0
  ultimoEm = 0.0
  abriuSessao = false

initLock(lockRegistro)

proc gravarLinha(texto: string) =
  ## Chamar com o lock na mão.
  let pasta = getAppDir() / PASTA_LOG
  if not dirExists(pasta): createDir(pasta)
  let caminho = pasta / ARQ_LOG
  var modo = fmAppend
  if fileExists(caminho) and getFileSize(caminho) >= LIMITE_LOG: modo = fmWrite
  let f = open(caminho, modo)
  try:
    let dt = now()
    let hora = dt.format("yyyy-MM-dd HH:mm:ss'.'fff")
    if modo == fmWrite: f.write("[" & hora & "] (registro recomeçado: passou de 1 MB)\n")
    if not abriuSessao:
      abriuSessao = true
      f.write("\n[" & hora & "] ===== LiteZapp aberto =====\n")
    f.write("[" & hora & "] " & texto & "\n")
  finally:
    f.close()

proc escreverLog*(texto: string) =
  acquire(lockRegistro)
  try:
    let agora = epochTime()
    let h = int(hash(texto))
    if h == ultimoHash and agora - ultimoEm < INTERVALO_REPETIDO: return
    ultimoHash = h
    ultimoEm = agora
    gravarLinha(texto)
  except Exception:
    discard      # registrar o erro nunca pode causar outro erro
  finally:
    release(lockRegistro)

proc registrarEvento*(texto: string) =
  ## Eventos do dia a dia: grava sempre, sem o filtro de repetidos.
  acquire(lockRegistro)
  try:
    gravarLinha(texto)
  except Exception:
    discard
  finally:
    release(lockRegistro)

proc registrarExcecao*(contexto: string) =
  ## Chamar de dentro de um bloco `except`: grava o contexto, o tipo, a mensagem e a pilha.
  try:
    let ex = getCurrentException()
    if ex == nil:
      escreverLog(contexto)
    else:
      escreverLog(contexto & ": [" & $ex.name & "] " & ex.msg & "\n" & getStackTrace(ex))
  except Exception:
    discard
