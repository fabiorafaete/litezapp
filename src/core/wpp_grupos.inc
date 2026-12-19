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

proc cmdSairGrupo(e: var Estado, payload: string) =
  ## chatId do grupo. LeaveGroup; a conversa fica na lista (como no WhatsApp), só sem poder enviar.
  let id = normalizarJid(payload)
  if not grupoConectado(e, id, t("sair do grupo", "leave the group", "salir del grupo")): return
  let err = neonizeSairDoGrupo(id)
  if err.len > 0:
    escreverLog("SAIR_GRUPO (" & id & "): " & err)
    enviarEvento(EV_ERRO, t("Não foi possível sair do grupo.", "Couldn't leave the group.", "No se pudo salir del grupo."))
    return
  e.srvGrupo[id] = "0"
  e.grupoSouAdmin[id] = false
  # A lista de conversas recalcula "participa" a partir dos participantes guardados (sem mim = "0"):
  # tira o próprio usuário em vez de apagar o grupo, senão ele voltaria a aparecer como ativo.
  if e.gruposMeta.hasKey(id):
    var restantes: seq[PbGroupParticipant]
    for p in e.gruposMeta[id].participants:
      let meu = ehMeuContato(e, normalizarJid(jidParaString(p.jid))) or
                ehMeuContato(e, normalizarJid(jidParaString(p.lid))) or
                ehMeuContato(e, normalizarJid(jidParaString(p.phoneNumber)))
      if not meu: restantes.add p
    e.gruposMeta[id].participants = restantes
  if e.grupoParticipantes.hasKey(id):
    var restantes: seq[ParticipanteGrupo]
    for p in e.grupoParticipantes[id]:
      if not jidEhMeu(p.jid, e.meusIds): restantes.add p
    e.grupoParticipantes[id] = restantes
  reenviarListaChats(e)
  enviarEvento(EV_ACAO_OK, t("Você saiu do grupo.", "You left the group.", "Saliste del grupo."))

proc aplicarMudancaMembros(e: var Estado, gid, acao: string, jids: seq[string], okTexto, verbo: string) =
  ## UpdateGroupParticipants e o resumo falado (quem não mudou e por quê). Depois relê o grupo.
  let r = neonizeMembrosDoGrupo(gid, jids, acao)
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
      else: discard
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

proc gruposEmComum(e: var Estado, jid: string): seq[tuple[id, nome: string]] =
  ## Grupos (não comunidades) em que a pessoa está, pelo cache local dos participantes: sem rede.
  var chaves: HashSet[string]
  for j in jidsDaPessoa(jid):
    let u = parteUsuario(j)
    if u.len > 0: chaves.incl u
  if e.lidFone.hasKey(normalizarJid(jid)): chaves.incl parteUsuario(e.lidFone[normalizarJid(jid)])
  if chaves.len == 0: return
  for gid, parts in e.grupoParticipantes:
    if e.gruposMeta.hasKey(gid) and e.gruposMeta[gid].isParent: continue
    if e.srvGrupo.getOrDefault(gid, "") == "0": continue
    for p in parts:
      if parteUsuario(p.jid) in chaves or (p.numero.len > 0 and p.numero in chaves):
        result.add (id: gid, nome: nomeDoGrupoEstado(e, gid))
        break
  result.sort(proc (a, b: tuple[id, nome: string]): int = cmpIgnoreCase(a.nome, b.nome))

# O recado vem do servidor (GetUserInfo, uma consulta que pode demorar): roda num thread só dele, para nunca
# segurar o thread do WPP (presença, membros, mensagens). Um pedido por vez, na ordem.
var canalRecado: Channel[tuple[pedido: string, cands: seq[string]]]
var threadRecado: Thread[void]
var recadoIniciado = false

proc trabalhadorRecado() {.thread.} =
  while true:
    let (pedido, cands) = canalRecado.recv()
    if pedido.len == 0: break
    var recado = ""
    {.cast(gcsafe).}:
      try:
        for (_, r) in neonizeRecados(cands):
          if r.len > 0:
            recado = r
            break
      except CatchableError: discard
      enviarEvento(EV_INFO_CONTATO, limpar(pedido) & SEP_GRUPO & limparTextoLongo(recado) & SEP_GRUPO & "" &
                   SEP_GRUPO & "r")

proc pedirRecadoEmSegundoPlano(pedido: string, cands: seq[string]) =
  if not recadoIniciado:
    recadoIniciado = true
    canalRecado.open()
    createThread(threadRecado, trabalhadorRecado)
  canalRecado.send((pedido: pedido, cands: cands))

