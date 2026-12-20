## Preview of the link in the message field: asked when the person stops typing, spoken when it is ready and removed with
## a button. It goes with the message only while its link is still the first one of the text.

import winim/lean
import accessibility, attachments, i18n, link_preview_fetcher, link_previews, message_tools, winutil
import chat_windows, open_chat_state
from config import nil

const TYPING_PAUSE_MS = 600

var
  askedUrl, dismissedUrl: string
  ready: LinkPreview
  previewChanged*: proc () {.nimcall.} = nil   ## shows or hides the button; filled by chat_layout, which is above

proc hasPreview*(): bool = ready.title.len > 0

proc forget() =
  if askedUrl.len > 0: cancelLinkPreview()
  askedUrl = ""
  let had = hasPreview()
  ready = LinkPreview()
  if had and previewChanged != nil: previewChanged()

proc scheduleLinkPreview*() =
  ## At each change of the field.
  if hwndChatParent != 0: discard SetTimer(hwndChatParent, TIMER_LINK_PREVIEW_ID, TYPING_PAUSE_MS, nil)

proc checkLinkPreview*() =
  ## The person stopped typing.
  discard KillTimer(hwndChatParent, TIMER_LINK_PREVIEW_ID)
  let usable = openChatId.len > 0 and modoEnvio != meEditar and fila.len == 0 and config.linkPreviews()
  let link = if usable: linkToPreview(getWinText(hwndEditMessage)) else: ("", "")
  if link[0].len == 0: dismissedUrl = ""
  if link[0] == askedUrl: return           # the same one: ready, on its way or without a preview
  forget()
  if link[0].len == 0 or link[0] == dismissedUrl: return
  askedUrl = link[0]
  askLinkPreview(link[0], link[1], hwndChatParent)

proc onLinkPreview*() =
  ## WM_LINK_PREVIEW.
  var f: FoundPreview
  if not takeFoundPreview(f) or f.url != askedUrl: return
  if openChatId.len == 0 or linkToPreview(getWinText(hwndEditMessage)).url != askedUrl:
    forget()                               # the chat was closed or the text changed: asked again when it is needed
    return
  ready = f.preview
  if not hasPreview():
    falar(t("Este link não tem prévia.", "This link has no preview.", "Este enlace no tiene vista previa."), false)
    return
  if previewChanged != nil: previewChanged()
  falar(t("Prévia do link adicionada: ", "Link preview added: ", "Vista previa del enlace añadida: ") & ready.title & ".", false)

proc removeLinkPreview*() =
  ## It does not come back while the link is the same.
  let removed = askedUrl
  discard SetFocus(hwndEditMessage)        # before the button disappears
  forget()
  dismissedUrl = removed
  falar(t("Prévia removida. O link vai sem ela.", "Preview removed. The link goes without it.",
          "Vista previa quitada. El enlace va sin ella."))

proc takeLinkPreview*(text: string): string =
  ## What the command to send needs, "" without a preview. The message is leaving: the next one starts again.
  let link = linkToPreview(text)
  if hasPreview() and link.url == askedUrl:
    ready.matched = link.matched
    result = packPreview(ready)
  dismissedUrl = ""
  forget()
