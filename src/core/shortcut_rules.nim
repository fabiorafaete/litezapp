## Keyboard shortcuts that the person can change: the commands, their first combinations and what each one accepts.
## No text and no window here. The names are in shortcut_names, the choices are kept by config.

import std/strutils

const
  # Values of RegisterHotKey, also used in config.cfg.
  MOD_KEY_ALT* = 1
  MOD_KEY_CTRL* = 2
  MOD_KEY_SHIFT* = 4
  MOD_KEY_WIN* = 8
  MAX_COMBOS* = 4                        ## shortcuts of the same command

  # Virtual keys of Windows. This module depends on no system.
  KEY_BACK = 0x08
  KEY_TAB = 0x09
  KEY_ENTER = 0x0D
  KEY_PAUSE = 0x13
  KEY_CAPS = 0x14
  KEY_ESCAPE = 0x1B
  KEY_SPACE = 0x20
  KEY_PAGE_UP = 0x21
  KEY_END = 0x23
  KEY_HOME = 0x24
  KEY_LEFT = 0x25
  KEY_UP = 0x26
  KEY_RIGHT = 0x27
  KEY_DOWN = 0x28
  KEY_INSERT = 0x2D
  KEY_DELETE = 0x2E
  KEY_APPS = 0x5D
  KEY_NUMPAD0 = 0x60
  KEY_NUMPAD9 = 0x69
  KEY_F1 = 0x70
  KEY_F4 = 0x73
  KEY_F5 = 0x74
  KEY_F10 = 0x79
  KEY_F11 = 0x7A
  KEY_F24 = 0x87
  KEY_NUM_LOCK = 0x90
  KEY_SCROLL_LOCK = 0x91
  KEY_COMMA = 0xBC
  MODIFIER_KEYS = [0x10, 0x11, 0x12, 0x5B, 0x5C, 0xA0, 0xA1, 0xA2, 0xA3, 0xA4, 0xA5]
  NEVER = [KEY_TAB, KEY_CAPS, KEY_ESCAPE, KEY_INSERT, KEY_APPS, KEY_NUM_LOCK, KEY_SCROLL_LOCK]
    ## used to move, to confirm, to leave or by the screen reader
  TEXT_LETTERS = [ord('A'), ord('C'), ord('V'), ord('X'), ord('Y'), ord('Z')]

type
  KeyCombo* = object
    mods*: int      ## sum of MOD_KEY_*
    key*: int       ## virtual key

  ShortcutAction* = enum
    # From any program.
    saShowWindow, saHideWindow, saAnywhereNewChat, saAnywhereSearch, saAnywhereSettings, saSayUnread, saPlayPause,
    saAnswerCall, saEndCall, saAnywhereMicrophone, saAnywhereCamera,
    # Program.
    saHelp, saSettings, saNewChat, saRefresh, saSearch,
    # Lists and tabs.
    saGoToList, saGoToMessages, saTab1, saTab2, saTab3, saTab4, saTab5, saMarkChat, saMarkAll, saDeleteChat, saClearChat,
    saLeave, saDeleteCall, saClearCalls, saCloseLocked,
    # Open chat.
    saFocusField, saRecordVoice, saEmojis, saComputerAudio, saMoreOptions, saChatDetails, saVoiceCall, saVideoCall,
    # Selected message.
    saReply, saGoToReplied, saMessageInfo, saEditMessage, saCopyMessage, saForward, saTranscribe, saSaveMedia, saMark, saDeleteMessage, saReactionMenu,
    saReact1, saReact2, saReact3, saReact4, saReact5, saReact6, saOldest, saNewest,
    # Voice messages, audio files and videos.
    saFaster, saSlower, saSayPosition, saBack5, saForward5, saBack30, saForward30, saVolumeUp, saVolumeDown,
    # Call.
    saMicrophone, saCamera, saRaiseHand, saApprove, saDeclineWaiting, saApproveAll,
    # Status.
    saStatusReply, saStatusReact, saStatusLike, saStatusViewers, saStatusNext, saStatusPrevious, saStatusReact7, saStatusReact8,
    # Accounts.
    saAccount1, saAccount2, saAccount3, saAccount4, saAccount5, saAccount6, saAccount7, saAccount8, saAccount9

  ShortcutGroup* = enum
    sgAnywhere, sgProgram, sgLists, sgChat, sgMessage, sgPlayback, sgCall, sgStatus, sgAccounts

  Place* = enum     ## where a command listens to the keyboard
    plAnywhere      ## registered in Windows: no other program receives the keys
    plMain          ## the whole main window, text fields included
    plMessages      ## message list
    plChats         ## chat list, where a letter goes to a name
    plCalls         ## the same list in the Calls tab, where each row is a call
    plAudioButton   ## button that records the sound of the computer
    plCall          ## main window, only during a call
    plCallWindow
    plStatus        ## viewing a status
    plNewStatus

  ComboProblem* = enum
    cpNone
    cpNeedsModifier   ## a letter by itself would be typed
    cpReserved        ## moves, edits text or belongs to Windows or the screen reader
    cpWindowsKey      ## the Windows key only works from any program

  Shortcuts* = array[ShortcutAction, seq[KeyCombo]]

