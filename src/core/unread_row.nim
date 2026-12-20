## The "3 unread messages" row inside an open chat: above which message it goes and how many messages it counts.
import chat_message, i18n

type UnreadMarker* = object
  firstId*: string     ## the row goes right above this message ("" = no row)
  count*: int

proc unreadText*(n: int): string =
  if n == 1: t("1 mensagem não lida", "1 unread message", "1 mensaje no leído")
  else: $n & t(" mensagens não lidas", " unread messages", " mensajes no leídos")

proc isIncoming(m: MsgUi): bool = not m.euMesmo and m.chave.len == 0 and m.id.len > 0

proc markerOnOpen*(messages: openArray[MsgUi], unread: int): tuple[marker: UnreadMarker, complete: bool] =
  ## Counts `unread` received messages from the newest one. Not `complete` when fewer are loaded: the row goes above
  ## the oldest of them until the others arrive.
  if unread <= 0: return (UnreadMarker(), true)
  var found = 0
  for i in countdown(messages.high, 0):
    if not isIncoming(messages[i]): continue
    inc found
    result.marker = UnreadMarker(firstId: messages[i].id, count: unread)
    if found == unread: return (result.marker, true)

proc markerOnArrival*(old: UnreadMarker, arrived: openArray[MsgUi], passed, away: bool): UnreadMarker =
  ## Messages arrived at the end of the open chat. `passed` = the person already went below the row; `away` = the
  ## window is not in use. An unseen row adds them up; otherwise a new row starts, only if the person is away.
  ## A message of the person, sent from here or from the phone, means that everything above it was seen.
  result = old
  var seen = passed
  for m in arrived:
    if m.euMesmo:
      result = UnreadMarker()
      seen = false
    elif isIncoming(m):
      if result.firstId.len > 0 and not seen: inc result.count
      elif away:
        result = UnreadMarker(firstId: m.id, count: 1)
        seen = false
