## One action on several chats: which ones it changes, the limits of WhatsApp, how it is sent and what is said at the end.

import std/strutils
import chat_list, i18n
from mute_rules import isMuted

const
  PATCH_CHATS* = 50         ## chats in each change sent to WhatsApp
  MAX_PINNED_CHATS* = 3     ## as in WhatsApp
  MAX_REFUSALS* = 3         ## in a row, one by one: the problem is not the chat, so the rest is not tried

type
  ChatsAction* = enum       ## in the order of the menu
    caNone, caArchive, caUnarchive, caPin, caUnpin, caMute, caUnmute, caRead, caUnread, caLock, caUnlock, caClear, caDelete

proc chatIdsOf*(field: string): seq[string] =
  ## The chats of a command: one id, or several separated by commas.
  for id in field.split(','):
    if id.len > 0 and id notin result: result.add id

# ------------------------------------------------------------------ what changes

proc stillInGroup*(c: Chat): bool = c.isGroup and c.groupFlags != "0"

proc changes(a: ChatsAction, c: Chat, now: int64): bool =
  let muted = isMuted(c.mutedUntil, now)
  case a
  of caNone: false
  of caArchive: not c.archived
  of caUnarchive: c.archived
  of caPin: not c.pinned and not c.archived     # WhatsApp pins no archived chat
  of caUnpin: c.pinned
  of caMute: not muted
  of caUnmute: muted
  of caRead: c.unread > 0
  of caUnread: c.unread == 0
  of caLock: not c.locked
  of caUnlock: c.locked
  of caClear: true
  of caDelete: not c.stillInGroup               # WhatsApp deletes a group only after the person leaves it

proc targetsOf*(a: ChatsAction, chats: openArray[Chat], now: int64): seq[string] =
  ## Ids of the chats that the action changes. `now` = Unix seconds.
  for c in chats:
    if a.changes(c, now): result.add c.id

proc actionsFor*(chats: openArray[Chat], now: int64): seq[ChatsAction] =
  ## Deleting is always offered: when it can change nothing, the person hears why.
  if chats.len == 0: return
  for a in caArchive .. caDelete:
    if a == caDelete or targetsOf(a, chats, now).len > 0: result.add a

proc pinProblem*(pinned, toPin: int): string =
  ## Why these chats cannot be pinned; empty when they can.
  if pinned + toPin <= MAX_PINNED_CHATS: return ""
  if toPin <= 1:
    return t("Você só pode fixar até 3 conversas. Desafixe uma antes.",
             "You can pin up to 3 chats. Unpin one first.",
             "Solo puedes fijar hasta 3 chats. Quita uno antes.")
  t("Você só pode fixar até 3 conversas. Já fixadas: ", "You can pin up to 3 chats. Already pinned: ",
    "Solo puedes fijar hasta 3 chats. Ya fijados: ") & $pinned &
    t(". Selecionadas para fixar: ", ". Selected to pin: ", ". Seleccionados para fijar: ") & $toPin & "."

# ------------------------------------------------------------------ sending

proc sendInParts*[T](items: seq[T], send: proc (part: seq[T]): string {.gcsafe.}): seq[bool] =
  ## Sends the items in parts; `send` returns the error. Says which ones were accepted. A refused part goes again one
  ## by one, so that one chat with a problem does not hold the others. Without an answer, each one may take long and no
  ## message arrives meanwhile: it stops after some refusals in a row.
  result = newSeq[bool](items.len)
  var refusals = 0
  for start in countup(0, items.high, PATCH_CHATS):
    let last = min(start + PATCH_CHATS, items.len) - 1
    if send(items[start .. last]).len == 0:
      for i in start .. last: result[i] = true
    elif last > start:
      for i in start .. last:
        result[i] = send(@[items[i]]).len == 0
        refusals = if result[i]: 0 else: refusals + 1
        if refusals == MAX_REFUSALS: return

# ------------------------------------------------------------------ what is said

proc chatsText*(n: int): string =
  if n == 1: t("1 conversa", "1 chat", "1 chat") else: $n & t(" conversas", " chats", " chats")

proc doneText*(a: ChatsAction, n: int): string =
  ## "Chat archived", "3 chats archived". Muting says for how long: that text is made where the time is known.
  if n == 1:
    case a
    of caArchive: t("Conversa arquivada", "Chat archived", "Chat archivado")
    of caUnarchive: t("Conversa desarquivada", "Chat unarchived", "Chat desarchivado")
    of caPin: t("Conversa fixada", "Chat pinned", "Chat fijado")
    of caUnpin: t("Conversa desafixada", "Chat unpinned", "Chat desfijado")
    of caRead: t("Conversa marcada como lida", "Chat marked as read", "Chat marcado como leído")
    of caUnread: t("Conversa marcada como não lida", "Chat marked as unread", "Chat marcado como no leído")
    of caLock: t("Conversa trancada", "Chat locked", "Chat bloqueado")
    of caUnlock: t("Conversa destrancada", "Chat unlocked", "Chat desbloqueado")
    of caClear: t("Conversa limpa", "Chat cleared", "Chat vaciado")
    of caDelete: t("Conversa apagada", "Chat deleted", "Chat eliminado")
    of caNone, caMute, caUnmute: ""
  else:
    let chats = chatsText(n)
    case a
    of caArchive: chats & t(" arquivadas", " archived", " archivados")
    of caUnarchive: chats & t(" desarquivadas", " unarchived", " desarchivados")
    of caPin: chats & t(" fixadas", " pinned", " fijados")
    of caUnpin: chats & t(" desafixadas", " unpinned", " desfijados")
    of caRead: chats & t(" marcadas como lidas", " marked as read", " marcados como leídos")
    of caUnread: chats & t(" marcadas como não lidas", " marked as unread", " marcados como no leídos")
    of caLock: chats & t(" trancadas", " locked", " bloqueados")
    of caUnlock: chats & t(" destrancadas", " unlocked", " desbloqueados")
    of caClear: chats & t(" limpas", " cleared", " vaciados")
    of caDelete: chats & t(" apagadas", " deleted", " eliminados")
    of caNone, caMute, caUnmute: ""

proc whereText*(accepted: openArray[bool]): string =
  ## End of the sentence: nothing more when WhatsApp accepted everything, or what stayed only on this computer.
  var here = 0
  for ok in accepted:
    if not ok: inc here
  if here == 0: "."
  elif here == accepted.len: t(" neste computador.", " on this computer.", " en este equipo.")
  else: "; " & $here & t(" só neste computador.", " only on this computer.", " solo en este equipo.")

proc refusedText*(refused, total: int): string =
  ## Clearing and deleting only happen here when WhatsApp accepts them.
  t("O WhatsApp não aceitou ", "WhatsApp didn't accept ", "WhatsApp no aceptó ") & $refused &
    t(" de ", " of ", " de ") & $total &
    t(" conversas; elas continuam como estavam. As outras foram feitas.",
      " chats; they stay as they were. The others were done.",
      " chats; siguen como estaban. Los demás se hicieron.")
