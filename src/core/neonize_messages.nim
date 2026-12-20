## Messages: send, edit, delete, react, mark as read and ask for old history.

import std/[strutils, json, sysrand]
import protobuf_mini, i18n, neonize_dll

proc newMessageId*(): string =
  ## The same form as the ids of WhatsApp Web. Made here, so every try to send a message uses the same one and the
  ## other side never gets it twice.
  result = "3EB0"
  for b in urandom(9): result.add toHex(b)

proc neonizeSendRawMessage*(destinoJid, msgBytes: string, messageId = "", expiration = 0'i64): PbSendMessageRet =
  ## messageId: "" = a new one. expiration: seconds of the disappearing messages of the chat (0 = off).
  if dllHandle == nil or fnSendMessage == nil:
    return PbSendMessageRet(erro: t("Neonize não carregada.", "Neonize isn't loaded.", "Neonize no está cargada."))
  let jidObj = parsearJidString(destinoJid)
  let jidBytes = codificarJid(jidObj)
  let pJid = if jidBytes.len > 0: unsafeAddr jidBytes[0] else: nil
  let pMsg = if msgBytes.len > 0: unsafeAddr msgBytes[0] else: nil
  let raw = lerBytesRet(
    if fnSendWithId != nil: fnSendWithId(cstring(GO_UUID), pJid, cint(jidBytes.len), pMsg, cint(msgBytes.len),
                                         cstring(messageId), cuint(max(0'i64, expiration)))
    else: fnSendMessage(cstring(GO_UUID), pJid, cint(jidBytes.len), pMsg, cint(msgBytes.len)))
  if raw.len == 0:
    return PbSendMessageRet(erro: t("Resposta vazia ao enviar mensagem.", "Empty response when sending the message.", "Respuesta vacía al enviar el mensaje."))
  decodificarSendMessageRet(raw)

proc neonizeMontarRevoke*(chatJid, senderJid, msgId: string): tuple[msgBytes, erro: string] =
  ## Só monta a mensagem de "apagar para todos" (BuildRevoke); quem chama decide para onde enviar.
  if dllHandle == nil or fnBuildRevoke == nil or fnSendMessage == nil:
    return ("", t("BuildRevoke indisponível na DLL.", "BuildRevoke unavailable in the DLL.", "BuildRevoke no disponible en la DLL."))
  if chatJid.len == 0 or msgId.len == 0:
    return ("", t("Parâmetros insuficientes para revogar mensagem.", "Not enough parameters to delete the message.", "Parámetros insuficientes para eliminar el mensaje."))
  let cBytes = codificarJid(parsearJidString(chatJid))
  let sBytes = if senderJid.len > 0: codificarJid(parsearJidString(senderJid))
               else: codificarJid(PbJid(isEmpty: true))
  let pC = if cBytes.len > 0: unsafeAddr cBytes[0] else: nil
  let pS = if sBytes.len > 0: unsafeAddr sBytes[0] else: nil
  let rawBuilt = lerBytesRet(fnBuildRevoke(cstring(GO_UUID), pC, cint(cBytes.len), pS, cint(sBytes.len), cstring(msgId)))
  if rawBuilt.len == 0:
    return ("", t("Resposta vazia em BuildRevoke.", "Empty response from BuildRevoke.", "Respuesta vacía de BuildRevoke."))
  let built = decodificarBuildMessageRet(rawBuilt)
  if built.erro.len > 0:
    return ("", built.erro)
  if built.msgBytes.len == 0:
    return ("", t("Mensagem de revogação vazia.", "The delete message is empty.", "El mensaje de eliminación está vacío."))
  (built.msgBytes, "")

proc neonizeRevokeMessage*(chatJid, senderJid, msgId: string): PbSendMessageRet =
  ## Apaga para todos (BuildRevoke + SendMessage).
  let m = neonizeMontarRevoke(chatJid, senderJid, msgId)
  if m.erro.len > 0: return PbSendMessageRet(erro: m.erro)
  neonizeSendRawMessage(chatJid, m.msgBytes)

proc neonizeEditMessage*(chatJid, msgId, novoTexto: string): PbSendMessageRet =
  ## Edição de mensagem própria (BuildEdit + SendMessage). O WhatsApp só aceita até 15 min após o envio.
  if dllHandle == nil or fnBuildEdit == nil or fnSendMessage == nil:
    return PbSendMessageRet(erro: t("BuildEdit indisponível na DLL.", "BuildEdit unavailable in the DLL.", "BuildEdit no disponible en la DLL."))
  if chatJid.len == 0 or msgId.len == 0 or novoTexto.len == 0:
    return PbSendMessageRet(erro: t("Parâmetros insuficientes para editar mensagem.", "Not enough parameters to edit the message.", "Parámetros insuficientes para editar el mensaje."))
  let cBytes = codificarJid(parsearJidString(chatJid))
  let novo = codificarMensagemTexto(novoTexto)
  let pC = if cBytes.len > 0: unsafeAddr cBytes[0] else: nil
  let pN = if novo.len > 0: unsafeAddr novo[0] else: nil
  let rawBuilt = lerBytesRet(fnBuildEdit(cstring(GO_UUID), pC, cint(cBytes.len), cstring(msgId), pN, cint(novo.len)))
  if rawBuilt.len == 0:
    return PbSendMessageRet(erro: t("Resposta vazia em BuildEdit.", "Empty response from BuildEdit.", "Respuesta vacía de BuildEdit."))
  let built = decodificarBuildMessageRet(rawBuilt)
  if built.erro.len > 0:
    return PbSendMessageRet(erro: built.erro)
  if built.msgBytes.len == 0:
    return PbSendMessageRet(erro: t("Mensagem de edição vazia.", "The edit message is empty.", "El mensaje de edición está vacío."))
  neonizeSendRawMessage(chatJid, built.msgBytes)

proc neonizeReagirStatus*(autor, statusId, emoji: string): string =
  ## Curtida de Status como no app oficial: reação ao próprio Status, por status@broadcast, só para o autor
  ## (nada na conversa particular). emoji vazio tira a curtida. Devolve "" se deu certo, senão o erro.
  if dllHandle == nil or fnReagirStatus == nil:
    return t("Curtida de Status indisponível nesta DLL do Neonize.", "Liking a status isn't available in this Neonize DLL.", "Dar me gusta a un estado no está disponible en esta DLL de Neonize.")
  if autor.len == 0 or statusId.len == 0: return t("Status inválido para curtir.", "Invalid status to like.", "Estado no válido para dar me gusta.")
  lerCStrEFree(fnReagirStatus(cstring(GO_UUID), cstring(autor), cstring(statusId), cstring(emoji)))

proc neonizeEnviarStatus*(msgBytes: string, destinatarios: seq[string]): PbSendMessageRet =
  ## Publica (ou apaga, com a mensagem de revogação) um Status por status@broadcast, cifrado só para
  ## `destinatarios` (e os meus aparelhos). Lista vazia = a privacidade do Status guardada no servidor.
  ## A DLL atual não exporta LzEnviarStatus: o envio cai em SendMessage para status@broadcast,
  ## a rota documentada. A privacidade usada é a que já está salva na conta.
  if dllHandle == nil or fnSendMessage == nil:
    return PbSendMessageRet(erro: t("Publicar Status indisponível nesta DLL do Neonize. Atualize a pasta bin.", "Posting a status isn't available in this Neonize DLL. Update the bin folder.", "Publicar un estado no está disponible en esta DLL de Neonize. Actualiza la carpeta bin."))
  if msgBytes.len == 0: return PbSendMessageRet(erro: t("Status vazio.", "Empty status.", "Estado vacío."))
  if fnEnviarStatus == nil:
    return neonizeSendRawMessage("status@broadcast", msgBytes)
  let bruto = lerCStrEFree(fnEnviarStatus(cstring(GO_UUID), unsafeAddr msgBytes[0], cint(msgBytes.len),
                                          cstring(destinatarios.join(","))))
  try:
    let j = parseJson(bruto)
    result = PbSendMessageRet(erro: j{"erro"}.getStr(), id: j{"id"}.getStr(), timestamp: j{"t"}.getBiggestInt(0))
  except CatchableError:
    result = PbSendMessageRet(erro: t("Resposta inválida ao publicar o Status.", "Invalid response when posting the status.", "Respuesta no válida al publicar el estado."))
  if result.erro.len == 0 and result.id.len == 0: result.erro = t("O WhatsApp não confirmou o Status.", "WhatsApp didn't confirm the status.", "WhatsApp no confirmó el estado.")

proc neonizeReactMessage*(chatJid, senderJid, msgId, emoji: string): PbSendMessageRet =
  ## senderJid vazio = mensagem minha (como no BuildRevoke). emoji vazio remove a reação.
  if dllHandle == nil or fnBuildReaction == nil or fnSendMessage == nil:
    return PbSendMessageRet(erro: t("BuildReaction indisponível na DLL.", "BuildReaction unavailable in the DLL.", "BuildReaction no disponible en la DLL."))
  if chatJid.len == 0 or msgId.len == 0:
    return PbSendMessageRet(erro: t("Parâmetros insuficientes para reagir.", "Not enough parameters to react.", "Parámetros insuficientes para reaccionar."))
  let cBytes = codificarJid(parsearJidString(chatJid))
  let sBytes = if senderJid.len > 0: codificarJid(parsearJidString(senderJid))
               else: codificarJid(PbJid(isEmpty: true))
  let pC = if cBytes.len > 0: unsafeAddr cBytes[0] else: nil
  let pS = if sBytes.len > 0: unsafeAddr sBytes[0] else: nil
  let rawBuilt = lerBytesRet(fnBuildReaction(cstring(GO_UUID), pC, cint(cBytes.len), pS, cint(sBytes.len),
                                             cstring(msgId), cstring(emoji)))
  if rawBuilt.len == 0:
    return PbSendMessageRet(erro: t("Resposta vazia em BuildReaction.", "Empty response from BuildReaction.", "Respuesta vacía de BuildReaction."))
  let built = decodificarBuildMessageRet(rawBuilt)
  if built.erro.len > 0:
    return PbSendMessageRet(erro: built.erro)
  if built.msgBytes.len == 0:
    return PbSendMessageRet(erro: t("Mensagem de reação vazia.", "The reaction message is empty.", "El mensaje de reacción está vacío."))
  neonizeSendRawMessage(chatJid, built.msgBytes)

proc neonizeMarkRead*(chatJid, senderJid: string, msgIds: seq[string], ts: int64,
                      receiptType: string = "read"): string =
  if dllHandle == nil or fnMarkRead == nil or msgIds.len == 0: return ""
  let cBytes = codificarJid(parsearJidString(chatJid))
  let sBytes = if senderJid.len > 0: codificarJid(parsearJidString(senderJid))
               else: codificarJid(PbJid(isEmpty: true))
  let idsStr = msgIds.join(" ")
  let recTipo = if receiptType.len > 0: receiptType else: "read"
  let pC = if cBytes.len > 0: unsafeAddr cBytes[0] else: nil
  let pS = if sBytes.len > 0: unsafeAddr sBytes[0] else: nil
  lerCStrEFree(fnMarkRead(cstring(GO_UUID), cstring(idsStr), cint(ts), pC, cint(cBytes.len), pS, cint(sBytes.len), cstring(recTipo)))

proc neonizeRequestHistorySync*(chatJid, oldestMsgId: string, fromMe: bool, timestamp: int64, count: int = 100): PbSendMessageRet =
  if dllHandle == nil or fnRequestHistorySync == nil:
    return PbSendMessageRet(erro: t("RequestHistorySync indisponível na DLL.", "RequestHistorySync unavailable in the DLL.", "RequestHistorySync no disponible en la DLL."))
  if chatJid.len == 0 or oldestMsgId.len == 0 or timestamp <= 0:
    return PbSendMessageRet(erro: t("Parâmetros insuficientes para histórico.", "Not enough parameters for the history.", "Parámetros insuficientes para el historial."))
  let cBytes = codificarJid(parsearJidString(chatJid))
  let pC = if cBytes.len > 0: unsafeAddr cBytes[0] else: nil
  let raw = lerBytesRet(fnRequestHistorySync(
    cstring(GO_UUID), pC, cint(cBytes.len),
    cstring(oldestMsgId), cint(if fromMe: 1 else: 0), timestamp, cint(max(1, count))
  ))
  if raw.len == 0:
    return PbSendMessageRet(erro: t("Resposta vazia em RequestHistorySync.", "Empty response from RequestHistorySync.", "Respuesta vacía de RequestHistorySync."))
  decodificarSendMessageRet(raw)
