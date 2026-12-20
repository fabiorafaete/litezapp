## Rows of the message list: their text and how to change them without making the screen reader read them again.

import winim/lean
import std/[strutils, tables]
import winutil, wppapi, message_tools, media_player, media_rules, video_title_fetcher, i18n
import chat_windows, group_state, link_video_rows, media_state, open_chat_state

var heldRows: seq[string]   ## messages whose row has a newer text, waiting for the selection or the focus to leave it

proc historyLabel*(): string = t("Histórico de mensagens", "Message history", "Historial de mensajes")

proc messageFieldLabel*(): string = t("Digite uma mensagem", "Write a message", "Escribir mensaje")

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

proc rowOfMessage*(i: int): int =
  ## Linha da própria mensagem. Os botões de vídeo dela, quando há, ficam nas linhas logo acima.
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

proc fullRowText*(m: MsgUi): string =
  ## Text of the row, with what this screen knows about the message (rules in chat_message.nim).
  let state = RowState(group: isGroupId(openChatId), channel: openChatId.endsWith("@newsletter"),
    chatName: openChatName, selected: marcada(m.id), pinned: estaFixada(m.id), starred: estaFavoritada(m.id),
    playing: m.id.len > 0 and (mediaAwaitingId == m.id or
             (mediaMessageId == m.id and midiaCarregada() and not midiaPausada())),
    progress: messageProgressText(m))
  messageRowText(m, state, openChatNames, myContacts)

proc replaceMessageRow*(lista: HWND, i: int, texto: string) =
  discard SendMessageW(lista, LB_DELETESTRING, i.WPARAM, 0)
  var w = utf8ToWchar(texto)
  discard SendMessageW(lista, LB_INSERTSTRING, i.WPARAM, cast[LPARAM](w[0].addr))
  if lista == hwndMessageList and i >= 0 and i < screenRows.len: screenRows[i] = texto

proc videoButtonPosition*(r: int): int =
  ## Na linha r há um botão de vídeo? Devolve qual deles na mensagem (0 = o primeiro); -1 = é a mensagem.
  if r < 0 or r + 1 >= messageOfRow.len or messageOfRow[r + 1] != messageOfRow[r] or messageOfRow[r] >= shownMessages.len: return -1
  var ini = r
  while ini > 0 and messageOfRow[ini - 1] == messageOfRow[r]: dec ini
  r - ini

proc holdRow*(r: int): bool =
  ## Windows has no way to change the text of a list row: it is removed and inserted again. On the selected row the
  ## screen reader takes it for a new item and reads the whole message. While the person is on the row of something
  ## that plays or downloads, the row waits; what changed is spoken by announcePlayback().
  if r < 0 or r >= messageOfRow.len or messageOfRow[r] >= shownMessages.len: return false
  if GetFocus() != hwndMessageList or SendMessageW(hwndMessageList, LB_GETCURSEL, 0, 0).int != r: return false
  let m = shownMessages[messageOfRow[r]]
  if videoButtonPosition(r) < 0 and not isPlayable(m) and not isMpvMedia(m): return false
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
    if messageOfRow[r] >= shownMessages.len: break
    let m = shownMessages[messageOfRow[r]]
    if m.id notin ids: continue
    let k = videoButtonPosition(r)
    let videos = if k >= 0: videosOfMessage(m) else: @[]
    if k < 0: updateMediaRow(r, fullRowText(m))
    elif k < videos.len: updateMediaRow(r, videoLabel(m, videos[k]))

proc redrawMarks*(i: int = -1) =
  ## Reescreve só as linhas cujo texto mudou: reescrever a linha selecionada faz o leitor de tela
  ## ler a mensagem de novo (ex.: ao tocar um áudio), então linha igual fica como está.
  let atual = SendMessageW(hwndMessageList, LB_GETCURSEL, 0, 0).int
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
  if not mudou: return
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

proc rowsOfMessage*(m: MsgUi): seq[string] =
  ## O que a mensagem ocupa na lista: os botões de vídeo e, por último, a própria mensagem.
  for v in videosOfMessage(m): result.add videoLabel(m, v)
  result.add fullRowText(m)

proc refreshVideoButtons*(msgId = "", url = "") =
  ## Refaz só os rótulos dos botões (da mensagem ou do endereço dados), sem mexer no resto da lista.
  var r = 0
  while r < messageOfRow.len:
    let k = videoButtonPosition(r)
    if k >= 0:
      let m = shownMessages[messageOfRow[r]]
      if msgId.len == 0 or m.id == msgId:
        let vs = videosOfMessage(m)
        if k < vs.len and (url.len == 0 or vs[k].urlPagina == url):
          let novo = videoLabel(m, vs[k])
          updateMediaRow(r, novo)
    inc r
