# Groups: members, name, description, settings, creation and link.
# Part of wppapi.nim: included by it, does not compile alone. The order of the includes matters.

# LiteZapp — Grupos e dados do contato: sair, adicionar/remover/promover membros, nome, descrição,
# permissões, link de convite, mensagens temporárias, recado, foto do perfil e grupos em comum.
# Parte do wppapi.nim: é incluído por ele (include) e não compila sozinho. A ordem dos includes importa.
#
# Tudo roda no thread do WPP: a tela já respondeu na hora ("Salvando...") e segue livre. O resultado volta
# falado (EV_ACAO_OK / EV_ERRO) e, quando muda o grupo, a lista nova vai à tela (recarregarGrupo).

proc semConexao(acao: string): bool =
  ## Avisa e devolve true quando não há conexão (nada disso funciona sem o servidor).
  enviarEvento(EV_ERRO, t("Sem conexão com o WhatsApp. Não foi possível ", "No connection to WhatsApp. Couldn't ",
                          "Sin conexión con WhatsApp. No se pudo ") & acao & ".")
  true

proc grupoConectado(e: var Estado, gid, acao: string): bool =
  ## Grupo válido e conexão ativa; senão avisa (sem conexão) ou ignora (id inválido).
  if gid.len == 0 or not ehGrupo(gid): return false
  if e.modo != mConectado: return not semConexao(acao)
  true

proc nomeDoGrupoEstado(e: var Estado, gid: string): string =
  if e.gruposMeta.hasKey(gid) and e.gruposMeta[gid].name.len > 0: return e.gruposMeta[gid].name
  let c = e.chatsHist.getOrDefault(gid, PbConversation())
  primeiroNaoVazio(c.displayName, c.name, t("grupo", "group", "grupo"))

proc textoFalhaMembro(codigo: int): string =
  ## Códigos que o servidor devolve por participante em UpdateGroupParticipants.
  case codigo
  of 403: t("a privacidade da pessoa não permite que você a adicione; envie o link de convite",
            "their privacy settings don't allow you to add them; send the invite link",
            "su privacidad no te permite añadirla; envía el enlace de invitación")
  of 408: t("a pessoa saiu do grupo há pouco tempo e não pode ser adicionada agora",
            "they left the group recently and can't be added right now",
            "salió del grupo hace poco y no se puede añadir ahora")
  of 409: t("já está no grupo", "already in the group", "ya está en el grupo")
  of 401: t("a pessoa bloqueou você", "they blocked you", "te bloqueó")
  of 404: t("o número não tem WhatsApp", "this number isn't on WhatsApp", "este número no tiene WhatsApp")
  of 500: t("o grupo está cheio", "the group is full", "el grupo está lleno")
  else: t("o servidor recusou (código ", "the server refused (code ", "el servidor lo rechazó (código ") & $codigo & ")"

proc leaveGroupNow(e: var Estado, id: string): bool {.gcsafe.} =
  ## LeaveGroup. false: it did not leave, and the person was told why.
  if not grupoConectado(e, id, t("sair do grupo", "leave the group", "salir del grupo")): return
  let err = neonizeSairDoGrupo(id)
  if err.len > 0:
    escreverLog("SAIR_GRUPO (" & id & "): " & err)
    enviarEvento(EV_ERRO, t("Não foi possível sair do grupo.", "Couldn't leave the group.", "No se pudo salir del grupo."))
    return
  markGroupLeft(e, id)
  true

proc cmdSairGrupo(e: var Estado, payload: string) =
  ## chatId do grupo. A conversa fica na lista (como no WhatsApp), só sem poder enviar.
  let id = normalizarJid(payload)
  if not leaveGroupNow(e, id): return
  reenviarListaChats(e)
  enviarEvento(EV_ACAO_OK, t("Você saiu do grupo.", "You left the group.", "Saliste del grupo."))

