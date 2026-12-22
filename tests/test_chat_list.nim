## Chat list rules that need no window: reading the list, the text of a row, what each tab shows, the selection
## and the count.
import std/[strutils, unittest]
import chat_list, config, contact_rules, message_status, separators

proc record(fields: varargs[string]): string = fields.join($SEP_CAMPO)

proc chat(id, name: string, unread = 0, archived = false, locked = false, kind = ""): Chat =
  result = parseChats(record(id, name, $unread, (if archived: "1" else: "0")))[0]
  result.locked = locked
  result.communityKind = kind
  result.row = name

let chats = @[
  chat("ana@c.us", "Ana", unread = 2),
  chat("g1@g.us", "Grupo da família"),
  chat("old@c.us", "Antiga", archived = true),
  chat("sec@c.us", "Segredo", unread = 1, locked = true),
  chat("com@g.us", "Bairro", kind = COMMUNITY_ANNOUNCEMENTS)]
let saved = @[ItemContatoUi(jid: "bia@c.us", digitos: "5511900000001", nomeCompleto: "Bia Antunes"),
              ItemContatoUi(jid: "sec@c.us", digitos: "5511900000002", nomeCompleto: "Segredo")]

proc rowsOf(tab: int, filter = FILTER_ALL, query = "", locked = false, hits: seq[string] = @[]): VisibleRows =
  visibleRows(chats, saved, ChatListView(tab: tab, filter: filter, query: query, lockedMode: locked, contentHits: hits))

suite "Reading the list":
  test "all fields, and records with few fields from older versions":
    let full = record("a@g.us", "Grupo", "3", "0", "-1", "1", "1", "S", "c1@g.us", "Bairro", "1", "", "Oi", "1", "3",
                      "Ana", "", "", "1700000000", "65", "1")
    let list = parseChats(full & SEP_REG & record("b@c.us", "Bia", "x") & SEP_REG & "broken")
    check list.len == 2
    check list[0].unread == 3 and list[0].mutedUntil == -1 and list[0].pinned and list[0].locked
    check list[0].adminsOnly and list[0].communityName == "Bairro" and list[0].isGroup
    check list[0].lastFromMe and list[0].lastAck == ACK_LIDA and list[0].lastTime == 1700000000
    check list[0].lastDuration == 65
    check list[1].unread == 0 and list[1].lastAck == ACK_DESCONHECIDO and not list[1].locked
    check parseChats("").len == 0

  test "someone shown by the profile name is found by number":
    var fields = newSeq[string](17)
    fields[0] = "1@lid"; fields[1] = "~Ana"; fields[2] = "0"; fields[16] = "5511900000001"
    check "90000" in parseChats(fields.join($SEP_CAMPO))[0].searchName

suite "Unread messages outside the list":
  test "adds the chats that notify, without archived, locked or muted ones":
    let list = [Chat(unread: 2), Chat(unread: 1), Chat(), Chat(unread: 5, archived: true),
                Chat(unread: 5, locked: true), Chat(unread: 5, mutedUntil: -1), Chat(unread: 5, mutedUntil: 200),
                Chat(unread: 4, mutedUntil: 50)]
    check unreadTotal(list, 100) == 7
    check unreadTotal(newSeq[Chat](), 100) == 0
    check unreadChats(list, 100) == 3          # the same chats, each one once
    check unreadChats(newSeq[Chat](), 100) == 0

suite "Row text":
  setup: idiomaUi = idPt.ord

  test "pinned, unread, preview, state and muted":
    let c = Chat(name: "Ana", pinned: true, unread: 1, lastFromMe: true, lastAck: ACK_ENTREGUE, lastDuration: 4,
                 mutedUntil: -1)
    check chatRowText(c, "Áudio", "16:21", 100) ==
      "Ana — fixada — 1 mensagem não lida: Você: Áudio — 0:04 16:21 Entregue — silenciada"

  test "group author, and a mute that already ended":
    var c = Chat(id: "g@g.us", name: "Grupo", lastAuthor: "Bia", mutedUntil: 50)
    check chatRowText(c, "Oi", "", 100) == "Grupo: Bia: Oi"
    c.communityKind = COMMUNITY_GROUP
    c.communityName = "Bairro"
    check chatRowText(c, "Oi", "", 100) == "Grupo — grupo da comunidade Bairro: Bia: Oi"
    check chatRowText(c, "Oi", "", 100, withCommunity = false) == "Grupo: Bia: Oi"

  test "a preview that says You does not get a second You":
    let c = Chat(name: "Ana", lastFromMe: true, lastAck: ACK_DESCONHECIDO)
    check chatRowText(c, "Você reagiu 👍", "", 0).startsWith("Ana: Você reagiu")

