## Registro de erros críticos do LiteZapp.
##
## Em funcionamento normal NADA é gravado. Só entram aqui falhas inesperadas (exceção que
## ninguém tratou, banco que não abre, atualização que falhou etc.).
##
## Os arquivos ficam na pasta "log", ao lado do .exe, no formato
##   log_AAAA-MM-DD_HH-MM-SS.txt
## com a data e a hora do primeiro problema registrado naquela execução. Se nada de grave
## acontecer, a pasta nem é criada.
##
## Nunca levanta exceção e nunca mostra nada ao usuário. Pode ser chamado de qualquer thread.
import std/[os, times, locks, strutils, hashes]

const
  PASTA_LOG = "log"
  TAM_NOME = 40
  INTERVALO_REPETIDO = 10.0   ## a mesma mensagem repetida em menos de 10 s não é gravada de novo

var
  lockRegistro: Lock
  nomeArq: array[TAM_NOME, char]   ## nome do arquivo desta execução (sem string global: thread-safe)
  nomeTam = 0
  ultimoHash = 0
  ultimoEm = 0.0

initLock(lockRegistro)

proc escreverLog*(texto: string) =
  acquire(lockRegistro)
  try:
    let agora = epochTime()
    let h = int(hash(texto))
    if h == ultimoHash and agora - ultimoEm < INTERVALO_REPETIDO: return
    ultimoHash = h
    ultimoEm = agora

    let dt = now()
    if nomeTam == 0:
      let nomeNovo = "log_" & dt.format("yyyy-MM-dd") & "_" & dt.format("HH-mm-ss") & ".txt"
      nomeTam = min(nomeNovo.len, TAM_NOME)
      for i in 0 ..< nomeTam: nomeArq[i] = nomeNovo[i]
    var nome = newString(nomeTam)
    for i in 0 ..< nomeTam: nome[i] = nomeArq[i]

    let pasta = getAppDir() / PASTA_LOG
    if not dirExists(pasta): createDir(pasta)
    let f = open(pasta / nome, fmAppend)
    try:
      f.write("[" & dt.format("yyyy-MM-dd HH:mm:ss") & "] " & texto & "\n")
    finally:
      f.close()
  except Exception:
    discard      # registrar o erro nunca pode causar outro erro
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
