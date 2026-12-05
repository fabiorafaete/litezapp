## Tipos compartilhados e pasta de dados do LiteZapp.
## Módulo puro (sem Windows): pode ser importado por qualquer outro módulo sem gerar ciclo.
import std/os

type
  ChatInfo* = object
    id*, nome*: string
    naoLidas*: int
    t*: int64
    ultimaMsg*: string     ## prévia da última mensagem (texto, ou rótulo de mídia tipo "Foto")
    ultimaDeMim*: bool     ## a última mensagem foi enviada por mim
    ultimoAck*: int        ## estado de entrega (só quando ultimaDeMim); ACK_* de msgstatus.nim
    ultimoAutor*: string   ## em grupo, quem enviou (vazio se for eu ou não for grupo)

  MsgInfo* = object
    id*, remetente*, texto*, hora*: string
    euMesmo*, ehAudio*: bool
    t*: int64
    ack*: int
    tAck*: int64
    duracao*: int
    tipo*: string   ## tipo bruto do WPPConnect: chat, image, ptt, audio, video, document...
    mencionados*: seq[string]      ## JIDs mencionados nesta mensagem (`mentionedJidList`)
    mencoesNomes*: string          ## pares `jid=Nome` serializados para resolução sem rede
    citAutor*, citTexto*, citTipo*: string
    citEu*: bool
    transcricao*: string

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

proc dirDados*(): string =
  ## %LOCALAPPDATA%\ZapAcessivel (mesma pasta que o app já usava para cache).
  let base = getEnv("LOCALAPPDATA")
  result = if base.len > 0: base / "ZapAcessivel" else: getAppDir() / "dados"
  if not dirExists(result):
    try: createDir(result)
    except CatchableError: discard
