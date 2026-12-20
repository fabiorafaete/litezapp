## Messages still being sent, and the progress of files.

import winim/lean
import std/[strutils, tables]
import wppapi, message_status
import message_history, message_rows, open_chat_state

proc onOutgoing*(payload: string) =
  ## EV_SAIDA: estado de um envio. Só atualiza a linha na tela; nada é falado.
  ## Formato: chave SEP chat SEP estado SEP cmd SEP rotulo SEP payload (payload por último: pode
  ## conter SEP_CAMPO internamente, por isso é o restante bruto e não um campo contado).
  let f = payload.split(SEP_CAMPO, 5)
  if f.len < 6: return
  let chave = f[0]
  let cmdOrig = try: parseInt(f[3]) except ValueError: 0
  let rotulo = f[4]
  let payloadOrig = f[5]
  var k = -1
  for i in 0 ..< outgoingRows.len:
    if outgoingRows[i].chave == chave:
      k = i
      break
  if f[2] == "f":
    # Falha definitiva (depois dos retries automáticos): a linha fica na tela como "falha no envio",
    # com o comando/payload originais guardados para a ação de reenviar.
    if k < 0:
      outgoingRows.add OutgoingRow(chave: chave, chat: f[1], rotulo: rotulo, ack: ACK_FALHA, cmd: cmdOrig, payload: payloadOrig)
    else:
      outgoingRows[k].ack = ACK_FALHA
      outgoingRows[k].pronta = false
      outgoingRows[k].cmd = cmdOrig
      outgoingRows[k].payload = payloadOrig
    if f[1] == openChatId: refreshLocalMessages()
    return
  let ack = case f[2]
    of "p": ACK_PENDENTE
    of "e": ACK_RELOGIO
    else: ACK_ENVIADA
  if k < 0:
    var mMeta = OutgoingMeta()
    for idxMeta in 0 ..< nextOutgoingMeta.len:
      if nextOutgoingMeta[idxMeta].rotuloMatch.strip() == rotulo.strip():
        mMeta = nextOutgoingMeta[idxMeta]
        nextOutgoingMeta.delete(idxMeta)
        break
    outgoingRows.add OutgoingRow(chave: chave, chat: f[1], rotulo: rotulo, ack: ack, pronta: f[2] == "x", meta: mMeta,
                      cmd: cmdOrig, payload: payloadOrig)
    if f[1] == openChatId: refreshLocalMessages()
    return
  outgoingRows[k].ack = ack
  outgoingRows[k].pronta = f[2] == "x"
  outgoingRows[k].cmd = cmdOrig
  outgoingRows[k].payload = payloadOrig
  if f[1] != openChatId: return
  if outgoingRows[k].pronta:
    # A mensagem real já chegou antes deste aviso (mesma fila de eventos): tira a cópia local agora.
    dropDeliveredOutgoing(f[1])
    refreshLocalMessages()
    return
  for m in loadedMessages.mitems:
    if m.chave == chave: m.ack = ack
  for i in 0 ..< shownMessages.len:
    if shownMessages[i].chave != chave: continue
    shownMessages[i].ack = ack
    let r = rowOfMessage(i)
    if r >= 0: replaceRow(r, fullRowText(shownMessages[i]))
    return

proc refreshProgressFooter(i: int) =
  ## Atualiza a linha da mensagem i (texto + estado, numa linha só) mantendo a seleção.
  let r = rowOfMessage(i)
  if r >= 0: updateMediaRow(r, fullRowText(shownMessages[i]))

proc onMediaProgress*(payload: string) =
  ## EV_MIDIA_PROG: alvo, pct (-1 = terminou), texto pronto e (envio) o id real da mensagem.
  ## Só muda o rodapé; nada é falado. No envio, a linha local ("local:N") e a mensagem real recebem o mesmo texto.
  let f = payload.split(SEP_CAMPO, 3)
  if f.len < 3 or f[0].len == 0: return
  var chaves = @[progressKey(f[0])]
  if f.len > 3 and f[3].len > 0: chaves.add progressKey(f[3])
  let pct = try: parseInt(f[1]) except ValueError: -1
  var mudou = false
  for k in chaves:
    if pct < 0:
      if mediaProgress.hasKey(k):
        mediaProgress.del(k)
        mudou = true
    elif mediaProgress.getOrDefault(k) != f[2]:
      mediaProgress[k] = f[2]
      mudou = true
  if not mudou: return
  for i in 0 ..< shownMessages.len:
    let m = shownMessages[i]
    if (m.chave.len > 0 and m.chave in chaves) or (m.id.len > 0 and progressKey(m.id) in chaves):
      refreshProgressFooter(i)
