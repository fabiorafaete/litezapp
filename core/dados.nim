## Tipos compartilhados e pasta de dados do LiteZapp.
## Módulo puro (sem Windows): pode ser importado por qualquer outro módulo sem gerar ciclo.
import std/os

type
  ChatInfo* = object
    id*, nome*: string
    naoLidas*: int
    t*: int64

  MsgInfo* = object
    id*, remetente*, texto*, hora*: string
    euMesmo*, ehAudio*: bool
    t*: int64
    ack*: int
    tAck*: int64
    duracao*: int
    tipo*: string   ## tipo bruto do WPPConnect: chat, image, ptt, audio, video, document...

proc dirDados*(): string =
  ## %LOCALAPPDATA%\ZapAcessivel (mesma pasta que o app já usava para cache).
  let base = getEnv("LOCALAPPDATA")
  result = if base.len > 0: base / "ZapAcessivel" else: getAppDir() / "dados"
  if not dirExists(result):
    try: createDir(result)
    except CatchableError: discard
