## The chat list without any window: the chats, the text of each row, which rows a tab shows and which one stays
## selected. The screen (src/ui) only draws what comes from here.

import std/[strutils, sets]
import contact_rules, i18n, mentions, message_status, contact_display, separators, phone_numbers
from mute_rules import isMuted

const
  TAB_CHATS* = 0
  TAB_ARCHIVED* = 1
  TAB_STATUS* = 2
  TAB_CALLS* = 3
  TAB_CHANNELS* = 4
  TAB_TOTAL* = 5

  FILTER_ALL* = 0
  FILTER_UNREAD* = 1
  FILTER_GROUPS* = 2
  FILTER_COMMUNITIES* = 3
  FILTER_TOTAL* = 4

  # Rows that are not a position in the chat list.
  ROW_NO_CHAT* = -1        ## Calls tab: the row is a call (its id says which one)
  ROW_LOCKED_ENTRY* = -2   ## "Locked chats, N": Enter opens them
  ROW_LOCKED_EXIT* = -3    ## "Back to chats", inside the locked chats
  ID_LOCKED_ENTRY* = "__trancadas__"
  ID_LOCKED_EXIT* = "__sair_trancadas__"
  CALL_ROW_PREFIX* = "__ligacao__:"

  COMMUNITY_ANNOUNCEMENTS* = "C"   ## `communityKind` of the announcements chat, which stands for the community
  COMMUNITY_GROUP* = "S"           ## `communityKind` of a group that belongs to a community

type
  Chat* = object
    id*, name*: string
    searchName*: string         ## name without accents, in lower case, for the search
    phone*: string              ## digits with country code, 1:1 chats only (also resolved from @lid)
    row*: string                ## text of the row, as the screen reader speaks it
    unread*: int
    archived*, pinned*, locked*: bool
    own*: bool                  ## chat with yourself (no calls)
    mutedUntil*: int64          ## 0 = not muted, -1 = always, otherwise Unix seconds
    groupFlags*: string         ## groups: "0" not a member, "1" can add members, "2" member who cannot add
    communityKind*, communityId*, communityName*: string
    adminsOnly*: bool           ## only admins send messages here
    lastText*: string           ## preview of the last message (text, or a media label)
    lastAuthor*: string         ## groups: who sent the last message (empty if it was me)
    lastFromMe*: bool
    lastAck*: int               ## delivery state, when the last message is mine
    lastTime*: int64            ## Unix seconds
    lastDuration*: int          ## seconds, for audio and video

  ChatListView* = object        ## what the list is showing
    tab*, filter*: int
    query*: string              ## already normalized; empty = no search
    lockedMode*: bool           ## only the locked chats
    hideLockedRow*: bool        ## the way into the locked chats is a secret code, not a row
    contentHits*: seq[string]   ## chats found by the content of their messages

  VisibleRows* = object
    rows*: seq[int]             ## position in the chats; from chats.len on, a contact; negative, a ROW_* value
    contacts*: seq[ItemContatoUi]   ## contacts without a chat that match the search

proc isGroup*(c: Chat): bool = c.id.endsWith("@g.us")

proc find*(chats: openArray[Chat], id: string): int =
  ## Position of the chat, -1 if it is not in the list.
  for i, c in chats:
    if c.id == id: return i
  -1

proc lockedCount*(chats: openArray[Chat]): int =
  for c in chats:
    if c.locked: inc result

# ------------------------------------------------------------------ reading the list

proc toInt(s: string, fallback: int64): int64 =
  try: parseBiggestInt(s)
  except ValueError: fallback

