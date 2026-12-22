## Chats marked in the list, to do the same thing to all of them. The rules are in list_marks and chat_batches.

import winim/lean
import std/[sequtils, strutils, times]
import accessibility, wppapi, chat_list, list_marks, chat_batches, chat_menu_actions, chat_menus, i18n
import chat_list_state, chat_list_view, chat_tab_info, chat_windows

proc currentRow(): int = SendMessageW(hwndChatList, LB_GETCURSEL, 0, 0).int

proc marksWorkHere(): bool =
  if tabIndex() in [TAB_CHATS, TAB_ARCHIVED]: return true
  falar(t("Aqui não dá para selecionar várias.", "You can't select several here.", "Aquí no se pueden seleccionar varios."))

proc markableRows(): seq[string] =
  ## Id of each chat; empty in the rows that are not a chat (the locked chats, a contact without a chat).
  for i, row in visibleChats:
    result.add(if row in 0 ..< chats.len and i < chatRowIds.len: chatRowIds[i] else: "")

proc markedText(): string =
  if chatMarks.len == 0: t("nenhuma conversa selecionada.", "no chats selected.", "ningún chat seleccionado.")
  elif chatMarks.len == 1: t("1 conversa selecionada.", "1 chat selected.", "1 chat seleccionado.")
  else: $chatMarks.len & t(" conversas selecionadas.", " chats selected.", " chats seleccionados.")

proc markFocusedChat*() =
  if not marksWorkHere(): return
  let rows = markableRows()
  let row = currentRow()
  if row notin 0 .. rows.high or rows[row].len == 0:
    falar(t("Só conversas podem ser selecionadas.", "Only chats can be selected.", "Solo se pueden seleccionar chats."))
    return
  chatRange = MarkRange()
  let marked = chatMarks.toggleMark(rows[row])
  applyChatFilter()
  falar((if marked: t("Selecionada, ", "Selected, ", "Seleccionado, ") else: t("Desmarcada, ", "Unselected, ", "Desmarcado, ")) & markedText())

proc markAllChats*() =
  if not marksWorkHere(): return
  chatRange = MarkRange()
  discard chatMarks.markAll(markableRows())
  applyChatFilter()
  falar(markedText())

proc extendChatMarks*(target: int) =
  ## Shift with an arrow, Home or End: goes to the row and marks everything from where it started. The row is written
  ## before the selection arrives, so that the screen reader reads it as selected.
  let rows = markableRows()
  let row = currentRow()
  let goal = max(0, min(target, rows.high))
  if row notin 0 .. rows.high or goal == row: return
  chatMarks.extendMarks(chatRange, rows, row, goal)
  applyChatFilter(manterId = chatRowIds[goal])
  falar(markedText(), false)

proc clearChatMarks*() =
  chatMarks.setLen(0)
  chatRange = MarkRange()
  applyChatFilter()

proc cancelChatMarks*() =
  clearChatMarks()
  falar(t("Seleção cancelada.", "Selection canceled.", "Selección cancelada."))

# ------------------------------------------------------------------ acting on the marked chats

proc markedChats(): seq[Chat] = chats.filterIt(it.id in chatMarks)

proc showAtOnce(action: ChatsAction, targets: seq[string], mutedUntil: int64) =
  ## The list changes now; the core sends the same state right after, or the earlier one if it refuses.
  lastChatsPayload = ""
  for c in chats.mitems:
    if c.id notin targets: continue
    case action
    of caArchive:
      c.archived = true
      c.pinned = false
    of caUnarchive: c.archived = false
    of caPin: c.pinned = true
    of caUnpin: c.pinned = false
    of caMute, caUnmute: c.mutedUntil = mutedUntil
    of caLock: c.locked = true
    of caUnlock: c.locked = false
    else: discard       # the list answers when WhatsApp accepts
    rebuildChatRow(c)

proc runMarkedAction*(action: ChatsAction, duration = dsNenhuma) =
  ## Does the action to every marked chat that it changes, asking first when messages are lost.
  if action == caNone: return
  let now = int64(epochTime())
  let targets = targetsOf(action, markedChats(), now)      # the list may have changed while the menu was open
  if targets.len == 0:
    falar(if action == caDelete:
            t("Para apagar um grupo, saia dele primeiro.", "To delete a group, leave it first.", "Para eliminar un grupo, sal de él primero.")
          else: t("Nada a mudar.", "Nothing to change.", "Nada que cambiar."))
    return
  let mutedUntil = if action == caMute: silencioAte(duration) else: 0'i64
  var withMedia = false
  case action
  of caPin:
    let problem = pinProblem(chats.countIt(it.pinned), targets.len)
    if problem.len > 0:
      falar(problem)
      return
  of caClear, caDelete:
    if not perguntarLimpar(hwndChatParent, "", withMedia, apagar = action == caDelete, count = targets.len,
                           gruposMantidos = chatMarks.len - targets.len): return
    falar(t("Aguarde.", "Please wait.", "Espera."))
  else: discard

  let ids = targets.join(",")
  proc send(command: int, value: string) = enviarComando(command, ids & SEP_CAMPO & "0" & SEP_CAMPO & value)
  case action
  of caArchive, caUnarchive: send(CMD_ARQUIVAR, $ord(action == caArchive))
  of caPin, caUnpin: send(CMD_FIXAR_CONVERSA, $ord(action == caPin))
  of caMute, caUnmute: send(CMD_SILENCIAR, $mutedUntil)
  of caRead, caUnread: enviarComando(CMD_MARK_READ, $ord(action == caRead) & SEP_CAMPO & ids)
  of caLock, caUnlock: enviarComando(CMD_TRANCAR_CONVERSA, ids & SEP_CAMPO & $ord(action == caLock))
  of caClear: send(CMD_LIMPAR_CONVERSA, $ord(withMedia))
  of caDelete: send(CMD_APAGAR_CONVERSA, $ord(withMedia))
  of caNone: discard

  let leaves = action in {caArchive, caUnarchive, caLock, caUnlock}
  let keep = if leaves: rowThatStays(chatRowIds, targets, currentRow()) else: ""
  showAtOnce(action, targets, mutedUntil)
  chatMarks.setLen(0)
  chatRange = MarkRange()
  applyChatFilter(manterId = keep)

proc openMarkedChatsMenu*() =
  ## Applications key with chats marked: what can be done to all of them.
  var duration = dsNenhuma
  let action = chooseMarkedAction(hwndChatParent, markedChats(), duration)
  runMarkedAction(action, duration)
