## Pinned messages, and going to a message that may not be loaded yet.

import winim/lean
import std/strutils
import accessibility, wppapi, message_tools, i18n
import chat_layout, chat_windows, group_state, message_history, message_rows, open_chat_state, voice_playback

const
  PINNED_SEARCH_LIMIT = 20000   ## teto de mensagens lidas do SQLite ao procurar uma fixada antiga

proc focusPinnedList*() =
  ## Tab / Shift+Tab chegando na área: começa sempre pela mais recente.
  if SendMessageW(hwndPinnedList, LB_GETCOUNT, 0, 0).int > 0:
    discard SendMessageW(hwndPinnedList, LB_SETCURSEL, 0, 0)
  discard SetFocus(hwndPinnedList)

proc selectedPinned(): int =
  let r = SendMessageW(hwndPinnedList, LB_GETCURSEL, 0, 0).int
  if r >= 0 and r < pinnedRowIds.len: r else: -1

proc loadUntilMessage(ehProcurada: proc (m: MsgUi): bool): bool =
  ## A mensagem procurada (fixada ou respondida) é mais antiga que o histórico em memória: lê do SQLite local,
  ## numa só consulta, tudo o que vem antes da primeira carregada e acrescenta apenas o trecho até ela.
  if openChatId.len == 0 or loadedMessages.len == 0 or loadedMessages[0].id.len == 0: return false
  try:
    let corpo = payloadMsgsLocal(openChatId, PINNED_SEARCH_LIMIT, loadedMessages[0].id)
    let p = corpo.split(SEP_GRUPO, 1)
    if p.len < 2: return false
    let velhas = parseMessages(p[1], openChatNames)
    var pos = -1
    for k in countdown(velhas.len - 1, 0):
      if ehProcurada(velhas[k]):
        pos = k
        break
    if pos < 0: return false
    var novas: seq[MsgUi]
    let comparar = min(loadedMessages.len, 100)   # repetidas só existem na borda
    for k in pos ..< velhas.len:
      var repetida = false
      for i in 0 ..< comparar:
        if sameMessage(loadedMessages[i], velhas[k]):
          repetida = true
          break
      if not repetida: novas.add velhas[k]
    if novas.len == 0: return false
    loadedMessages = novas & loadedMessages
    return true
  except Exception:
    return false

proc focusHistoryMessage(i: int) =
  ## Foco na mensagem de índice `i` de loadedMessages, trazendo para a tela o trecho dela se estiver fora.
  let ini = indexInLoaded(firstVisibleId)
  var linha = -1
  if ini >= 0 and i >= ini: linha = rowOfMessage(i - ini)
  if linha < 0:
    rebuildMessageList(max(0, i - 20), loadedMessages[i].id, false)
  else:
    discard SendMessageW(hwndMessageList, LB_SETCURSEL, linha.WPARAM, 0)
    refreshPlayButton()
  historyVisited = true
  discard SetFocus(hwndMessageList)

proc comparableText(s: string): string = s.multiReplace(("\r", " "), ("\n", " ")).splitWhitespace().join(" ")