proc parseChats*(payload: string): seq[Chat] =
  ## Reads the list made by montarPayloadChats. Lists saved by older versions have fewer fields.
  for record in payload.split(SEP_REG):
    let f = record.split(SEP_CAMPO)
    if f.len < 3: continue
    proc field(i: int): string =
      if i < f.len: f[i] else: ""
    proc flag(i: int): bool = field(i) == "1"
    var c = Chat(id: f[0], name: f[1], unread: int(toInt(f[2], 0)),
      archived: flag(3), mutedUntil: toInt(field(4), 0), pinned: flag(5), groupFlags: field(6),
      communityKind: field(7), communityId: field(8), communityName: field(9), adminsOnly: flag(10),
      own: flag(11), lastText: field(12), lastFromMe: flag(13),
      lastAck: int(toInt(field(14), ACK_DESCONHECIDO)), lastAuthor: field(15), phone: field(16),
      lastTime: toInt(field(18), 0), lastDuration: int(toInt(field(19), 0)), locked: flag(20))
    # Someone shown by their profile name ("~Ana") can still be found by number.
    c.searchName = normalizarTextoBusca(
      if c.name.startsWith("~") and c.phone.len >= 8: c.name & " " & formatarFoneLimpo(c.phone) else: c.name)
    result.add c

# ------------------------------------------------------------------ text of a row

proc communityText*(kind, name: string): string =
  ## " — community" and the like, placed after the name of the chat.
  if kind == COMMUNITY_ANNOUNCEMENTS: t(" — comunidade", " — community", " — comunidad")
  elif kind == COMMUNITY_GROUP and name.len > 0:
    t(" — grupo da comunidade ", " — community group ", " — grupo de la comunidad ") & name
  else: ""

proc lastMessageFooter(status, clock: string, duration: int): string =
  ## "0:04 16:21 Delivered": duration (if any), time and state.
  var parts: seq[string]
  let length = duracaoCurta(duration)
  if length.len > 0: parts.add length
  if clock.len > 0: parts.add clock
  if status.len > 0: parts.add capitalizeAscii(status)
  parts.join(" ")

proc startsWithYou(preview: string): bool =
  ## The preview already says who did it ("You reacted..."), so "You:" is not added.
  for start in [t("Você mencionou ", "You mentioned ", "Tú mencionaste "),
                t("Você respondeu ", "You replied ", "Tú respondiste "),
                t("Você reagiu ", "You reacted ", "Tú reaccionaste ")]:
    if preview.startsWith(start): return true

proc chatRowText*(c: Chat, preview, clock: string, now: int64, withCommunity = true): string =
  ## The whole row. `withCommunity` = false leaves out the community, for a list that is already about it. `preview` = last message ready to show; `clock` = its time ("16:21"); `now` = Unix seconds.
  result = c.name
  if c.pinned: result &= t(" — fixada", " — pinned", " — fijada")
  if c.unread == 1: result &= t(" — 1 mensagem não lida", " — 1 unread message", " — 1 mensaje no leído")
  elif c.unread > 1: result &= " — " & $c.unread & t(" mensagens não lidas", " unread messages", " mensajes no leídos")
  if withCommunity: result &= communityText(c.communityKind, c.communityName)
  if preview.len > 0:
    var status = ""
    if c.lastFromMe:
      status = textoStatus(false, c.lastAck, "", c.isGroup)
      result &= (if startsWithYou(preview): ": " else: t(": Você: ", ": You: ", ": Tú: "))
    elif c.lastAuthor.len > 0: result &= ": " & nomeParaMostrar(c.lastAuthor) & ": "
    else: result &= ": "
    result &= preview
    let footer = lastMessageFooter(status, clock, c.lastDuration)
    if footer.len > 0: result &= " — " & footer
  if isMuted(c.mutedUntil, now): result &= t(" — silenciada", " — muted", " — silenciada")
  result = semNumeroOculto(result)   # a masked number ("+55∙∙∙92") becomes readable text

proc contactName*(c: ItemContatoUi): string =
  if c.nomeCompleto.len > 0: c.nomeCompleto else: c.digitos

# ------------------------------------------------------------------ which rows show

proc matchesSearch(c: Chat, view: ChatListView): bool =
  view.query.len == 0 or view.query in c.searchName or c.id in view.contentHits

