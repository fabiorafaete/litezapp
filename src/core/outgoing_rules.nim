## Which of the messages waiting to be sent goes next. Files and voice messages are uploaded outside the WhatsApp
## thread, so the ones behind them do not need to wait.

type
  OutgoingKind* = enum okText, okFile, okVoice
  OutgoingItem* = object
    chat*: string
    kind*: OutgoingKind
    uploading*: bool

proc nextToSend*(items: openArray[OutgoingItem]): int =
  ## Position of the next one, or -1.
  ## Files go one at a time, in order, and voice messages too. In the same chat, what comes after a voice message
  ## waits for it, so a conversation keeps its order; a file, which may take minutes, is passed by the messages.
  for i, item in items:
    if item.uploading: continue
    var free = true
    for j, other in items:
      if item.kind != okText and other.kind == item.kind and (other.uploading or j < i): free = false
      if j < i and other.kind == okVoice and other.chat == item.chat: free = false
      if not free: break
    if free: return i
  -1
