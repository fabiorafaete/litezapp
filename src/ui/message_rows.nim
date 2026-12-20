## Rows of the message list: their text and how to change them without making the screen reader read them again.

import winim/lean
import std/[strutils, tables]
import winutil, wppapi, media_transfers, message_tools, media_player, media_rules, video_title_fetcher, i18n
import chat_windows, group_state, link_video_rows, media_state, open_chat_state, unread_row
from contact_ids import semNumeroOculto

var heldRows: seq[string]   ## messages whose row has a newer text, waiting for the selection or the focus to leave it

proc historyLabel*(): string = t("Histórico de mensagens", "Message history", "Historial de mensajes")

proc messageFieldLabel*(): string =
  ## Says which chat the message goes to.
  if openChatName.len == 0: t("Digite uma mensagem", "Write a message", "Escribir mensaje")
  else: t("Digite uma mensagem para ", "Write a message to ", "Escribir mensaje a ") & semNumeroOculto(openChatName)

proc refreshMessageLabel*() =
  ## Not while replying or editing: then the label says that. Only when it changed, or the screen reader reads it again.
  if modoEnvio == meNormal and getWinText(hwndLblMessage) != messageFieldLabel():
    setWinText(hwndLblMessage, escaparTecla(messageFieldLabel()))   # the "&" of a name is text

proc showListNotice*(texto: string) =
  ## Lista com um único item de texto (sem mensagem real por trás: messageOfRow fica vazio).
  discard SendMessageW(hwndMessageList, LB_RESETCONTENT, 0, 0)
  screenRows.setLen(0)
  listaAdicionar(hwndMessageList, texto)
  discard SendMessageW(hwndMessageList, LB_SETCURSEL, 0, 0)

proc resetHistory*() =
  limparSel()
  esquecerPedidosTitulo()
  loadedMessages.setLen(0)
  firstVisibleId = ""
  unreadMarker = UnreadMarker()
  unreadToPlace = 0
  historyEnded = false
  waitingOlder = false
  loadMode = 0

proc mediaClassOf*(m: MsgUi): MidiaChat = mediaClass(m, channel = openChatId.endsWith("@newsletter"))

proc isMpvMedia*(m: MsgUi): bool =
  ## Mensagem de áudio (PTT = false) ou vídeo: toca na libmpv (media_playback.nim), não no player da voz.
  usaLibMpv(mediaClassOf(m))

proc isPlayable*(m: MsgUi): bool = playsAsVoice(m, channel = openChatId.endsWith("@newsletter"))

proc selectedMessageIndex*(): int =
  let row = SendMessageW(hwndMessageList, LB_GETCURSEL, 0, 0).int
  if row >= 0 and row < messageOfRow.len: messageOfRow[row] else: -1

proc isUnreadRow*(r: int): bool = r >= 0 and r < messageOfRow.len and messageOfRow[r] == UNREAD_ROW

proc rowOfMessage*(i: int): int =
  for r in countdown(messageOfRow.len - 1, 0):
    if messageOfRow[r] == i: return r
  -1

proc progressKey*(id: string): string =
  ## "local:N" (envio ainda sem mensagem real) ou só o hash do id (o mesmo com _out/_in, @lid ou @c.us).
  if id.startsWith("local:"): id else: idBaseMsg(id)

proc messageProgressText*(m: MsgUi): string =
  ## Texto de envio/download em andamento ("" se não há).
  if m.chave.len > 0 and mediaProgress.hasKey(m.chave): return mediaProgress[m.chave]
  if m.id.len > 0: return mediaProgress.getOrDefault(progressKey(m.id))

proc cancelTransferOfMessage*(m: MsgUi): bool =
  cancelTransferOf(proc (target: string): bool =
    (m.chave.len > 0 and target == m.chave) or (m.id.len > 0 and progressKey(target) == progressKey(m.id)))

proc fullRowText*(m: MsgUi): string =
  ## Text of the row, with what this screen knows about the message (rules in chat_message.nim).
  let state = RowState(group: isGroupId(openChatId), channel: openChatId.endsWith("@newsletter"),
    chatName: openChatName, selected: marcada(m.id), pinned: estaFixada(m.id), starred: estaFavoritada(m.id),
    playing: m.id.len > 0 and (mediaAwaitingId == m.id or
             (mediaMessageId == m.id and midiaCarregada() and not midiaPausada())),
    progress: messageProgressText(m), videos: videoLabels(m))
  messageRowText(m, state, openChatNames, myContacts)

proc replaceMessageRow*(lista: HWND, i: int, texto: string) =
  discard SendMessageW(lista, LB_DELETESTRING, i.WPARAM, 0)
  var w = utf8ToWchar(texto)
  discard SendMessageW(lista, LB_INSERTSTRING, i.WPARAM, cast[LPARAM](w[0].addr))
  if lista == hwndMessageList and i >= 0 and i < screenRows.len: screenRows[i] = texto

