## Groups and communities. These run in the WhatsApp thread and block only it.
## An empty result means it worked. Otherwise it is the error for the log: the screen says its own text.

import std/[strutils, times]
import protobuf_mini, i18n, neonize_dll

proc neonizeGetJoinedGroups*(): PbJoinedGroupsRet =
  if dllHandle == nil or fnGetJoinedGroups == nil:
    return PbJoinedGroupsRet(erro: t("Neonize não carregada.", "Neonize isn't loaded.", "Neonize no está cargada."))
  let raw = lerBytesRet(fnGetJoinedGroups(cstring(GO_UUID)))
  if raw.len == 0: return PbJoinedGroupsRet()
  decodificarJoinedGroupsRet(raw)

proc neonizeGetGroupInfo*(grupo: string): tuple[info: PbGroupInfo, erro: string] =
  ## Só um grupo (mais leve que GetJoinedGroups): nome, descrição, permissões, temporárias e participantes.
  if dllHandle == nil or fnGetGroupInfo == nil: return (PbGroupInfo(), "GetGroupInfo" & SEM_FUNCAO)
  let b = jidBytes(grupo)
  if b.len == 0: return (PbGroupInfo(), t("JID inválido.", "Invalid JID.", "JID no válido."))
  let raw = lerBytesRet(fnGetGroupInfo(cstring(GO_UUID), unsafeAddr b[0], cint(b.len)))
  if raw.len == 0: return (PbGroupInfo(), t("Resposta vazia em GetGroupInfo.", "Empty response from GetGroupInfo.", "Respuesta vacía de GetGroupInfo."))
  decodificarGetGroupInfoRet(raw)

proc neonizeCommunityMembers*(community: string): tuple[members: seq[PbJid], error: string] =
  ## Everyone in any group of the community. The announcements group may not have all of them.
  if dllHandle == nil or fnCommunityMembers == nil: return (@[], "GetLinkedGroupsParticipants" & SEM_FUNCAO)
  let b = jidBytes(community)
  if b.len == 0: return (@[], "invalid JID")
  decodeCommunityMembers(lerBytesRet(fnCommunityMembers(cstring(GO_UUID), unsafeAddr b[0], cint(b.len))))

proc neonizeCriarGrupo*(nome: string, jids: seq[string], comunidade = false): tuple[info: PbGroupInfo, erro: string] =
  ## Cria um grupo (com os participantes) ou uma comunidade (sem participantes; o WhatsApp cria junto o grupo
  ## de avisos). Devolve o grupo como o servidor o registrou.
  if dllHandle == nil or fnCreateGroup == nil: return (PbGroupInfo(), "CreateGroup" & SEM_FUNCAO)
  var lista: seq[PbJid]
  for j in jids:
    if j.strip().len > 0: lista.add parsearJidString(j)
  let b = codificarReqCreateGroup(nome, lista, comunidade)
  let raw = lerBytesRet(fnCreateGroup(cstring(GO_UUID), unsafeAddr b[0], cint(b.len)))
  if raw.len == 0: return (PbGroupInfo(), t("Resposta vazia em CreateGroup.", "Empty response from CreateGroup.", "Respuesta vacía de CreateGroup."))
  decodificarGetGroupInfoRet(raw)

proc neonizeVincularGrupo*(comunidade, grupo: string): string =
  ## Põe um grupo existente (do qual sou admin) dentro da comunidade.
  if dllHandle == nil or fnLinkGroup == nil: return "LinkGroup" & SEM_FUNCAO
  let p = jidBytes(comunidade)
  let f = jidBytes(grupo)
  if p.len == 0 or f.len == 0: return t("JID inválido.", "Invalid JID.", "JID no válido.")
  lerCStrEFree(fnLinkGroup(cstring(GO_UUID), unsafeAddr p[0], cint(p.len), unsafeAddr f[0], cint(f.len)))

type
  GrupoDaComunidade* = tuple[jid, nome: string, avisos: bool]

proc neonizeGruposDaComunidade*(comunidade: string): tuple[grupos: seq[GrupoDaComunidade], erro: string] =
  ## Todos os grupos da comunidade (os que participo e os que posso pedir para entrar), com o de avisos marcado.
  if dllHandle == nil or fnGruposDaComunidade == nil: return (@[], "LzGruposDaComunidade" & SEM_FUNCAO)
  let bruto = lerCStrEFree(fnGruposDaComunidade(cstring(GO_UUID), cstring(comunidade)))
  if bruto.startsWith("ERRO\x1f"): return (@[], bruto[5 .. ^1])
  for reg in bruto.split('\x1e'):
    let f = reg.split('\x1f')
    if f.len >= 3 and f[0].len > 0: result.grupos.add (jid: f[0], nome: f[1], avisos: f[2] == "1")

