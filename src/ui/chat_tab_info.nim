## Which tab and which filter are selected, and their names.

import winim/lean
import chat_list, i18n
import chat_windows

proc tabNames*(): array[TAB_TOTAL, string] =
  [t("Conversas", "Chats", "Chats"),
   t("Arquivadas", "Archived", "Archivadas"),
   t("Status", "Status", "Estados"),
   t("Ligações", "Calls", "Llamadas"),
   t("Canais", "Channels", "Canales")]

proc filterNames*(): array[FILTER_TOTAL, string] =
  [t("Todas", "All", "Todas"),
   t("Não lidas", "Unread", "No leídas"),
   t("Grupos", "Groups", "Grupos"),
   t("Comunidades", "Communities", "Comunidades")]

proc channelsTabActive*(): bool =
  hwndTabs != 0 and SendMessageW(hwndTabs, TABM_GET_SEL, 0, 0).int == TAB_CHANNELS

proc tabIndex*(): int =
  if hwndTabs == 0: return TAB_CHATS
  let i = SendMessageW(hwndTabs, TABM_GET_SEL, 0, 0).int
  if i >= 0 and i < TAB_TOTAL: i else: TAB_CHATS

proc filterIndex*(): int =
  if hwndRadUnread != 0 and SendMessageW(hwndRadUnread, BM_GETCHECK, 0, 0).int == BST_CHECKED.int:
    FILTER_UNREAD
  elif hwndRadGroups != 0 and SendMessageW(hwndRadGroups, BM_GETCHECK, 0, 0).int == BST_CHECKED.int:
    FILTER_GROUPS
  elif hwndRadCommunities != 0 and SendMessageW(hwndRadCommunities, BM_GETCHECK, 0, 0).int == BST_CHECKED.int:
    FILTER_COMMUNITIES
  else:
    FILTER_ALL

proc onChatsTab*(): bool =
  tabIndex() == TAB_CHATS

proc statusTabActive*(): bool =
  tabIndex() == TAB_STATUS

proc callsTabActive*(): bool =
  tabIndex() == TAB_CALLS

proc currentSearchLabel*(): string =
  case tabIndex()
  of TAB_STATUS: t("Pesquisar nos status", "Search status", "Buscar en estados")
  of TAB_CALLS: t("Pesquisar ligações", "Search calls", "Buscar llamadas")
  of TAB_ARCHIVED: t("Pesquisar conversas arquivadas", "Search archived chats", "Buscar chats archivados")
  of TAB_CHANNELS: t("Pesquisar canais", "Search channels", "Buscar canales")
  else: t("Pesquisar conversas", "Search chats", "Buscar chats")

proc currentTabName*(): string =
  let i = tabIndex()
  if i >= 0 and i < TAB_TOTAL: tabNames()[i] else: tabNames()[0]

proc currentFilterName*(): string =
  let i = filterIndex()
  if i >= 0 and i < FILTER_TOTAL: filterNames()[i] else: filterNames()[0]