suite "What each tab shows":
  test "Chats: the locked row first, no archived nor locked chats":
    check rowsOf(TAB_CHATS).rows == @[ROW_LOCKED_ENTRY, 0, 1, 4]

  test "the locked row can be hidden, and inside them nothing changes":
    check visibleRows(chats, saved, ChatListView(tab: TAB_CHATS, hideLockedRow: true)).rows == @[0, 1, 4]
    check visibleRows(chats, saved, ChatListView(tab: TAB_CHATS, hideLockedRow: true, lockedMode: true)).rows ==
      @[ROW_LOCKED_EXIT, 3]

  test "filters, archived and communities":
    check rowsOf(TAB_CHATS, FILTER_UNREAD).rows == @[0]
    check rowsOf(TAB_CHATS, FILTER_GROUPS).rows == @[1, 4]
    check rowsOf(TAB_ARCHIVED).rows == @[2]
    check rowsOf(TAB_CHATS, FILTER_COMMUNITIES).rows == @[4]

  test "search: archived chats and contacts show, locked ones never do":
    let found = rowsOf(TAB_CHATS, query = "ant")
    check found.rows == @[2, chats.len]
    check found.contacts[0].jid == "bia@c.us"
    let secret = rowsOf(TAB_CHATS, query = "segredo", hits = @["sec@c.us"])
    check secret.rows.len == 0 and secret.contacts.len == 0

  test "search by number and by message content":
    check rowsOf(TAB_CHATS, query = "90000000").contacts.len == 1
    check rowsOf(TAB_CHATS, query = "zzz", hits = @["g1@g.us"]).rows == @[1]

  test "a locked chat is known by its number, with or without the ninth digit":
    let list = [Chat(id: "551188887777@c.us", locked: true), Chat(id: "9@lid", phone: "5521977776666", locked: true),
                Chat(id: "5531955554444@c.us")]
    for number in ["5511988887777", "551188887777", "552177776666", "5521977776666"]: check list.hasLockedNumber(number)
    for number in ["", "5531955554444", "5511988887778"]: check not list.hasLockedNumber(number)

  test "inside the locked chats":
    check rowsOf(TAB_CHATS, locked = true).rows == @[ROW_LOCKED_EXIT, 3]
    check rowsOf(TAB_CHATS, query = "ana", locked = true).rows == @[ROW_LOCKED_EXIT]

  test "rows know their id and text":
    idiomaUi = idEn.ord
    check rowEntry(ROW_LOCKED_ENTRY, chats, []) == (ID_LOCKED_ENTRY, "Locked chats, 1")
    check rowEntry(0, chats, []) == ("ana@c.us", "Ana")
    check rowEntry(chats.len, chats, saved) == ("bia@c.us", "Bia Antunes — contact, no chat")

suite "Selection":
  test "starts on the first chat, not on the locked row":
    check rowToSelect([ID_LOCKED_ENTRY, "a"], "", 0) == 1
    check rowToSelect([ID_LOCKED_ENTRY], "", 0) == 0
    check rowToSelect(["a", "b"], "", 1) == 0

  test "follows its item, or stays in the same place when the item leaves":
    check rowToSelect(["b", "a", "c"], "a", 0) == 1
    check rowToSelect(["b", "c"], "a", 1) == 1
    check rowToSelect(["b"], "a", 5) == 0
    check rowToSelect([], "a", 3) == 0

suite "Count":
  setup: idiomaUi = idPt.ord

  test "the rows of the locked chats are not chats":
    check countText(TAB_CHATS, FILTER_ALL, [ROW_LOCKED_ENTRY, 0, 1], 0, false) == "2 conversas."
    check countText(TAB_CHATS, FILTER_ALL, [ROW_LOCKED_EXIT, 3], 0, false) == "1 conversa."

  test "each filter says what is missing":
    check countText(TAB_CHATS, FILTER_COMMUNITIES, [4, 7], 0, false) == "2 comunidades."
    check emptyListText(TAB_CHATS, FILTER_COMMUNITIES, hasChats = true, searching = false) == "Nenhuma comunidade."
    check emptyListText(TAB_CHATS, FILTER_COMMUNITIES, hasChats = true, searching = true) == "Nenhuma comunidade encontrada."
    check emptyListText(TAB_CHATS, FILTER_UNREAD, hasChats = true, searching = false) == "Nenhuma conversa não lida."
    check emptyListText(TAB_CHATS, FILTER_GROUPS, hasChats = true, searching = false) == "Nenhum grupo."
    check emptyListText(TAB_CHATS, FILTER_UNREAD, hasChats = true, searching = true) == "Nenhuma conversa encontrada."

  test "contacts apart, calls and empty tabs":
    check countText(TAB_CHATS, FILTER_ALL, [0, 5, 6], 2, true) == "1 conversa e 2 contatos sem conversa."
    check countText(TAB_CALLS, FILTER_ALL, [ROW_NO_CHAT], 0, false) == "1 ligação."
    check countText(TAB_ARCHIVED, FILTER_ALL, [], 0, false) == "Nenhuma conversa arquivada."
    check emptyListText(TAB_CHATS, FILTER_ALL, hasChats = false, searching = false) == "Carregando..."
    check emptyListText(TAB_CALLS, FILTER_ALL, hasChats = false, searching = true) == "Nenhuma ligação encontrada."