proc aplicarMudancaMembros(e: var Estado, gid, acao: string, jids: seq[string], okTexto, verbo: string) =
  ## UpdateGroupParticipants e o resumo falado (quem não mudou e por quê). Depois relê o grupo.
  let r = if acao in ["approve", "reject"]: neonizeAnswerJoinRequests(gid, jids, acao)
          else: neonizeMembrosDoGrupo(gid, jids, acao)
  if r.erro.len > 0 and r.falhas.len == 0:
    escreverLog("GRUPO_MEMBROS " & acao & " (" & gid & "): " & r.erro)
    enviarEvento(EV_ERRO, t("Não foi possível ", "Couldn't ", "No se pudo ") & verbo &
                 t(". Confira se você ainda é admin do grupo.", ". Check that you're still a group admin.",
                   ". Comprueba que sigues siendo administrador del grupo."))
    return
  let ok = jids.len - r.falhas.len
  var partes: seq[string]
  if ok > 0: partes.add okTexto & (if jids.len > 1: " (" & $ok & t(" de ", " of ", " de ") & $jids.len & ")" else: "") & "."
  for f in r.falhas:
    let quem = formatarFone(parteUsuario(f.jid))
    partes.add (if quem.len > 0: quem else: t("Um contato", "A contact", "Un contacto")) & ": " & textoFalhaMembro(f.codigo) & "."
  enviarEvento(if ok > 0: EV_ACAO_OK else: EV_ERRO, partes.join(" "))
  recarregarGrupo(e, gid)

proc cmdJoinRequests(e: var Estado, payload: string) =
  let group = normalizarJid(payload)
  let (people, error) = if e.modo == mConectado: neonizeJoinRequests(group)
                        else: (newSeq[PbJoinRequest](), "offline")
  var rows: seq[string]
  for p in people:
    let jid = jidParaString(p.jid)
    var name = nomeParaMostrar(resolverNomeContatoMsg(e, jid, ""))
    if name.len == 0: name = formatarFone(parteUsuario(jid))
    rows.add [jid, limpar(name), $p.time].join($SEP_CAMPO)
  if error.len > 0: escreverLog("JOIN REQUESTS (" & group & "): " & error)
  let told = if error.len == 0: "" else: t("Não foi possível ver os pedidos para entrar.", "Couldn't get the join requests.",
                                           "No se pudieron ver las solicitudes de ingreso.")
  enviarEvento(EV_JOIN_REQUESTS, group & SEP_GRUPO & told & SEP_GRUPO & rows.join($SEP_REG))

proc cmdAnswerJoinRequests(e: var Estado, payload: string) =
  let f = campos(payload, 3)
  if f.len < 3 or f[1] notin ["approve", "reject"]: return
  let approve = f[1] == "approve"
  let verb = if approve: t("aprovar o pedido", "approve the request", "aprobar la solicitud")
             else: t("recusar o pedido", "reject the request", "rechazar la solicitud")
  let group = normalizarJid(f[0])
  if not grupoConectado(e, group, verb): return
  aplicarMudancaMembros(e, group, f[1], f[2].split(','),
                        (if approve: t("Entrada aprovada", "Join request approved", "Ingreso aprobado")
                         else: t("Pedido recusado", "Join request rejected", "Solicitud rechazada")), verb)

proc cmdAdicionarMembros(e: var Estado, payload: string) =
  ## chatId do grupo, números dos contatos separados por vírgula.
  let f = campos(payload, 2)
  if f.len < 2: return
  let gid = normalizarJid(f[0])
  var jids: seq[string]
  for n in f[1].split(','):
    let d = n.strip()
    if d.len > 0: jids.add (if '@' in d: d else: d & "@s.whatsapp.net")
  if jids.len == 0 or not grupoConectado(e, gid, t("adicionar os membros", "add the members", "añadir a los miembros")): return
  aplicarMudancaMembros(e, gid, "add", jids,
                        (if jids.len == 1: t("Membro adicionado", "Member added", "Miembro añadido")
                         else: t("Membros adicionados", "Members added", "Miembros añadidos")),
                        t("adicionar os membros", "add the members", "añadir a los miembros"))