proc cmdInfoContato(e: var Estado, payload: string) {.gcsafe.} =
  ## jid. Grupos em comum (cache local, sem rede) vão na hora; o recado vem depois, do thread do recado.
  ## Cada resposta diz o que traz (4ª parte: "g" grupos, "r" recado).
  let jid = normalizarJid(payload)
  if jid.len == 0 or ehGrupo(jid): return
  let pedido = payload.strip()      # volta com o id exatamente como a tela pediu (é a chave do cache dela)
  {.cast(gcsafe).}:
    var regs: seq[string]
    for g in gruposEmComum(e, jid): regs.add limpar(g.id) & SEP_CAMPO & limpar(g.nome)
    # Temporárias vão junto ("t"): -1 = nunca informado (a tela mostra o padrão, desativadas)
    enviarEvento(EV_INFO_CONTATO, limpar(pedido) & SEP_GRUPO & "" & SEP_GRUPO & regs.join($SEP_REG) & SEP_GRUPO &
                 "gt" & SEP_GRUPO & $temporariasDaConversa(e, jid))
    if e.modo == mConectado:
      # Telefone primeiro: o servidor responde pelo número; o @lid fica como segunda tentativa.
      var cands: seq[string]
      for j in jidsDaPessoa(jid):
        if not j.endsWith("@lid"): cands.insert(j, 0) else: cands.add j
      if cands.len > 0: pedirRecadoEmSegundoPlano(pedido, cands)

proc cmdFotoPerfil(e: var Estado, payload: string) =
  ## jid do contato ou do grupo: endereço da foto em tamanho real (a tela abre no navegador).
  let jid = normalizarJid(payload)
  if jid.len == 0: return
  if e.modo != mConectado:
    discard semConexao(t("abrir a foto do perfil", "open the profile photo", "abrir la foto de perfil"))
    return
  let alvo = if ehGrupo(jid) or not jid.endsWith("@lid"): jid
             else: primeiroNaoVazio(foneDoLid(e, jid), jid)
  let r = neonizeFotoDoPerfil(alvo)
  if r.erro.len > 0: escreverLog("FOTO_PERFIL (" & alvo & "): " & r.erro)
  enviarEvento(EV_FOTO_PERFIL, payload & SEP_CAMPO & limpar(r.url) & SEP_CAMPO & (if r.erro.len > 0: "1" else: "0"))

# ---------------------------------------------------------------------------------------------
# Comunidade: grupos (participo / posso entrar), entrar ou pedir para entrar, adicionar grupos, sair
# ---------------------------------------------------------------------------------------------
proc enviarComunidade(e: var Estado, avisos, com, admin: string, regs: seq[string]) =
  ## Vai pelo EV_FIXADAS com o prefixo "COM": COM ␝ idAvisos ␝ admin(1/0/?) ␝ regs ␝ idComunidade ␝ nome ␝
  ## descrição (␝ = SEP_GRUPO). reg = id SEP_CAMPO nome SEP_CAMPO p participa / d disponível / s pedido enviado,
  ## regs separados por SEP_REG. Sem o grupo de avisos (a tela já o conhece).
  let g = e.gruposMeta.getOrDefault(com)
  enviarEvento(EV_FIXADAS, "COM" & SEP_GRUPO & avisos & SEP_GRUPO & admin & SEP_GRUPO & regs.join($SEP_REG) &
               SEP_GRUPO & com & SEP_GRUPO & limpar(g.name) & SEP_GRUPO & limpar(g.topic))

proc souAdminDaComunidade(e: var Estado, avisos, com: string): string =
  ## "1"/"0" pelo que se sabe dos grupos (admins da comunidade são admins dos avisos); "?" se nada se sabe.
  for g in [avisos, com]:
    if e.grupoSouAdmin.hasKey(g): return (if e.grupoSouAdmin[g]: "1" else: "0")
  "?"

proc cmdComunidade(e: var Estado, payload: string) =
  ## idAvisos, idComunidade. Grupo comum (só para saber se sou admin): sem grupos.
  let f = campos(payload, 2)
  if f.len < 2 or f[0].len == 0 or f[1].len == 0: return
  if e.modo != mConectado: return
  let avisos = normalizarJid(f[0])
  let com = normalizarJid(f[1])
  let admin = souAdminDaComunidade(e, avisos, com)
  e.comAdmin[f[0]] = admin
  var regs: seq[string]
  if com != avisos:
    let r = neonizeGruposDaComunidade(com)
    var vistos: HashSet[string]
    if r.erro.len > 0: escreverLog("COMUNIDADE grupos (" & com & "): " & r.erro)
    for g in r.grupos:
      let gid = normalizarJid(g.jid)
      if g.avisos or gid == avisos or gid.len == 0: continue
      vistos.incl gid
      let participa = e.gruposMeta.hasKey(gid) and not e.gruposMeta[gid].isParent
      if participa: e.comPedidos.excl gid
      let estado = if participa: "p" elif gid in e.comPedidos: "s" else: "d"
      regs.add gid & SEP_CAMPO & limpar(primeiroNaoVazio(g.nome, nomeDoGrupoEstado(e, gid))) & SEP_CAMPO & estado
    # Sem resposta do servidor (ou incompleta): os grupos dela que já conheço (participo).
    for gid, g in e.gruposMeta:
      if gid in vistos or gid == avisos or g.isParent or g.isDefaultSubGroup: continue
      if normalizarJid(jidParaString(g.linkedParentJid)) != com: continue
      regs.add gid & SEP_CAMPO & limpar(nomeDoGrupoEstado(e, gid)) & SEP_CAMPO & "p"
  enviarComunidade(e, f[0], com, admin, regs)

