## People waiting to be approved in a group: "Pedidos para entrar", in the group info, for admins.

import winim/lean
import std/[strutils, times]
import accessibility, contact_details, i18n, message_popup, wppapi

const
  ID_APPROVE = 3701
  ID_REJECT = 3702

type JoinRequest = object
  jid, name: string
  time: int64

var
  requestedGroup = ""         ## group whose list the person asked for
  askingDialog: HWND = 0      ## the group info it was asked from, which the answer opens over

proc askJoinRequests*(dlg: HWND, groupId: string) =
  requestedGroup = groupId
  askingDialog = dlg
  falar(t("Procurando pedidos para entrar.", "Looking for join requests.", "Buscando solicitudes de ingreso."))
  enviarComando(CMD_JOIN_REQUESTS, groupId)

proc rowOf(r: JoinRequest): string =
  result = r.name
  if r.time > 0:
    let at = fromUnix(r.time).local
    result.add t(", pediu em ", ", asked on ", ", lo pidió el ") & shortDate(at) & " " & at.format("HH:mm")

proc chooseAnswer(parent: HWND, name: string): int =
  let menu = CreatePopupMenu()
  discard AppendMenuW(menu, MF_STRING, ID_APPROVE.UINT_PTR, t("Aprovar", "Approve", "Aprobar"))
  discard AppendMenuW(menu, MF_STRING, ID_REJECT.UINT_PTR, t("Recusar", "Reject", "Rechazar"))
  falar(t("Opções de ", "Options for ", "Opciones de ") & name & ".")
  mostrarPopup(parent, menu, GetFocus(), semVolta = true)

proc answer(groupId: string, approve: bool, jids: seq[string]) =
  enviarComando(CMD_ANSWER_JOIN_REQUESTS, groupId & SEP_CAMPO & (if approve: "approve" else: "reject") & SEP_CAMPO & jids.join(","))

proc onJoinRequests*(payload: string) =
  ## EV_JOIN_REQUESTS: group, error and the people, each one with jid, name and time.
  let parts = payload.split(SEP_GRUPO)
  if parts.len < 3 or parts[0] != requestedGroup: return
  let groupId = requestedGroup
  requestedGroup = ""
  let parent = askingDialog
  askingDialog = 0
  # The person closed the group info, or opened something over it: this answer is no longer wanted.
  if IsWindow(parent) == 0 or IsWindowVisible(parent) == 0 or IsWindowEnabled(parent) == 0: return
  if parts[1].len > 0:
    falar(parts[1])
    return
  var waiting: seq[JoinRequest]
  for item in parts[2].split(SEP_REG):
    let f = item.split(SEP_CAMPO)
    if f.len >= 3: waiting.add JoinRequest(jid: f[0], name: f[1], time: (try: parseBiggestInt(f[2]) except ValueError: 0))
  if waiting.len == 0:
    falar(t("Ninguém está esperando para entrar.", "Nobody is waiting to join.", "Nadie está esperando para entrar."))
    return
  var answered = newSeq[bool](waiting.len)
  var people: seq[string]
  for r in waiting: people.add rowOf(r)
  mostrarSecoesAcionaveis(parent, t("Pedidos para entrar", "Join requests", "Solicitudes de ingreso"),
    @[SecaoLista(nome: t("Pedidos para entrar", "Join requests", "Solicitudes de ingreso") & " (" & $waiting.len & ")", textos: people),
      SecaoLista(nome: t("Opções", "Options", "Opciones"), botoes: true,
                 textos: @[t("Aprovar todos", "Approve all", "Aprobar todas")])],
    proc (dlg: HWND, section, i: int): tuple[fechar: bool, novoTexto: string] =
      if section == 1:
        var left: seq[string]
        for k, r in waiting:
          if not answered[k]: left.add r.jid
        if left.len > 0: answer(groupId, true, left)
        return (true, "")
      if i >= waiting.len: return
      if answered[i]:
        falar(t("Já respondido.", "Already answered.", "Ya respondido."))
        return
      let choice = chooseAnswer(dlg, waiting[i].name)
      if choice notin [ID_APPROVE, ID_REJECT]: return
      answered[i] = true
      answer(groupId, choice == ID_APPROVE, @[waiting[i].jid])
      (false, waiting[i].name & ", " & (if choice == ID_APPROVE: t("aprovado", "approved", "aprobado")
                                        else: t("recusado", "rejected", "rechazado"))))
