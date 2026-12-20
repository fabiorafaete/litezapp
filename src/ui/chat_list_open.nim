## Opens what is selected in the list, and the New chat screen.

import winim/lean
import std/strutils
import accessibility, wppapi, message_tools, contact_rules, new_chat, status_data, status_window, chat_list,
  calls_tab, saved_contacts, i18n
import channel_posts, chat_access, chat_list_state, chat_list_view, chat_opening, chat_tab_info, chat_windows,
  group_creation, open_chat_state

proc openSelectedChat*() =
  let linha = SendMessageW(hwndChatList, LB_GETCURSEL, 0, 0).int
  if hwndTabs != 0 and SendMessageW(hwndTabs, TABM_GET_SEL, 0, 0).int == TAB_STATUS:
    if linha < 0 or linha >= statusGruposVisiveis.len:
      falar(statusCountText())
      return
    abrirJanelaStatusComGrupo(hwndChatParent, statusGruposVisiveis[linha])
    return
  if channelsTabActive():
    openSelectedChannel()
    return
  if linha < 0 or linha >= visibleChats.len:
    return
  let idx = visibleChats[linha]
  if idx == ROW_LOCKED_ENTRY:
    enterLockedChats()
    return
  if idx == ROW_LOCKED_EXIT:
    leaveLockedChats()
    return
  if idx == ROW_NO_CHAT:
    if linha < chatRowIds.len: openCall(hwndChatParent, hwndChatList, chatRowIds[linha])
    return
  if idx < chats.len and SendMessageW(hwndTabs, TABM_GET_SEL, 0, 0).int == TAB_COMMUNITIES:
    openCommunityScreen(idx)
    return
  if idx >= chats.len:
    let k = idx - chats.len
    if k < searchContacts.len:
      let c = searchContacts[k]
      let nomeC = contactName(c)
      openChat(c.jid, nomeC)
      falar(t("Conversa com ", "Chat with ", "Chat con ") & nomeC & ".")
    return
  openChat(chats[idx].id, chats[idx].name)

proc openAuthorChat*(m: MsgUi): bool =
  ## Grupo: abre a conversa particular com quem enviou a mensagem (salvo ou não nos contatos).
  let jid = autorDaMsg(m)
  if jid.len == 0:
    falar(t("Não foi possível identificar o autor desta mensagem.", "Could not identify who sent this message.", "No se pudo identificar quién envió este mensaje."))
    return false
  let num = jid.split('@')[0]
  var id = jid
  var nome = if m.remetente.len > 0: m.remetente else: num
  for c in chats:
    if c.id == jid or c.id.split('@')[0] == num:
      id = c.id
      nome = c.name
      break
  openChat(id, nome)
  falar(t("Conversa com ", "Chat with ", "Chat con ") & nome & ".")
  true

proc openNewChat*() =
  ## Abre a janela acessível "Nova conversa" (Ctrl+N ou Menu > Nova conversa).
  if hwndChatParent == 0: return
  let focoAntes = GetFocus()
  let chatAntes = openChatId
  let nomeAntes = openChatName
  let linhaSel = SendMessageW(hwndChatList, LB_GETCURSEL, 0, 0).int
  let selAntes = if linhaSel >= 0 and linhaSel < chatRowIds.len: chatRowIds[linhaSel] else: ""
  enviarComando(CMD_LISTAR_CONTATOS)
  var abriu = false
  abrirNovaConversaDialogo(
    hwndChatParent, hChatFont, addressBook,
    proc (jid, nome: string) =
      abriu = true
      openChat(jid, nome)
      if openChatId.len > 0 and openChatId != chatAntes:
        newChatReturnFocus = (openChatId, chatAntes, nomeAntes, selAntes, focoAntes)
      falar(t("Conversa com ", "Chat with ", "Chat con ") & nome & "."),
    proc (idAnt, jid, nomeCompleto: string) =
      saveContactLocally(idAnt, jid, nomeCompleto),
    proc (jid: string) =
      removeContact(jid),
    ddiPadrao = ddiPadraoDeIds(myContacts)
  )
  if not abriu:
    let destino = if focoAntes != 0 and focoAntes != hwndChatParent and
                     IsChild(hwndChatParent, focoAntes) != 0 and
                     IsWindowVisible(focoAntes) != 0 and
                     IsWindowEnabled(focoAntes) != 0:
                    focoAntes
                  elif openChatId.len > 0: hwndEditMessage
                  else: hwndChatList
    discard SetFocus(destino)

proc returnFromNewChat*(fechada: string): bool =
  ## Esc na conversa aberta pelo Ctrl+N: volta para onde estava antes (a conversa anterior ou a mesma linha da
  ## lista / o mesmo controle). false = não veio do Ctrl+N (segue o Esc normal).
  let r = newChatReturnFocus
  if r.chat.len == 0 or r.chat != fechada: return false
  newChatReturnFocus = ("", "", "", "", HWND(0))
  if r.chatAntes.len > 0:
    openChat(r.chatAntes, r.nomeAntes)
    return true
  let linha = chatRowIds.find(r.selAntes)
  if linha >= 0: discard SendMessageW(hwndChatList, LB_SETCURSEL, linha.WPARAM, 0)
  let destino = if r.focoAntes != 0 and IsChild(hwndChatParent, r.focoAntes) != 0 and IsWindowVisible(r.focoAntes) != 0 and
                   IsWindowEnabled(r.focoAntes) != 0: r.focoAntes
                else: hwndChatList
  discard SetFocus(destino)
  true
