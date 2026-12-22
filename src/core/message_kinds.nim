## What kind of message a stored message is, and how its label reads in the interface language.
##
## The core stores media messages with a Portuguese label in the text ("Imagem: caption", "Mensagem de voz").
## That label is the storage format: it is in every existing database, so it never changes with the language.
## Screens translate it only when showing it, with `displayText` or `displayPreview`.
##
## Pure module: no windows, no network.
import std/strutils
import i18n

const
  DELETED_TEXT* = "Mensagem apagada"      # i18n-ok: stored text

  # Longer labels first: "Figurinha de áudio" must win over "Figurinha".
  STORED_LABELS = [
    ("image", "Imagem"), ("video", "Vídeo"), ("ptt", "Mensagem de voz"), ("audio", "Áudio"),            # i18n-ok: stored labels
    ("audio_sticker", "Figurinha de áudio"), ("document", "Documento"), ("sticker", "Figurinha"),       # i18n-ok: stored labels
    ("location", "Localização"), ("contact", "Contato compartilhado"), ("poll", "Enquete"), ("call", "Ligação")]  # i18n-ok: stored labels
  # Not read from the text of a message that says "chat": a person can type just "Evento" or "Pedido".
  OTHER_LABELS = [
    ("live_location", "Localização em tempo real"), ("event", "Evento"), ("invite", "Convite para grupo"),   # i18n-ok: stored labels
    ("product", "Produto"), ("order", "Pedido"), ("album", "Álbum de mídia"),                                # i18n-ok: stored labels
    ("unavailable", "Mensagem ainda não recebida"), ("view_once", "Mensagem de visualização única"),         # i18n-ok: stored labels
    ("unsupported", "Mensagem não compatível")]                                                              # i18n-ok: stored labels
  STORED_OPTIONS = ". Opções: "           # i18n-ok: stored text
  VISUAL_KINDS = ["image", "video"]
  FILE_KINDS = ["image", "video", "ptt", "audio", "audio_sticker", "document", "sticker"]

proc isPlaceholder*(kind: string): bool =
  ## A message that arrived but could not be opened: it only keeps the place of the real one.
  kind in ["unavailable", "view_once"]

proc isDeletedText*(text: string): bool = text == DELETED_TEXT

proc storedLabel(kind: string): string =
  for (k, label) in STORED_LABELS:
    if k == kind: return label
  for (k, label) in OTHER_LABELS:
    if k == kind: return label

proc storedText*(kind, detail: string): string =
  ## How a message that is not text is saved: "Evento: Aniversário".
  storedLabel(kind) & (if detail.len > 0: ": " & detail else: "")

proc translatedLabel(kind: string): string =
  case kind
  of "image": t("Imagem", "Image", "Imagen")
  of "video": t("Vídeo", "Video", "Video")
  of "ptt": t("Mensagem de voz", "Voice message", "Mensaje de voz")
  of "audio": t("Áudio", "Audio", "Audio")
  of "audio_sticker": t("Figurinha de áudio", "Audio sticker", "Sticker de audio")
  of "document": t("Documento", "Document", "Documento")
  of "sticker": t("Figurinha", "Sticker", "Sticker")
  of "location": t("Localização", "Location", "Ubicación")
  of "contact": t("Contato compartilhado", "Shared contact", "Contacto compartido")
  of "poll": t("Enquete", "Poll", "Encuesta")
  of "call": t("Ligação", "Call", "Llamada")
  of "live_location": t("Localização em tempo real", "Live location", "Ubicación en tiempo real")
  of "event": t("Evento", "Event", "Evento")
  of "invite": t("Convite para grupo", "Group invite", "Invitación a grupo")
  of "product": t("Produto", "Product", "Producto")
  of "order": t("Pedido", "Order", "Pedido")
  of "album": t("Álbum de mídia", "Media album", "Álbum multimedia")
  of "unavailable": t("Mensagem ainda não recebida. Abra o WhatsApp no celular para ela chegar aqui",
                      "Message not received yet. Open WhatsApp on the phone so it arrives here",
                      "Mensaje aún no recibido. Abre WhatsApp en el teléfono para que llegue aquí")
  of "view_once": t("Mensagem de visualização única. Só abre no celular", "View once message. It opens only on the phone",
                    "Mensaje de visualización única. Solo se abre en el teléfono")
  of "unsupported": t("Mensagem que o LiteZapp ainda não mostra. Abra no celular", "Message that LiteZapp can't show yet. Open it on the phone",
                      "Mensaje que LiteZapp aún no muestra. Ábrelo en el teléfono")
  else: ""