proc neonizeEntrarGrupoComunidade*(comunidade, grupo: string): tuple[resultado, detalhe: string] =
  ## Como tocar num grupo da comunidade no app oficial: resultado "entrou", "pedido" (aguarda um admin) ou
  ## "erro"; detalhe = resposta do servidor (para o log).
  if dllHandle == nil or fnEntrarGrupoComunidade == nil: return ("erro", "LzEntrarGrupoComunidade" & SEM_FUNCAO)
  let bruto = lerCStrEFree(fnEntrarGrupoComunidade(cstring(GO_UUID), cstring(comunidade), cstring(grupo)))
  let i = bruto.find('\x1f')
  let cab = if i < 0: bruto else: bruto[0 ..< i]
  let det = if i < 0: "" else: bruto[i + 1 .. ^1]
  result = ((if cab in ["entrou", "pedido"]: cab else: "erro"), det)

proc neonizeSairComunidade*(comunidade: string): string =
  ## Sai da comunidade e de todos os grupos dela. Devolve "" se deu certo, senão o erro.
  if dllHandle == nil or fnSairComunidade == nil: return "LzSairComunidade" & SEM_FUNCAO
  lerCStrEFree(fnSairComunidade(cstring(GO_UUID), cstring(comunidade)))

proc neonizeSairDoGrupo*(grupo: string): string =
  if dllHandle == nil or fnLeaveGroup == nil: return "LeaveGroup" & SEM_FUNCAO
  let b = jidBytes(grupo)
  if b.len == 0: return t("JID inválido.", "Invalid JID.", "JID no válido.")
  lerCStrEFree(fnLeaveGroup(cstring(GO_UUID), unsafeAddr b[0], cint(b.len)))

proc neonizeNomeDoGrupo*(grupo, nome: string): string =
  if dllHandle == nil or fnSetGroupName == nil: return "SetGroupName" & SEM_FUNCAO
  let b = jidBytes(grupo)
  if b.len == 0: return t("JID inválido.", "Invalid JID.", "JID no válido.")
  lerCStrEFree(fnSetGroupName(cstring(GO_UUID), unsafeAddr b[0], cint(b.len), cstring(nome)))

proc neonizeDescricaoDoGrupo*(grupo, idAnterior, texto: string): string =
  ## idAnterior = topicId atual (vazio se não houver); o novo id a DLL gera sozinha.
  if dllHandle == nil or fnSetGroupTopic == nil: return "SetGroupTopic" & SEM_FUNCAO
  let b = jidBytes(grupo)
  if b.len == 0: return t("JID inválido.", "Invalid JID.", "JID no válido.")
  lerCStrEFree(fnSetGroupTopic(cstring(GO_UUID), unsafeAddr b[0], cint(b.len), cstring(idAnterior),
                               cstring(""), cstring(texto)))

type
  ConfigGrupo* = enum
    cgSoAdminsEnviam      ## SetGroupAnnounce
    cgSoAdminsEditam      ## SetGroupLocked
    cgAprovarNovos        ## SetGroupJoinApprovalMode
    cgSoAdminsAdicionam   ## SetGroupMemberAddMode ("admin_add" / "all_member_add")

proc neonizeConfigDoGrupo*(grupo: string, cfg: ConfigGrupo, ligar: bool): string =
  let b = jidBytes(grupo)
  if dllHandle == nil: return t("Neonize não carregada.", "Neonize isn't loaded.", "Neonize no está cargada.")
  if b.len == 0: return t("JID inválido.", "Invalid JID.", "JID no válido.")
  let p = unsafeAddr b[0]
  case cfg
  of cgSoAdminsEnviam:
    if fnSetGroupAnnounce == nil: return "SetGroupAnnounce" & SEM_FUNCAO
    lerCStrEFree(fnSetGroupAnnounce(cstring(GO_UUID), p, cint(b.len), ligar))
  of cgSoAdminsEditam:
    if fnSetGroupLocked == nil: return "SetGroupLocked" & SEM_FUNCAO
    lerCStrEFree(fnSetGroupLocked(cstring(GO_UUID), p, cint(b.len), ligar))
  of cgAprovarNovos:
    if fnSetGroupJoinApproval == nil: return "SetGroupJoinApprovalMode" & SEM_FUNCAO
    lerCStrEFree(fnSetGroupJoinApproval(cstring(GO_UUID), p, cint(b.len), ligar))
  of cgSoAdminsAdicionam:
    if fnSetGroupMemberAddMode == nil: return "SetGroupMemberAddMode" & SEM_FUNCAO
    lerCStrEFree(fnSetGroupMemberAddMode(cstring(GO_UUID), p, cint(b.len),
                                         cstring(if ligar: "admin_add" else: "all_member_add")))