proc holdRow*(r: int): bool =
  ## Windows has no way to change the text of a list row: it is removed and inserted again. On the selected row the
  ## screen reader takes it for a new item and reads the whole message. While the person is on the row of something
  ## that plays or downloads, the row waits; what changed is spoken by announcePlayback().
  if r < 0 or r >= messageOfRow.len or isUnreadRow(r) or messageOfRow[r] >= shownMessages.len: return false
  if GetFocus() != hwndMessageList or SendMessageW(hwndMessageList, LB_GETCURSEL, 0, 0).int != r: return false
  let m = shownMessages[messageOfRow[r]]
  if not isPlayable(m) and not isMpvMedia(m) and videosOfMessage(m).len == 0: return false
  if m.id.len == 0: return false
  if m.id notin heldRows: heldRows.add m.id
  true

proc replaceRow*(r: int, texto: string) =
  ## Troca o texto de uma linha da lista de mensagens mantendo a seleção.
  let atual = SendMessageW(hwndMessageList, LB_GETCURSEL, 0, 0).int
  discard SendMessageW(hwndMessageList, WM_SETREDRAW, 0, 0)
  replaceMessageRow(hwndMessageList, r, texto)
  # Só se a troca mexeu nela: selecionar de novo faz o leitor de tela reler a linha atual.
  if atual >= 0 and SendMessageW(hwndMessageList, LB_GETCURSEL, 0, 0).int != atual:
    discard SendMessageW(hwndMessageList, LB_SETCURSEL, atual.WPARAM, 0)
  discard SendMessageW(hwndMessageList, WM_SETREDRAW, 1, 0)
  discard InvalidateRect(hwndMessageList, nil, TRUE)

proc updateMediaRow*(r: int, text: string) =
  ## New text for a row that plays or downloads, without making the screen reader read the message again.
  if r < screenRows.len and screenRows[r] == text: return
  if not holdRow(r): replaceRow(r, text)

proc releaseHeldRows*() =
  ## The selection or the focus left: the rows that waited get their text.
  if heldRows.len == 0: return
  let ids = heldRows
  heldRows.setLen(0)
  for r in 0 ..< min(messageOfRow.len, screenRows.len):
    if isUnreadRow(r): continue
    if messageOfRow[r] >= shownMessages.len: break
    let m = shownMessages[messageOfRow[r]]
    if m.id in ids: updateMediaRow(r, fullRowText(m))

proc selectRow*(r: int) =
  ## Moves the selection by code. Windows only sends LBN_SELCHANGE for the keyboard and the mouse, so the rows that
  ## waited for the selection to leave are released here.
  discard SendMessageW(hwndMessageList, LB_SETCURSEL, r.WPARAM, 0)
  releaseHeldRows()

proc redrawMarks*(i: int = -1, goTo = -1) =
  ## Reescreve só as linhas cujo texto mudou: reescrever a linha selecionada faz o leitor de tela
  ## ler a mensagem de novo (ex.: ao tocar um áudio), então linha igual fica como está.
  ## `goTo`: row that ends up selected, already with its new text.
  let atual = if goTo >= 0: goTo else: SendMessageW(hwndMessageList, LB_GETCURSEL, 0, 0).int
  var mudou = false
  for k in 0 ..< shownMessages.len:
    if i < 0 or i == k:
      let r = rowOfMessage(k)
      if r < 0: continue
      let novo = fullRowText(shownMessages[k])
      if r < screenRows.len and screenRows[r] == novo: continue
      if not mudou:
        mudou = true
        discard SendMessageW(hwndMessageList, WM_SETREDRAW, 0, 0)
      replaceMessageRow(hwndMessageList, r, novo)
  if not mudou:
    if goTo >= 0: selectRow(goTo)
    return
  if atual >= 0: discard SendMessageW(hwndMessageList, LB_SETCURSEL, atual.WPARAM, 0)
  discard SendMessageW(hwndMessageList, WM_SETREDRAW, 1, 0)
  discard InvalidateRect(hwndMessageList, nil, TRUE)

proc redrawMessagesById*(ids: seq[string]) =
  ## Reescreve só as linhas das mensagens cujo estado (fixada/favoritada) mudou. Aceita o id da tela ou a
  ## chave (chaveMsg): o servidor pode mandar o id da fixada sem o sufixo _out/_in.
  for k in 0 ..< shownMessages.len:
    if shownMessages[k].id in ids or chaveMsg(shownMessages[k].id) in ids: redrawMarks(k)

proc refreshMediaRow*(msgId: string) =
  ## Refaz a linha da mensagem (rótulo "Reproduzir/Pausar ..."), sem mexer na seleção nem no foco.
  if msgId.len == 0 or hwndMessageList == 0: return
  for i in 0 ..< shownMessages.len:
    if shownMessages[i].id != msgId: continue
    let r = rowOfMessage(i)
    if r >= 0: updateMediaRow(r, fullRowText(shownMessages[i]))
    return

proc refreshVideoButtons*(msgId = "", url = "") =
  ## New text for the rows with a link video (of one message, or of one address), without touching the others.
  for r in 0 ..< messageOfRow.len:
    if isUnreadRow(r): continue
    if messageOfRow[r] >= shownMessages.len: break
    let m = shownMessages[messageOfRow[r]]
    if msgId.len > 0 and m.id != msgId: continue
    for v in videosOfMessage(m):
      if url.len == 0 or v.urlPagina == url:
        updateMediaRow(r, fullRowText(m))
        break
