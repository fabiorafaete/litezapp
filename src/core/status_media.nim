## One Status as the player shows it: its kinds, its label and what the screen reader says about it.

import std/[os, strutils]
import i18n

type
  ItemPlayerStatus* = object
    contato*, chatId*, tipo*, texto*, horario*, messageId*: string
    media*: bool
    jaVisto*: bool
    fromMe*: bool
    viewCount*: int
    curtidasCount*: int
    reacaoMinha*: string
    corFundo*, corTexto*: uint32
    indice*, total*: int

  CallbackBaixarMidia* = proc (chatId, messageId, pastaCache: string, erroOut: var string): string {.nimcall, gcsafe.}

  CallbackMarcarVisto* = proc (chatId, messageId: string)

  CallbackFimMidia* = proc ()

proc pastaCacheStatus*(): string =
  getTempDir() / "LiteZapp" / "Status"

proc ehStatusDeAudioTipo*(tipo: string): bool =
  tipo.toLowerAscii() in ["ptt", "audio"]

proc ehStatusDeVideoTipo*(tipo: string): bool =
  tipo.toLowerAscii() in ["video", "gif"]

proc ehStatusGifTipo*(tipo: string): bool =
  tipo.toLowerAscii() == "gif"

proc ehStatusDeImagemTipo*(tipo: string): bool =
  tipo.toLowerAscii() in ["image", "sticker"]

proc rotuloTipoStatus*(tipo: string): string =
  case tipo.toLowerAscii()
  of "image": t("Imagem", "Image", "Imagen")
  of "sticker": t("Figurinha", "Sticker", "Sticker")
  of "video": t("Vídeo", "Video", "Video")
  of "gif": "GIF"
  of "ptt": t("Mensagem de voz", "Voice message", "Mensaje de voz")
  of "audio": t("Áudio", "Audio", "Audio")
  of "chat", "text": t("Texto", "Text", "Texto")
  else: (if tipo.len > 0: tipo else: t("Status", "Status", "Estado"))

proc textoSeguroExibicao*(s: string): string =
  let t = s.strip()
  if t.len == 0: return ""
  if t.len > 256 and t.allCharsInSet({'A'..'Z', 'a'..'z', '0'..'9', '+', '/', '=', '-', '_'}):
    return "[conteúdo da mídia]"
  t

proc isHeart*(s: string): bool {.inline.} =
  s in ["❤️", "❤", "💚", "🩷", "🩵", "💜", "💙", "🧡", "💛", "🖤", "🤍", "🤎"]

proc statusReadingText*(s: ItemPlayerStatus): string =
  if s.fromMe:
    let viewsTxt =
      if s.viewCount == 1: t("1 visualização", "1 view", "1 visualización")
      else: $s.viewCount & t(" visualizações", " views", " visualizaciones")
    let curtTxt =
      if s.curtidasCount == 1: t(", 1 curtida ❤️", ", 1 like ❤️", ", 1 me gusta ❤️")
      elif s.curtidasCount > 1: ", " & $s.curtidasCount & t(" curtidas ❤️", " likes ❤️", " me gusta ❤️")
      else: ""
    let horaTxt = if s.horario.len > 0: ", " & s.horario else: ""
    let msg = textoSeguroExibicao(s.texto)
    result = t("Meu status, ", "My status, ", "Mi estado, ") & rotuloTipoStatus(s.tipo) & horaTxt & ", " & viewsTxt & curtTxt & "."
    if msg.len > 0: result &= " " & msg
    return
  let cab = s.contato & t(", status ", ", status ", ", estado ") & $s.indice & t(" de ", " of ", " de ") & $s.total &
    ". " & rotuloTipoStatus(s.tipo)
  let msg = textoSeguroExibicao(s.texto)
  result = cab
  if s.horario.len > 0: result &= ", " & s.horario
  if msg.len > 0: result &= ". " & msg
  if isHeart(s.reacaoMinha): result &= t(", curtido ❤️", ", liked ❤️", ", te gustó ❤️")