proc neonizeJoinRequests*(group: string): tuple[people: seq[PbJoinRequest], error: string] =
  if dllHandle == nil or fnJoinRequests == nil: return (@[], "GetGroupRequestParticipants" & SEM_FUNCAO)
  let b = jidBytes(group)
  if b.len == 0: return (@[], t("JID inválido.", "Invalid JID.", "JID no válido."))
  decodeJoinRequests(lerBytesRet(fnJoinRequests(cstring(GO_UUID), unsafeAddr b[0], cint(b.len))))

proc changeMembers(call: FnUpdateParticipants, name, group: string, jids: seq[string], action: string):
    tuple[falhas: seq[tuple[jid: string, codigo: int]], erro: string] =
  ## `falhas` = who did not change, with the code of the server.
  if dllHandle == nil or call == nil:
    result.erro = name & SEM_FUNCAO
    return
  let b = jidBytes(group)
  var list: seq[PbJid]
  for j in jids:
    if j.strip().len > 0: list.add parsearJidString(j)
  if b.len == 0 or list.len == 0:
    result.erro = t("Parâmetros inválidos.", "Invalid parameters.", "Parámetros no válidos.")
    return
  let arr = codificarJidArray(list)
  let raw = lerBytesRet(call(cstring(GO_UUID), unsafeAddr b[0], cint(b.len), unsafeAddr arr[0], cint(arr.len), cstring(action)))
  if raw.len == 0:
    result.erro = t("Resposta vazia em ", "Empty response from ", "Respuesta vacía de ") & name & "."
    return
  let r = decodificarUpdateParticipantsRet(raw)
  result.erro = r.erro
  for f in r.falhas: result.falhas.add (jid: jidParaString(f.jid), codigo: f.codigo)

proc neonizeAnswerJoinRequests*(group: string, jids: seq[string], action: string):
    tuple[falhas: seq[tuple[jid: string, codigo: int]], erro: string] =
  ## action: "approve" or "reject".
  changeMembers(fnAnswerJoinRequests, "UpdateGroupRequestParticipants", group, jids, action)

proc neonizeMembrosDoGrupo*(grupo: string, jids: seq[string], acao: string): tuple[falhas: seq[tuple[jid: string, codigo: int]], erro: string] =
  ## acao: "add", "remove", "promote" ou "demote". `falhas` = quem não mudou (com o código do servidor).
  changeMembers(fnUpdateGroupParticipants, "UpdateGroupParticipants", grupo, jids, acao)

proc neonizeTemporarias*(chat: string, segundos: int64): string =
  ## Mensagens temporárias da conversa (0, 86400, 604800 ou 7776000). A DLL recebe time.Duration (nanossegundos).
  if dllHandle == nil or fnSetDisappearingTimer == nil: return "SetDisappearingTimer" & SEM_FUNCAO
  let b = jidBytes(chat)
  if b.len == 0: return t("JID inválido.", "Invalid JID.", "JID no válido.")
  lerCStrEFree(fnSetDisappearingTimer(cstring(GO_UUID), unsafeAddr b[0], cint(b.len),
                                      segundos * 1_000_000_000'i64,
                                      int64(epochTime() * 1000.0)))   # 0 would be read as 1970, older than the current one

proc neonizeLinkDoGrupo*(grupo: string, revogar = false): tuple[texto, erro: string] =
  if dllHandle == nil or fnGetGroupInviteLink == nil: return ("", "GetGroupInviteLink" & SEM_FUNCAO)
  let b = jidBytes(grupo)
  if b.len == 0: return ("", t("JID inválido.", "Invalid JID.", "JID no válido."))
  let raw = lerBytesRet(fnGetGroupInviteLink(cstring(GO_UUID), unsafeAddr b[0], cint(b.len), revogar))
  if raw.len == 0: return ("", t("Resposta vazia em GetGroupInviteLink.", "Empty response from GetGroupInviteLink.", "Respuesta vacía de GetGroupInviteLink."))
  decodificarStrErro(raw, 1, 2)
