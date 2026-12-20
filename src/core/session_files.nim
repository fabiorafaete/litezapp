## Sessão Neonize: banco do whatsmeow (sessao.db) e marcador de pareamento,
## guardados na pasta recomendada de dados do usuário (%LOCALAPPDATA%\liteZapp\sessao).
import std/os
import app_data

const
  sessaoPadrao = "litezapp"
type
  Config* = object
    sessao*: string        ## nome da sessão

proc pastaSessaoDados*(): string =
  result = dirDados() / "sessao"
  if not dirExists(result):
    try: createDir(result)
    except CatchableError: discard

proc arquivoBancoSessao*(): string = pastaSessaoDados() / "sessao.db"
proc arquivoMarcadorSessao*(): string = pastaSessaoDados() / "sessao_pareada.flag"

proc gravarAtomico(caminho, conteudo: string) =
  let tmp = caminho & ".tmp"
  try:
    createDir(parentDir(caminho))
    writeFile(tmp, conteudo)
    if fileExists(caminho): removeFile(caminho)
    moveFile(tmp, caminho)
  except CatchableError:
    try:
      if fileExists(tmp): removeFile(tmp)
    except CatchableError: discard

# ------------------------------------------------------------------------------
# API do módulo
# ------------------------------------------------------------------------------
proc temSessaoSalva*(c: Config): bool =
  ## true quando há banco da sessão Neonize gravado e pareamento confirmado.
  try:
    let dbPath = arquivoBancoSessao()
    let flagPath = arquivoMarcadorSessao()
    result = fileExists(dbPath) and getFileSize(dbPath) > 0 and fileExists(flagPath)
  except CatchableError:
    result = false

proc salvarMarcadorSessao*() =
  gravarAtomico(arquivoMarcadorSessao(), "pareado\r\n")

proc limparMarcadorSessao*() =
  try:
    if fileExists(arquivoMarcadorSessao()): removeFile(arquivoMarcadorSessao())
  except CatchableError: discard

proc carregarConfig*(): Config =
  result = Config(sessao: sessaoPadrao)
  # sessao.env (SECRET_KEY) e sessao.token eram do wppconnect-server: a DLL não usa.
  for antigo in ["sessao.env", "sessao.token"]:
    try:
      let p = pastaSessaoDados() / antigo
      if fileExists(p): removeFile(p)
    except CatchableError: discard
