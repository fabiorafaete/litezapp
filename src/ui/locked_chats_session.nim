## Closes the locked chats that are protected by a PIN: takes them off the screen by the shortcut, when the person leaves
## them, when the window goes away and after some time without use.

import winim/lean
from std/times import epochTime
import accessibility, audio, i18n
import chat_access, chat_list_state, chat_list_view, chat_windows, kept_outgoing, key_press, keys_conversation, locked_chats, main_window_state,
  open_chat_state, shortcut_rules, sync_progress

var
  lastUse = 0.0
  closeLater = false       ## a dialog is open, maybe about the chat itself: closes when it does
  closeLaterIdle = false   ## and the reason was the time without use

proc hideLocked(focusList: bool) =
  var changed = false
  if openChatId.len > 0 and isChatLocked(openChatId):
    if keepUnsent():
      falar(t("O que você não enviou fica guardado até abrir a conversa de novo.",
              "What you did not send is kept until you open the chat again.",
              "Lo que no enviaste queda guardado hasta que abras el chat de nuevo."), false)
    discard leaveOpenChat()
    changed = true
  if lockedMode:
    lockedMode = false
    changed = true
    applyChatFilter(irParaTopo = true)
  # The control that had the focus may be gone. With another program in front, the focus is chosen on the way back.
  if changed and focusList and isWindowActive() and IsWindowEnabled(hwndMain) != 0: discard SetFocus(hwndChatList)

proc closeNow(focusList: bool) {.nimcall.} =
  if IsWindowEnabled(hwndMain) == 0:
    closeLater = true
    return
  closeLater = false
  setClosed()
  hideLocked(focusList)

proc refreshProtection() {.nimcall.} =
  ## The PIN was created or removed, or the row was hidden, in Settings.
  if not mayShowLocked(): hideLocked(false)
  applyChatFilter()

closeVaultHook = closeNow
vaultChanged = refreshProtection

proc hideChatJustLocked*() =
  ## The list arrived: the open chat may have been locked here or on the phone.
  if openChatId.len == 0 or mayShowLocked() or not isChatLocked(openChatId): return
  if IsWindowEnabled(hwndMain) == 0:
    closeLater = true
    return
  hideLocked(true)
  falar(t("A conversa aberta foi trancada e fechou.", "The open chat was locked and closed.",
          "El chat abierto se bloqueó y se cerró."), false)

proc secondsWithoutInput(): float =
  var info = LASTINPUTINFO(cbSize: sizeof(LASTINPUTINFO).UINT)
  if GetLastInputInfo(info.addr) == 0: return 0
  float(GetTickCount() - info.dwTime) / 1000        # unsigned: right also when the counter starts over

proc sayClosedIdle() =
  falar(t("Conversas trancadas fechadas por falta de uso.", "Locked chats closed after some time without use.",
          "Chats bloqueados cerrados por falta de uso."), false)

proc checkLockedChats*() =
  ## Every few seconds. Listening or recording counts as use, and so do the keys typed in LiteZapp and its dialogs.
  if closeLater and IsWindowEnabled(hwndMain) != 0:
    closeLater = false
    let idle = closeLaterIdle
    closeLaterIdle = false
    if vaultOpen():
      closeVault()
      if idle: sayClosedIdle()
    else: hideChatJustLocked()
    return
  if not vaultOpen():
    lastUse = 0
    return
  let now = epochTime()
  if lastUse == 0 or (tocando and not pausado) or voiceState == 1: lastUse = now
  elif isWindowActive(): lastUse = max(lastUse, now - secondsWithoutInput())
  let minutes = minutesToClose()
  if minutes == 0 or now - lastUse < float(minutes * 60): return
  if IsWindowEnabled(hwndMain) == 0:
    closeLater = true
    closeLaterIdle = true
    return
  closeVault()
  sayClosedIdle()

proc handleCloseLocked*(key: KeyPress): KeyOutcome =
  ## Closes them at once, from anywhere in the main window.
  if not key.asks(saCloseLocked) or not (vaultOpen() or lockedMode): return keyNotMine
  if key.repeated: return keyHandled
  if vaultOpen(): closeVault()
  else: hideLocked(true)
  falar(t("Conversas trancadas fechadas.", "Locked chats closed.", "Chats bloqueados cerrados."), false)
  keyHandled
