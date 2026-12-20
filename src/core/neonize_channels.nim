## Channels (newsletters). These run in the WhatsApp thread.

import protobuf_mini, i18n, neonize_dll

proc neonizeCanaisSeguidos*(): tuple[canais: seq[PbCanal], erro: string] =
  ## Os canais que a conta segue (e os que ela administra).
  if dllHandle == nil or fnCanaisSeguidos == nil: return (@[], "GetSubscribedNewsletters" & SEM_FUNCAO)
  let raw = lerBytesRet(fnCanaisSeguidos(cstring(GO_UUID)))
  if raw.len == 0: return (@[], "")
  decodificarCanaisRet(raw)

proc neonizeAtualizacoesDoCanal*(canal: string, quantas: int, antesDe = 0): tuple[itens: seq[PbAtualizacaoCanal], erro: string] =
  ## As atualizações mais recentes do canal (antesDe = id do servidor da mais antiga já lida, para as anteriores).
  if dllHandle == nil or fnCanalAtualizacoes == nil: return (@[], "GetNewsletterMessages" & SEM_FUNCAO)
  let b = jidBytes(canal)
  if b.len == 0: return (@[], t("JID inválido.", "Invalid JID.", "JID no válido."))
  let raw = lerBytesRet(fnCanalAtualizacoes(cstring(GO_UUID), unsafeAddr b[0], cint(b.len), cint(quantas), cint(antesDe)))
  if raw.len == 0: return (@[], "")
  decodificarAtualizacoesCanalRet(raw)

proc neonizeSeguirCanal*(canal: string, seguir: bool): string =
  ## Seguir (true) ou deixar de seguir (false). "" = deu certo.
  let f = if seguir: fnSeguirCanal else: fnDeixarCanal
  if dllHandle == nil or f == nil: return (if seguir: "FollowNewsletter" else: "UnfollowNewsletter") & SEM_FUNCAO
  let b = jidBytes(canal)
  if b.len == 0: return t("JID inválido.", "Invalid JID.", "JID no válido.")
  lerCStrEFree(f(cstring(GO_UUID), unsafeAddr b[0], cint(b.len)))

proc neonizeSilenciarCanal*(canal: string, silenciar: bool): string =
  if dllHandle == nil or fnSilenciarCanal == nil: return "NewsletterToggleMute" & SEM_FUNCAO
  let b = jidBytes(canal)
  if b.len == 0: return t("JID inválido.", "Invalid JID.", "JID no válido.")
  lerCStrEFree(fnSilenciarCanal(cstring(GO_UUID), unsafeAddr b[0], cint(b.len), silenciar))

proc neonizeReagirCanal*(canal: string, serverId: int64, emoji: string): string =
  ## Reação a uma atualização do canal. Emoji vazio tira a reação.
  if dllHandle == nil or fnReagirCanal == nil: return "NewsletterSendReaction" & SEM_FUNCAO
  let b = jidBytes(canal)
  if b.len == 0: return t("JID inválido.", "Invalid JID.", "JID no válido.")
  lerCStrEFree(fnReagirCanal(cstring(GO_UUID), unsafeAddr b[0], cint(b.len), cint(serverId), cstring(emoji), cstring("")))

proc neonizeCanalPeloConvite*(codigo: string): tuple[canal: PbCanal, erro: string] =
  ## Dados do canal pelo código do link (whatsapp.com/channel/CODIGO).
  if dllHandle == nil or fnCanalPeloConvite == nil: return (PbCanal(), "GetNewsletterInfoWithInvite" & SEM_FUNCAO)
  let raw = lerBytesRet(fnCanalPeloConvite(cstring(GO_UUID), cstring(codigo)))
  if raw.len == 0: return (PbCanal(), t("Resposta vazia.", "Empty response.", "Respuesta vacía."))
  decodificarCanalRet(raw)
