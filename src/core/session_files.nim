## Neonize session: the whatsmeow database and the mark of a paired device, in the "session" folder of the account.
import std/os
import app_data, saved_names

const
  sessaoPadrao = "litezapp"
type
  Config* = object
    sessao*: string        ## nome da sessão

proc sessionFolder*(): string =
  result = savedPath(dirDados(), SESSION_FOLDER)
  if not dirExists(result):
    try: createDir(result)
    except CatchableError: discard

proc sessionDatabase*(): string = savedPath(sessionFolder(), SESSION_DB)
proc pairedMarker*(): string = savedPath(sessionFolder(), SESSION_PAIRED)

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
proc hasSavedSession*(c: Config): bool =
  ## true quando há banco da sessão Neonize gravado e pareamento confirmado.
  try:
    let dbPath = sessionDatabase()
    let flagPath = pairedMarker()
    result = fileExists(dbPath) and getFileSize(dbPath) > 0 and fileExists(flagPath)
  except CatchableError:
    result = false

proc markPaired*() =
  gravarAtomico(pairedMarker(), "paired\r\n")

proc clearPaired*() =
  try:
    if fileExists(pairedMarker()): removeFile(pairedMarker())
  except CatchableError: discard

proc carregarConfig*(): Config =
  result = Config(sessao: sessaoPadrao)
  # sessao.env (SECRET_KEY) e sessao.token eram do wppconnect-server: a DLL não usa.
  for antigo in ["sessao.env", "sessao.token"]:
    try:
      let p = sessionFolder() / antigo
      if fileExists(p): removeFile(p)
    except CatchableError: discard
