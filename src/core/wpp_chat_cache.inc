# Copy of the open chat kept in memory, and local media files.
# Part of wppapi.nim: included by it, does not compile alone. The order of the includes matters.

var chatEmMemoria {.threadvar.}: string          ## conversa ABERTA cujo conteúdo está espelhado em memória
var msgsEmMemoria {.threadvar.}: seq[MsgInfo]    ## igual ao que está no banco (todo gravador mantém os dois juntos)
var horaLocalMemo {.threadvar.}: Table[int64, string]

proc esquecerMemoriaChat() =
  chatEmMemoria = ""
  msgsEmMemoria = @[]

proc horaLocalCurta*(t: int64): string =
  ## "HH:mm" local. A formatação de data do Nim é lenta e era feita para cada mensagem a cada
  ## montagem da lista; o resultado só depende do minuto, então fica memoizado por minuto.
  let k = t div 60
  if horaLocalMemo.hasKey(k): return horaLocalMemo[k]
  result = fromUnix(t).local.format("HH:mm")
  if horaLocalMemo.len > 50000: horaLocalMemo.clear()
  horaLocalMemo[k] = result

proc carregarCacheChat(chatId: string): seq[MsgInfo] =
  if chatId.len > 0 and chatId == chatEmMemoria: return msgsEmMemoria
  carregarMsgs(chatId)

proc salvarCacheChat(chatId: string, msgs: seq[MsgInfo]) =
  substituirMsgs(chatId, msgs)
  if chatId == chatEmMemoria:
    if msgs.len > 0: msgsEmMemoria = msgs
    else: esquecerMemoriaChat()      # substituirMsgs não grava lista vazia: o banco manda
proc lerListaChats(): string = listaChatsSalva()
proc salvarListaChats(payload: string) = guardarListaChats(payload)
proc apagarEstadoSync() = syncLimpar()

proc midiaJaNoCache(msgId: string): bool =
  let rel = caminhoMidia(msgId)
  if rel.len > 0 and fileExists(caminhoAbsoluto(rel)): return true
  let dir = pastaCategoria(cmVoz)
  let prefixo = nomeArquivoSeguro(msgId)
  for ext in [".ogg", ".opus", ".mp3", ".m4a", ".wav", ".mp4", ".aac"]:
    let cand = dir / (prefixo & ext)
    if fileExists(cand) and getFileSize(cand) > 64: return true
  false

proc arquivoLocalDaMidia(msgId: string): string =
  ## Caminho completo do arquivo desta mídia se ela já foi baixada para o computador ("" = não há).
  let rel = caminhoMidia(msgId)
  if rel.len > 0:
    let a = caminhoAbsoluto(rel)
    if fileExists(a) and getFileSize(a) > 0: return a
  let dir = pastaCategoria(cmVoz)
  let prefixo = nomeArquivoSeguro(msgId)
  for ext in [".ogg", ".opus", ".mp3", ".m4a", ".wav", ".mp4", ".aac"]:
    let cand = dir / (prefixo & ext)
    if fileExists(cand) and getFileSize(cand) > 64: return cand
  ""
