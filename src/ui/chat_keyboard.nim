## Keyboard of the chat screen: tries each handler in order.

import winim/lean
import chat_windows, key_press, keys_common, keys_conversation, keys_messages, keys_navigation,
  link_video_player, media_playback, open_chat_state

template tryKey(handler: KeyOutcome) =
  ## Runs one handler and leaves handleChatKey unless the key is not for it.
  case handler
  of keyHandled: return true
  of keyPassThrough: return false
  of keyNotMine: discard

proc handleChatKey*(msg: MSG, foco: HWND): bool =
  ## Keyboard of the chat screen. Returns true when the main loop must drop the message.
  ## The order matters: the first handler that takes the key wins, and several handlers share the same keys.

  # 1. Every message, not only key presses.
  tryKey swallowHandledChars(msg, foco)
  tryKey closeMentionsWhenCaretLeaves(msg, foco)
  tryKey swallowHeaderContextMenu(msg, foco)

  if msg.message notin [WM_KEYDOWN.UINT, WM_SYSKEYDOWN.UINT]: return false
  if foco == hwndMessageList and messageOfRow.len > 0:   # the list was used: from now on it keeps its place
    historyVisited = true
    unreadOnEntry = 0

  let key = KeyPress(
    wParam: msg.wParam,
    focus: foco,
    ctrl: (GetKeyState(VK_CONTROL) and 0x8000) != 0,
    alt: (GetKeyState(VK_MENU) and 0x8000) != 0,
    shift: (GetKeyState(VK_SHIFT) and 0x8000) != 0,
    repeated: (msg.lParam and (1 shl 30)) != 0)

  # 2. Shortcuts that may use Alt (WM_SYSKEYDOWN).
  tryKey handleTabSwitch(key)
  tryKey handleListShortcuts(key)
  tryKey handleHeaderShortcuts(key)
  tryKey handleMessageShortcuts(key)
  tryKey handleCallMenuAltDown(key)
  if msg.message == WM_SYSKEYDOWN: return false

  # 3. Message list keys that come before everything else.
  tryKey handleArrowToPlayingAudio(key)
  tryKey handleReadOnlyChannelKeys(key)
  tryKey handleDigitReactions(key)

  # 4. Mentions, recording, calls and conversation header.
  tryKey handleMentionSelector(key)
  tryKey handleVoiceRecording(key)
  tryKey handleCallShortcuts(key)
  tryKey handleHeaderControls(key)

  # 5. Tabs, search and chat list.
  tryKey handleTabsDownArrow(key)
  tryKey handleSearchField(key)
  tryKey handleTabActionButton(key)
  tryKey handleChatList(key)
  tryKey handleSearchAndTabNumbers(key)

  # 6. Open conversation.
  tryKey handlePasteInMessageField(key)
  tryKey handleEscape(key)
  tryKey handleEmojiPickerShortcut(key)
  tryKey handleMessageListActions(key)
  tryKey handleFocusComposer(key)
  tryKey handleHistoryNavigation(key)
  tryKey handlePinnedAndCommunityLists(key)
  tryKey handleTabOrder(key)
  tryKey handleAttachmentDelete(key)
  tryKey handleRefresh(key)
  tryKey handleMessageMenuAndDelete(key)

  # 7. Media and audio playback, then Enter and Space.
  if handleMediaKey(key.wParam, key.focus, key.ctrl, key.shift, key.alt): return true
  if handleWebVideoKey(key.wParam, key.focus, key.ctrl, key.shift, key.alt): return true
  tryKey handleAudioPlaybackKeys(key)
  tryKey activateMessage(key)
  tryKey handleActivate(key)

  false