const
  LASTING* = {saShowWindow .. saPlayPause}     ## work all the time; the other ones of plAnywhere, only during a call
  REACTIONS* = [saReact1, saReact2, saReact3, saReact4, saReact5, saReact6, saStatusReact7, saStatusReact8]
  TABS* = [saTab1, saTab2, saTab3, saTab4, saTab5]
  LASTING_PREFIX* = "global_shortcut."         ## a single account can own these: see accounts.copySettings

  NAMES: array[saShowWindow .. saStatusReact8, string] = [     ## in config.cfg
    "show_window", "hide_window", "new_chat", "search", "settings", "say_unread", "play_pause",
    "answer_call", "end_call", "call_microphone", "call_camera",
    "help", "settings", "new_chat", "refresh", "search",
    "go_to_list", "go_to_messages", "tab_1", "tab_2", "tab_3", "tab_4", "tab_5", "mark_chat", "mark_all", "delete_chat", "clear_chat",
    "leave", "delete_call", "clear_calls", "close_locked_chats",
    "message_field", "record_voice", "emojis", "computer_audio", "more_options", "chat_details", "voice_call", "video_call",
    "reply", "go_to_replied", "message_info", "edit_message", "copy_message", "forward", "transcribe", "save_media", "mark_message", "delete_message",
    "reaction_menu", "reaction_1", "reaction_2", "reaction_3", "reaction_4", "reaction_5", "reaction_6",
    "oldest_message", "newest_message",
    "faster", "slower", "say_position", "back_5", "forward_5", "back_30", "forward_30", "volume_up", "volume_down",
    "microphone", "camera", "raise_hand", "approve", "decline_waiting", "approve_all",
    "status_reply", "status_react", "status_like", "status_viewers", "status_next", "status_previous",
    "reaction_7", "reaction_8"]

func combo*(mods, key: int): KeyCombo = KeyCombo(mods: mods, key: key)
func ctrl(key: int): KeyCombo = combo(MOD_KEY_CTRL, key)
func alt(key: int): KeyCombo = combo(MOD_KEY_ALT, key)
func shift(key: int): KeyCombo = combo(MOD_KEY_SHIFT, key)
func ctrlShift(key: int): KeyCombo = combo(MOD_KEY_CTRL or MOD_KEY_SHIFT, key)
func altShift(key: int): KeyCombo = combo(MOD_KEY_ALT or MOD_KEY_SHIFT, key)
func plain(key: int): KeyCombo = combo(0, key)

func name(a: ShortcutAction): string =
  if a >= saAccount1: "account_" & $(a.ord - saAccount1.ord + 1) else: NAMES[a]

func groupOf*(a: ShortcutAction): ShortcutGroup =
  case a
  of saShowWindow .. saAnywhereCamera: sgAnywhere
  of saHelp .. saSearch: sgProgram
  of saGoToList .. saCloseLocked: sgLists
  of saFocusField .. saVideoCall: sgChat
  of saReply .. saNewest: sgMessage
  of saFaster .. saVolumeDown: sgPlayback
  of saMicrophone .. saApproveAll: sgCall
  of saStatusReply .. saStatusReact8: sgStatus
  of saAccount1 .. saAccount9: sgAccounts

