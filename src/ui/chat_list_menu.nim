## Menus of the chat list.

import winim/lean
import chat_menus, chat_menu_actions, chat_list, calls_tab, call_log
import channel_screen, chat_contact, chat_list_state, chat_list_view, chat_tab_info, chat_windows,
  chat_selection, contact_info, group_creation, message_lists, open_chat_state, whatsapp_links_screen

proc openListMenu*(focus: HWND = 0) =
  ## Botão "Mais opções": novo grupo, nova comunidade, marcar como lidas, favoritas.
  ## (Arquivadas e Ligações ficam nas abas, junto de Todas, Não lidas e Grupos.)
  ## `focus`: where the shortcut was used, which gets the focus back. 0 = the button.
  let acao = escolherAcaoLista(hwndChatParent)
  case acao
  of alNovoGrupo: startNewGroup()
  of alNovaComunidade: startNewCommunity()
  of alAbrirLinkWhatsApp: openTypedWhatsAppLink()
  of alFavoritas:
    let openBefore = openChatId
    openStarredMessages()
    if GetFocus() == hwndMessageList or openChatId != openBefore: return   # went to a message
  of alNenhuma: discard
  else: executarAcaoLista(hwndChatParent, acao)
  discard SetFocus(focusToReturnTo(focus, hwndBtnListOptions))

proc applyChatEffect*(info: ConversaInfo, ef: EfeitoConv) =
  ## Atualiza a tela na hora; a lista que o WPP manda logo depois confirma o mesmo estado.
  let i = chats.find(info.id)
  if i < 0: return
  let linhaAntes = SendMessageW(hwndChatList, LB_GETCURSEL, 0, 0).int
  if ef.mudouSil or ef.mudouFix or ef.mudouArq: lastChatsPayload = ""   # the core may answer with the earlier state
  if ef.mudouSil: chats[i].mutedUntil = ef.silAte
  if ef.mudouFix: chats[i].pinned = ef.fix
  if ef.mudouArq: chats[i].archived = ef.arq
  rebuildChatRow(chats[i])
  applyChatFilter(info.id)
  if ef.mudouArq and visibleChats.len > 0:       # a conversa saiu desta aba: o foco fica na vizinha
    let nova = min(max(linhaAntes, 0), visibleChats.len - 1)
    discard SendMessageW(hwndChatList, LB_SETCURSEL, nova.WPARAM, 0)
    discard SendMessageW(hwndChatList, LB_SETCARETINDEX, nova.WPARAM, 0)

proc selectedChatIndex*(): int =
  ## The chat of the selected row in the Chats and Archived tabs. -1 = the row is not a chat.
  let row = SendMessageW(hwndChatList, LB_GETCURSEL, 0, 0).int
  result = if row in 0 ..< visibleChats.len: visibleChats[row] else: -1
  if result notin 0 ..< chats.len: result = -1

proc askAndClear*(info: ConversaInfo, deleting: bool) =
  ## Clears or deletes the chat after asking. The caller gives the focus back.
  var withMedia = false
  if perguntarLimpar(hwndChatParent, nomeDaConversa(info), withMedia, apagar = deleting,
                     saiDoGrupo = deleting and podeSairDoGrupo(info)):
    discard executarAcaoConversa(hwndChatParent, (if deleting: acApagarConversa else: acLimparConversa), info, dsNenhuma, withMedia)

proc openChatMenu*() =
  ## Tecla Aplicação numa conversa da lista: dados, bloquear, adicionar aos contatos, limpar, arquivar, fixar, silenciar.
  if channelsTabActive():
    selectedChannelMenu()
    return
  if chatMarks.len > 0:
    openMarkedChatsMenu()
    discard SetFocus(hwndChatList)
    return
  let linha = SendMessageW(hwndChatList, LB_GETCURSEL, 0, 0).int
  if linha < 0 or linha >= visibleChats.len: return
  var idx = visibleChats[linha]
  if idx == ROW_NO_CHAT and linha < chatRowIds.len and showLinkMenu(hwndChatParent, chatRowIds[linha]): return
  if idx == ROW_NO_CHAT:            # aba Ligações: a conversa com a pessoa ou o grupo, se houver
    var r: RegistroLigacao
    if linha < chatRowIds.len and findCall(chatRowIds[linha], r): idx = chats.find(alvoParaLigarDeNovo(r))
  if idx < 0 or idx >= chats.len: return
  let info = chatInfoOf(idx)
  var duracao = dsNenhuma
  let acao = escolherAcaoConversa(hwndChatParent, info, duracao, showKeys = not callsTabActive())
  if acao in {acLimparConversa, acApagarConversa}:
    askAndClear(info, deleting = acao == acApagarConversa)
    discard SetFocus(hwndChatList)
    return
  if acao == acAdicionarContato:
    openAddContact(info, idx)
    discard SetFocus(hwndChatList)
    return
  if acao == acAdicionarMembros:
    addMembersToGroup(info)
    discard SetFocus(hwndChatList)
    return
  if acao == acDados:
    openDetailsFromList(info, idx)
    return
  if acao != acNenhuma:
    applyChatEffect(info, executarAcaoConversa(hwndChatParent, acao, info, duracao, false))
  discard SetFocus(hwndChatList)
