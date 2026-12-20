## Opens what is selected in the list, and the New chat screen.

import winim/lean
import std/strutils
import accessibility, wppapi, message_tools, contact_rules, new_chat, status_data, status_window, chat_list,
  calls_tab, saved_contacts, i18n
import channel_posts, chat_access, chat_list_state, chat_list_view, chat_opening, chat_tab_info, chat_windows,
  group_creation, open_chat_state

proc abrirConversaSelecionada*() =
  let linha = SendMessageW(hwndListConv, LB_GETCURSEL, 0, 0).int
  if hwndTabs != 0 and SendMessageW(hwndTabs, TABM_LER_SEL, 0, 0).int == TAB_STATUS:
    if linha < 0 or linha >= statusGruposVisiveis.len:
      falar(textoContagemStatus())
      return
    abrirJanelaStatusComGrupo(hwndPai, statusGruposVisiveis[linha])
    return
  if abaCanaisAtiva():
    abrirCanalSelecionado()
    return
  if linha < 0 or linha >= chatVisiveis.len:
    return
  let idx = chatVisiveis[linha]
  if idx == ROW_LOCKED_ENTRY:
    entrarTrancadas()
    return
  if idx == ROW_LOCKED_EXIT:
    sairTrancadas()
    return
  if idx == ROW_NO_CHAT:
    if linha < listaConvIds.len: openCall(hwndPai, hwndListConv, listaConvIds[linha])
    return
  if idx < chats.len and SendMessageW(hwndTabs, TABM_LER_SEL, 0, 0).int == TAB_COMMUNITIES:
    abrirTelaComunidade(idx)
    return
  if idx >= chats.len:
    let k = idx - chats.len
    if k < buscaContatos.len:
      let c = buscaContatos[k]
      let nomeC = contactName(c)
      abrirChat(c.jid, nomeC)
      falar(t("Conversa com ", "Chat with ", "Chat con ") & nomeC & ".")
    return
  abrirChat(chats[idx].id, chats[idx].name)

proc abrirConversaDoAutor*(m: MsgUi): bool =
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
  abrirChat(id, nome)
  falar(t("Conversa com ", "Chat with ", "Chat con ") & nome & ".")
  true

proc abrirNovaConversa*() =
  ## Abre a janela acessível "Nova conversa" (Ctrl+N ou Menu > Nova conversa).
  if hwndPai == 0: return
  let focoAntes = GetFocus()
  let chatAntes = chatAbertoId
  let nomeAntes = chatAbertoNome
  let linhaSel = SendMessageW(hwndListConv, LB_GETCURSEL, 0, 0).int
  let selAntes = if linhaSel >= 0 and linhaSel < listaConvIds.len: listaConvIds[linhaSel] else: ""
  enviarComando(CMD_LISTAR_CONTATOS)
  var abriu = false
  abrirNovaConversaDialogo(
    hwndPai, hFonteChat, addressBook,
    proc (jid, nome: string) =
      abriu = true
      abrirChat(jid, nome)
      if chatAbertoId.len > 0 and chatAbertoId != chatAntes:
        retornoNovaConversa = (chatAbertoId, chatAntes, nomeAntes, selAntes, focoAntes)
      falar(t("Conversa com ", "Chat with ", "Chat con ") & nome & "."),
    proc (idAnt, jid, nomeCompleto: string) =
      salvarContatoLocalUi(idAnt, jid, nomeCompleto),
    proc (jid: string) =
      removeContact(jid),
    ddiPadrao = ddiPadraoDeIds(meusContatos)
  )
  if not abriu:
    let destino = if focoAntes != 0 and focoAntes != hwndPai and
                     IsChild(hwndPai, focoAntes) != 0 and
                     IsWindowVisible(focoAntes) != 0 and
                     IsWindowEnabled(focoAntes) != 0:
                    focoAntes
                  elif chatAbertoId.len > 0: hwndEditMsg
                  else: hwndListConv
    discard SetFocus(destino)

proc voltarDaNovaConversa*(fechada: string): bool =
  ## Esc na conversa aberta pelo Ctrl+N: volta para onde estava antes (a conversa anterior ou a mesma linha da
  ## lista / o mesmo controle). false = não veio do Ctrl+N (segue o Esc normal).
  let r = retornoNovaConversa
  if r.chat.len == 0 or r.chat != fechada: return false
  retornoNovaConversa = ("", "", "", "", HWND(0))
  if r.chatAntes.len > 0:
    abrirChat(r.chatAntes, r.nomeAntes)
    return true
  let linha = listaConvIds.find(r.selAntes)
  if linha >= 0: discard SendMessageW(hwndListConv, LB_SETCURSEL, linha.WPARAM, 0)
  let destino = if r.focoAntes != 0 and IsChild(hwndPai, r.focoAntes) != 0 and IsWindowVisible(r.focoAntes) != 0 and
                   IsWindowEnabled(r.focoAntes) != 0: r.focoAntes
                else: hwndListConv
  discard SetFocus(destino)
  true