proc cmdGrupoMembro(e: var Estado, payload: string) =
  ## grupo, acao (remove/promote/demote), jid do membro.
  let f = campos(payload, 3)
  if f.len < 3 or f[2].len == 0: return
  let gid = normalizarJid(f[0])
  let (okTexto, verbo) = case f[1]
    of "remove": (t("Membro removido do grupo", "Member removed from the group", "Miembro eliminado del grupo"),
                  t("remover o membro", "remove the member", "eliminar al miembro"))
    of "promote": (t("Agora é admin do grupo", "Now a group admin", "Ahora es administrador del grupo"),
                   t("tornar admin", "make them an admin", "nombrar administrador"))
    of "demote": (t("Removido da lista de admins", "Removed from the admin list",
                    "Eliminado de la lista de administradores"),
                  t("remover da lista de admins", "remove them from the admin list",
                    "quitarlo de la lista de administradores"))
    else: ("", "")
  if verbo.len == 0 or not grupoConectado(e, gid, verbo): return
  aplicarMudancaMembros(e, gid, f[1], @[f[2]], okTexto, verbo)

proc cmdGrupoNome(e: var Estado, payload: string) =
  ## grupo, novo nome (até 100 caracteres, conferido na tela).
  let f = campos(payload, 2)
  if f.len < 2: return
  let gid = normalizarJid(f[0])
  let nome = f[1].strip()
  if nome.len == 0 or not grupoConectado(e, gid, t("mudar o nome do grupo", "change the group name", "cambiar el nombre del grupo")): return
  let err = neonizeNomeDoGrupo(gid, nome)
  if err.len > 0:
    escreverLog("GRUPO_NOME (" & gid & "): " & err)
    enviarEvento(EV_ERRO, t("Não foi possível mudar o nome do grupo. Só admins podem editar quando o grupo está restrito.",
                            "Couldn't change the group name. Only admins can edit it when the group is restricted.",
                            "No se pudo cambiar el nombre del grupo. Solo los administradores pueden editarlo cuando el grupo está restringido."))
    return
  if e.gruposMeta.hasKey(gid): e.gruposMeta[gid].name = nome
  var c = e.chatsHist.getOrDefault(gid, PbConversation(id: gid))
  c.name = nome
  c.displayName = nome
  e.chatsHist[gid] = c
  reenviarListaChats(e)
  enviarEvento(EV_ACAO_OK, t("Nome do grupo alterado para ", "Group name changed to ", "Nombre del grupo cambiado a ") & nome & ".")
  recarregarGrupo(e, gid)

proc cmdGrupoDescricao(e: var Estado, payload: string) =
  ## grupo, nova descrição (vazia = apagar). Vai com o id da descrição atual, como o WhatsApp pede.
  let f = campos(payload, 2)
  if f.len < 2: return
  let gid = normalizarJid(f[0])
  if not grupoConectado(e, gid, t("mudar a descrição do grupo", "change the group description", "cambiar la descripción del grupo")): return
  let texto = f[1].strip()
  let anterior = if e.gruposMeta.hasKey(gid): e.gruposMeta[gid].topicId else: ""
  let err = neonizeDescricaoDoGrupo(gid, anterior, texto)
  if err.len > 0:
    escreverLog("GRUPO_DESCRICAO (" & gid & "): " & err)
    enviarEvento(EV_ERRO, t("Não foi possível mudar a descrição do grupo.", "Couldn't change the group description.", "No se pudo cambiar la descripción del grupo."))
    return
  enviarEvento(EV_ACAO_OK, if texto.len == 0: t("Descrição do grupo apagada.", "Group description deleted.", "Descripción del grupo eliminada.")
                         else: t("Descrição do grupo alterada.", "Group description changed.", "Descripción del grupo cambiada."))
  recarregarGrupo(e, gid)

