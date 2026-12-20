## Status list rules that need no window: grouping by contact, order, unread count and where playback continues.
import std/[strutils, times, unittest]
import config, status_data, status_host

proc item(chat, contact, id: string, t: int64, seen = false, mine = false): ItemStatusUi =
  ItemStatusUi(chatId: chat, contato: contact, messageId: id, t: t, visto: seen, fromMe: mine)

proc load(items: seq[ItemStatusUi]) =
  resetStatusData()
  itensStatus = items
  gruposStatus = agruparStatus(itensStatus)

chatScreen.chatTitle = proc (chatId: string): string {.nimcall.} =
  if chatId == "known@c.us": "Maria" else: ""

suite "Status data":
  let now = int64(epochTime())

  test "mine first, then unread, then read; newest contact first; items oldest first":
    load(@[item("a@c.us", "Ana", "a1", now - 50, seen = true), item("b@c.us", "Bia", "b2", now - 10),
           item("b@c.us", "Bia", "b1", now - 90, seen = true), item("c@c.us", "Caio", "c1", now - 5),
           item("me@c.us", "x", "m1", now - 100, seen = true, mine = true)])
    check gruposStatus.len == 4
    check gruposStatus[0].fromMe
    check gruposStatus[1].contato == "Caio"
    check gruposStatus[2].contato == "Bia"
    check itensStatus[gruposStatus[2].indices[0]].messageId == "b1"
    check naoVistosDoGrupo(gruposStatus[2], itensStatus) == 1
    check primeiroIdxNaoVisto(gruposStatus[2]) == 1
    check gruposStatus[3].visto

  test "two contacts with the same name stay apart":
    load(@[item("a@c.us", "Ana", "a1", now), item("b@c.us", "Ana", "b1", now)])
    check gruposStatus.len == 2
    check acharGrupoPorChave("a@c.us") != acharGrupoPorChave("b@c.us")
    for chat in ["a@c.us", "b@c.us"]:
      localizarStatusPosReagrupamento("", chat)
      check chatIdGrupoAtivo() == chat

  test "expired items leave the list":
    load(@[item("a@c.us", "Ana", "old", now - 25 * 3600), item("b@c.us", "Bia", "new", now)])
    check podarStatusExpiradosMemoria()
    check itensStatus.len == 1
    check gruposStatus[0].contato == "Bia"

  test "after regrouping, playback stays on the same Status":
    load(@[item("a@c.us", "Ana", "a1", now - 9), item("b@c.us", "Bia", "b1", now - 5)])
    statusGrupoAtual = 1
    statusIdxAtual = 0
    let playing = capturarReproducaoAtiva()
    check playing.msgId == "a1"
    check mesclarStatus(@[item("a@c.us", "Ana", "a2", now)])
    localizarStatusPosReagrupamento(playing.msgId, playing.groupKey)
    check statusGrupoAtual == 0
    check chatIdGrupoAtivo() == "a@c.us"

  test "a deleted Status does not come back with a late list":
    load(@[])
    ignoreRemovedStatus("a1")
    check not mesclarStatus(@[item("a@c.us", "Ana", "a1", now)])
    check itensStatus.len == 0

  test "the chat title is used only when the service has no real name":
    check nomeAutorStatus("known@c.us", "+55 93 1111-1111") == "Maria"
    check nomeAutorStatus("known@c.us", "Maria Souza") == "Maria Souza"
    check nomeAutorStatus("other@c.us", "+55 93 1111-1111") == "+55 93 1111-1111"

  test "list row in the interface language":
    let before = idiomaUi
    defer: idiomaUi = before
    idiomaUi = idEn.ord
    load(@[item("a@c.us", "Ana", "a1", now), item("a@c.us", "Ana", "a2", now)])
    check textoLinhaGrupoStatus(gruposStatus[0], itensStatus) == "Ana — 2 unread"
    load(@[item("me@c.us", "x", "m1", now, seen = true, mine = true)])
    check textoLinhaGrupoStatus(gruposStatus[0], itensStatus).startsWith("My status — 1 update")
