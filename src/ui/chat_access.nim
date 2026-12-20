## What can be done in a chat: own chat, archived, locked, read-only.

import winim/lean
import std/[strutils, sets]
import accessibility, wppapi, call_screen_window, mentions, new_chat, new_status, meta_ai_rules, chat_list,
  saved_contacts, i18n
import chat_list_state, group_state, open_chat_state

proc normalizarIdContato*(id: string): string = normalizarJidContato(id)

proc posicaoDaConversa(id: string): int =
  ## Position in `chats`, by the id as it came or by its normalized form; -1 if it is not in the list.
  if id.len == 0: return -1
  result = chats.find(id)
  if result < 0: result = chats.find(normalizarIdContato(id))

proc ehConversaPropria*(id: string): bool =
  let norm = normalizarIdContato(id)
  if norm.len == 0 or ehGrupoId(norm): return false
  if norm in meusContatos: return true
  if not norm.endsWith("@lid"):
    let i = norm.find('@')
    let u = if i > 0: norm[0 ..< i] else: norm
    if u.len > 0 and u in meusContatos: return true
  let ix = posicaoDaConversa(id)
  ix >= 0 and chats[ix].own

proc conversaArquivada*(id: string): bool =
  ## true quando a conversa (individual ou grupo) está marcada como arquivada na lista atual.
  let ix = posicaoDaConversa(id)
  ix >= 0 and chats[ix].archived

proc conversaTrancada*(id: string): bool =
  ## Mensagem nova de conversa trancada: o aviso não mostra quem nem o quê (como no WhatsApp).
  let ix = posicaoDaConversa(id)
  ix >= 0 and chats[ix].locked

proc semOpcaoLigacao(): bool =
  ## Sem "Chamada de voz/vídeo" no cabeçalho: avisos de comunidade, conversa consigo mesmo e robôs (Meta IA).
  comAvisos or chatAbertoProprio or ehRoboWhatsApp(chatAbertoId) or chatAbertoId.endsWith("@newsletter")

proc somenteLeituraCom*(): bool =
  ## Só administrador escreve: avisos de comunidade e qualquer grupo com "só admins enviam". Enquanto não sei
  ## (""), o campo fica oculto; "?" libera.
  chatSoAdmin and comAdmin != "1" and comAdmin != "?"

proc avisarSomenteLeitura*() =
  ## Uma vez por conversa aberta: por que não há campo de escrever.
  if comAvisouLeitura or comAdmin != "0": return
  comAvisouLeitura = true
  falar(if comAvisos: t("Apenas administradores podem enviar mensagens neste grupo de avisos.", "Only admins can send messages in this announcement group.", "Solo los administradores pueden enviar mensajes en este grupo de avisos.")
        else: t("Apenas administradores podem enviar mensagens neste grupo.", "Only admins can send messages in this group.", "Solo los administradores pueden enviar mensajes en este grupo."))

proc bloqueadoSomenteLeitura*(): bool =
  if not somenteLeituraCom(): return false
  if chatAbertoId.endsWith("@newsletter"):
    falar(t("Canal é só para ler.", "Channels are read-only.", "El canal es solo para leer."))
    return true
  falar(if comAdmin == "0": (if comAvisos: t("Apenas administradores podem enviar mensagens neste grupo de avisos.", "Only admins can send messages in this announcement group.", "Solo los administradores pueden enviar mensajes en este grupo de avisos.")
                             else: t("Apenas administradores podem enviar mensagens neste grupo.", "Only admins can send messages in this group.", "Solo los administradores pueden enviar mensajes en este grupo."))
        else: t("Carregando. Tente de novo em instantes.", "Loading. Try again in a moment.", "Cargando. Inténtalo de nuevo en un momento."))
  true

proc definirContatosSalvos*(payload: string) =
  ## The address book arrived: every screen that shows it is updated.
  loadSavedContacts(payload)
  if payload.len == 0: return
  atualizarContatosNovaConversa(addressBook)
  atualizarContatosNovoStatus(addressBook)
  atualizarNomeChamada()

proc salvarContatoLocalUi*(idAnterior, jid, nomeCompleto: string) =
  saveContact(idAnterior, jid, nomeCompleto)
  atualizarNomeChamada()

proc aoResultadoContato*(payload: string) =
  let f = payload.split(SEP_CAMPO, 4)
  if f.len < 5: return
  let ok = f[0] == "1"
  let acao = f[1]
  let jid = f[2]
  let nome = f[3]
  let msgErro = f[4]
  if ok:
    if acao in ["a", "e"] and jid.len > 0 and nome.len > 0:
      salvarContatoLocalUi("", jid, nome)
    elif acao == "r" and jid.len > 0:
      removeContact(jid)
  elif acao == "r" and jid.len > 0 and nome.len > 0:   # o servidor não excluiu: o contato volta à lista
    salvarContatoLocalUi("", jid, nome)
    atualizarContatosNovaConversa(addressBook)
  notificarResultadoContato(ok, acao, jid, nome, msgErro)

proc nomeDaConversaPorId*(id: string): string =
  ## Nome mostrado na ligação (call_screen_window.nim): prioriza contato salvo; vazio = desconhecido/não salvo.
  if id.len == 0: return ""
  let salvo = findName(savedNames, id)
  if salvo.len > 0: return salvo
  var fallback = ""
  if id == chatAbertoId and chatAbertoNome.len > 0:
    if not pareceTelefone(chatAbertoNome): return chatAbertoNome
    fallback = chatAbertoNome
  let ix = chats.find(id)
  if ix >= 0 and chats[ix].name.len > 0:
    if not pareceTelefone(chats[ix].name): return chats[ix].name
    if fallback.len == 0: fallback = chats[ix].name
  if not ehGrupoId(id) and not id.endsWith("@lid"):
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
