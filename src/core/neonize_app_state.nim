## App state: changes to chats that reach every device.

import protobuf_mini, i18n, neonize_dll

proc neonizeRecarregarAppStateDisponivel*(): bool = dllHandle != nil and fnRecarregarAppState != nil

proc neonizeRecarregarAppState*(colecao: string): string =
  ## Busca de novo, do zero, a coleção do app state (ex.: "regular_low") e emite um AppState (55) por item.
  if not neonizeRecarregarAppStateDisponivel(): return "RecarregarAppStateComEventos indisponível na DLL."
  lerCStrEFree(fnRecarregarAppState(cstring(GO_UUID), cstring(colecao)))

proc neonizeSendAppState*(patchBytes: string): string =
  if dllHandle == nil or fnSendAppState == nil:
    return t("SendAppState indisponível na DLL.", "SendAppState unavailable in the DLL.", "SendAppState no disponible en la DLL.")
  if patchBytes.len == 0:
    return t("Patch AppState vazio.", "Empty AppState patch.", "Parche de AppState vacío.")
  lerCStrEFree(fnSendAppState(cstring(GO_UUID), unsafeAddr patchBytes[0], cint(patchBytes.len)))

proc neonizePedirRecuperacaoAppState*(colecao: string, agoraSeg: int64): string =
  ## Pede ao celular a cópia completa da coleção (ex.: "critical_unblock_low", a agenda) quando ela falha na
  ## verificação ("mismatching LTHash"). Vai por SendPeerMessage, que garante a sessão com o celular
  ## (enviarPeerLz). "" = enviado; senão o erro. A agenda chega depois (AppStateSyncComplete / ContactSync).
  if dllHandle == nil or fnSendPeerMessage == nil: return t("SendPeerMessage indisponível na DLL.", "SendPeerMessage unavailable in the DLL.", "SendPeerMessage no disponible en la DLL.")
  let msg = codificarPedidoRecuperacaoAppState(colecao, agoraSeg)
  let raw = lerBytesRet(fnSendPeerMessage(cstring(GO_UUID), unsafeAddr msg[0], cint(msg.len)))
  if raw.len == 0: return t("Resposta vazia ao pedir a recuperação.", "Empty response when requesting the recovery.", "Respuesta vacía al pedir la recuperación.")
  decodificarSendMessageRet(raw).erro

proc neonizePutPinned*(jid: string, fixada: bool): string =
  ## Grava fixada/desafixada no banco local do whatsmeow (whatsmeow_chat_settings), que é lido ao abrir.
  ## O celular é avisado à parte, pelo patch de AppState (neonizeSendAppState).
  if dllHandle == nil or fnPutPinned == nil: return t("PutPinned indisponível na DLL.", "PutPinned unavailable in the DLL.", "PutPinned no disponible en la DLL.")
  let b = codificarJid(parsearJidString(jid))
  if b.len == 0: return t("JID inválido.", "Invalid JID.", "JID no válido.")
  lerCStrEFree(fnPutPinned(cstring(GO_UUID), unsafeAddr b[0], cint(b.len), fixada))