proc kindFromLabel*(text: string, exactOnly = false): string =
  ## Kind read from the stored label, "" when the text has none. The label must stand alone or be followed by
  ## ": " (caption) or, for documents, by the file name: "Imagem bonita" is something a person typed.
  for (kind, label) in STORED_LABELS:
    if not text.startsWith(label): continue
    let rest = text[label.len .. ^1]
    if rest.len == 0: return kind
    if exactOnly: continue
    if rest.startsWith(": ") or (kind == "document" and rest.startsWith(" ")): return kind
  if exactOnly: return
  for (kind, label) in OTHER_LABELS:
    if text == label or text.startsWith(label & ": "): return kind

proc messageKind*(kind, text: string): string =
  ## The protocol kind when the message has one. Messages stored by old versions have an empty kind, or "chat"
  ## even for media, so their label decides.
  let k = kind.strip().toLowerAscii()
  case k
  of "": result = kindFromLabel(text)
  of "chat": result = kindFromLabel(text, exactOnly = true)
  of "ptv": result = "video"
  else: result = k
  if result.len == 0: result = "chat"

proc isVisualKind*(kind: string): bool = kind in VISUAL_KINDS
proc isFileKind*(kind: string): bool = kind in FILE_KINDS
proc isPlainText*(kind: string): bool =
  ## Typed text (it can be copied and edited), not media, location, contact, poll or call.
  storedLabel(kind).len == 0

proc carriesText*(kind: string): bool =
  ## A label followed by something worth copying, such as an address or the data of an event.
  kind in ["location", "live_location", "event", "invite", "product", "order"]

proc canForwardAsText*(kind, text: string): bool =
  ## Without the original data, only what is worth reading can go as text. The label of a file ("Mensagem de voz")
  ## must never be sent in place of the file.
  let k = messageKind(kind, text)
  text.len > 0 and not isDeletedText(text) and (isPlainText(k) or carriesText(k) or k == "poll")

proc editedText*(kind, before, after: string): string =
  ## The stored text of an edited message. In media only the caption changes: the label and the file name stay.
  let k = messageKind(kind, before)
  if not isFileKind(k): return after
  var base = storedLabel(k)
  if k == "document":
    let size = before.find("): ")
    base = if size >= 0: before[0 .. size] else: before
  base & (if after.len > 0: ": " & after else: "")

proc translateLabel(kind, text: string): string =
  let label = storedLabel(kind)
  if label.len == 0 or not text.startsWith(label): return text
  result = translatedLabel(kind) & text[label.len .. ^1]
  if kind == "poll": result = result.replace(STORED_OPTIONS, t(STORED_OPTIONS, ". Options: ", ". Opciones: "))

proc deletedLabel*(): string = t(DELETED_TEXT, "Deleted message", "Mensaje eliminado")

proc displayText*(kind, text: string): string =
  ## Message text in the interface language. Only the stored label changes; what people wrote stays as it is.
  if isDeletedText(text): return deletedLabel()
  let k = messageKind(kind, text)
  if k == "image" and text == "Foto": return t("Foto", "Photo", "Foto")                    # quoted photo
  if k != "chat" and text == "Mensagem":   # i18n-ok: stored text of a quote of any other kind
    return t("Mensagem", "Message", "Mensaje")
  translateLabel(k, text)

proc displayPreview*(text: string): string =
  ## Same, for previews that carry only the text (chat list, pinned messages, notifications).
  displayText("", text)