proc belongsToView(c: Chat, view: ChatListView): bool =
  if view.lockedMode: return c.locked     # archived or not; the search filters among them
  if c.locked: return false               # a locked chat shows in no tab, filter or search
  if view.tab == TAB_ARCHIVED: return c.archived
  if c.archived and view.query.len == 0: return false   # archived ones: own tab, or the search
  case view.tab
  of TAB_CHATS:
    case view.filter
    of FILTER_UNREAD: c.unread != 0
    of FILTER_GROUPS: c.isGroup
    of FILTER_COMMUNITIES: c.communityKind == COMMUNITY_ANNOUNCEMENTS   # one row per community
    else: true
  else: true

proc contactsWithoutChat(chats: openArray[Chat], saved: openArray[ItemContatoUi], query: string): seq[ItemContatoUi] =
  var withChat = initHashSet[string]()
  for c in chats: withChat.incl c.id.split('@')[0]
  var digits = ""
  for ch in query:
    if ch in Digits: digits.add ch
  for c in saved:
    if c.jid.len == 0 or c.jid.split('@')[0] in withChat: continue
    if query in normalizarTextoBusca(c.nomeCompleto) or (digits.len >= 3 and digits in c.digitos): result.add c

proc hasLockedNumber*(chats: openArray[Chat], number: string): bool =
  ## Whether a locked chat is of this number, with or without the ninth digit of Brazil.
  if number.len < 8: return false
  let key = chaveCanonicaContato(number & "@c.us")
  for c in chats:
    if c.locked and not c.isGroup and
       (chaveCanonicaContato(c.id) == key or (c.phone.len >= 8 and chaveCanonicaContato(c.phone & "@c.us") == key)): return true

proc visibleRows*(chats: openArray[Chat], saved: openArray[ItemContatoUi], view: ChatListView): VisibleRows =
  ## Rows of the Chats and Archived tabs, in list order. The other tabs build their own rows.
  if view.tab notin [TAB_CHATS, TAB_ARCHIVED]: return
  let allChats = view.tab == TAB_CHATS and view.filter == FILTER_ALL
  # Way into (or out of) the locked chats, always first, as in WhatsApp.
  if view.lockedMode: result.rows.add ROW_LOCKED_EXIT
  elif allChats and view.query.len == 0 and not view.hideLockedRow and lockedCount(chats) > 0: result.rows.add ROW_LOCKED_ENTRY
  for i, c in chats:
    if belongsToView(c, view) and matchesSearch(c, view): result.rows.add i
  if allChats and view.query.len > 0 and not view.lockedMode:
    # Contacts without a chat show only here, in the search.
    result.contacts = contactsWithoutChat(chats, saved, view.query)
    for k in 0 ..< result.contacts.len: result.rows.add chats.len + k

proc rowEntry*(row: int, chats: openArray[Chat], contacts: openArray[ItemContatoUi]): tuple[id, text: string] =
  ## Id and text of one row of `visibleRows`.
  if row == ROW_LOCKED_ENTRY:
    (ID_LOCKED_ENTRY, t("Conversas trancadas, ", "Locked chats, ", "Chats bloqueados, ") & $lockedCount(chats))
  elif row == ROW_LOCKED_EXIT:
    (ID_LOCKED_EXIT, t("Voltar para as conversas", "Back to chats", "Volver a los chats"))
  elif row < chats.len: (chats[row].id, chats[row].row)
  else:
    let c = contacts[row - chats.len]
    (c.jid, contactName(c) & t(" — contato, sem conversa", " — contact, no chat", " — contacto, sin chat"))

proc firstRow*(ids: openArray[string]): int =
  ## Where the selection starts: the first chat, not the row of the locked chats.
  if ids.len > 1 and ids[0] in [ID_LOCKED_ENTRY, ID_LOCKED_EXIT]: 1 else: 0

proc rowToSelect*(ids: openArray[string], selectedId: string, previousRow: int): int =
  ## The selection follows its item. If the item left the list, it stays on the row that took its place.
  if selectedId.len == 0: return firstRow(ids)
  result = ids.find(selectedId)
  if result < 0: result = max(0, min(previousRow, ids.high))

