## Regras de mídia reproduzível na conversa (sem Windows e sem libmpv): diz o que é mensagem de voz,
## mensagem de áudio e vídeo pela estrutura do protocolo do WhatsApp, nunca pela extensão do arquivo.
##
## - `AudioMessage` com `ptt = true`  -> tipo "ptt"   -> voz (player atual, não muda nada).
## - `AudioMessage` com `ptt = false` -> tipo "audio" -> mensagem de áudio (libmpv).
## - `VideoMessage` (inclusive GIF e vídeo redondo) -> tipo "video"/"ptv" -> vídeo (libmpv).
## - `DocumentMessage` -> tipo "document": vale o MIME que veio no protobuf (áudio ou vídeo aceitos pelo WhatsApp).
import std/strutils
import i18n, message_kinds

type
  MidiaChat* = enum
    mcNenhuma   ## não toca dentro da conversa
    mcVoz       ## mensagem de voz (PTT): fica no player do miniaudio
    mcAudio     ## mensagem de áudio (PTT = false ou documento de áudio): libmpv sem vídeo
    mcVideo     ## vídeo (ou documento de vídeo): libmpv no painel de vídeo

const
  MIMES_AUDIO_DOC* = ["audio/mpeg", "audio/mp3", "audio/mp4", "audio/aac", "audio/ogg", "audio/opus",
                      "audio/amr", "audio/wav", "audio/x-wav", "audio/wave", "audio/x-m4a", "audio/m4a"]
  MIMES_VIDEO_DOC* = ["video/mp4", "video/3gp", "video/3gpp"]

proc mimeBase*(mime: string): string =
  ## "audio/ogg; codecs=opus" -> "audio/ogg" (minúsculo, sem parâmetros).
  let i = mime.find(';')
  (if i >= 0: mime[0 ..< i] else: mime).strip().toLowerAscii()

proc classificarMidiaChat*(tipo, mime: string): MidiaChat =
  case tipo.strip().toLowerAscii()
  of "ptt": mcVoz
  of "audio": mcAudio
  of "video", "ptv": mcVideo
  of "document":
    # MIME do protobuf: os do WhatsApp e qualquer outro áudio/vídeo (a libmpv abre quase todos: mkv, webm, mov...).
    let m = mimeBase(mime)
    if m in MIMES_AUDIO_DOC or m.startsWith("audio/"): mcAudio
    elif m in MIMES_VIDEO_DOC or m.startsWith("video/"): mcVideo
    else: mcNenhuma
  else: mcNenhuma

proc classificarMidiaComRotulo*(tipo, mime, texto: string): MidiaChat =
  ## Igual a classificarMidiaChat; registro antigo sem tipo gravado usa o rótulo que o protocolo gerou
  ## ("Vídeo" = VideoMessage, "Áudio" = AudioMessage sem PTT). A voz nunca muda de player.
  result = classificarMidiaChat(tipo, mime)
  if result == mcNenhuma and tipo.strip().toLowerAscii() in ["", "chat"]:
    case messageKind(tipo, texto)
    of "video": result = mcVideo
    of "audio": result = mcAudio
    else: discard

proc usaLibMpv*(c: MidiaChat): bool {.inline.} = c in {mcAudio, mcVideo}

proc rotuloBotaoMidia*(c: MidiaChat, tocando: bool): string =
  ## Os 2 rótulos do botão de cada mídia: reproduzir (parada, pausada ou no fim) e pausar (tocando).
  case c
  of mcVideo: (if tocando: t("Pausar vídeo", "Pause video", "Pausar video") else: t("Reproduzir vídeo", "Play video", "Reproducir video"))
  of mcAudio: (if tocando: t("Pausar mensagem de áudio", "Pause audio message", "Pausar mensaje de audio") else: t("Reproduzir mensagem de áudio", "Play audio message", "Reproducir mensaje de audio"))
  else: ""

proc textoExibicaoMidia*(c: MidiaChat, texto: string): string =
  ## Como a mensagem aparece na lista. Mensagem de áudio se chama "Mensagem de áudio" (como no WhatsApp);
  ## documento de vídeo aparece como "Vídeo". A legenda / nome do arquivo que vem depois é mantido.
  case c
  of mcAudio:
    for p in ["Mensagem de áudio", "Áudio", "Documento"]:   # i18n-ok: stored labels
      if texto.startsWith(p): return t("Mensagem de áudio", "Audio message", "Mensaje de audio") & texto[p.len .. ^1]
    texto
  of mcVideo:
    for p in ["Vídeo", "Documento"]:   # i18n-ok: stored labels
      if texto.startsWith(p): return t("Vídeo", "Video", "Video") & texto[p.len .. ^1]
    texto
  else: texto
