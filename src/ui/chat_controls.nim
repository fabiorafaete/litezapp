## The controls of the chat screen: which are visible, filters and labels.

import winim/lean
import std/strutils
import accessibility, winutil, message_tools, attachments, chat_list, i18n
import composer_preview, message_buttons, chat_access, chat_tab_info, chat_windows, group_state, open_chat_state

proc chatScreenControls*(): seq[HWND] =
  result = @[hwndBtnListOptions, hwndLblSearch, hwndEditSearch, hwndTabs, hwndFilterGroup, hwndRadAll, hwndRadUnread, hwndRadGroups, hwndRadCommunities, hwndBtnNewStatus, hwndBtnCreateLink, hwndChatHeader, hwndChatList, hwndBtnInfo, hwndLblPinned, hwndPinnedList, hwndLblCommunity, hwndCommunityList, hwndLblHistory, hwndMessageList,
             hwndMentionList, hwndAdminsOnlyNotice, hwndLblMessage, hwndEditMessage, hwndBtnPlay, hwndBtnRemovePreview, hwndBtnEmojis, hwndBtnAttach, hwndBtnSend, hwndBtnRecord, hwndBtnPcAudio, hwndBtnMoreOptions, hwndBtnDiscard]
  result.add hwndLinkList
  result.add messageButtonWindows
  result.add ctlItens
  result.add ctlRemover

proc hasSomethingToSend*(): bool =
  ## Texto (sem espaços), anexo na fila ou gravação pronta para revisar.
  voiceState == 2 or fila.len > 0 or
    (hwndEditMessage != 0 and getWinText(hwndEditMessage).strip().len > 0)

proc barButtons*(): seq[HWND] =
  ## Botões da barra inferior, na ordem de tela e de Tab, conforme o estado da mensagem de voz.
  ## Enviar só entra quando há texto, anexo ou gravação pronta — senão o Tab para num botão sem ação.
  case voiceState
  of 1: result = @[hwndBtnRecord, hwndBtnDiscard, hwndBtnSend]   # gravando: parar, descartar ou enviar o áudio
  of 2: result = @[hwndBtnPlay, hwndBtnDiscard, hwndBtnSend]   # pronta: ouvir, descartar ou enviar
  else:
    if hasPreview(): result.add hwndBtnRemovePreview
    result.add @[hwndBtnEmojis, hwndBtnAttach]
    if hasSomethingToSend(): result.add hwndBtnSend
    result.add hwndBtnRecord
    result.add hwndBtnPcAudio

proc pinnedVisible*(): bool =
  ## A área só existe (e só entra no Tab/Shift+Tab) quando a conversa tem mensagens fixadas.
  podarFixadas()
  fixadasChat.len > 0

proc messagePanelControls*(): seq[HWND] =
  result = @[hwndBtnMoreOptions, hwndBtnCall, hwndBtnInfo]   # ordem do Tab: Mais opções, Ligar e nome do contato
  if pinnedVisible():
    result.add hwndLblPinned
    result.add hwndPinnedList
  if communityNotices:
    result.add hwndLblCommunity
    result.add hwndCommunityList
  result.add hwndLblHistory
  result.add hwndMessageList
  result.add visibleMessageButtons()
  if isReadOnlyChat():
    result.add hwndAdminsOnlyNotice
  else:
    result.add hwndLblMessage
    result.add hwndEditMessage
    result.add barButtons()
  result.add ctlItens
  result.add ctlRemover

proc isFilterButton*(h: HWND): bool =
  h != 0 and h in [hwndRadAll, hwndRadUnread, hwndRadGroups, hwndRadCommunities]

proc focusCheckedFilter*() =
  let alvo =
    if filterIndex() == FILTER_UNREAD: hwndRadUnread
    elif filterIndex() == FILTER_GROUPS: hwndRadGroups
    elif filterIndex() == FILTER_COMMUNITIES: hwndRadCommunities
    else: hwndRadAll
  if alvo != 0: discard SetFocus(alvo)

proc checkFilter*(indice: int) =
  if hwndRadAll == 0: return
  discard SendMessageW(hwndRadAll, BM_SETCHECK, (if indice == FILTER_ALL: BST_CHECKED else: BST_UNCHECKED).WPARAM, 0)
  discard SendMessageW(hwndRadUnread, BM_SETCHECK, (if indice == FILTER_UNREAD: BST_CHECKED else: BST_UNCHECKED).WPARAM, 0)
  discard SendMessageW(hwndRadGroups, BM_SETCHECK, (if indice == FILTER_GROUPS: BST_CHECKED else: BST_UNCHECKED).WPARAM, 0)
  discard SendMessageW(hwndRadCommunities, BM_SETCHECK, (if indice == FILTER_COMMUNITIES: BST_CHECKED else: BST_UNCHECKED).WPARAM, 0)

proc setSearchLabel*(texto: string) =
  ## Chamado a cada tecla da pesquisa: só mexe no nome do campo quando ele muda de verdade.
  if hwndLblSearch == 0 or getWinText(hwndLblSearch) == texto: return
  setWinText(hwndLblSearch, texto)
  definirNomeAcessivel(hwndEditSearch, texto)

proc tabActionButton*(): HWND =
  ## Botão entre as guias e a lista, quando a guia tem um: "Novo status" (Status) ou "Criar link de chamada"
  ## (Ligações). 0 = nenhum.
  if statusTabActive() and hwndBtnNewStatus != 0 and IsWindowEnabled(hwndBtnNewStatus) != 0: hwndBtnNewStatus
  elif callsTabActive() and hwndBtnCreateLink != 0 and IsWindowEnabled(hwndBtnCreateLink) != 0: hwndBtnCreateLink
  else: 0

proc speakTabActionButton*() =
  ## Sem leitor de tela, o botão que recebeu o foco é falado aqui (com leitor, ele mesmo lê).
  let b = tabActionButton()
  if b != 0 and not leitorDeTelaAtivo(): falar(getWinText(b) & t(", botão.", ", button.", ", botón."))

proc activeChatControls*(): seq[HWND] =
  ## Tab: Mais opções -> pesquisa -> guias -> filtros (só em Conversas) -> lista -> painel da conversa.
  result = @[hwndBtnListOptions, hwndLblSearch, hwndEditSearch, hwndTabs]
  if onChatsTab():
    result.add @[hwndRadAll, hwndRadUnread, hwndRadGroups, hwndRadCommunities]
  let botaoAba = tabActionButton()
  if botaoAba != 0: result.add botaoAba
  result.add hwndChatHeader
  result.add hwndChatList
  if messagePanelOpen: result.add messagePanelControls()