func placesOf*(a: ShortcutAction): set[Place] =
  case a
  of saFocusField: {plMessages}
  of saMarkChat: {plChats, plCalls}
  of saMarkAll: {plChats, plCalls, plMessages}
  of saDeleteChat: {plChats}
  of saClearChat: {plChats, plMessages}
  of saDeleteCall, saClearCalls: {plCalls}
  of saRecordVoice: {plMain, plStatus, plNewStatus}
  of saEmojis: {plMain, plNewStatus}
  of saComputerAudio: {plAudioButton, plNewStatus}
  of saReact1 .. saReact6, saSayPosition: {plMessages, plStatus}
  of saMicrophone, saCamera: {plCall, plCallWindow}
  else:
    case groupOf(a)
    of sgAnywhere: {plAnywhere}
    of sgProgram, sgLists, sgChat, sgAccounts: {plMain}
    of sgMessage, sgPlayback: {plMessages}
    of sgCall: {plCallWindow}
    of sgStatus: {plStatus}

func worksAnywhere*(a: ShortcutAction): bool = groupOf(a) == sgAnywhere

func firstCombos*(a: ShortcutAction): seq[KeyCombo] =
  ## The shortcuts of who never changed them.
  case a
  of LASTING, saAnywhereCamera: @[]
  # Two keys besides the letter: Alt+A and Alt+R alone took the shortcuts of every other program during a call.
  of saAnswerCall: @[altShift(ord('A'))]
  of saEndCall: @[altShift(ord('R'))]
  of saAnywhereMicrophone: @[ctrlShift(ord('D'))]
  of saHelp: @[plain(KEY_F1)]
  of saSettings: @[ctrl(KEY_COMMA)]
  of saNewChat: @[ctrl(ord('N'))]
  of saRefresh: @[plain(KEY_F5)]
  of saSearch: @[ctrl(ord('F'))]
  of saGoToList: @[alt(ord('1'))]
  of saGoToMessages: @[alt(ord('2'))]
  of saTab1 .. saTab5: @[ctrl(ord('1') + a.ord - saTab1.ord)]
  of saMarkChat: @[ctrl(KEY_SPACE)]
  of saMarkAll: @[ctrl(ord('A'))]
  of saDeleteChat, saDeleteCall: @[plain(KEY_DELETE)]
  of saClearChat: @[shift(KEY_DELETE)]
  of saLeave: @[alt(ord('S'))]
  of saClearCalls: @[ctrlShift(KEY_DELETE)]
  of saCloseLocked: @[ctrlShift(ord('K'))]
  of saFocusField: @[plain(ord('E'))]
  of saRecordVoice: @[ctrl(ord('R'))]
  of saEmojis: @[ctrlShift(ord('E'))]
  of saComputerAudio: @[ctrlShift(ord('R'))]
  of saMoreOptions: @[alt(ord('M'))]
  of saChatDetails: @[ctrl(ord('I'))]
  of saVoiceCall: @[ctrl(ord('L'))]
  of saVideoCall: @[ctrlShift(ord('L'))]
  of saReply: @[alt(ord('R')), plain(ord('R'))]
  of saGoToReplied: @[altShift(ord('Q'))]
  of saMessageInfo: @[alt(KEY_ENTER)]
  of saEditMessage: @[alt(ord('E'))]
  of saCopyMessage: @[ctrl(ord('C'))]
  of saForward: @[ctrl(ord('E'))]
  of saTranscribe: @[ctrl(ord('T'))]
  of saSaveMedia: @[ctrl(ord('S'))]
  of saMark: @[plain(ord('M')), ctrl(KEY_SPACE)]
  of saDeleteMessage: @[plain(KEY_DELETE)]
  of saReactionMenu: @[ctrlShift(ord('R'))]
  of saReact1 .. saReact6: @[plain(ord('1') + a.ord - saReact1.ord)]
  of saOldest: @[ctrl(KEY_HOME)]
  of saNewest: @[ctrl(KEY_END)]
  of saFaster: @[plain(ord('V'))]
  of saSlower: @[shift(ord('V'))]
  of saSayPosition: @[plain(ord('T'))]
  of saBack5: @[shift(KEY_LEFT)]
  of saForward5: @[shift(KEY_RIGHT)]
  of saBack30: @[ctrlShift(KEY_LEFT)]
  of saForward30: @[ctrlShift(KEY_RIGHT)]
  of saVolumeUp: @[ctrl(KEY_UP)]
  of saVolumeDown: @[ctrl(KEY_DOWN)]
  of saMicrophone: @[ctrl(ord('D'))]
  of saCamera: @[ctrl(ord('E'))]
  of saRaiseHand: @[ctrl(ord('H'))]
  of saApprove: @[ctrl(ord('A'))]
  of saDeclineWaiting: @[ctrl(ord('R'))]
  of saApproveAll: @[ctrlShift(ord('A'))]
  of saStatusReply: @[plain(ord('R'))]
  of saStatusReact: @[alt(ord('R'))]
  of saStatusLike: @[plain(ord('L'))]
  of saStatusViewers: @[alt(ord('V'))]
  of saStatusNext: @[plain(ord('N'))]
  of saStatusPrevious: @[plain(ord('P'))]
  of saStatusReact7: @[plain(ord('7'))]
  of saStatusReact8: @[plain(ord('8'))]
  of saAccount1 .. saAccount9: @[ctrlShift(ord('1') + a.ord - saAccount1.ord)]

