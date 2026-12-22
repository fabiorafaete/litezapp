## Contact or group behind a chat: name, digits, saving the contact and adding members.

import winim/lean
import std/[strutils, tables]
import accessibility, wppapi, chat_menu_actions, mentions, contact_rules, new_chat, group_rules, new_group, chat_list,
  saved_contacts, i18n
import chat_access, chat_list_state, chat_list_view, chat_windows, group_state, locked_chats, open_chat_state

type OpenChat = tuple[ok: bool, info: ConversaInfo, idx: int, propria: bool]

proc isInAddressBook(id: string): int8 =
  ## 1 = salvo, 0 = não salvo, -1 = agenda ainda não sincronizada (chat_menu_actions usa a heurística do nome).
  if savedNames.len == 0: -1'i8
  elif findName(savedNames, id).len > 0: 1'i8
  else: 0'i8

proc chatInfoOf*(idx: int): ConversaInfo =
  ## Estado da conversa na posição `idx` de chats, lido só da memória da tela (sem rede).
  var totalFix = 0
  for c in chats:
    if c.pinned: inc totalFix
  let c = chats[idx]
  ConversaInfo(id: c.id, nome: c.name, grupo: c.isGroup, arquivada: c.archived, silenciadaAte: c.mutedUntil,
               fixada: c.pinned, totalFixadas: totalFix, grupoFlags: c.groupFlags,
               salvoAgenda: isInAddressBook(c.id), trancada: c.locked, unread: c.unread > 0,
               inCommunity: c.communityKind.len > 0,
               comunidade: c.communityKind == COMMUNITY_ANNOUNCEMENTS)

proc openChatSnapshot*(): OpenChat =
  ## Estado da conversa aberta para o cabeçalho. `idx` = posição em chats, ou -1 (contato sem conversa na
  ## lista). ok = false (e aviso falado) quando não há conversa aberta.
  if openChatId.len == 0:
    falar(t("Abra uma conversa primeiro.", "Open a chat first.", "Abre un chat primero."))
    return
  result.ok = true
  result.idx = chats.find(openChatId)
  result.info = if result.idx >= 0: chatInfoOf(result.idx)
                else: ConversaInfo(id: openChatId, nome: openChatName, grupo: isGroupId(openChatId),
                                   salvoAgenda: isInAddressBook(openChatId))
  result.propria = openChatIsOwn or isOwnChat(openChatId)

proc chatDigits*(id, nome: string, idx: int): string =
  ## Telefone (só dígitos, com DDI) de uma conversa 1:1: do id, do cache da lista, do mapa @lid ou do nome.
  result = digitosTelefone(id)
  if result.len < 8 and idx >= 0 and idx < chats.len and chats[idx].phone.len >= 8:
    result = chats[idx].phone
  if result.len < 8:
    result = lidPhones.getOrDefault(normalizarJidContato(id))
  if result.len < 8 and pareceTelefone(nome):
    let nv = normalizarNumeroContato(nome)
    if nv.ok and nv.digitos.len >= 8: result = nv.digitos
  if result.len < 8: result = ""

proc chatProfileName*(info: ConversaInfo): string =
  ## Nome público (do perfil) de quem não está salvo, sem "~"; vazio se só houver o número.
  # Os mapas guardam "Ana", "~Ana" ou já "+55 11 99999-0000 ~Ana" (membro de grupo): perfilDoNome lê todos.
  for nome in [info.nome, findName(knownNames, info.id),
               findName(openChatNames, info.id)]:
    result = perfilDoNome(nome)
    if result.len > 0: return

proc openAddContact*(info: ConversaInfo, idx: int, nome = "", numero = "") =
  ## "Adicionar aos contatos": mesmo diálogo de Nova conversa, direto em "Novo contato", já com número e nome.
  ## `nome` e `numero` (contato recebido numa mensagem) valem no lugar dos da conversa.
  let numDig = chatDigits(info.id, info.nome, idx)
  let numIni = if numero.len > 0: numero
               elif numDig.len >= 8: "+" & numDig
               else: ""
  abrirNovaConversaDialogo(
    hwndChatParent, hChatFont, addressBook, nil,
    proc (idAnt, jid, nomeCompleto: string) =
      saveContactLocally(idAnt, jid, nomeCompleto)
      let chAlvo = chaveCanonicaContato(jid)
      for c in chats.mitems:
        if c.id == jid or c.id == info.id or (chAlvo.len > 0 and chaveCanonicaContato(c.id) == chAlvo):
          c.name = nomeCompleto
          c.searchName = normalizarBusca(nomeCompleto)
      mergeMyContactsIntoChats(),
    nil,
    ddiPadrao = ddiPadraoDeIds(myContacts),
    diretoNovoContato = true,
    numeroInicialDireto = numIni,
    nomePerfilDireto = (if nome.len > 0: nome else: chatProfileName(info))
  )

proc addMembersToGroup*(info: ConversaInfo) =
  ## Escolhe contatos (pesquisa e marcação, o mesmo seletor do Novo grupo) e pede ao servidor para adicioná-los.
  var itens: seq[ItemMarcavel]
  for c in chats:
    if c.id.endsWith("@c.us") and (not c.locked or mayShowLocked()):
      let numero = c.id.split('@')[0]
      itens.add itemMarcavel(numero, c.name, numero)
  if itens.len == 0:
    falar(t("Nenhum contato disponível.", "No contact available.", "Ningún contacto disponible."))
    return
  adicionarMembros(info, escolherVarios(hwndChatParent, t("Adicionar membros a ", "Add members to ", "Añadir miembros a ") & info.nome, t("Contatos", "Contacts", "Contactos"), t("Adicionar", "Add", "Añadir"),
                                        itens, erroMembrosNovoGrupo))
