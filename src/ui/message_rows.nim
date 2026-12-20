## Rows of the message list: their text and how to change them without making the screen reader read them again.

import winim/lean
import std/[strutils, tables]
import winutil, wppapi, message_tools, media_player, media_rules, video_title_fetcher, i18n
import chat_windows, group_state, link_video_rows, media_state, open_chat_state

var heldRows: seq[string]   ## messages whose row has a newer text, waiting for the selection or the focus to leave it

proc rotuloHistorico*(): string = t("Histórico de mensagens", "Message history", "Historial de mensajes")

proc rotuloCampoMsg*(): string = t("Digite uma mensagem", "Write a message", "Escribir mensaje")

proc listaAviso*(texto: string) =
  ## Lista com um único item de texto (sem mensagem real por trás: linhaMsg fica vazio).
  discard SendMessageW(hwndListMsg, LB_RESETCONTENT, 0, 0)
  linhasTela.setLen(0)
  listaAdicionar(hwndListMsg, texto)
  discard SendMessageW(hwndListMsg, LB_SETCURSEL, 0, 0)

proc resetarHistorico*() =
  limparSel()
  esquecerPedidosTitulo()
  todasMsgs.setLen(0)
  idPrimeiraVisivel = ""
  fimHistorico = false
  aguardandoMais = false
  modoCarga = 0

proc classeMidia*(m: MsgUi): MidiaChat = mediaClass(m, channel = chatAbertoId.endsWith("@newsletter"))

proc msgEhMidiaMpv*(m: MsgUi): bool =
  ## Mensagem de áudio (PTT = false) ou vídeo: toca na libmpv (media_playback.nim), não no player da voz.
  usaLibMpv(classeMidia(m))

proc msgEhReproduzivel*(m: MsgUi): bool = playsAsVoice(m, channel = chatAbertoId.endsWith("@newsletter"))

proc indiceMsgSelecionada*(): int =
  let row = SendMessageW(hwndListMsg, LB_GETCURSEL, 0, 0).int
  if row >= 0 and row < linhaMsg.len: linhaMsg[row] else: -1

proc linhaDaMsg*(i: int): int =
  ## Linha da própria mensagem. Os botões de vídeo dela, quando há, ficam nas linhas logo acima.
  for r in countdown(linhaMsg.len - 1, 0):
    if linhaMsg[r] == i: return r
  -1

proc chaveProgresso*(id: string): string =
  ## "local:N" (envio ainda sem mensagem real) ou só o hash do id (o mesmo com _out/_in, @lid ou @c.us).
  if id.startsWith("local:"): id else: idBaseMsg(id)

proc textoProgressoMsg*(m: MsgUi): string =
  ## Texto de envio/download em andamento ("" se não há).
  if m.chave.len > 0 and progMidia.hasKey(m.chave): return progMidia[m.chave]
  if m.id.len > 0: return progMidia.getOrDefault(chaveProgresso(m.id))

proc formatarLinhaCompleta*(m: MsgUi): string =
  ## Text of the row, with what this screen knows about the message (rules in chat_message.nim).
  let state = RowState(group: ehGrupoId(chatAbertoId), channel: chatAbertoId.endsWith("@newsletter"),
    chatName: chatAbertoNome, selected: marcada(m.id), pinned: estaFixada(m.id), starred: estaFavoritada(m.id),
    playing: m.id.len > 0 and (midiaAguardandoId == m.id or
             (midiaMsgId == m.id and midiaCarregada() and not midiaPausada())),
    progress: textoProgressoMsg(m))
  messageRowText(m, state, mapaNomesChatAberto, meusContatos)

proc replaceMessageRow*(lista: HWND, i: int, texto: string) =
  discard SendMessageW(lista, LB_DELETESTRING, i.WPARAM, 0)
  var w = utf8ToWchar(texto)
  discard SendMessageW(lista, LB_INSERTSTRING, i.WPARAM, cast[LPARAM](w[0].addr))
  if lista == hwndListMsg and i >= 0 and i < linhasTela.len: linhasTela[i] = texto

proc posicaoBotaoVideo*(r: int): int =
  ## Na linha r há um botão de vídeo? Devolve qual deles na mensagem (0 = o primeiro); -1 = é a mensagem.
  if r < 0 or r + 1 >= linhaMsg.len or linhaMsg[r + 1] != linhaMsg[r] or linhaMsg[r] >= msgsAtuais.len: return -1
  var ini = r
  while ini > 0 and linhaMsg[ini - 1] == linhaMsg[r]: dec ini
  r - ini

proc holdRow*(r: int): bool =
  ## Windows has no way to change the text of a list row: it is removed and inserted again. On the selected row the
  ## screen reader takes it for a new item and reads the whole message. While the person is on the row of something
  ## that plays or downloads, the row waits; what changed is spoken by announcePlayback().
  if r < 0 or r >= linhaMsg.len or linhaMsg[r] >= msgsAtuais.len: return false
  if GetFocus() != hwndListMsg or SendMessageW(hwndListMsg, LB_GETCURSEL, 0, 0).int != r: return false
  let m = msgsAtuais[linhaMsg[r]]
  if posicaoBotaoVideo(r) < 0 and not msgEhReproduzivel(m) and not msgEhMidiaMpv(m): return false
  if m.id.len == 0: return false
  if m.id notin heldRows: heldRows.add m.id
  true

