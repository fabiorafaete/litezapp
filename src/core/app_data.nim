## Tipos compartilhados e pasta de dados do LiteZapp.
## Módulo puro (sem Windows): pode ser importado por qualquer outro módulo sem gerar ciclo.
import std/[os, strutils]

type
  ChatInfo* = object
    id*, nome*: string
    naoLidas*: int
    t*: int64
    ultimaMsg*: string     ## prévia da última mensagem (texto, ou rótulo de mídia tipo "Foto")
    ultimaDeMim*: bool     ## a última mensagem foi enviada por mim
    ultimoAck*: int        ## estado de entrega (só quando ultimaDeMim); ACK_* de message_status.nim
    ultimoAutor*: string   ## em grupo, quem enviou (vazio se for eu ou não for grupo)
    ultimaDuracao*: int    ## duração em segundos (áudio/vídeo/mensagem de voz); 0 se não for mídia com duração

  MsgInfo* = object
    id*, remetente*, texto*, hora*: string
    euMesmo*, ehAudio*: bool
    t*: int64
    ack*: int
    tAck*: int64
    duracao*: int
    tipo*: string   ## tipo da mensagem: chat, image, ptt, audio, video, document...
    mencionados*: seq[string]      ## JIDs mencionados nesta mensagem (`mentionedJidList`)
    mencoesNomes*: string          ## pares `jid=Nome` serializados para resolução sem rede
    citAutor*, citTexto*, citTipo*: string
    citEu*: bool
    transcricao*: string
    reacoes*: string               ## pares `emoji:contagem:porMim(0|1)` separados por `|`
    remJid*, citJid*: string       ## jid de quem enviou / de quem foi citado: o nome é escolhido ao mostrar
    citId*: string                 ## id da mensagem citada, como veio no contexto (só o hash): leva até ela
    mime*: string                  ## MIME do protobuf (só documento precisa: não vai na tabela mensagens, vem de midia_protos)

  StatusMetaInfo* = object
    statusId*: string
    authorJid*: string
    contato*: string
    timestamp*: int64
    expiration*: int64
    mediaType*: string
    caption*: string
    horario*: string
    media*: bool
    isViewed*: bool
    corFundo*: uint32 = 0
    corTexto*: uint32 = 0
    fromMe*: bool = false
    viewCount*: int = 0
    reacaoMinha*: string = ""
    reacoesJson*: string = ""

  ReacaoMsg* = object
    emoji*: string
    count*: int
    porMim*: bool

proc parsearReacoesMsg*(s: string): seq[ReacaoMsg] =
  ## Lê a cadeia compacta `emoji:contagem:porMim|...`.
  if s.len == 0: return
  for parte in s.split('|'):
    if parte.len == 0: continue
    let u2 = parte.rfind(':')
    if u2 <= 0: continue
    let u1 = parte.rfind(':', last = u2 - 1)
    if u1 <= 0: continue
    let em = parte[0 ..< u1]
    if em.len == 0: continue
    let c = try: max(1, parseInt(parte[u1 + 1 ..< u2])) except ValueError: 1
    let pm = parte[u2 + 1 .. ^1] == "1"
    result.add ReacaoMsg(emoji: em, count: c, porMim: pm)

proc serializarReacoesMsg*(lista: seq[ReacaoMsg]): string =
  var partes: seq[string]
  for r in lista:
    if r.emoji.len == 0 or r.count <= 0: continue
    partes.add r.emoji & ":" & $r.count & ":" & (if r.porMim: "1" else: "0")
  partes.join("|")

proc minhaReacaoNaMsg*(s: string): string =
  for r in parsearReacoesMsg(s):
    if r.porMim: return r.emoji
  ""

proc alternarReacaoMsg*(s, emoji: string): tuple[nova, emojiFinal: string, removida: bool] =
  ## Aplica reação do próprio usuário à lista (remove se já reagiu com o mesmo emoji; senão troca/adiciona).
  var lista = parsearReacoesMsg(s)
  let atual = minhaReacaoNaMsg(s)
  let remover = emoji.len == 0 or (atual.len > 0 and atual == emoji)

  if atual.len > 0:
    for i in countdown(lista.high, 0):
      if lista[i].porMim:
        lista[i].porMim = false
        dec lista[i].count
        if lista[i].count <= 0:
          lista.delete(i)

  if remover:
    return (serializarReacoesMsg(lista), "", true)

  var achou = false
  for r in lista.mitems:
    if r.emoji == emoji:
      inc r.count
      r.porMim = true
      achou = true
      break
  if not achou:
    lista.add ReacaoMsg(emoji: emoji, count: 1, porMim: true)
  (serializarReacoesMsg(lista), emoji, false)

proc formatarReacoesMsg*(s: string): string =
  ## Formata para exibição inline e leitor de tela: `👍` ou `👍 2` ou `👍 2, ❤️`.
  let lista = parsearReacoesMsg(s)
  if lista.len == 0: return ""
  var partes: seq[string]
  for r in lista:
    if r.count > 1: partes.add r.emoji & " " & $r.count
    else: partes.add r.emoji
  partes.join(", ")

const ACCOUNTS_FOLDER* = "accounts"

var accountNumber* = 1   ## WhatsApp account of this copy of the program; set once, before anything is read. See accounts.nim

proc dataRoot*(): string =
  ## %LOCALAPPDATA%\liteZapp: the first account, and the folder with the others.
  let base = getEnv("LOCALAPPDATA")
  if base.len > 0: base / "liteZapp" else: getAppDir() / "dados"

proc accountFolder*(number: int): string =
  if number <= 1: dataRoot() else: dataRoot() / ACCOUNTS_FOLDER / $number

proc statusTempFolder*(): string =
  ## Each account cleans the status files it does not know, so the folder is not shared.
  result = getTempDir() / "LiteZapp" / "Status"
  if accountNumber > 1: result.add $accountNumber

proc dirDados*(): string =
  ## Pasta dos dados da conta aberta: banco, sessão, mídias e configurações.
  result = accountFolder(accountNumber)
  if not dirExists(result):
    try: createDir(result)
    except CatchableError: discard
