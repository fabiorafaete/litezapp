## What was not sent yet in a locked chat that closed by itself: the voice message and the attachments wait in memory
## until the chat opens again.

import std/[os, tables]
import accessibility, attachments, audio, i18n
import chat_layout, chat_windows, message_typing, open_chat_state, voice_playback, voice_recording

type Unsent = object
  voice: string           ## file of the recording
  files: seq[Anexo]

var
  kept = initTable[string, Unsent]()
  restoredNotice = ""     ## said after the name of the chat, which would cut it

proc keepUnsent*(): bool =
  ## Before the open chat closes. true = something was kept.
  var unsent = Unsent(files: fila)
  if voiceState == 1: voiceFile = pararGravacao(true, somEnvio = false)    # "" = too short
  if voiceState != 0:
    if tocando and msgIdTocandoAtual == "previa": pararReproducao()
    unsent.voice = voiceFile
    voiceFile = ""                 # so that the file is not deleted with the rest
    discardVoice(false, false)
  result = unsent.voice.len > 0 or unsent.files.len > 0
  if result: kept[openChatId] = unsent

proc restoreUnsent*() =
  ## The chat is open again, with its controls on the screen.
  restoredNotice = ""
  var unsent: Unsent
  if not kept.pop(openChatId, unsent): return
  if unsent.voice.len > 0 and fileExists(unsent.voice):
    voiceFile = unsent.voice
    voiceState = 2
    refreshOwnPresence()
    refreshVoiceBar()
    refreshPlayButton()
    restoredNotice = t("Há uma gravação guardada, pronta para enviar.", "There is a kept recording, ready to send.",
                       "Hay una grabación guardada, lista para enviar.")
  if unsent.files.len > 0:
    for a in unsent.files: discard adicionarAnexo(a.caminho, a.categoria)
    reconstruirControles(hwndChatParent, hChatFont, messagePanelOpen)
    syncSendButton()
    if restoredNotice.len > 0: restoredNotice.add " "
    restoredNotice.add t("Anexos na fila: ", "Attachments in the queue: ", "Adjuntos en la cola: ") & $fila.len & "."

proc sayRestored*() =
  if restoredNotice.len > 0: falar(restoredNotice, false)
  restoredNotice = ""

proc forgetUnsent*() =
  ## The session ended: nothing of the account stays.
  for unsent in kept.values:
    if unsent.voice.len > 0: discard tryRemoveFile(unsent.voice)
  kept.clear()
  restoredNotice = ""
