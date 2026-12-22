## What can be done in a chat: own chat, archived, locked, read-only.

import winim/lean
import std/[strutils, sets, tables]
import accessibility, wppapi, call_screen_window, contact_rules, mentions, new_chat, new_status, chat_list,
  saved_contacts, i18n
import chat_list_state, group_state, open_chat_state

proc normalizeContactId*(id: string): string = normalizarJidContato(id)

proc chatPosition(id: string): int =
  ## Position in `chats`, by the id as it came or by its normalized form; -1 if it is not in the list.
  if id.len == 0: return -1
  result = chats.find(id)
  if result < 0: result = chats.find(normalizeContactId(id))

proc isOwnChat*(id: string): bool =
  let norm = normalizeContactId(id)
  if norm.len == 0 or isGroupId(norm): return false
  if norm in myContacts: return true
  if not norm.endsWith("@lid"):
    let i = norm.find('@')
    let u = if i > 0: norm[0 ..< i] else: norm
    if u.len > 0 and u in myContacts: return true
  let ix = chatPosition(id)
  ix >= 0 and chats[ix].own

proc isChatArchived*(id: string): bool =
  ## true quando a conversa (individual ou grupo) está marcada como arquivada na lista atual.
  let ix = chatPosition(id)
  ix >= 0 and chats[ix].archived

proc isChatLocked*(id: string): bool =
  ## Mensagem nova de conversa trancada: o aviso não mostra quem nem o quê (como no WhatsApp).
  let ix = chatPosition(id)
  if ix >= 0: return chats[ix].locked
  # The same person may arrive by the number while the chat has the other kind of id.
  let norm = normalizeContactId(id)
  if norm.endsWith("@lid"): chats.hasLockedNumber(lidPhones.getOrDefault(norm))
  else: norm.endsWith("@c.us") and chats.hasLockedNumber(digitosTelefone(norm))

proc isReadOnlyChat*(): bool =
  ## Só administrador escreve: avisos de comunidade e qualquer grupo com "só admins enviam". Enquanto não sei
  ## (""), o campo fica oculto; "?" libera.
  chatAdminsOnly and communityAdmin != "1" and communityAdmin != "?"

proc announceReadOnly*() =
  ## Uma vez por conversa aberta: por que não há campo de escrever.
  if communityReadAnnounced or communityAdmin != "0": return
  communityReadAnnounced = true
  falar(if communityNotices: t("Apenas administradores podem enviar mensagens neste grupo de avisos.", "Only admins can send messages in this announcement group.", "Solo los administradores pueden enviar mensajes en este grupo de avisos.")
        else: t("Apenas administradores podem enviar mensagens neste grupo.", "Only admins can send messages in this group.", "Solo los administradores pueden enviar mensajes en este grupo."))

proc blockedByReadOnly*(): bool =
  if not isReadOnlyChat(): return false
  if openChatId.endsWith("@newsletter"):
    falar(t("Canal é só para ler.", "Channels are read-only.", "El canal es solo para leer."))
    return true
  falar(if communityAdmin == "0": (if communityNotices: t("Apenas administradores podem enviar mensagens neste grupo de avisos.", "Only admins can send messages in this announcement group.", "Solo los administradores pueden enviar mensajes en este grupo de avisos.")
                             else: t("Apenas administradores podem enviar mensagens neste grupo.", "Only admins can send messages in this group.", "Solo los administradores pueden enviar mensajes en este grupo."))
        else: t("Carregando. Tente de novo em instantes.", "Loading. Try again in a moment.", "Cargando. Inténtalo de nuevo en un momento."))
  true

proc setSavedContacts*(payload: string) =
  ## The address book arrived: every screen that shows it is updated.
  loadSavedContacts(payload)
  if payload.len == 0: return
  atualizarContatosNovaConversa(addressBook)
  atualizarContatosNovoStatus(addressBook)
  atualizarNomeChamada()

proc saveContactLocally*(idAnterior, jid, nomeCompleto: string) =
  saveContact(idAnterior, jid, nomeCompleto)
  atualizarNomeChamada()

proc onContactResult*(payload: string) =
  let f = payload.split(SEP_CAMPO, 4)
  if f.len < 5: return
  let ok = f[0] == "1"
  let acao = f[1]
  let jid = f[2]
  let nome = f[3]
  let msgErro = f[4]
  if ok:
    if acao in ["a", "e"] and jid.len > 0 and nome.len > 0:
      saveContactLocally("", jid, nome)
    elif acao == "r" and jid.len > 0:
      removeContact(jid)
  elif acao == "r" and jid.len > 0 and nome.len > 0:   # o servidor não excluiu: o contato volta à lista
    saveContactLocally("", jid, nome)
    atualizarContatosNovaConversa(addressBook)
  notificarResultadoContato(ok, acao, jid, nome, msgErro)

proc chatNameById*(id: string): string =
  ## Nome mostrado na ligação (call_screen_window.nim): prioriza contato salvo; vazio = desconhecido/não salvo.
  if id.len == 0: return ""
  let salvo = findName(savedNames, id)
  if salvo.len > 0: return salvo
  var fallback = ""
  if id == openChatId and openChatName.len > 0:
    if not pareceTelefone(openChatName): return openChatName
    fallback = openChatName
  let ix = chats.find(id)
  if ix >= 0 and chats[ix].name.len > 0:
    if not pareceTelefone(chats[ix].name): return chats[ix].name
    if fallback.len == 0: fallback = chats[ix].name
  if not isGroupId(id) and not id.endsWith("@lid"):
    let num = extrairNumeroJid(id)
    let alt = chaveBrAlternativa(num)
    for c in chats:
      if c.isGroup or c.id.endsWith("@lid") or c.name.len == 0: continue
      let u = extrairNumeroJid(c.id)
      if u.len > 0 and (u == num or (alt.len > 0 and u == alt)):
        if not pareceTelefone(c.name): return c.name
        if fallback.len == 0: fallback = c.name
  let noMapa = findName(knownNames, id)
  if noMapa.len > 0 and not pareceTelefone(noMapa): return noMapa
  fallback
