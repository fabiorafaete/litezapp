## A message as the screen shows it, without any window: reading it from the connection thread, what kind it is and
## the text of its row in the message list.

import std/[sets, strutils, tables]
import i18n, mentions, message_kinds, media_rules, message_status, separators
from app_data import formatarReacoesMsg
from link_rules import contarLinks, rotuloLinksDoTexto

type
  MsgUi* = object
    id*, remetente*, texto*, hora*: string
    euMesmo*: bool
    ehAudio*: bool
    ack*: int
    duracao*: int
    horaAck*: string
    chave*: string                     ## only in local messages still being sent
    mencionados*: seq[string]          ## mentioned JIDs
    mencoesNomes*: string              ## `jid=Name` pairs, serialized
    citAutor*, citTexto*, citTipo*: string
    citEu*: bool
    transcricao*: string
    transcrevendo*: bool
    reacoes*: string                   ## `emoji:count:mine(0|1)` separated by `|`
    tipo*, mime*: string               ## protocol type (ptt, audio, video, document...) and MIME of the document
    remJid*: string                    ## JID of the sender (in groups, the person; empty in yours)
    citId*: string                     ## id of the quoted message (empty in those saved before this column existed)

  RowState* = object                   ## what the screen knows about a message, besides the message itself
    group*: bool
    channel*: bool                     ## post of a channel: its file is not downloaded here
    chatName*: string
    selected*, pinned*, starred*: bool
    playing*: bool                     ## its audio or video is playing (or about to)
    videos*: seq[string]               ## "Play video: title" of each link that plays here, ready to show
    progress*: string                  ## sending or downloading, text ready to show ("" = nothing going on)

# ------------------------------------------------------------------ kind

proc kindOf*(m: MsgUi): string = messageKind(m.tipo, m.texto)
proc ehApagada*(m: MsgUi): bool = isDeletedText(m.texto)
proc isVoice*(m: MsgUi): bool = kindOf(m) == "ptt"
proc canHaveTranscript*(m: MsgUi): bool = kindOf(m) in ["ptt", "audio"]   ## voice message or audio file
proc isPicture*(m: MsgUi): bool = m.chave.len == 0 and isVisualKind(kindOf(m))   ## image or video

proc ehTexto*(m: MsgUi): bool =
  ## Plain text (can be sent again with the name in front). Media uses the native forward.
  not m.ehAudio and not ehApagada(m) and isPlainText(kindOf(m))

proc mediaClass*(m: MsgUi, channel = false): MidiaChat =
  ## By the protocol (type and MIME of the document), never by the extension. Nothing while it is being sent.
  if m.chave.len != 0 or m.id.len == 0 or channel or ehApagada(m): mcNenhuma
  else: classificarMidiaComRotulo(m.tipo, m.mime, m.texto)

proc playsAsVoice*(m: MsgUi, channel = false): bool =
  ## For the voice player: voice messages and any audio that the media player (libmpv) does not take.
  m.chave.len == 0 and kindOf(m) != "video" and not usaLibMpv(mediaClass(m, channel)) and
    (m.ehAudio or kindOf(m) in ["ptt", "audio"])

proc linkCount*(m: MsgUi): int =
  ## Links that can be opened. Local message still being sent, or deleted: 0.
  if m.chave.len != 0 or ehApagada(m): 0 else: contarLinks(m.texto)

proc canGoToStatus*(m: MsgUi): bool =
  ## What WhatsApp accepts in a status: text, photo, video and voice message.
  m.id.len > 0 and m.chave.len == 0 and not ehApagada(m) and
    (ehTexto(m) or kindOf(m) in ["image", "video", "ptt"])

proc textoCopiavel*(m: MsgUi): string =
  ## Text that can be copied: plain text, or the transcript of a voice message or audio.
  if ehApagada(m): ""
  elif ehTexto(m): m.texto
  elif canHaveTranscript(m): m.transcricao.strip()
  elif carriesText(kindOf(m)): displayText(m.tipo, m.texto)
  else: ""

proc selectionText*(ms: openArray[MsgUi]): string =
  ## "4 items (1 voice message, 1 audio, 2 texts)".
  var voice, audio, text, other: int
  for m in ms:
    if isVoice(m): inc voice
    elif kindOf(m) == "audio" or mediaClass(m) == mcAudio: inc audio
    elif ehTexto(m): inc text
    else: inc other
  var parts: seq[string]
  if voice > 0: parts.add $voice & (if voice == 1: t(" mensagem de voz", " voice message", " mensaje de voz")
                                    else: t(" mensagens de voz", " voice messages", " mensajes de voz"))
  if audio > 0: parts.add $audio & (if audio == 1: t(" áudio", " audio", " audio") else: t(" áudios", " audio files", " audios"))
  if text > 0: parts.add $text & (if text == 1: t(" texto", " text", " texto") else: t(" textos", " texts", " textos"))
  if other > 0: parts.add $other & (if other == 1: t(" outro", " other", " otro") else: t(" outros", " others", " otros"))
  $ms.len & (if ms.len == 1: t(" item", " item", " elemento") else: t(" itens", " items", " elementos")) &
    " (" & parts.join(", ") & ")"

proc sameMessage*(a, b: MsgUi): bool =
  if a.id.len > 0 or b.id.len > 0: a.id == b.id
  else: a.hora == b.hora and a.remetente == b.remetente and a.texto == b.texto

# ------------------------------------------------------------------ reading