func firstShortcuts*(): Shortcuts =
  for a in ShortcutAction: result[a] = firstCombos(a)

func settingKey*(a: ShortcutAction): string =
  ## Name of the line in config.cfg.
  if a == saShowWindow: "show_shortcut"           # the one that already existed
  elif a in LASTING: LASTING_PREFIX & name(a)
  elif a.worksAnywhere: "shortcut.anywhere." & name(a)
  else: "shortcut." & name(a)

func fallback*(a: ShortcutAction): KeyCombo =
  ## Used when another program already owns every shortcut of the call command. key 0 = none.
  const THREE = MOD_KEY_CTRL or MOD_KEY_ALT or MOD_KEY_SHIFT
  case a
  of saAnswerCall: combo(THREE, ord('A'))
  of saEndCall: combo(THREE, ord('R'))
  of saAnywhereMicrophone: ctrlShift(KEY_F11)
  else: KeyCombo()

func isModifierKey*(key: int): bool = key in MODIFIER_KEYS

func pressedCombo*(key: int, ctrl, alt, shift: bool): KeyCombo =
  ## What was pressed inside the program. The numbers of the numeric keypad are the same as the others, except with
  ## Alt, where they type a character.
  result.key = if key in KEY_NUMPAD0 .. KEY_NUMPAD9 and not alt: ord('0') + key - KEY_NUMPAD0 else: key
  if ctrl: result.mods = result.mods or MOD_KEY_CTRL
  if alt: result.mods = result.mods or MOD_KEY_ALT
  if shift: result.mods = result.mods or MOD_KEY_SHIFT

func comboProblem*(a: ShortcutAction, c: KeyCombo): ComboProblem =
  ## Whether the command can use the combination.
  let key = c.key
  let places = placesOf(a)
  let hasAlt = (c.mods and MOD_KEY_ALT) != 0
  let hasCtrl = (c.mods and MOD_KEY_CTRL) != 0
  let hasWin = (c.mods and MOD_KEY_WIN) != 0
  let moves = key in KEY_PAGE_UP .. KEY_DOWN
  if key notin 1 .. 254 or key in NEVER or isModifierKey(key): return cpReserved
  if hasWin and plAnywhere notin places: return cpWindowsKey
  if key == KEY_ENTER and not hasAlt: return cpReserved     # opens, sends and makes new lines; Alt+Enter is free
  if key == KEY_SPACE and c.mods in [0, MOD_KEY_SHIFT, MOD_KEY_ALT]: return cpReserved
  if key == KEY_F4 and hasAlt: return cpReserved
  if key == KEY_F10 and c.mods in [0, MOD_KEY_SHIFT]: return cpReserved      # menu bar and context menu
  if key == KEY_DELETE and hasAlt and hasCtrl: return cpReserved
  if places * {plMessages, plChats, plCalls} != {} and c.mods == MOD_KEY_SHIFT and key in [KEY_UP, KEY_DOWN, KEY_HOME, KEY_END]:
    return cpReserved                          # marks a range
  if places <= {plMessages, plStatus, plChats, plCalls}:      # no text is typed there
    if c.mods == 0 and moves: return cpReserved
    # In the chat list a key by itself goes to a name; Delete types nothing.
    let typed = c.mods in [0, MOD_KEY_SHIFT] and key notin KEY_F1 .. KEY_F24 and key != KEY_DELETE and not moves
    return if places * {plChats, plCalls} != {} and typed: cpNeedsModifier else: cpNone
  if (moves or key in [KEY_BACK, KEY_DELETE]) and not hasAlt and not hasWin: return cpReserved
  if places != {plCallWindow} and c.mods == MOD_KEY_CTRL and key in TEXT_LETTERS: return cpReserved
  if c.mods in [0, MOD_KEY_SHIFT] and key notin KEY_F1 .. KEY_F24 and key != KEY_PAUSE: return cpNeedsModifier
  cpNone