# ------------------------------------------------------------------ counting

proc countsOutside(c: Chat, now: int64): bool =
  not (c.archived or c.locked or isMuted(c.mutedUntil, now))

proc unreadTotal*(chats: openArray[Chat], now: int64): int =
  ## Unread messages shown outside the list (tray icon and window title). Archived, locked and muted chats do not
  ## count: they do not notify either. `now` = Unix seconds.
  for c in chats:
    if countsOutside(c, now): result += max(0, c.unread)

proc unreadChats*(chats: openArray[Chat], now: int64): int =
  ## Same, but each chat counts once, no matter how many messages it has.
  for c in chats:
    if countsOutside(c, now) and c.unread > 0: inc result

proc unreadChatsText*(n: int): string =
  if n == 0: t("Nenhuma conversa não lida", "No unread chats", "Ningún chat sin leer")
  elif n == 1: t("1 conversa não lida", "1 unread chat", "1 chat no leído")
  else: $n & t(" conversas não lidas", " unread chats", " chats no leídos")

proc countText*(tab, filter: int, rows: openArray[int], contactCount: int, searching: bool): string =
  ## "120 chats." The rows that lead to the locked chats are not chats.
  var n = -contactCount
  for r in rows:
    if r notin [ROW_LOCKED_ENTRY, ROW_LOCKED_EXIT]: inc n
  if contactCount > 0:
    let chatsText = if n == 1: t("1 conversa", "1 chat", "1 chat") else: $n & t(" conversas", " chats", " chats")
    let contactsText =
      if contactCount == 1: t("1 contato sem conversa", "1 contact with no chat", "1 contacto sin chat")
      else: $contactCount & t(" contatos sem conversa", " contacts with no chat", " contactos sin chat")
    return chatsText & t(" e ", " and ", " y ") & contactsText & "."
  if tab == TAB_CHATS and filter == FILTER_COMMUNITIES:
    return if n == 0 and searching: t("Nenhuma comunidade encontrada.", "No communities found.", "Ninguna comunidad encontrada.")
           elif n == 0: t("Nenhuma comunidade.", "No communities.", "Ninguna comunidad.")
           elif n == 1: t("1 comunidade.", "1 community.", "1 comunidad.")
           else: $n & t(" comunidades.", " communities.", " comunidades.")
  if tab == TAB_CHATS and n == 0 and not searching:
    if filter == FILTER_UNREAD: return t("Nenhuma conversa não lida.", "No unread chats.", "Ningún chat sin leer.")
    if filter == FILTER_GROUPS: return t("Nenhum grupo.", "No groups.", "Ningún grupo.")
  case tab
  of TAB_CALLS:
    if n == 0 and searching: t("Nenhuma ligação encontrada.", "No calls found.", "Ninguna llamada encontrada.")
    elif n == 0: t("Nenhuma ligação registrada.", "No calls recorded.", "Ninguna llamada registrada.")
    elif n == 1: t("1 ligação.", "1 call.", "1 llamada.")
    else: $n & t(" ligações.", " calls.", " llamadas.")
  else:
    if n == 0 and tab == TAB_ARCHIVED and not searching:
      t("Nenhuma conversa arquivada.", "No archived chats.", "Ningún chat archivado.")
    elif n == 0: t("Nenhuma conversa encontrada.", "No chats found.", "Ningún chat encontrado.")
    elif n == 1: t("1 conversa.", "1 chat.", "1 chat.")
    else: $n & t(" conversas.", " chats.", " chats.")

proc emptyListText*(tab, filter: int, hasChats, searching: bool): string =
  ## The only row of an empty list: a screen reader says "unknown" in a list without rows.
  if tab == TAB_CALLS: countText(tab, filter, [], 0, searching)
  elif not hasChats: t("Carregando...", "Loading...", "Cargando...")
  else: countText(tab, filter, [], 0, searching)
