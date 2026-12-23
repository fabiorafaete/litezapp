## Search field of the list, and the timers of this window.

import winim/lean
import std/strutils
import accessibility, winutil, wppapi, chat_list, i18n
import composer_preview, chat_controls, chat_header, locked_chats, chat_list_state, chat_list_view, chat_tab_info, chat_windows, message_typing, search_mask

proc onSearchTyped*() =
  showSearchMask(hwndEditSearch, onChatsTab() and mayBePinInSearch(getWinText(hwndEditSearch).strip()))
  if clearingSearch: return
  searchIds.setLen(0)
  discard KillTimer(hwndChatParent, TIMER_SEARCH_ID)
  applyChatFilter()                 # nomes: filtra na hora, a cada tecla
  if getWinText(hwndEditSearch).strip().len >= 2:
    discard SetTimer(hwndChatParent, TIMER_SEARCH_ID, 600, nil)   # conteúdo: só quando parar de digitar

proc goToLockedChats() =
  ## The PIN or the secret code never stays in the field.
  clearingSearch = true
  setWinText(hwndEditSearch, "")
  clearingSearch = false
  searchIds.setLen(0)
  checkFilter(FILTER_ALL)
  lastListKey = TAB_CHATS * 10 + FILTER_ALL
  applyChatFilter(irParaTopo = true)
  enterLockedChats()

proc startContentSearch*(anunciar: bool) =
  var anunciar = anunciar
  let q = getWinText(hwndEditSearch).strip()
  discard KillTimer(hwndChatParent, TIMER_SEARCH_ID)
  if anunciar and onChatsTab():               # Enter
    if isLockedChatsCode(q):                  # before the PIN: a code of digits is not a wrong PIN
      goToLockedChats()
      return
    let byPin = openByPin(q)
    if byPin.opened:
      goToLockedChats()
      return
    if byPin.wait.len > 0:
      falar(byPin.wait)
      anunciar = false                        # searches anyway, without talking over the warning
  if statusTabActive():
    applyChatFilter()
    if anunciar: falar(statusCountText())
    return
  if q.len < 2 or SendMessageW(hwndTabs, TABM_GET_SEL, 0, 0).int == TAB_CALLS:   # ligações: já filtradas
    if anunciar: falar(chatCountText())
    return
  announceSearch = anunciar
  enviarComando(CMD_BUSCAR, q)
  if anunciar: falar(t("Pesquisando.", "Searching.", "Buscando."))

proc onSearchResult*(payload: string) =
  let p = payload.split(SEP_GRUPO, 1)
  if p.len < 2 or p[0] != getWinText(hwndEditSearch).strip(): return   # pesquisa já ficou velha
  searchIds.setLen(0)
  for id in p[1].split(SEP_REG):
    if id.len > 0: searchIds.add id
  applyChatFilter()
  if announceSearch:
    announceSearch = false
    falar(chatCountText())

proc handleChatTimer*(id: int): bool =
  if id == TIMER_SEARCH_ID:
    startContentSearch(false)
    return true
  if id == TIMER_TYPING_ID:
    clearTyping()
    return true
  if id == TIMER_LINK_PREVIEW_ID:
    checkLinkPreview()
    return true
  if id == TIMER_OWN_PRESENCE_ID:
    refreshOwnPresence()
    return true
  false