func wholePlaces(a: ShortcutAction): set[Place] =
  result = placesOf(a)
  if plMain in result: result = result + {plMessages, plChats, plCalls, plAudioButton, plCall}

func sharePlace(a, b: ShortcutAction): bool =
  ## Whether the two commands can listen at the same time. The ones of a call do not compete with the message list:
  ## during the call they come first.
  a.worksAnywhere or b.worksAnywhere or wholePlaces(a) * wholePlaces(b) != {}

func ownersOf*(all: Shortcuts, a: ShortcutAction, c: KeyCombo): seq[ShortcutAction] =
  ## Other commands that would answer to the same combination.
  for other in ShortcutAction:
    if other != a and c in all[other] and sharePlace(a, other): result.add other

proc give*(all: var Shortcuts, a: ShortcutAction, c: KeyCombo, replacing = KeyCombo()) =
  ## The combination goes to the command, in the place of `replacing` or after the ones it has, and leaves its owners.
  for owner in all.ownersOf(a, c):
    all[owner].delete(all[owner].find(c))
  let old = all[a].find(replacing)
  let same = all[a].find(c)
  if same >= 0:
    if old >= 0 and old != same: all[a].delete(old)
  elif old >= 0: all[a][old] = c
  elif all[a].len < MAX_COMBOS: all[a].add c

proc giveFirst*(all: var Shortcuts, a: ShortcutAction) =
  ## Back to the first combinations of the command, which leave whoever has them now.
  all[a] = @[]
  for c in firstCombos(a): all.give(a, c)

func combosToText*(combos: seq[KeyCombo]): string =
  for c in combos:
    if result.len > 0: result.add ";"
    result.add $c.mods & "," & $c.key

func textToCombos*(text: string): seq[KeyCombo] =
  ## What cannot be read is left out.
  for part in text.split(';'):
    let numbers = part.split(',')
    if numbers.len != 2: continue
    try:
      let c = combo(parseInt(numbers[0].strip()) and 0x0F, parseInt(numbers[1].strip()))
      if c.key in 1 .. 254 and c notin result and result.len < MAX_COMBOS: result.add c
    except ValueError: discard

proc readShortcut*(all: var Shortcuts, key, value: string, chosen: var set[ShortcutAction]) =
  ## One line of config.cfg; ignores the lines that are not a shortcut. `chosen` gets the commands that were read.
  for a in ShortcutAction:
    if settingKey(a) == key:
      let combos = textToCombos(value)
      if combos.len > 0 or value.strip().len == 0:       # empty = removed by the person
        all[a] = combos
        chosen.incl a
      return

proc readShortcut*(all: var Shortcuts, key, value: string) =
  var chosen: set[ShortcutAction]
  all.readShortcut(key, value, chosen)

proc keepChosen*(all: var Shortcuts, chosen: set[ShortcutAction]) =
  ## A new version may give a command a combination that the person had already given to another one. The choice of
  ## the person wins, and the new command stays without it.
  for a in ShortcutAction:
    if a in chosen: continue
    for c in firstCombos(a):
      for owner in all.ownersOf(a, c):
        if owner in chosen and c in all[owner] and c in all[a]: all[a].delete(all[a].find(c))