proc cmdEntrarSubgrupo(e: var Estado, payload: string) =
  ## idSubgrupo, idComunidade, idAvisos. Como no app oficial: grupo aberto entra na hora; grupo com aprovação
  ## manda o pedido e um admin decide.
  let f = campos(payload, 3)
  if f.len < 3 or f[0].len == 0 or not ehGrupo(f[0]): return
  if e.modo != mConectado:
    discard semConexao(t("pedir para entrar no grupo", "request to join the group", "solicitar unirte al grupo"))
    return
  let gid = normalizarJid(f[0])
  let r = neonizeEntrarGrupoComunidade(normalizarJid(f[1]), gid)
  escreverLog("ENTRAR_SUBGRUPO (" & gid & "): " & r.resultado & " " & r.detalhe)
  case r.resultado
  of "entrou":
    e.comPedidos.excl gid
    atualizarGruposNeonize(e, forcar = true)   # o grupo entra na lista de conversas
    marcarChatsDirty(e, imediato = true)
    enviarEvento(EV_ACAO_OK, t("Você entrou no grupo ", "You joined the group ", "Te uniste al grupo ") & nomeDoGrupoEstado(e, gid) & ".")
  of "pedido":
    e.comPedidos.incl gid
    enviarEvento(EV_ACAO_OK, t("Pedido enviado. Um admin precisa aprovar.", "Request sent. An admin needs to approve it.", "Solicitud enviada. Un administrador debe aprobarla."))
  else:
    enviarEvento(EV_ERRO, t("Não foi possível pedir para entrar no grupo.", "Couldn't request to join the group.", "No se pudo solicitar unirte al grupo."))
  cmdComunidade(e, f[2] & SEP_CAMPO & f[1])         # a tela troca "disponível" por participa / pedido enviado

proc cmdVincularGrupos(e: var Estado, payload: string) =
  ## idComunidade, idAvisos, grupos: "Adicionar grupos existentes" (admin da comunidade).
  let f = campos(payload, 3)
  if f.len < 3 or not grupoConectado(e, normalizarJid(f[0]), t("adicionar os grupos", "add the groups", "añadir los grupos")): return
  let falhas = vincularGrupos(normalizarJid(f[0]), f[2])
  atualizarGruposNeonize(e, forcar = true)
  marcarChatsDirty(e, imediato = true)
  if falhas > 0: enviarEvento(EV_ERRO, textoGruposNaoIncluidos(falhas).capitalizeAscii & ".")
  else: enviarEvento(EV_ACAO_OK, t("Grupos adicionados à comunidade.", "Groups added to the community.", "Grupos añadidos a la comunidad."))
  cmdComunidade(e, f[1] & SEP_CAMPO & f[0])

proc cmdSairComunidade(e: var Estado, payload: string) =
  ## idComunidade. Sai da comunidade e dos grupos dela (as conversas ficam, como ao sair de um grupo).
  let com = normalizarJid(payload)
  if not grupoConectado(e, com, t("sair da comunidade", "leave the community", "salir de la comunidad")): return
  var err = neonizeSairComunidade(com)
  if err.len > 0:
    # Sem o pedido de comunidade: sai de cada grupo dela e do grupo-pai, um por um.
    escreverLog("SAIR_COMUNIDADE (" & com & "): " & err)
    err = ""
    for gid, g in e.gruposMeta:
      if normalizarJid(jidParaString(g.linkedParentJid)) == com:
        let errG = neonizeSairDoGrupo(gid)
        if errG.len > 0: err = errG
    let errPai = neonizeSairDoGrupo(com)
    if errPai.len > 0: err = errPai
  if err.len > 0:
    escreverLog("SAIR_COMUNIDADE (individual): " & err)
    enviarEvento(EV_ERRO, t("Não foi possível sair da comunidade.", "Couldn't leave the community.", "No se pudo salir de la comunidad."))
    return
  atualizarGruposNeonize(e, forcar = true)
  marcarChatsDirty(e, imediato = true)
  enviarEvento(EV_ACAO_OK, t("Você saiu da comunidade.", "You left the community.", "Saliste de la comunidad."))