proc cmdGrupoConfig(e: var Estado, payload: string) =
  ## grupo SEP_CAMPO pares "cfg SEP_CAMPO 1/0" separados por SEP_REG (só o que o usuário mudou).
  let p = payload.split(SEP_CAMPO, 1)
  if p.len < 2: return
  let gid = normalizarJid(p[0])
  if not grupoConectado(e, gid, t("mudar as permissões do grupo", "change the group permissions", "cambiar los permisos del grupo")): return
  var feitas, falhas = 0
  for par in p[1].split(SEP_REG):
    let kv = par.split(SEP_CAMPO)
    if kv.len < 2: continue
    var n = -1
    try: n = parseInt(kv[0])
    except ValueError: continue
    if n < ord(low(ConfigGrupo)) or n > ord(high(ConfigGrupo)): continue
    let cfg = ConfigGrupo(n)
    let ligar = kv[1] == "1"
    let err = neonizeConfigDoGrupo(gid, cfg, ligar)
    if err.len > 0:
      escreverLog("GRUPO_CONFIG " & $cfg & " (" & gid & "): " & err)
      inc falhas
      continue
    inc feitas
    if e.gruposMeta.hasKey(gid):
      case cfg
      of cgSoAdminsEnviam: e.gruposMeta[gid].isAnnounce = ligar
      of cgSoAdminsEditam: e.gruposMeta[gid].isLocked = ligar
      of cgSoAdminsAdicionam: e.gruposMeta[gid].onlyAdminsAdd = ligar
      of cgAprovarNovos: e.gruposMeta[gid].joinNeedsApproval = ligar
  if feitas == 0 and falhas == 0: return
  if falhas == 0: enviarEvento(EV_ACAO_OK, t("Permissões do grupo salvas.", "Group permissions saved.", "Permisos del grupo guardados."))
  elif feitas == 0:
    enviarEvento(EV_ERRO, t("Não foi possível salvar as permissões do grupo. Só admins podem mudá-las.",
                            "Couldn't save the group permissions. Only admins can change them.",
                            "No se pudieron guardar los permisos del grupo. Solo los administradores pueden cambiarlos."))
  else:
    enviarEvento(EV_ERRO, t("Algumas permissões do grupo não foram salvas.", "Some group permissions weren't saved.",
                            "Algunos permisos del grupo no se guardaron."))
  recarregarGrupo(e, gid)

proc textoTemporarias(segundos: int64): string =
  case segundos
  of 0: t("desativadas", "off", "desactivados")
  of 86400: t("24 horas", "24 hours", "24 horas")
  of 604800: t("7 dias", "7 days", "7 días")
  of 7776000: t("90 dias", "90 days", "90 días")
  else: $(segundos div 86400) & t(" dias", " days", " días")

