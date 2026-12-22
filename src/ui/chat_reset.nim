## Clears the chat screen when the session ends.

import winim/lean
import std/[tables, sets]
import winutil, wppapi, audio, message_tools, attachments, group_rules, status_data, status_player, chat_list, calls_tab,
  locked_chats, saved_contacts, i18n
import chat_controls, chat_layout, chat_list_state, chat_tab_info, chat_tabs, chat_windows, group_state, kept_outgoing,
  link_video_rows, media_state, mention_state, message_rows, open_chat_state, message_typing, saved_drafts, voice_playback,
  voice_recording

proc clearChatState*() =
  liberarLeituraLocal()    # chamado no fim do logout (EV_DESCONECTADO): o banco novo já existe
  forgetCalls()
  awaitingDownloadId = ""
  pararReproducao()
  stopChatMedia()
  discardVoice(false, false)
  forgetUnsent()
  leaveSendMode(false)
  closeMentionPicker(false)
  openChatId = ""
  openChatIsOwn = false
  myContacts.clear()
  groupMembersCache.clear()
  groupAdminCache.clear()
  openGroupMembers.setLen(0)
  openGroupIAmAdmin = false
  openGroupMeta = MetaGrupoUI()
  groupMetaCache.clear()
  activeMentions.setLen(0)
  draftMentionsBeforeEdit.setLen(0)
  forgetDrafts()
  knownNames.clear()
  loadSavedContacts("")
  lidPhones.clear()
  museAvailable = false
  openChatNames.clear()
  communityNotices = false
  chatAdminsOnly = false
  openCommunityParent = ""
  communityAdmin = ""
  communityCache.clear()
  limparFila()
  resetHistory()
  messagePanelOpen = false
  outgoingRows.setLen(0)
  nextOutgoingMeta.setLen(0)
  replyMeta = ("", "", "", false)
  mediaProgress.clear()
  awaitingTranscriptAudio.clear()
  automaticTranscripts.clear()
  fecharJanelaStatus()
  resetStatusData()
  if hwndChatHeader != 0: setWinText(hwndChatHeader, tabNames()[TAB_CHATS])
  setSearchLabel(currentSearchLabel())
  lastMessagesPayload = ""
  chats.setLen(0)
  lockedMode = false
  chatMarks.setLen(0)
  forgetVault()
  setSecretCode("")              # the next account must not inherit this one's code
  visibleChats.setLen(0)
  chatRowIds.setLen(0)
  chatRowTexts.setLen(0)
  searchIds.setLen(0)
  discard SendMessageW(hwndTabs, TABM_SET_SEL, 0, 0)
  checkFilter(FILTER_ALL)
  lastListKey = currentListKey()
  setWinText(hwndEditSearch, "")
  shownMessages.setLen(0)
  messageOfRow.setLen(0)
  screenRows.setLen(0)
  forgetVideoTitles()
  discard SendMessageW(hwndChatList, LB_RESETCONTENT, 0, 0)
  listaAdicionar(hwndChatList, t("Carregando...", "Loading...", "Cargando..."))
  showListNotice(t("Carregando...", "Loading...", "Cargando..."))
  fixadasChat.setLen(0)
  favoritas.clear()
  refreshPinnedUi()
