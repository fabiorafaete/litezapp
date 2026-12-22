## New group, new community and the Community screen.

import winim/lean
import std/[strutils, tables]
import accessibility, wppapi, contact_details, group_rules, group_actions, new_group, community_rules, community_screen, question_dialog,
  chat_list, saved_contacts, i18n
import chat_contact, chat_list_state, chat_list_view, chat_opening, chat_windows, contact_info, group_state, open_chat_state

proc startNewGroup*() =
  ## Mais opções > Novo grupo: escolher membros (agenda) e nome; o servidor cria e a conversa nova abre.
  if addressBook.len == 0: enviarComando(CMD_LISTAR_CONTATOS)
  let r = fluxoNovoGrupo(hwndChatParent, addressBook)
  if r.ok: criarGrupo(r.nome, r.membros)

proc requestToJoinCommunityGroup(grupo, nome, comunidade, avisos: string) =
  ## Enter num grupo para participar (no painel dos avisos ou na tela Comunidade), como no WhatsApp: grupo
  ## aberto entra na hora; com aprovação, o pedido vai aos admins. O resultado é falado quando o servidor responde.
  falar(t("Pedindo para entrar em ", "Asking to join ", "Pidiendo entrar en ") & nome & ".")
  enviarComando(CMD_ENTRAR_SUBGRUPO, grupo & SEP_CAMPO & comunidade & SEP_CAMPO & avisos)

proc groupsForCommunity(): seq[tuple[id, nome: string]] =
  ## Grupos que podem entrar numa comunidade: sou admin e ainda não estão em nenhuma.
  for c in chats:
    if c.isGroup and podeEntrarNaComunidade(c.groupFlags, c.communityKind): result.add (id: c.id, nome: c.name)

proc startNewCommunity*() =
  ## Mais opções > Nova comunidade: nome, descrição e, se houver, grupos de que você é admin para incluir.
  let r = fluxoNovaComunidade(hwndChatParent, groupsForCommunity())
  if r.ok: criarComunidade(r.nome, r.descricao, r.grupos)

proc addGroupToCommunity*(groupId: string) =
  ## More options of a group: choose one of the communities where the person is an admin.
  var found: seq[Chat]
  var names: seq[string]
  for c in chats:
    if c.communityKind == COMMUNITY_ANNOUNCEMENTS and c.communityId.len > 0 and c.groupFlags == "1":
      found.add c
      names.add(if c.communityName.len > 0: c.communityName else: c.name)
  if found.len == 0:
    falar(t("Você não é admin de nenhuma comunidade.", "You are not an admin of any community.", "No eres admin de ninguna comunidad."))
    return
  mostrarListaAcionavel(hwndChatParent, t("Adicionar grupo a uma comunidade", "Add group to a community", "Añadir grupo a una comunidad"), names,
    proc (dlg: HWND, i: int): tuple[fechar: bool, novoTexto: string] =
      falar(t("Adicionando o grupo.", "Adding the group.", "Añadiendo el grupo."))
      enviarComando(CMD_VINCULAR_GRUPOS, found[i].communityId & SEP_CAMPO & found[i].id & SEP_CAMPO & groupId)
      (true, ""))

proc withLastMessages(c: ComunidadeUI): ComunidadeUI =
  ## The groups the person is in get the row of the chat list, with the last message.
  result = c
  for g in result.grupos.mitems:
    if g.estado == egcParticipa: g.linha = communityGroupRow(g.id, g.nome)

proc leaveCommunity*(parent: HWND, communityId, name: string): bool =
  ## Asks and leaves. true = the person confirmed.
  if not askQuestion(parent, t("Sair da comunidade", "Leave the community", "Salir de la comunidad"),
      t("Você está saindo da comunidade ", "You are leaving the community ", "Estás saliendo de la comunidad ") & name &
        t(". Deseja sair?", ". Do you want to leave?", ". ¿Quieres salir?"),
      t("Você também sairá de todos os grupos dela.", "You will also leave all of its groups.", "También saldrás de todos sus grupos."),
      t("Sair", "Leave", "Salir"), t("Cancelar", "Cancel", "Cancelar")):
    falar(t("Cancelado.", "Canceled.", "Cancelado."))
    return false
  falar(t("Saindo da comunidade.", "Leaving the community.", "Saliendo de la comunidad."))
  enviarComando(CMD_SAIR_COMUNIDADE, communityId)
  true

