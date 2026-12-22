## Switching tabs and filters, and what is announced.

import winim/lean
import std/strutils
import accessibility, winutil, wppapi, call_screen_window, new_status, status_data, status_sync, chat_list,
  calls_tab, saved_contacts, create_call_link, i18n
import channels_tab, chat_access, chat_controls, chat_layout, chat_list_state, chat_list_view, chat_opening,
  chat_tab_info, chat_windows, locked_chats

var listAnnouncementQueued = false

var listAnnouncementWithName = false

var listAnnouncementWithTab = false

proc returnFromStatusTab*() =
  ## Ao fechar a janela de Status, atualiza a aba Status e devolve o foco.
  gruposStatus = agruparStatus(itensStatus)
  if hwndTabs != 0 and SendMessageW(hwndTabs, TABM_GET_SEL, 0, 0).int == TAB_STATUS:
    renderStatuses(ultimoErroStatusLista)
    if hwndChatList != 0: discard SetFocus(hwndChatList)
  elif chats.len > 0:
    applyChatFilter()

proc currentListKey*(): int =
  ## Guia e, em Conversas, o filtro. Trocar qualquer um deles limpa a pesquisa.
  let g = tabIndex()
  if g == TAB_CHATS: g * 10 + filterIndex() else: g * 10

proc clearSearchOnTabChange(chaveNova: int) =
  ## A pesquisa vale só para a guia e o filtro em que foi digitada: ao trocar, o campo é apagado.
  if chaveNova == lastListKey: return
  if hwndEditSearch == 0 or getWinText(hwndEditSearch).len == 0: return
  searchIds.setLen(0)
  announceSearch = false
  discard KillTimer(hwndChatParent, TIMER_SEARCH_ID)
  clearingSearch = true
  setWinText(hwndEditSearch, "")
  clearingSearch = false

proc announceTab(nome, contagem: string, anunciarNome: bool) =
  ## Nome e contagem saem pelo leitor que estiver aberto (NVDA ou JAWS).
  let prefixo = if anunciarNome or not leitorDeTelaAtivo(): nome & ". " else: ""
  falar(prefixo & contagem, anunciarNome or not leitorDeTelaAtivo())

proc requestListAnnouncement(comNome: bool, comGuia = false) =
  ## Vários cliques de filtro no mesmo instante viram um anúncio só, o do filtro que ficou marcado.
  if comNome: listAnnouncementWithName = true
  if comGuia: listAnnouncementWithTab = true
  if listAnnouncementQueued or hwndChatParent == 0: return
  listAnnouncementQueued = true
  discard PostMessageW(hwndChatParent, UINT(WM_ANNOUNCE_LIST), 0, 0)

proc finishListAnnouncement*() =
  listAnnouncementQueued = false
  let comNome = listAnnouncementWithName
  let comGuia = listAnnouncementWithTab
  listAnnouncementWithName = false
  listAnnouncementWithTab = false
  if tabIndex() == TAB_STATUS:
    announceTab(t("Status", "Status", "Estados"), statusCountText(), comNome)
  elif tabIndex() == TAB_CHATS:
    # Ao chegar à guia, diz também o filtro marcado: "Conversas, Todas. 120 conversas."
    if comGuia and (comNome or not leitorDeTelaAtivo()):
      announceTab(currentTabName() & ", " & currentFilterName(), chatCountText(), true)
    elif comGuia:
      announceTab("", currentFilterName() & ". " & chatCountText(), false)
    else:
      announceTab(currentFilterName(), chatCountText(), comNome)
  else:
    announceTab(currentTabName(), chatCountText(), comNome)

proc applyTabSelection(anunciarSempre: bool) =
  if hwndTabs == 0: return
  if lastLayoutW > 0: layoutChatScreen(lastLayoutW, lastLayoutH)
  clearSearchOnTabChange(currentListKey())
  lastListKey = currentListKey()
  if tabIndex() != TAB_CHATS: closeVault(focusList = false)
  if tabIndex() == TAB_STATUS:
    lastFilterTab = TAB_STATUS
    ultimoErroStatusLista = ""
    if not statusSincronizadoUmaVez: requestStatusList()
    renderStatuses()
    announceTab(t("Status", "Status", "Estados"), statusCountText(), anunciarSempre)
    return
  if tabIndex() == TAB_CHANNELS: requestChannels(forcar = true)   # pega o que mudou no celular
  applyChatFilter()
  if tabIndex() == TAB_CHATS:
    requestListAnnouncement(anunciarSempre, comGuia = true)
  else:
    announceTab(currentTabName(), chatCountText(), anunciarSempre)

