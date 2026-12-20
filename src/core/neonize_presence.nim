## Presence: online, typing and recording.

import protobuf_mini, i18n, neonize_dll

proc neonizeSendPresence*(disponivel: bool): string =
  ## "available" é exigido pelo WhatsApp para receber a presença dos contatos assinados.
  if dllHandle == nil or fnSendPresence == nil: return t("SendPresence indisponível na DLL.", "SendPresence unavailable in the DLL.", "SendPresence no disponible en la DLL.")
  lerCStrEFree(fnSendPresence(cstring(GO_UUID), cstring(if disponivel: "available" else: "unavailable")))

proc neonizeChatPresence*(jid: string, estado, midia: int): string =
  ## Mostra para a conversa que eu estou digitando ou gravando. estado: 0 digitando, 1 parou; midia: 0 texto, 1 áudio.
  if dllHandle == nil or fnChatPresence == nil: return t("SendChatPresence indisponível na DLL.", "SendChatPresence unavailable in the DLL.", "SendChatPresence no disponible en la DLL.")
  let b = codificarJid(parsearJidString(jid))
  if b.len == 0: return t("JID inválido.", "Invalid JID.", "JID no válido.")
  lerCStrEFree(fnChatPresence(cstring(GO_UUID), unsafeAddr b[0], cint(b.len), cint(estado), cint(midia)))

proc neonizeSubscribePresence*(jid: string): string =
  ## Pede ao servidor o evento 20 (Presence) deste contato. A assinatura expira: refazer periodicamente.
  if dllHandle == nil or fnSubscribePresence == nil: return t("SubscribePresence indisponível na DLL.", "SubscribePresence unavailable in the DLL.", "SubscribePresence no disponible en la DLL.")
  let b = codificarJid(parsearJidString(jid))
  if b.len == 0: return t("JID inválido.", "Invalid JID.", "JID no válido.")
  lerCStrEFree(fnSubscribePresence(cstring(GO_UUID), unsafeAddr b[0], cint(b.len)))
