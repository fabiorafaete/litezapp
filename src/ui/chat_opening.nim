## Opens a chat.

import winim/lean
import std/[strutils, tables]
import wppapi, audio, message_tools, mentions, contact_rules, group_rules, group_actions, meta_ai_rules, chat_list,
  saved_contacts, i18n
import chat_access, chat_header, chat_layout, chat_list_state, chat_windows, community_groups_list,
  group_state, kept_outgoing, locked_chats, media_state, mention_picker, mention_state, message_history, message_rows, open_chat_state,
  message_typing, saved_drafts, voice_playback, voice_recording

proc loadLocalHistory*()

proc openChat*(id, nome: string): bool {.discardable.} =
  ## false = it is a locked chat and the person did not type the PIN: the screen stays as it was.
  ## Abre uma conversa (da lista ou a partir de uma mensagem de grupo). Conversa particular com quem não está
  ## salvo: o título é o número e o perfil ("~Nome") fica como dado secundário do cabeçalho.
  if isChatLocked(id) and not mayOpenLockedChat(hwndChatParent): return false
  result = true
  if not lockedMode and not isChatLocked(id): setClosed()    # left the locked chat: the next one asks for the PIN again
  if id != newChatReturnFocus.chat: newChatReturnFocus = ("", "", "", "", HWND(0))   # foi para outra conversa
  leaveSendMode(false)
  closeMentionPicker(false)
  saveDraft()
  loadDrafts()
  storeDrafts()
  activeMentions.setLen(0)
  awaitingDownloadId = ""
  pararReproducao()
  stopChatMedia()
  discardVoice(false, false)
  resetHistory()
  openChatId = id
  openChatName = nome
  block naoLidas:
    let ix = chats.find(id)
    unreadOnEntry = if ix >= 0: chats[ix].unread else: 0
    unreadToPlace = unreadOnEntry
  historyVisited = false
  if not isGroupId(id):
    # Nome que veio de um grupo ("+55 11 99999-9999 ~Ana"): mostra só "~Ana" e guarda o número para os Dados.
    let ident = lerNome(nome)
    openChatName = nomeParaMostrar(nome)
    let jLid = if id.endsWith("@lid"): normalizarJidContato(id) else: ""
    if jLid.len > 0 and ident.fone.len > 0 and jLid notin lidPhones:
      lidPhones[jLid] = digitosTelefone(ident.fone)
    let ix = chats.find(id)
    if soNumero(openChatName) and ix >= 0 and chats[ix].name.len > 0:
      openChatName = chats[ix].name      # a lista já pode saber o nome
  block comunidade:
    let ix = chats.find(id)
    let chat = if ix >= 0: chats[ix] else: Chat(id: id)
    let paiCom = chat.communityId
    openCommunityName = chat.communityName
    communityNotices = chat.communityKind == COMMUNITY_ANNOUNCEMENTS and paiCom.len > 0
    chatAdminsOnly = communityNotices or (chat.communityKind == COMMUNITY_GROUP and chat.adminsOnly) or
                  (chat.isGroup and groupMetaCache.getOrDefault(id).soAdminsEnviam)   # "only admins send" group
    communityRowMap.setLen(0)
    openCommunityParent = if communityNotices: paiCom else: ""
    communityAdmin = ""
    communityReadAnnounced = false
    communityGroupIds.setLen(0)
    communityGroupNames.setLen(0)
    communityJoined.setLen(0)
    communityRequested.setLen(0)
    if chatAdminsOnly and communityCache.hasKey(id): loadCommunity(communityCache[id], id)
    elif chatAdminsOnly and not communityNotices and groupMembersCache.getOrDefault(id, @[]).len > 0:
      communityAdmin = if groupAdminCache.getOrDefault(id, false): "1" else: "0"   # já se sabe se sou admin
  fixadasChat.setLen(0)
  pinnedEvents = 0
  refreshPinnedUi()
  shownMessages.setLen(0)
  messageOfRow.setLen(0)
  lastMessagesPayload = ""
  firstMessageLoad = true
  awaitingFirstPayload = true

  let rascunho = drafts.getOrDefault(openChatId, "")
  activeMentions = draftMentions.getOrDefault(openChatId, @[])
  sincronizarMencoesNoTexto(activeMentions, rascunho)
  setEditTextSilently(rascunho)
  chatSearchTerm = ""
  chatSearchLastId = ""
  if isGroupId(openChatId):
    openGroupMembers = groupMembersCache.getOrDefault(openChatId, @[])
    openGroupIAmAdmin = groupAdminCache.getOrDefault(openChatId, false)
    openGroupMeta = groupMetaCache.getOrDefault(openChatId)
  else:
    openGroupMembers.setLen(0)
    openGroupIAmAdmin = false
    openGroupMeta = MetaGrupoUI()
  rebuildOpenChatNames()

  # O histórico local não é montado aqui. Num grupo, dezenas de linhas na lista visível fazem o NVDA
  # tratar cada item na hora e a interface só volta a falar depois de vários segundos. O foco vai
  # para o campo primeiro; a carga entra na fila (WM_LOAD_HISTORY) e a lista fica oculta enquanto enche.
  showListNotice(t("Carregando...", "Loading...", "Cargando..."))

  showMessagePanel(true)
  refreshPlayButton()
  openChatIsOwn = isOwnChat(openChatId)
  openContactStatus = ""
  typingInOpenChat = ""
  refreshHeaderText()
  refreshCommunityUi()
  if chatAdminsOnly: enviarComando(CMD_COMUNIDADE, openChatId & SEP_CAMPO & (if communityNotices: openCommunityParent else: openChatId))

  enviarComando(CMD_ABRIR, openChatId & SEP_CAMPO &
    (if isGroupId(openChatId): "1" else: "0") & SEP_CAMPO & openChatName)
  enviarComando(CMD_PRESENCA, openChatId)
  if not isGroupId(openChatId) and not openChatIsOwn and not ehRoboWhatsApp(openChatId) and
     not infoContato(openChatId).recadoCarregado:
    pedirInfoContato(openChatId)   # recado e grupos em comum, em segundo plano (depois da presença)
  enviarComando(CMD_LISTAR_FIXADAS, openChatId & SEP_CAMPO & (if isGroupId(openChatId): "1" else: "0"))

  restoreUnsent()
  # Campo primeiro, para digitar na hora. Shift+Tab cai no histórico, na linha das não lidas.
  if isReadOnlyChat():
    loadLocalHistory()    # before the focus: filled later, the screen reader read an old message before the newest one
    goToLastMessage()
    announceReadOnly()
  else:
    focusComposer()
  if hwndChatParent != 0: discard PostMessageW(hwndChatParent, UINT(WM_LOAD_HISTORY), 0, 0)

proc loadLocalHistory*() =
  ## Chamado depois que a abertura já devolveu o foco. Se o thread já mandou as mensagens, não substitui.
  sayRestored()
  if openChatId.len == 0 or lastMessagesPayload.len > 0: return
  let id = openChatId
  let local = payloadMsgsLocal(id, max(MESSAGES_PER_PAGE, min(unreadToPlace + 10, 300)))
  if openChatId != id or lastMessagesPayload.len > 0: return
  if local.len > 0: fillMessages(local)
  elif messageOfRow.len == 0:
    showListNotice(t("Carregando...", "Loading...", "Cargando..."))
