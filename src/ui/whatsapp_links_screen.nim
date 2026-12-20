## Opens WhatsApp links (group, channel, call, chat) inside the program.

import winim/lean
import std/strutils
import accessibility, wppapi, attachments, call_screen_window, group_details, whatsapp_links, chat_list, whatsapp_link_dialog,
  invites, i18n
import channel_screen, channels_tab, chat_access, chat_list_state, chat_opening, chat_windows
from neonize_ffi import neonizeConvitesDisponivel

proc creatorName(id, pn: string): string {.nimcall.} =
  ## Quem criou o grupo ou o link: contato salvo, nome conhecido ou o número.
  for j in [pn, id]:
    if j.len > 0:
      let n = chatNameById(j)
      if n.len > 0: return n
  if pn.len > 0: "+" & pn.split('@')[0] else: ""

proc isInGroup(jid: string): bool {.nimcall.} = chats.find(jid) >= 0

proc returnFocus*(h: HWND) =
  if h != 0 and IsWindow(h) != 0: discard SetFocus(h)

proc openWhatsAppLinkScreen*(url: string): bool {.nimcall.} =
  ## Link do WhatsApp: a tela do próprio programa (como no WhatsApp), nunca o navegador.
  ## false = não é link do WhatsApp (quem chamou segue com o navegador).
  let wa = lerLinkWhatsApp(url)
  if wa.tipo == lwNenhum or hwndChatParent == 0: return false
  result = true
  if wa.tipo in {lwGrupo, lwChamada} and not neonizeConvitesDisponivel():
    falar(textoFalhaLinkWhatsApp(wa.tipo, "dll"))
    return
  let foco = GetFocus()
  let e = mostrarLinkWhatsApp(hwndChatParent, wa, creatorName, isInGroup)
  if not e.escolheu:
    returnFocus(foco)
    return
  case e.acao
  of acvEntrarGrupo, acvPedirEntrada:
    let pedido = e.acao == acvPedirEntrada
    falar(if pedido: t("Enviando o pedido.", "Sending the request.", "Enviando la solicitud.")
          else: t("Entrando no grupo ", "Joining the group ", "Uniéndote al grupo ") & e.grupo.nome & ".")
    enviarComando(CMD_GRUPO_ENTRAR_LINK, wa.codigo & SEP_CAMPO & e.grupo.nome & SEP_CAMPO & (if pedido: "1" else: "0"))
    returnFocus(foco)
  of acvAbrirConversa:
    let n = chatNameById(e.grupo.jid)
    openChat(e.grupo.jid, (if n.len > 0: n else: e.grupo.nome))
  of acvEntrarChamada:
    entrarNoLinkChamada(wa.url, e.chamada.video)
  of acvSeguirCanal:
    falar(t("Seguindo o canal.", "Following the channel.", "Siguiendo el canal."))
    enviarComando(CMD_SEGUIR_CANAL_LINK, wa.url)
    returnFocus(foco)
  of acvAbrirCanal:
    let ix = channelById(e.canal.id)
    if ix >= 0: openChannelScreen(ix)
    else: falar(t("O canal ainda não apareceu na lista. Tente de novo em instantes.", "The channel isn't in the list yet. Try again in a moment.", "El canal aún no aparece en la lista. Inténtalo de nuevo en un momento."))

proc onGroupJoinedByLink*(payload: string) =
  ## EV_GRUPO_ENTRAR_LINK: jid SEP_CAMPO nome SEP_CAMPO erro SEP_CAMPO pedido. Entrou: abre a conversa do grupo.
  let f = payload.split(SEP_CAMPO)
  if f.len < 4: return
  let (jid, nome, erro, pedido) = (f[0], f[1], f[2], f[3] == "1")
  if erro.len > 0:
    falar(textoFalhaLinkWhatsApp(lwGrupo, erro))
    return
  if not pedido and jid.len > 0: openChat(jid, nome)
  falar(textoEntrouNoGrupo(nome, pedido))

proc openExternalLink*(url: string) =
  ## Link que chegou de fora (protocolo "whatsapp:", linha de comando ou "Abrir link do WhatsApp").
  if not openWhatsAppLinkScreen(url):
    falar(t("Este tipo de link do WhatsApp ainda não abre no LiteZapp.", "This kind of WhatsApp link doesn't open in LiteZapp yet.", "Este tipo de enlace de WhatsApp aún no se abre en LiteZapp."))

proc openTypedWhatsAppLink*() =
  ## "Mais opções" > "Abrir link do WhatsApp": o link que veio de fora (no computador, o site do link de chamada
  ## não passa para nenhum aplicativo). Sempre pede o link: um link do WhatsApp copiado já vem no campo,
  ## selecionado, e colar outro (Ctrl+V) ou digitar o substitui. O botão é Abrir.
  let copiado = textoDaAreaDeTransferencia().strip()
  let inicial = if copiado.len <= 300 and lerLinkWhatsApp(copiado).tipo != lwNenhum: copiado else: ""
  var link = ""
  if not pedirTextoCurto(hwndChatParent, t("Abrir link do WhatsApp", "Open WhatsApp link", "Abrir enlace de WhatsApp"),
                         t("Link do grupo, da chamada ou do canal", "Group, call or channel link", "Enlace del grupo, de la llamada o del canal"),
                         inicial, 300, link, rotuloOk = t("Abrir", "Open", "Abrir")) or link.strip().len == 0:
    return
  openExternalLink(link.strip())
