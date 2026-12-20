## Links: calls and groups joined or previewed by link.

import std/strutils
import i18n, neonize_calls, neonize_dll

proc neonizeLinkChamadaDisponivel*(): bool = fnCallLinkCreate != nil and fnCallLinkJoin != nil

proc neonizeCallLinkCreate*(video: bool): tuple[url, erro: string] =
  ## Cria um link de chamada reutilizável (até 20 s, na DLL): rodar na thread do WhatsApp. Sem dispositivo de som.
  if dllHandle == nil or fnCallLinkCreate == nil: return ("", SEM_LIGACAO_NA_DLL)
  let r = lerCStrEFree(fnCallLinkCreate(cstring(GO_UUID), video))
  let erro = erroDaDll(r)
  if erro.len > 0 or r.startsWith("ERR:"): return ("", (if erro.len > 0: erro else: t("falha", "failed", "falló")))
  if r.strip().len == 0: return ("", t("o servidor não devolveu o link", "the server didn't return the link", "el servidor no devolvió el enlace"))
  (r.strip(), "")

proc textoOuErro(r, falta: string): tuple[texto, erro: string] =
  ## Retorno "texto" ou "ERR: ..." das funções LiteZapp de convite.
  let erro = erroDaDll(r)
  if erro.len > 0 or r.startsWith("ERR:"): return ("", (if erro.len > 0: erro else: r[4 .. ^1].strip()))
  if r.strip().len == 0: return ("", falta)
  (r, "")

proc neonizeConvitesDisponivel*(): bool =
  ## DLL que mostra o convite de grupo e o link de chamada antes de entrar.
  fnGroupLinkPreview != nil and fnGroupLinkJoin != nil and fnCallLinkPreview != nil

proc neonizeCallLinkPreview*(link: string, video: bool): tuple[texto, erro: string] =
  ## Quem criou o link de chamada, vídeo e aprovação, sem entrar (até 20 s): rodar na thread do WhatsApp.
  ## texto = vídeo SEP_CAMPO aprovação SEP_CAMPO host SEP_CAMPO criador SEP_CAMPO telefone do criador.
  if dllHandle == nil or fnCallLinkPreview == nil: return ("", SEM_LIGACAO_NA_DLL)
  textoOuErro(lerCStrEFree(fnCallLinkPreview(cstring(GO_UUID), cstring(link), video)), t("o servidor não devolveu o link", "the server didn't return the link", "el servidor no devolvió el enlace"))

proc neonizeGroupLinkPreview*(codigo: string): tuple[texto, erro: string] =
  ## Dados do grupo pelo convite, sem entrar (até 20 s). Campos em litezapp_convites.go (textoPreviaGrupo).
  if dllHandle == nil or fnGroupLinkPreview == nil: return ("", t("GroupLinkPreview indisponível nesta versão da DLL Neonize.", "GroupLinkPreview unavailable in this version of the Neonize DLL.", "GroupLinkPreview no disponible en esta versión de la DLL de Neonize."))
  textoOuErro(lerCStrEFree(fnGroupLinkPreview(cstring(GO_UUID), cstring(codigo))), t("grupo não encontrado", "group not found", "grupo no encontrado"))

proc neonizeGroupLinkJoin*(codigo: string): tuple[jid, erro: string] =
  ## Entra no grupo pelo convite; num grupo que pede aprovação, manda o pedido aos admins. Devolve o jid.
  if dllHandle == nil or fnGroupLinkJoin == nil: return ("", t("GroupLinkJoin indisponível nesta versão da DLL Neonize.", "GroupLinkJoin unavailable in this version of the Neonize DLL.", "GroupLinkJoin no disponible en esta versión de la DLL de Neonize."))
  let r = textoOuErro(lerCStrEFree(fnGroupLinkJoin(cstring(GO_UUID), cstring(codigo))), t("o servidor não devolveu o grupo", "the server didn't return the group", "el servidor no devolvió el grupo"))
  (r.texto.strip(), r.erro)

proc neonizeCallLinkJoin*(link: string, video: bool, aprovacao: int): tuple[id, erro: string, naEspera: bool] =
  ## Entra na chamada do link (como host, se você o criou). `aprovacao`: 1 exige aprovação, 0 deixa entrar
  ## direto, -1 não mexe. Abre microfone e alto-falante: vai pela thread MTA, como neonizeCallStart.
  ## `naEspera`: você ficou na sala de espera do link de outra pessoa (aguarda o criador aprovar).
  if dllHandle == nil or fnCallLinkJoin == nil: return ("", SEM_LIGACAO_NA_DLL, false)
  let r = pedirCallEmMta(pcLink, link, video, aprovacao)
  let erro = erroDaDll(r)
  if erro.len > 0 or r.startsWith("ERR:"): return ("", (if erro.len > 0: erro else: t("falha", "failed", "falló")), false)
  let f = r.strip().split('\x1f')            # "id" (DLL anterior) ou "id SEP_CAMPO espera"
  if f[0].len == 0: return ("", t("a ligação não começou", "the call didn't start", "la llamada no empezó"), false)
  (f[0], "", f.len > 1 and f[1] == "1")
