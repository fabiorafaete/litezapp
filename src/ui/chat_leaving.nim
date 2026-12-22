## Leaving the group, the community or the channel that has the focus. What leaving means is in leave_rules; each
## question belongs to the screen that already asked it.

import winim/lean
import chat_list, chat_menu_actions, leave_rules
import channel_screen, channels_tab, chat_contact, chat_controls, chat_list_menu, chat_list_state, chat_tab_info,
  chat_windows, group_creation, group_state, open_chat_state

proc selectedInList(): ConversaInfo =
  ## Row of the main list; without id when it is not a chat or a channel.
  case tabIndex()
  of TAB_CHATS, TAB_ARCHIVED:
    let i = selectedChatIndex()
    if i >= 0: result = chatInfoOf(i)
  of TAB_CHANNELS:
    let row = SendMessageW(hwndChatList, LB_GETCURSEL, 0, 0).int
    if row in 0 ..< visibleChannels.len and visibleChannels[row] in 0 ..< channelList.len:
      result.id = channelList[visibleChannels[row]].id
  else: discard

proc selectedInCommunity(): ConversaInfo =
  ## Row of "Community groups": the announcements stand for the community. A group the person is not in has flags "0".
  let row = SendMessageW(hwndCommunityList, LB_GETCURSEL, 0, 0).int
  if row notin 0 ..< communityRowMap.len: return
  let i = communityRowMap[row]
  if i < 0: return openChatSnapshot().info
  if i >= communityGroupIds.len: return
  let known = chats.find(communityGroupIds[i])
  if known >= 0: return chatInfoOf(known)
  ConversaInfo(id: communityGroupIds[i], nome: communityGroupNames[i], grupo: true,
               grupoFlags: (if communityJoined[i]: "" else: "0"))

proc chatInFocus*(focus: HWND): ConversaInfo =
  ## The selected row of a list or, from any other point of the open chat, the open chat. Without id outside them.
  if focus == hwndChatList: selectedInList()
  elif focus == hwndCommunityList: selectedInCommunity()
  elif openChatId.len > 0 and focus in messagePanelControls(): openChatSnapshot().info
  else: ConversaInfo()

proc targetOf(info: ConversaInfo): LeaveTarget = leaveTarget(info.id, info.grupoFlags, info.comunidade)

proc canLeave*(info: ConversaInfo): bool =
  ## Whether the person is in it now, so that leaving is possible.
  let target = targetOf(info)
  target.canLeave and (target != ltChannel or channelById(info.id) >= 0)

proc leave*(info: ConversaInfo) =
  ## Asks and leaves.
  case targetOf(info)
  of ltGroup: discard executarAcaoConversa(hwndChatParent, acSairGrupo, info, dsNenhuma, false)
  of ltCommunity:
    let c = chats[chats.find(info.id)]        # `comunidade` is only known for a chat of the list
    discard leaveCommunity(hwndChatParent, c.communityId, if c.communityName.len > 0: c.communityName else: c.name)
  of ltChannel: discard unfollowChannel(hwndChatParent, channelList[channelById(info.id)])
  of ltAlreadyLeft, ltNothing: discard
