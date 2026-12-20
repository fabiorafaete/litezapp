## Which tab and which filter are selected, and their names.

import winim/lean
import chat_list, i18n
import chat_windows

proc nomesGuias*(): array[TAB_TOTAL, string] =
  [t("Conversas", "Chats", "Chats"),
   t("Arquivadas", "Archived", "Archivadas"),
   t("Status", "Status", "Estados"),
   t("Comunidades", "Communities", "Comunidades"),
   t("Ligações", "Calls", "Llamadas"),
   t("Canais", "Channels", "Canales")]

proc nomesFiltros*(): array[FILTER_TOTAL, string] =
  [t("Todas", "All", "Todas"),
   t("Não lidas", "Unread", "No leídas"),
   t("Grupos", "Groups", "Grupos")]

proc abaCanaisAtiva*(): bool =
  hwndTabs != 0 and SendMessageW(hwndTabs, TABM_LER_SEL, 0, 0).int == TAB_CHANNELS

proc indiceGuia*(): int =
  if hwndTabs == 0: return TAB_CHATS
  let i = SendMessageW(hwndTabs, TABM_LER_SEL, 0, 0).int
  if i >= 0 and i < TAB_TOTAL: i else: TAB_CHATS

proc indiceFiltro*(): int =
  if hwndRadNaoLidas != 0 and SendMessageW(hwndRadNaoLidas, BM_GETCHECK, 0, 0).int == BST_CHECKED.int:
    FILTER_UNREAD
  elif hwndRadGrupos != 0 and SendMessageW(hwndRadGrupos, BM_GETCHECK, 0, 0).int == BST_CHECKED.int:
    FILTER_GROUPS
  else:
    FILTER_ALL

proc naGuiaConversas*(): bool =
  indiceGuia() == TAB_CHATS

proc abaStatusAtiva*(): bool =
  indiceGuia() == TAB_STATUS

proc abaLigacoesAtiva*(): bool =
  indiceGuia() == TAB_CALLS

proc rotuloBuscaAtual*(): string =
  case indiceGuia()
  of TAB_STATUS: t("Pesquisar nos status", "Search status", "Buscar en estados")
  of TAB_CALLS: t("Pesquisar ligações", "Search calls", "Buscar llamadas")
  of TAB_COMMUNITIES: t("Pesquisar comunidades", "Search communities", "Buscar comunidades")
  of TAB_ARCHIVED: t("Pesquisar conversas arquivadas", "Search archived chats", "Buscar chats archivados")
  of TAB_CHANNELS: t("Pesquisar canais", "Search channels", "Buscar canales")
  else: t("Pesquisar conversas", "Search chats", "Buscar chats")

proc nomeAbaAtual*(): string =
  let i = indiceGuia()
  if i >= 0 and i < TAB_TOTAL: nomesGuias()[i] else: nomesGuias()[0]

proc nomeFiltroAtual*(): string =
  let i = indiceFiltro()
  if i >= 0 and i < FILTER_TOTAL: nomesFiltros()[i] else: nomesFiltros()[0]
