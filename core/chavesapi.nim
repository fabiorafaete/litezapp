## Chaves de API da transcrição online (Gemini, OpenAI, Groq).
## Ficam em chaves_api.dat, uma por linha (serviço=hex), cifradas pelo DPAPI: só a mesma conta do
## Windows abre o arquivo. A chave nunca vai para o config.cfg nem para o log.
import std/[os, strutils, tables]
import dados, cripto, configregras, registro

var
  caminhoChavesPersonalizado*: string = ""   ## usado por testes automatizados

proc arquivoChavesApi(): string =
  if caminhoChavesPersonalizado.len > 0: return caminhoChavesPersonalizado
  dirDados() / "chaves_api.dat"

proc lerTodas(): Table[string, string] =
  result = initTable[string, string]()
  let arq = arquivoChavesApi()
  if not fileExists(arq): return
  try:
    for linha in readFile(arq).splitLines():
      let par = linha.strip().split('=', 1)
      if par.len == 2 and par[0].len > 0 and par[1].len > 0:
        result[par[0]] = par[1]
  except CatchableError:
    escreverLog("TRANSCRIÇÃO: não foi possível ler o arquivo de chaves de API")

proc chaveApi*(motor: MotorTranscricao): string =
  ## "" quando não há chave salva (ou ela não abre nesta conta do Windows).
  if not motorOnline(motor): return ""
  let todas = lerTodas()
  let hexa = todas.getOrDefault($motor)
  if hexa.len == 0: return ""
  try: abrirTextoProtegido(parseHexStr(hexa)).strip()
  except CatchableError:
    escreverLog("TRANSCRIÇÃO: a chave de API salva de " & $motor & " não abre nesta conta do Windows")
    ""

proc temChaveApi*(motor: MotorTranscricao): bool = chaveApi(motor).len > 0

proc salvarChaveApi*(motor: MotorTranscricao, chave: string): bool =
  ## Chave vazia apaga a do serviço.
  if not motorOnline(motor): return false
  var todas = lerTodas()
  let limpa = chave.strip()
  try:
    if limpa.len == 0: todas.del($motor)
    else: todas[$motor] = toHex(protegerTexto(limpa))
    let arq = arquivoChavesApi()
    createDir(parentDir(arq))
    var conteudo = ""
    for k, v in todas: conteudo.add k & "=" & v & "\n"
    let tmp = arq & ".tmp"
    writeFile(tmp, conteudo)
    moveFile(tmp, arq)
    true
  except CatchableError:
    escreverLog("TRANSCRIÇÃO: não foi possível salvar a chave de API de " & $motor)
    false