proc goToRepliedMessage*(m: MsgUi) =
  ## Alt+Shift+Q ou "Ir para a mensagem respondida": leva o foco à mensagem que `m` responde.
  if m.citTipo.len == 0 and m.citTexto.len == 0 and m.citId.len == 0:
    falar(t("Esta mensagem não é uma resposta.", "This message is not a reply.", "Este mensaje no es una respuesta."))
    return
  if m.citTipo.startsWith("status"):
    falar(t("Esta é uma resposta a um status, que não fica na conversa.", "This is a reply to a status, which is not kept in the chat.", "Esta es una respuesta a un estado, que no queda en el chat."))
    return
  let base = idBaseMsg(m.citId)
  let trecho = comparableText(m.citTexto)
  let citadaMinha = m.citEu
  proc ehEla(x: MsgUi): bool =
    ## Pelo id. Resposta gravada antes de o id ser guardado: pelo texto e por quem escreveu.
    if x.id.len == 0 or x.id == m.id: return false
    if base.len > 0: return idBaseMsg(x.id) == base
    trecho.len > 0 and x.euMesmo == citadaMinha and (citadaMinha or not isGroupId(openChatId) or x.remetente == m.citAutor) and
      comparableText(x.texto) == trecho
  proc procurar(): int =
    var fim = loadedMessages.high       # a respondida vem sempre antes da resposta
    if m.id.len > 0:
      let propria = indexInLoaded(m.id)
      if propria >= 0: fim = propria - 1
    for k in countdown(fim, 0):
      if ehEla(loadedMessages[k]): return k
    -1
  var i = procurar()
  if i < 0 and loadUntilMessage(ehEla): i = procurar()
  if i < 0:
    falar(t("A mensagem respondida não está no histórico guardado neste computador.", "The replied message is not in the history stored on this computer.", "El mensaje respondido no está en el historial guardado en este ordenador."))
    return
  # Sem o id, duas mensagens iguais da mesma pessoa não se distinguem: vai à mais próxima da resposta e avisa.
  var iguais = 0
  if base.len == 0:
    for k in 0 .. i:
      if ehEla(loadedMessages[k]): inc iguais
  focusHistoryMessage(i)
  if iguais > 1:
    falar(t("Há outras mensagens iguais a esta. A respondida pode ser outra.",
            "There are other messages identical to this one. The replied one may be another.",
            "Hay otros mensajes iguales a este. El respondido puede ser otro."), false)

proc goToPinnedMessage(id: string) =
  ## Enter numa fixada: leva o foco para essa mensagem na lista de mensagens da conversa.
  if id.len == 0 or openChatId.len == 0: return
  var i = indexInLoaded(id)
  if i < 0 and loadUntilMessage(proc (m: MsgUi): bool = m.id == id): i = indexInLoaded(id)
  if i < 0:
    falar(t("Esta mensagem fixada não está no histórico carregado. Role a conversa para cima para carregar mais mensagens.", "This pinned message is not in the loaded history. Scroll up in the chat to load more messages.", "Este mensaje fijado no está en el historial cargado. Desplázate hacia arriba en el chat para cargar más mensajes."))
    return
  focusHistoryMessage(i)

proc goToSelectedPinned*() =
  let r = selectedPinned()
  if r < 0:
    falar(t("Nenhuma mensagem fixada selecionada.", "No pinned message selected.", "Ningún mensaje fijado seleccionado."))
    return
  goToPinnedMessage(pinnedRowIds[r])

proc unpinSelectedPinned*() =
  let r = selectedPinned()
  if r < 0: return
  let id = pinnedRowIds[r]
  desafixarMsg(openChatId, id)
  refreshPinnedUi()           # se era a última, a área some e o foco vai para as mensagens
  redrawMessagesById(@[id])

proc onChatSearchResult*(payload: string) =
  ## EV_BUSCA_CONVERSA: chatId SEP_CAMPO termo SEP_CAMPO msgId (vazio = nenhuma mais antiga com o texto).
  let f = payload.split(SEP_CAMPO)
  if f.len < 3 or f[0] != openChatId or f[1] != chatSearchTerm: return
  if f[2].len == 0:
    falar(if chatSearchLastId.len > 0: t("Não há mensagens mais antigas com ", "No older messages with ", "No hay mensajes más antiguos con ") & f[1] & "."
          else: t("Nenhuma mensagem com ", "No message with ", "Ningún mensaje con ") & f[1] & t(" nesta conversa.", " in this chat.", " en este chat."))
    chatSearchLastId = ""
    return
  chatSearchLastId = f[2]
  goToPinnedMessage(f[2])              # mesma rotina das fixadas: carrega o trecho do banco e põe o foco nela