proc cmdTemporarias(e: var Estado, payload: string) =
  ## chatId, segundos (0, 86400, 604800 ou 7776000). Vale para contato e grupo.
  let f = campos(payload, 2)
  if f.len < 2 or f[0].len == 0: return
  var seg = 0'i64
  try: seg = parseBiggestInt(f[1])
  except ValueError: return
  if seg notin [0'i64, 86400, 604800, 7776000]: return
  let id = normalizarJid(f[0])
  if e.modo != mConectado:
    discard semConexao(t("mudar as mensagens temporárias", "change disappearing messages", "cambiar los mensajes temporales"))
    return
  # Conversa individual: o celular guarda pelo @lid (como no AppState); grupo vai como está.
  let alvo = if ehGrupo(id): id else: jidsAppStateConversa(e, id).patch
  let err = neonizeTemporarias(alvo, seg)
  if err.len > 0:
    escreverLog("TEMPORARIAS (" & alvo & "): " & err)
    enviarEvento(EV_ERRO, t("Não foi possível mudar as mensagens temporárias.", "Couldn't change disappearing messages.",
                            "No se pudieron cambiar los mensajes temporales.") &
                 (if ehGrupo(id): t(" Talvez só admins possam mudar neste grupo.", " Maybe only admins can change it in this group.",
                                    " Quizás solo los administradores pueden cambiarlos en este grupo.") else: ""))
    return
  if ehGrupo(id) and e.gruposMeta.hasKey(id):
    e.gruposMeta[id].ephemeralTimer = uint32(seg)
    emitirParticipantesGrupo(e, id)   # a tela Dados do grupo aberta se atualiza
  elif not ehGrupo(id):
    registrarTemporarias(e, id, seg, getTime().toUnix())
  enviarEvento(EV_ACAO_OK, t("Mensagens temporárias ", "Disappearing messages: ", "Mensajes temporales: ") & textoTemporarias(seg) & ".")

proc registrarGrupoCriado(e: var Estado, g: PbGroupInfo, nome: string): string =
  ## Guarda o grupo novo e o põe no topo da lista de conversas (como no WhatsApp). Devolve o id.
  let gid = normalizarJid(jidParaString(g.jid))
  if gid.len == 0: return
  registrarGrupoNeonize(e, g, epochTime())
  var c = e.chatsHist.getOrDefault(gid, PbConversation(id: gid))
  c.name = nome
  c.displayName = nome
  c.isParentGroup = c.isParentGroup or g.isParent
  c.conversationTimestamp = uint64(getTime().toUnix())
  e.chatsHist[gid] = c
  reemitirChatComOculto(e)
  marcarChatsDirty(e, imediato = true)
  gid

proc cmdCriarGrupo(e: var Estado, payload: string) =
  ## nome, números dos membros separados por vírgula (a tela já conferiu nome e quantidade).
  let f = campos(payload, 2)
  if f.len < 2: return
  let nome = f[0].strip()
  var jids: seq[string]
  for n in f[1].split(','):
    let d = n.strip()
    if d.len > 0: jids.add (if '@' in d: d else: d & "@s.whatsapp.net")
  if nome.len == 0: return
  if e.modo != mConectado:
    discard semConexao(t("criar o grupo", "create the group", "crear el grupo"))
    return
  var r = neonizeCriarGrupo(nome, jids)
  if r.erro.len > 0 or r.info.jid.user.len == 0:
    escreverLog("CRIAR_GRUPO: " & r.erro)
    enviarEvento(EV_ERRO, t("Não foi possível criar o grupo.", "Couldn't create the group.", "No se pudo crear el grupo."))
    return
  # Quem não entrou (privacidade, sem WhatsApp...) vem com Error != 0: fica fora da lista de membros.
  var dentro: seq[PbGroupParticipant]
  var faltaram = 0
  for p in r.info.participants:
    if p.erro != 0: inc faltaram else: dentro.add p
  r.info.participants = dentro
  let gid = registrarGrupoCriado(e, r.info, nome)
  if gid.len == 0: return
  enviarEvento(EV_GRUPO_CRIADO, gid & SEP_CAMPO & limpar(nome) & SEP_CAMPO & "0")
  if faltaram > 0:
    enviarEvento(EV_ERRO, if faltaram == 1:
                   t("1 contato não pôde ser adicionado pela privacidade; envie o link de convite.",
                     "1 contact couldn't be added because of their privacy settings; send the invite link.",
                     "No se pudo añadir 1 contacto por su privacidad; envía el enlace de invitación.")
                 else:
                   t($faltaram & " contatos não puderam ser adicionados pela privacidade; envie o link de convite.",
                     $faltaram & " contacts couldn't be added because of their privacy settings; send the invite link.",
                     "No se pudo añadir a " & $faltaram & " contactos por su privacidad; envía el enlace de invitación."))

proc vincularGrupos(cid, lista: string): int =
  ## Põe na comunidade os grupos da lista (ids separados por vírgula). Devolve quantos não entraram.
  for g in lista.split(','):
    let gid = normalizarJid(g.strip())
    if gid.len == 0 or not ehGrupo(gid): continue
    let err = neonizeVincularGrupo(cid, gid)
    if err.len > 0:
      escreverLog("VINCULAR_GRUPO (" & cid & " <- " & gid & "): " & err)
      inc result

proc textoGruposNaoIncluidos(n: int): string =
  if n == 1: t("1 grupo não pôde ser incluído", "1 group couldn't be added", "no se pudo incluir 1 grupo")
  else: t($n & " grupos não puderam ser incluídos", $n & " groups couldn't be added",
          "no se pudieron incluir " & $n & " grupos")

proc cmdCriarComunidade(e: var Estado, payload: string) =
  ## nome, descrição (opcional), ids dos grupos a incluir (opcional, separados por vírgula).
  let f = campos(payload, 3)
  if f.len < 1: return
  let nome = f[0].strip()
  let descricao = if f.len > 1: f[1].strip() else: ""
  if nome.len == 0: return
  if e.modo != mConectado:
    discard semConexao(t("criar a comunidade", "create the community", "crear la comunidad"))
    return
  let r = neonizeCriarGrupo(nome, @[], comunidade = true)
  if r.erro.len > 0 or r.info.jid.user.len == 0:
    escreverLog("CRIAR_COMUNIDADE: " & r.erro)
    enviarEvento(EV_ERRO, t("Não foi possível criar a comunidade.", "Couldn't create the community.", "No se pudo crear la comunidad."))
    return
  let cid = registrarGrupoCriado(e, r.info, nome)
  if cid.len == 0: return
  var falhas: seq[string]
  if descricao.len > 0:
    let err = neonizeDescricaoDoGrupo(cid, "", descricao)
    if err.len > 0:
      escreverLog("CRIAR_COMUNIDADE descrição (" & cid & "): " & err)
      falhas.add t("a descrição não foi salva", "the description wasn't saved", "la descripción no se guardó")
  let naoIncluidos = vincularGrupos(cid, if f.len > 2: f[2] else: "")
  if naoIncluidos > 0: falhas.add textoGruposNaoIncluidos(naoIncluidos)
  atualizarGruposNeonize(e, forcar = true)   # traz o grupo de avisos e os vínculos novos
  marcarChatsDirty(e, imediato = true)
  enviarEvento(EV_GRUPO_CRIADO, cid & SEP_CAMPO & limpar(nome) & SEP_CAMPO & "1")
  if falhas.len > 0: enviarEvento(EV_ERRO, t("Comunidade criada, mas ", "Community created, but ", "Comunidad creada, pero ") &
                                 falhas.join(t(" e ", " and ", " y ")) & ".")

proc cmdGrupoLink(e: var Estado, payload: string) =
  ## grupo, revogar (1/0). O link volta à tela (que copia e anuncia).
  let f = campos(payload, 2)
  if f.len < 1: return
  let gid = normalizarJid(f[0])
  let revogar = f.len > 1 and f[1] == "1"
  if not grupoConectado(e, gid, t("obter o link do grupo", "get the group link", "obtener el enlace del grupo")): return
  let r = neonizeLinkDoGrupo(gid, revogar)
  if r.erro.len > 0 or r.texto.len == 0:
    if r.erro.len > 0: escreverLog("GRUPO_LINK (" & gid & "): " & r.erro)
    enviarEvento(EV_ERRO, t("Não foi possível obter o link de convite. Só admins podem compartilhar o link deste grupo.",
                            "Couldn't get the invite link. Only admins can share this group's link.",
                            "No se pudo obtener el enlace de invitación. Solo los administradores pueden compartir el enlace de este grupo."))
    return
  let link = if r.texto.startsWith("http"): r.texto else: "https://chat.whatsapp.com/" & r.texto
  enviarEvento(EV_GRUPO_LINK, gid & SEP_CAMPO & limpar(link) & SEP_CAMPO & (if revogar: "1" else: "0"))