proc parseMessages*(body: string, names: var Table[string, string]): seq[MsgUi] =
  ## Messages as sent by the connection thread (one record each). Names of mentioned people go into `names`.
  for record in body.split(SEP_REG):
    let f = record.split(SEP_CAMPO)
    if f.len < 6: continue
    proc field(i: int): string =
      if i < f.len: f[i] else: ""
    proc number(i, fallback: int): int =
      try: parseInt(field(i))
      except ValueError: fallback
    var m = MsgUi(id: f[0], euMesmo: f[1] == "1", remetente: f[2], texto: f[3], hora: f[4],
      ack: number(6, ACK_DESCONHECIDO), duracao: number(7, 0), horaAck: field(8), mencoesNomes: field(10),
      citAutor: field(11), citTexto: field(12), citTipo: field(13), citEu: field(14) == "1", transcricao: field(15),
      reacoes: field(16), tipo: field(17), mime: field(18), remJid: field(19), citId: field(20))
    let kind = kindOf(m)
    m.ehAudio = kind != "video" and (f[5] == "1" or kind in ["ptt", "audio"])
    for jid in field(9).split(','):
      if jid.strip().len > 0: m.mencionados.add jid.strip()
    if m.mencoesNomes.len > 0: preencherMapaNomesSerializado(names, m.mencoesNomes, atual = true)
    result.add m

# ------------------------------------------------------------------ text of the row

proc you(): string = t("Você", "You", "Tú")

proc durationText(m: MsgUi): string =
  if m.duracao > 0: ", " & textoDuracao(m.duracao) else: ""

proc hasQuote(m: MsgUi): bool =
  m.citAutor.len > 0 or m.citEu or m.citTexto.len > 0 or m.citTipo.len > 0

proc oneLine(text: string): string = text.replace("\n", " ")
  ## The text keeps the line breaks for reading, copying and editing. A row of the list has one line.

proc bodyText(m: MsgUi, s: RowState, names: Table[string, string], ownIds: HashSet[string]): string =
  let prefix = if s.selected: t("Selecionada, ", "Selected, ", "Seleccionada, ") else: ""
  var who = if m.euMesmo: you() else: m.remetente
  var text, suffix: string
  let voice = isVoice(m)
  if voice:
    if not m.euMesmo and not s.group and not hasQuote(m) and m.mencionados.len == 0:
      return prefix & t("Mensagem de voz", "Voice message", "Mensaje de voz") & durationText(m)
    if not m.euMesmo and not s.group: who = s.chatName
    text = t("mensagem de voz", "voice message", "mensaje de voz") & durationText(m)
  else:
    let media = mediaClass(m, s.channel)
    if usaLibMpv(media):
      # Audio or video message: the "button" of the row switches between Play and Pause (Enter).
      text = oneLine(textoExibicaoMidia(media, m.texto))
      suffix = durationText(m) & " [" & rotuloBotaoMidia(media, s.playing) & "]"
    else:
      text = oneLine(displayText(m.tipo, m.texto))
      let links = linkCount(m)
      if playsAsVoice(m, s.channel): suffix = durationText(m) & t(" [Reproduzir]", " [Play]", " [Reproducir]")
      else:
        if links > s.videos.len: suffix = " " & rotuloLinksDoTexto(m.texto, links)
        if s.videos.len > 0: suffix &= ". " & s.videos.join(". ")
  formatarTextoMsgComContexto(prefix, who, text, m.euMesmo, m.mencionados, m.citAutor, m.citTexto, m.citTipo, m.citEu,
                              voice, suffix, names, ownIds)

proc marksText(m: MsgUi, s: RowState): string =
  ## Pinned, starred and the transcript, so the screen reader says them without opening the menu.
  if m.id.len == 0: return
  var marks: seq[string]
  if s.pinned: marks.add t("fixada", "pinned", "fijada")
  if s.starred: marks.add t("favoritada", "starred", "destacada")
  if marks.len > 0: result = " (" & marks.join(", ") & ")"
  if not canHaveTranscript(m) or ehApagada(m): return
  # Transcribing (also again, with another model) wins over the old text; if it fails, the old one comes back.
  if m.transcrevendo: result &= t(" - Transcrevendo...", " - Transcribing...", " - Transcribiendo...")
  elif m.transcricao.len > 0: result &= t(" | Transcrição: ", " | Transcript: ", " | Transcripción: ") & m.transcricao

proc footerText(m: MsgUi, s: RowState): string =
  ## Progress while there is one; otherwise the state (yours) or the time.
  if s.progress.len > 0: s.progress
  elif m.euMesmo:
    textoStatus(isVoice(m), m.ack, (if m.horaAck.len > 0: m.horaAck else: m.hora), s.group)
  else: m.hora

proc messageRowText*(m: MsgUi, s: RowState, names: Table[string, string], ownIds: HashSet[string]): string =
  ## Message, reaction and state in one row: "You: Hi — reaction: 👍 2 — delivered at 15:03". The word "reaction" is
  ## there so the emoji is not read as part of the text.
  result = bodyText(m, s, names, ownIds) & marksText(m, s)
  if ehApagada(m): return   # as in WhatsApp: a deleted message shows no reactions, time or delivery
  let reactions = formatarReacoesMsg(m.reacoes)
  if reactions.len > 0:
    result &= " — " & (if ',' in reactions: t("reações: ", "reactions: ", "reacciones: ")
                       else: t("reação: ", "reaction: ", "reacción: ")) & reactions
  let footer = footerText(m, s)
  if footer.len > 0:
    let transcript = m.transcrevendo or m.transcricao.len > 0
    result &= (if isVoice(m) and not transcript: ", " else: " — ") & footer

proc excerpt*(m: MsgUi): string =
  ## Start of the message, for "Replying to Ana: ...".
  result = oneLine(displayText(m.tipo, m.texto)).strip()
  if result.len <= 40: return
  var n = 40
  while n > 0 and (ord(result[n]) and 0xC0) == 0x80: dec n   # never in the middle of a UTF-8 character
  result = result[0 ..< n] & "..."