proc openCommunityScreen(idx: int, returnTo: HWND) =
  ## "Community info": a tela com avisos, grupos (participo / para participar), membros e opções. Abre na hora com o que já se sabe e se completa quando o servidor responde.
  if idx < 0 or idx >= chats.len or chats[idx].communityId.len == 0: return
  let avisos = chats[idx].id
  let com = chats[idx].communityId
  var c = if communityCache.hasKey(avisos): lerComunidade(communityCache[avisos]) else: ComunidadeUI()
  c.avisos = avisos
  c.id = com
  if c.nome.len == 0: c.nome = (if chats[idx].communityName.len > 0: chats[idx].communityName else: chats[idx].name)
  c = withLastMessages(c)
  let info = chatInfoOf(idx)
  proc members(): GrupoPerfilUI =
    ## Everyone in the community is in the announcements. Without the admin actions: they would act on that group only.
    result = profileGroupOf(info)
    result.usuarioAtualEhAdmin = false
  var versaoVista = communityVersion.getOrDefault(avisos, 0)
  var membersSeen = groupUiVersion.getOrDefault(avisos, 0)
  var later: proc () = nil
  enviarComando(CMD_PARTICIPANTES_GRUPO, avisos)
  enviarComando(CMD_COMUNIDADE, avisos & SEP_CAMPO & com)
  let pedirDeNovo = proc () = enviarComando(CMD_COMUNIDADE, avisos & SEP_CAMPO & com)
  var abrir: tuple[id, nome: string]
  let acoes = AcoesComunidade(
    abrirConversa: proc (id, nome: string): bool =
      abrir = (id, nome)
      true,
    entrar: proc (g: GrupoCom) = requestToJoinCommunityGroup(g.id, g.nome, com, avisos),
    salvarNome: proc (nome: string) =
      salvarNomeGrupo(com, nome)
      pedirDeNovo(),
    salvarDescricao: proc (descricao: string) =
      salvarDescricaoGrupo(com, descricao)
      pedirDeNovo(),
    convidar: proc () = compartilharLinkGrupo(com),
    adicionarGrupos: proc (dlg: HWND) =
      var itens: seq[ItemMarcavel]
      for g in groupsForCommunity(): itens.add itemMarcavel(g.id, g.nome, "")
      if itens.len == 0:
        falar(t("Nenhum grupo para adicionar. Só entram grupos de que você é admin e que não estão em outra comunidade.", "No group to add. Only groups you admin that are not in another community.", "Ningún grupo para añadir. Solo entran grupos de los que eres admin y que no están en otra comunidad."))
        return
      let marcados = escolherVarios(dlg, t("Adicionar grupos existentes", "Add existing groups", "Añadir grupos existentes"), t("Grupos de que você é admin", "Groups you admin", "Grupos de los que eres admin"), t("Adicionar", "Add", "Añadir"),
                                    itens, proc (n: int): string = (if n == 0: t("Selecione pelo menos 1 grupo.", "Select at least 1 group.", "Selecciona al menos 1 grupo.") else: ""))
      if marcados.len > 0:
        falar(t("Adicionando os grupos.", "Adding the groups.", "Añadiendo los grupos."))
        enviarComando(CMD_VINCULAR_GRUPOS, com & SEP_CAMPO & avisos & SEP_CAMPO & marcados.join(",")),
    sair: proc (dlg: HWND): bool = leaveCommunity(dlg, com, c.nome),
    membro: proc (dlg: HWND, acao: AcaoMembro, p: ParticipanteGrupoUI): bool =
      let r = memberAction(dlg, acao, p)
      later = r.later
      r.closes)
  mostrarComunidade(hwndChatParent, c, members(), acoes,
    proc (): tuple[mudou: bool, c: ComunidadeUI, membros: GrupoPerfilUI] =
      let v = communityVersion.getOrDefault(avisos, 0)
      let m = groupUiVersion.getOrDefault(avisos, 0)
      var novo = if v != versaoVista and communityCache.hasKey(avisos): lerComunidade(communityCache[avisos]) else: c
      novo = withLastMessages(novo)
      if v == versaoVista and m == membersSeen and novo.grupos == c.grupos: return
      versaoVista = v
      membersSeen = m
      if novo.nome.len == 0: novo.nome = c.nome
      if novo.id.len == 0: novo.id = com
      c = novo
      (true, novo, members()))
  if later != nil: later()
  elif abrir.id.len > 0 and abrir.id != openChatId:
    if openChat(abrir.id, abrir.nome): falar(abrir.nome & ".")
  elif abrir.id.len > 0: discard SetFocus(hwndMessageList)   # its announcements, already open
  else: discard SetFocus(focusToReturnTo(returnTo, hwndBtnInfo))

openCommunityInfo = openCommunityScreen

proc onGroupCreated*(payload: string) =
  ## EV_GRUPO_CRIADO: id SEP_CAMPO nome SEP_CAMPO comunidade(1/0). Grupo: abre a conversa nova (como no
  ## WhatsApp). Comunidade: só avisa; ela aparece na lista com o grupo de avisos.
  let f = payload.split(SEP_CAMPO)
  if f.len < 3 or f[0].len == 0: return
  if f[2] == "1":
    falar(t("Comunidade ", "Community ", "Comunidad ") & f[1] & t(" criada.", " created.", " creada."))
    return
  openChat(f[0], f[1])
  falar(t("Grupo ", "Group ", "Grupo ") & f[1] & t(" criado.", " created.", " creado."))

proc openCommunityGroup*() =
  ## Enter na lista de grupos: avisos = volta para as mensagens; grupo onde já participo = abre; senão pede entrada.
  let r = SendMessageW(hwndCommunityList, LB_GETCURSEL, 0, 0).int
  if r < 0 or r >= communityRowMap.len: return
  let m = communityRowMap[r]
  if m == -1:
    discard SetFocus(hwndMessageList)
    falar(t("Avisos da comunidade.", "Community announcements.", "Avisos de la comunidad."))
    return
  let i = m
  if i >= communityGroupIds.len: return
  if communityJoined[i]:
    let id = communityGroupIds[i]         # copies: opening the chat empties these lists
    let name = communityGroupNames[i]
    if openChat(id, name): falar(t("Grupo ", "Group ", "Grupo ") & name & ".")
  elif i < communityRequested.len and communityRequested[i]:
    falar(t("Pedido enviado. Aguardando um admin aprovar.", "Request sent. Waiting for an admin to approve.", "Solicitud enviada. Esperando a que un admin apruebe."))
  else:
    requestToJoinCommunityGroup(communityGroupIds[i], communityGroupNames[i], openCommunityParent, openChatId)