proc openNewStatus*() =
  ## Abre o diálogo modal acessível "Novo status".
  if hwndChatParent == 0: return
  enviarComando(CMD_LISTAR_CONTATOS)
  abrirNovoStatusDialogo(hwndChatParent, hChatFont, addressBook, proc(tipo: string) =
    if hwndTabs != 0 and not statusTabActive():
      discard SendMessageW(hwndTabs, TABM_SET_SEL, TAB_STATUS.WPARAM, 0)
    applyTabSelection(anunciarSempre = false)
  )

proc applyFilterSelection*(anunciarSempre: bool) =
  ## Filtros só existem na guia Conversas. Anuncia só a contagem do filtro marcado.
  if not onChatsTab(): return
  clearSearchOnTabChange(currentListKey())
  lastListKey = currentListKey()
  if filterIndex() != FILTER_ALL: closeVault(focusList = false)
  applyChatFilter()
  requestListAnnouncement(anunciarSempre)

proc selectTabByIndex*(idx: int, focoAtual: HWND = 0, irParaLista = false) =
  ## Seleciona uma guia (Ctrl+1..Ctrl+5) e anuncia a guia, o filtro marcado (em Conversas) e a contagem.
  ## irParaLista (Ctrl+1..Ctrl+5): o foco sempre cai na lista. Sem ele (Ctrl+Tab), nas guias, na pesquisa ou
  ## no filtro que continua na tela o foco fica onde está.
  if hwndTabs == 0 or idx < 0 or idx >= TAB_TOTAL: return
  discard SendMessageW(hwndTabs, TABM_SET_SEL, idx.WPARAM, 0)
  let fica = not irParaLista and (focoAtual in [hwndTabs, hwndChatList, hwndEditSearch] or
             (isFilterButton(focoAtual) and idx == TAB_CHATS))
  applyTabSelection(anunciarSempre = true)
  # Só depois de montar a lista da guia: o leitor de tela lê a linha certa, e não a da guia anterior.
  if focoAtual != 0 and not fica and hwndChatList != 0:
    if SendMessageW(hwndChatList, LB_GETCURSEL, 0, 0).int < 0 and
       SendMessageW(hwndChatList, LB_GETCOUNT, 0, 0).int > 0:
      discard SendMessageW(hwndChatList, LB_SETCURSEL, 0, 0)
    discard SetFocus(hwndChatList)

proc handleChatNotify*(lParam: LPARAM): bool =
  ## WM_NOTIFY: troca de guia ou de filtro (Todas / Não lidas / Grupos / Comunidades).
  if lParam == 0: return false
  let nm = cast[ptr NMHDR](lParam)
  if cast[int32](nm.code) != TABN_CHANGED: return false
  if nm.hwndFrom == hwndTabs:
    applyTabSelection(anunciarSempre = false)
    return true
  false

proc openCreateLink*() =
  ## Botão "Criar link de chamada" (guia Ligações), ou o atalho dele (keys_navigation.handleCreateLinkKey).
  if hwndChatParent == 0: return
  let escolha = mostrarCriarLinkChamada(hwndChatParent)
  if escolha.entrar and escolha.link.len > 0:
    entrarNoLinkChamada(escolha.link, escolha.video, ord(escolha.aprovacao))
  elif hwndBtnCreateLink != 0 and IsWindowVisible(hwndBtnCreateLink) != 0:
    discard SetFocus(hwndBtnCreateLink)

proc openChatOfCall*(id, nome: string) {.nimcall.} =
  ## "Abrir conversa com..." no menu de um participante da ligação: a conversa particular, salva ou não.
  if id.len == 0 or hwndChatParent == 0: return
  let num = id.split('@')[0]
  var alvo = id
  var titulo = nome
  for c in chats:
    if c.id == id or c.id.split('@')[0] == num:
      alvo = c.id
      titulo = c.name
      break
  discard SetForegroundWindow(hwndChatParent)
  if not openChat(alvo, titulo): return
  falar(t("Conversa com ", "Chat with ", "Chat con ") & titulo & ".")

proc redrawCallsTab() {.nimcall.} =
  ## Uma ligação em grupo ficou ativa, mudou de participantes ou acabou: a aba Ligações (se aberta) se refaz.
  if hwndTabs != 0 and SendMessageW(hwndTabs, TABM_GET_SEL, 0, 0).int == TAB_CALLS: applyChatFilter()

proc onCallLogChanged*() =
  ## EV_LIGACOES: uma ligação terminou aqui ou chegou do celular.
  forgetCalls()
  redrawCallsTab()

aoMudarChamadasAtivas = redrawCallsTab

callPeople = CallPeople(
  isSaved: proc (id: string): bool {.nimcall.} = findName(savedNames, id).len > 0,
  chatName: chatNameById)