proc substituirLinha*(r: int, texto: string) =
  ## Troca o texto de uma linha da lista de mensagens mantendo a seleção.
  let atual = SendMessageW(hwndListMsg, LB_GETCURSEL, 0, 0).int
  discard SendMessageW(hwndListMsg, WM_SETREDRAW, 0, 0)
  replaceMessageRow(hwndListMsg, r, texto)
  # Só se a troca mexeu nela: selecionar de novo faz o leitor de tela reler a linha atual.
  if atual >= 0 and SendMessageW(hwndListMsg, LB_GETCURSEL, 0, 0).int != atual:
    discard SendMessageW(hwndListMsg, LB_SETCURSEL, atual.WPARAM, 0)
  discard SendMessageW(hwndListMsg, WM_SETREDRAW, 1, 0)
  discard InvalidateRect(hwndListMsg, nil, TRUE)

proc updateMediaRow*(r: int, text: string) =
  ## New text for a row that plays or downloads, without making the screen reader read the message again.
  if r < linhasTela.len and linhasTela[r] == text: return
  if not holdRow(r): substituirLinha(r, text)

proc releaseHeldRows*() =
  ## The selection or the focus left: the rows that waited get their text.
  if heldRows.len == 0: return
  let ids = heldRows
  heldRows.setLen(0)
  for r in 0 ..< min(linhaMsg.len, linhasTela.len):
    if linhaMsg[r] >= msgsAtuais.len: break
    let m = msgsAtuais[linhaMsg[r]]
    if m.id notin ids: continue
    let k = posicaoBotaoVideo(r)
    let videos = if k >= 0: videosDaMsg(m) else: @[]
    if k < 0: updateMediaRow(r, formatarLinhaCompleta(m))
    elif k < videos.len: updateMediaRow(r, rotuloVideo(m, videos[k]))

proc redesenharMarcas*(i: int = -1) =
  ## Reescreve só as linhas cujo texto mudou: reescrever a linha selecionada faz o leitor de tela
  ## ler a mensagem de novo (ex.: ao tocar um áudio), então linha igual fica como está.
  let atual = SendMessageW(hwndListMsg, LB_GETCURSEL, 0, 0).int
  var mudou = false
  for k in 0 ..< msgsAtuais.len:
    if i < 0 or i == k:
      let r = linhaDaMsg(k)
      if r < 0: continue
      let novo = formatarLinhaCompleta(msgsAtuais[k])
      if r < linhasTela.len and linhasTela[r] == novo: continue
      if not mudou:
        mudou = true
        discard SendMessageW(hwndListMsg, WM_SETREDRAW, 0, 0)
      replaceMessageRow(hwndListMsg, r, novo)
  if not mudou: return
  if atual >= 0: discard SendMessageW(hwndListMsg, LB_SETCURSEL, atual.WPARAM, 0)
  discard SendMessageW(hwndListMsg, WM_SETREDRAW, 1, 0)
  discard InvalidateRect(hwndListMsg, nil, TRUE)

proc redesenharMsgsPorId*(ids: seq[string]) =
  ## Reescreve só as linhas das mensagens cujo estado (fixada/favoritada) mudou. Aceita o id da tela ou a
  ## chave (chaveMsg): o servidor pode mandar o id da fixada sem o sufixo _out/_in.
  for k in 0 ..< msgsAtuais.len:
    if msgsAtuais[k].id in ids or chaveMsg(msgsAtuais[k].id) in ids: redesenharMarcas(k)

proc atualizarLinhaMidia*(msgId: string) =
  ## Refaz a linha da mensagem (rótulo "Reproduzir/Pausar ..."), sem mexer na seleção nem no foco.
  if msgId.len == 0 or hwndListMsg == 0: return
  for i in 0 ..< msgsAtuais.len:
    if msgsAtuais[i].id != msgId: continue
    let r = linhaDaMsg(i)
    if r >= 0: updateMediaRow(r, formatarLinhaCompleta(msgsAtuais[i]))
    return

proc linhasDaMsg*(m: MsgUi): seq[string] =
  ## O que a mensagem ocupa na lista: os botões de vídeo e, por último, a própria mensagem.
  for v in videosDaMsg(m): result.add rotuloVideo(m, v)
  result.add formatarLinhaCompleta(m)

proc atualizarBotoesVideo*(msgId = "", url = "") =
  ## Refaz só os rótulos dos botões (da mensagem ou do endereço dados), sem mexer no resto da lista.
  var r = 0
  while r < linhaMsg.len:
    let k = posicaoBotaoVideo(r)
    if k >= 0:
      let m = msgsAtuais[linhaMsg[r]]
      if msgId.len == 0 or m.id == msgId:
        let vs = videosDaMsg(m)
        if k < vs.len and (url.len == 0 or vs[k].urlPagina == url):
          let novo = rotuloVideo(m, vs[k])
          updateMediaRow(r, novo)
    inc r
