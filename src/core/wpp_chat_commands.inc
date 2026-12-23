# LiteZapp — Comandos da conversa: arquivar, fixar, silenciar, limpar, bloquear e apagar.
# Parte do wppapi.nim: é incluído por ele (include) e não compila sozinho. A ordem dos includes importa.

proc ultimaChaveConversa(e: var Estado, id: string): tuple[msgId: string, euMesmo: bool, participante: string, ts: int64] =
  ## Última mensagem da conversa (chave e hora), que o WhatsApp pede em marcar como lida e limpar.
  result.ts = if e.chatsHist.hasKey(id): int64(e.chatsHist[id].lastMsgTimestamp) else: getTime().toUnix()
  let ultimas = carregarMsgsRecentes(id, 1)
  if ultimas.len > 0:
    let ult = ultimas[^1]
    result.msgId = ult.id
    result.euMesmo = ult.euMesmo
    if ehGrupo(id) and not ult.euMesmo:
      result.participante = senderOf(e, ult.id)
    if ult.t > 0: result.ts = ult.t
  if result.ts <= 0: result.ts = getTime().toUnix()   # no known time: up to now, as whatsmeow does

proc jidsAppStateConversa(e: var Estado, id: string): tuple[patch: string, locais: seq[string]] =
  ## O celular guarda o estado da conversa individual pelo @lid (é assim que os eventos 46/47/48 chegam):
  ## com o número, o servidor aceita o patch, mas o celular não aplica. Grupo e @lid ficam como estão.
  ## `locais`: as formas (número e @lid) a gravar no banco do whatsmeow.
  let jid = normalizarJid(id)
  let lid = if ehGrupo(jid) or jid.endsWith("@lid"): "" else: lidDoNumero(e, jid)
  result.patch = if lid.len > 0: lid else: jid
  result.locais = @[jid]
  if lid.len > 0: result.locais.add lid

proc lastMessageOf(e: var Estado, id: string): ReadTarget =
  let last = ultimaChaveConversa(e, id)
  (jidsAppStateConversa(e, id).patch, last.msgId, last.euMesmo, last.participante, last.ts)

proc cmdArquivar(e: var Estado, payload: string) =
  ## chats, grupo (1/0), arquivar (1/0). Vale aqui na hora e é repassado ao WhatsApp se houver conexão.
  let f = campos(payload, 3)
  if f.len < 3: return
  let ids = chatIdsOf(f[0])
  if ids.len == 0: return
  let arq = f[2] == "1"
  garantirEstadoConv(e)
  for id in ids:
    e.convArq[id] = arq
    if arq: e.convFix[id] = false      # como no WhatsApp: arquivar desafixa
  salvarEstadoConv(e)
  reenviarListaChats(e)
  # Sincroniza com o celular e os outros aparelhos (app state "archive", como no WhatsApp).
  let nowMs = int64(epochTime() * 1000.0)
  let accepted = sendStatePatches(e, patchJids(e, ids), "ARQUIVAR",
    proc (part: seq[string]): string {.gcsafe.} = encodeArchivePatch(part, arq, nowMs))
  for i, id in ids:
    if not accepted[i]: continue
    if arq: e.srvArquivadas.incl id else: e.srvArquivadas.excl id
    if arq: e.srvFixadas.excl id
    let key = normalizarJid(id)
    if e.chatsHist.hasKey(key):
      e.chatsHist[key].archived = arq
      if arq: e.chatsHist[key].pinned = 0'u32
  enviarEvento(EV_ACAO_OK, doneText((if arq: caArchive else: caUnarchive), ids.len) & whereText(accepted))

proc textoSilencio(silencio: int64): string =
  ## Mesmos tempos da tela (chat_menu_actions.silencioAte): 8 horas, 1 semana ou sempre.
  if silencio == 0: t("Notificações ativadas", "Notifications on", "Notificaciones activadas")
  elif silencio < 0: t("Notificações silenciadas para sempre", "Notifications muted forever", "Notificaciones silenciadas para siempre")
  elif silencio - agoraConv() <= 9 * 3600: t("Notificações silenciadas por 8 horas", "Notifications muted for 8 hours", "Notificaciones silenciadas durante 8 horas")
  else: t("Notificações silenciadas por 1 semana", "Notifications muted for 1 week", "Notificaciones silenciadas durante 1 semana")

proc cmdSilenciar(e: var Estado, payload: string) =
  ## chats, grupo (1/0), até quando (0 = ativar notificações; -1 = para sempre; senão segundos Unix).
  ## Vale aqui na hora (convSil) e vai ao WhatsApp pelo patch "mute"; o evento 48 confirma e, a partir daí,
  ## vale o servidor (conciliarSilencio). Se o envio falhar, a escolha continua valendo neste computador.
  let f = campos(payload, 3)
  if f.len < 3: return
  let ids = chatIdsOf(f[0])
  if ids.len == 0: return
  var silencio = 0'i64
  try: silencio = parseBiggestInt(f[2])
  except ValueError: return
  garantirEstadoConv(e)
  for id in ids: e.convSil[id] = silencio
  salvarEstadoConv(e)
  reenviarListaChats(e)
  let nowMs = int64(epochTime() * 1000.0)
  let accepted = sendStatePatches(e, patchJids(e, ids), "SILENCIAR",
    proc (part: seq[string]): string {.gcsafe.} = encodeMutePatch(part, silencio, nowMs))
  let which = if ids.len > 1: t(" em ", " in ", " en ") & chatsText(ids.len) else: ""
  enviarEvento(EV_ACAO_OK, textoSilencio(silencio) & which & whereText(accepted))

proc paraLimpar(e: var Estado, id: string, apagar = false): ConversaParaLimpar =
  ## A conversa e a última mensagem dela, no formato que o clearChat (ou o deleteChat, com apagar) pede.
  let u = ultimaChaveConversa(e, id)
  (id, u.msgId, u.euMesmo, u.participante, u.ts, apagar, jidsAppStateConversa(e, id).patch)

proc setUnreadHere(e: var Estado, id: string, unread: bool) =
  ## `unread`: marked on purpose, which counts as 1 in the list.
  e.naoLidas[id] = unread.ord
  for key, c in e.chatsHist.mpairs:
    if key != id and idNaLista(e, key, c.pnJid) != id: continue
    c.markedAsUnread = unread
    if not unread: c.unreadCount = 0'u32

proc cmdMarkRead(e: var Estado, payload: string) =
  ## read (1/0), chats separated by commas (none = all the ones that have unread messages).
  let f = campos(payload, 2)
  if f.len < 2 or offlineAgora(e): return
  let read = f[0] == "1"
  var ids: seq[string]
  for id in f[1].split(','):
    if id.len > 0: ids.add normalizarJid(id)
  if ids.len == 0:
    for c in e.chatsSync:
      if c.naoLidas > 0: ids.add c.id
    if ids.len == 0:
      enviarEvento(EV_ACAO_OK, t("Nenhuma conversa não lida.", "No unread chats.", "Ningún chat sin leer."))
      return
  var targets: seq[ReadTarget]
  for id in ids:
    if read:
      let unread = e.naoLidas.getOrDefault(id, 0)
      var seen: seq[string]
      for m in carregarMsgsRecentes(id, clamp(unread, 1, 50)):
        if not m.euMesmo and m.id.len > 0 and not isPlaceholder(m.tipo): seen.add m.id
      enviarReciboLeituraChat(e, id, seen)
    targets.add lastMessageOf(e, id)
    setUnreadHere(e, id, not read)
  atualizarChats(e)           # the list first: telling the server may take seconds
  let nowMs = int64(epochTime() * 1000.0)
  let accepted = sendStatePatches(e, targets, "MARK_READ",
    proc (part: seq[ReadTarget]): string {.gcsafe.} = encodeReadPatch(part, read, nowMs))
  let done = if f[1].len == 0: t("Todas as conversas marcadas como lidas", "All chats marked as read", "Todos los chats marcados como leídos")
             else: doneText((if read: caRead else: caUnread), ids.len)
  enviarEvento(EV_ACAO_OK, done & whereText(accepted))

proc esvaziarConversa(e: var Estado, id: string, delMidias: bool): bool =
  ## Limpa a conversa neste computador: mensagens, não lidas e, se pedido, as mídias (antes do banco, que é
  ## onde está a lista dos arquivos). true = as mídias foram apagadas. Quem chama atualiza a lista depois.
  if delMidias:
    try:
      discard apagarMidiasDoChat(id)
      result = true
    except Exception:
      registrarExcecao("Erro ao apagar as mídias da conversa")
  esvaziarConversaLocal(id)
  e.starredChanged = true
  e.ultimasHist.del(id)
  e.naoLidas[id] = 0
  if e.chatsHist.hasKey(id):
    var c = e.chatsHist[id]
    c.unreadCount = 0'u32
    c.markedAsUnread = false
    e.chatsHist[id] = c
  if id == e.chatId: emitirListaMsgsParaGui(id, @[])

proc enviarLimpezaAoWhatsapp(e: var Estado, conversas: seq[ConversaParaLimpar], delMidias: bool): HashSet[string] =
  ## As conversas que o WhatsApp aceitou limpar ou apagar.
  let nowMs = int64(epochTime() * 1000.0)
  let accepted = sendStatePatches(e, conversas, "LIMPAR",
    proc (part: seq[ConversaParaLimpar]): string {.gcsafe.} = codificarPatchConversasN(part, delMidias, nowMs))
  for i, c in conversas:
    if accepted[i]: result.incl c.chatJid

proc cmdLimparConversa(e: var Estado, payload: string) =
  ## chats, grupo (1/0), apagar mídias (1/0). Roda no thread do WPP: a tela já avisou "aguarde" e segue livre.
  let f = campos(payload, 3)
  if f.len < 3: return
  var conversas: seq[ConversaParaLimpar]
  for id in chatIdsOf(f[0]): conversas.add paraLimpar(e, normalizarJid(id))
  if conversas.len == 0: return
  if e.modo != mConectado:
    enviarEvento(EV_ERRO, t("Sem conexão com o WhatsApp. Não foi possível limpar.",
                            "No connection to WhatsApp. Couldn't clear.",
                            "Sin conexión con WhatsApp. No se pudo vaciar."))
    return
  let delMidias = f[2] == "1"
  let aceitas = enviarLimpezaAoWhatsapp(e, conversas, delMidias)
  if aceitas.len == 0:
    enviarEvento(EV_ERRO, t("O WhatsApp não aceitou limpar. Nada mudou.", "WhatsApp didn't accept clearing. Nothing changed.",
                            "WhatsApp no aceptó vaciar. Nada cambió."))
    return
  var midias = delMidias
  for c in conversas:
    if c.chatJid in aceitas and not esvaziarConversa(e, c.chatJid, delMidias): midias = false
  atualizarChats(e)
  e.ultimoChats = 0
  if aceitas.len < conversas.len:
    enviarEvento(EV_ERRO, refusedText(conversas.len - aceitas.len, conversas.len))
  else:
    enviarEvento(EV_ACAO_OK, doneText(caClear, conversas.len) &
      (if midias: t(" e mídias apagadas.", " and media deleted.", " y archivos multimedia eliminados.") else: "."))

proc cmdFixarConversa(e: var Estado, payload: string) =
  ## chats, grupo (1/0), fixar (1/0). Até 3 conversas fixadas; as fixadas ficam no topo da lista.
  let f = campos(payload, 3)
  if f.len < 3: return
  let ids = chatIdsOf(f[0])
  if ids.len == 0: return
  let fixar = f[2] == "1"
  garantirEstadoConv(e)
  if fixar:
    var total = 0
    for c in e.chatsSync:
      if c.id notin ids and fixadaEf(e, c.id): inc total
    let problem = pinProblem(total, ids.len)
    if problem.len > 0:
      enviarEvento(EV_ERRO, problem)
      chatsNaTela = ""             # the same list must go again
      reenviarListaChats(e)        # a tela desfaz o estado otimista
      return
  for id in ids: e.convFix[id] = fixar
  salvarEstadoConv(e)
  reenviarListaChats(e)
  # Como no mapa do Neonize: patch "pin_v1" de AppState (celular e outros aparelhos) + PutPinned (banco local).
  let nowMs = int64(epochTime() * 1000.0)
  let accepted = sendStatePatches(e, patchJids(e, ids), "FIXAR_CONVERSA",
    proc (part: seq[string]): string {.gcsafe.} = encodePinPatch(part, fixar, nowMs))
  for i, id in ids:
    if not accepted[i]: continue
    for j in jidsAppStateConversa(e, id).locais:
      let errLocal = neonizePutPinned(j, fixar)
      if errLocal.len > 0: escreverLog("FIXAR_CONVERSA PutPinned (" & j & "): " & errLocal)
    if fixar: e.srvFixadas.incl id else: e.srvFixadas.excl id
    if e.chatsHist.hasKey(id): e.chatsHist[id].pinned = (if fixar: 1'u32 else: 0'u32)
  enviarEvento(EV_ACAO_OK, doneText((if fixar: caPin else: caUnpin), ids.len) & whereText(accepted))

# ---------------------------------------------------------------------------------------------
# Bloquear / desbloquear contato (UpdateBlocklist). A tela recebe a lista inteira em EV_BLOQUEADOS.
# ---------------------------------------------------------------------------------------------
var bloqueados {.threadvar.}: HashSet[string]

proc emitirBloqueados(e: var Estado) =
  var l: seq[string]
  for j in bloqueados: l.add j
  enviarEvento(EV_BLOQUEADOS, l.join($SEP_REG))

proc aplicarListaBloqueio(e: var Estado, jids: seq[string]) =
  ## Guarda cada bloqueado nas duas formas (número e @lid), para bater com o id da conversa na tela.
  bloqueados.clear()
  for raw in jids:
    let j = normalizarJid(raw)
    if j.len == 0: continue
    bloqueados.incl j
    if j.endsWith("@lid") and e.lidFone.hasKey(j): bloqueados.incl normalizarJid(e.lidFone[j])
    else:
      for lid, pn in e.lidFone:
        if normalizarJid(pn) == j: bloqueados.incl lid

proc atualizarBloqueados(e: var Estado) {.gcsafe.} =
  if e.modo != mConectado: return
  {.cast(gcsafe).}:
    let r = neonizeGetBlocklist()
    if r.erro.len > 0:
      escreverLog("BLOQUEADOS: " & r.erro)
      return
    aplicarListaBloqueio(e, r.jids)
    emitirBloqueados(e)

proc cmdBloquear(e: var Estado, payload: string) =
  ## jid, bloquear (1/0).
  let f = campos(payload, 2)
  if f.len < 2 or f[0].len == 0: return
  let jid = normalizarJid(f[0])
  let bloquear = f[1] == "1"
  if e.modo != mConectado:
    enviarEvento(EV_ERRO, t("Sem conexão com o WhatsApp. Não foi possível ", "No connection to WhatsApp. Couldn't ",
                            "Sin conexión con WhatsApp. No se pudo ") &
                 (if bloquear: t("bloquear o contato", "block the contact", "bloquear al contacto")
                  else: t("desbloquear o contato", "unblock the contact", "desbloquear al contacto")) & ".")
    emitirBloqueados(e)        # a tela desfaz o estado otimista
    return
  let r = neonizeUpdateBlocklist(jid, bloquear)
  if r.erro.len > 0:
    escreverLog("BLOQUEAR (" & jid & "): " & r.erro)
    enviarEvento(EV_ERRO, t("Não foi possível ", "Couldn't ", "No se pudo ") &
                 (if bloquear: t("bloquear o contato", "block the contact", "bloquear al contacto")
                  else: t("desbloquear o contato", "unblock the contact", "desbloquear al contacto")) & ".")
    emitirBloqueados(e)
    return
  if r.jids.len > 0 or not bloquear:
    aplicarListaBloqueio(e, r.jids)
  if bloquear: bloqueados.incl jid
  else:
    bloqueados.excl jid
    for lid, pn in e.lidFone:
      if normalizarJid(pn) == jid: bloqueados.excl lid
  emitirBloqueados(e)
  enviarEvento(EV_ACAO_OK, if bloquear: t("Contato bloqueado.", "Contact blocked.", "Contacto bloqueado.")
                         else: t("Contato desbloqueado.", "Contact unblocked.", "Contacto desbloqueado."))

proc formsOfChat(e: var Estado, chatCanon: string): seq[string] =
  ## Every id under which the chat may be kept here: the one in the list, its @lid and the other lines of chatsHist
  ## that join with it in the list.
  for id in jidsAppStateConversa(e, chatCanon).locais:
    if id notin result: result.add id
  if not ehGrupo(chatCanon):
    for lid, pn in e.lidFone:
      if normalizarJid(pn) == chatCanon and lid notin result: result.add lid
  for rawId, c in e.chatsHist:
    let n = normalizarJid(rawId)
    if n notin result and idNaLista(e, rawId, c.pnJid) == chatCanon: result.add n

proc lastActivityOf(e: var Estado, forms: seq[string]): int64 =
  ## Time of the newest thing known about the chat. The server's clock may be ahead of this computer's.
  for id in forms:
    if e.chatsHist.hasKey(id):
      let c = e.chatsHist[id]
      result = max(result, normalizarTempoSeg(int64(max(c.lastMsgTimestamp, c.conversationTimestamp))))
    if e.ultimasHist.hasKey(id): result = max(result, normalizarTempoSeg(e.ultimasHist[id].t))
    try:
      for m in carregarMsgsRecentes(id, 1): result = max(result, normalizarTempoSeg(m.t))
    except Exception: discard

proc forgetLeftGroup(e: var Estado, gid: string) =
  ## The list adds every group it knows: a deleted one is forgotten until you join it again.
  e.gruposMeta.del(gid)
  e.grupoParticipantes.del(gid)
  e.grupoSouAdmin.del(gid)
  e.grupoPartConsulta.del(gid)
  e.srvGrupo.del(gid)
  e.srvCom.del(gid)
  myMembership.del gid
  let waiting = groupsToReload.find(gid)
  if waiting >= 0: groupsToReload.delete(waiting)
  let changed = changedGroups.find(gid)
  if changed >= 0: changedGroups.delete(changed)

proc removerConversaLocal(e: var Estado, chatCanon: string, apagarMidias = false,
                          atualizarLista = true) {.gcsafe.} =
  ## Conversa apagada (aqui ou no celular): sai da lista, da memória e do banco, em todas as formas do id (número
  ## e @lid). Fica anotada: o que chegar atrasado sobre ela não a traz de volta. atualizarLista = false: quem
  ## chama apaga várias e atualiza a lista uma vez só no fim.
  let forms = formsOfChat(e, chatCanon)
  let grupo = ehGrupo(chatCanon)
  let at = max(getTime().toUnix(), lastActivityOf(e, forms))
  loadRemovedChats(e)
  for id in forms:
    e.removedChats.remember(id, at, leftGroup = grupo)   # WhatsApp only deletes a group you left
    e.chatsHist.del(id)
    e.ultimasHist.del(id)
    e.naoLidas.del(id)
    e.chatsNotifSuprimidas.del(id)
    if apagarMidias:
      try: discard apagarMidiasDoChat(id)
      except CatchableError: discard
    try: apagarConversaLocal(id)
    except Exception: registrarExcecao("Could not delete a chat from the database")
  saveRemovedChats(e)
  garantirEstadoConv(e)
  if forgetChoice(e.convArq, forms): salvarEstadoConv(e)   # if it comes back, it is not archived
  if grupo: forgetLeftGroup(e, chatCanon)
  e.starredChanged = true
  if chatCanon == e.chatId or e.chatId in forms:
    emitirListaMsgsParaGui(e.chatId, @[])
  if atualizarLista and e.modo == mConectado: marcarChatsDirty(e, imediato = true)

proc leaveGroupNow(e: var Estado, id: string): bool {.gcsafe.}   # em wpp_groups.inc

const LEAVE_NOTICE_MS = 2000   ## time for "Você saiu" to reach the phone

proc waitForLeaveNotice(ids: seq[string]) =
  ## The phone gets "Você saiu" when you leave a group. Deleting the chat before that notice arrives would bring the
  ## chat back on the phone with it, so the deletion waits for it.
  for id in ids:
    if ehGrupo(normalizarJid(id)):
      sleep(LEAVE_NOTICE_MS)
      return

proc cmdApagarConversa(e: var Estado, payload: string) =
  ## chats, grupo (1/0), apagar mídias (1/0) and, optionally, leave the group first (1/0). Apaga no WhatsApp (app
  ## state "deleteChat") e depois aqui. A group you could not leave is not deleted: it would come back to the list.
  let f = campos(payload, 4)
  if f.len < 3: return
  var ids = chatIdsOf(f[0])
  if ids.len == 0: return
  if e.modo != mConectado:
    enviarEvento(EV_ERRO, t("Sem conexão com o WhatsApp. Não foi possível apagar.",
                            "No connection to WhatsApp. Couldn't delete.",
                            "Sin conexión con WhatsApp. No se pudo eliminar."))
    return
  if f.len >= 4 and f[3] == "1":
    var left: seq[string]
    for id in ids:
      if not ehGrupo(normalizarJid(id)) or leaveGroupNow(e, normalizarJid(id)): left.add id
    ids = left
    if ids.len == 0: return     # leaveGroupNow already said why
    waitForLeaveNotice(ids)
  let delMidias = f[2] == "1"
  var conversas: seq[ConversaParaLimpar]
  for id in ids: conversas.add paraLimpar(e, normalizarJid(id), apagar = true)
  let aceitas = enviarLimpezaAoWhatsapp(e, conversas, delMidias)
  if aceitas.len == 0:
    enviarEvento(EV_ERRO, t("O WhatsApp não aceitou apagar. Nada mudou.", "WhatsApp didn't accept deleting. Nothing changed.",
                            "WhatsApp no aceptó eliminar. Nada cambió."))
    return
  garantirEstadoConv(e)
  for i, c in conversas:
    if c.chatJid notin aceitas: continue
    e.convArq.del(ids[i])
    e.convFix.del(ids[i])
    e.convSil.del(ids[i])
    removerConversaLocal(e, c.chatJid, delMidias, atualizarLista = false)
  salvarEstadoConv(e)
  marcarChatsDirty(e, imediato = true)
  if aceitas.len < conversas.len:
    enviarEvento(EV_ERRO, refusedText(conversas.len - aceitas.len, conversas.len))
  else:
    enviarEvento(EV_ACAO_OK, doneText(caDelete, conversas.len) & ".")

# ---------------------------------------------------------------------------------------------
# Limpar todas as conversas (Configurações, aba Mídia)
# ---------------------------------------------------------------------------------------------
proc idsParaLimparTodas(e: Estado): seq[string] =
  ## Conversas da lista e as que têm mensagens guardadas aqui, sem repetir. Status e canais ficam de fora.
  var vistos = initHashSet[string]()
  for rawId, c in e.chatsHist:
    let id = idNaLista(e, rawId, c.pnJid)
    if id.len > 0 and not vistos.containsOrIncl(id): result.add id
  for rawId in idsChatsLocais():
    let id = idNaLista(e, rawId, "")
    if id.len > 0 and not vistos.containsOrIncl(id): result.add id

proc participaDoGrupo(e: Estado, id: string): bool =
  ## Grupo de que você ainda é membro: só se apaga saindo dele, então em "apagar todas" ele é só limpo.
  ehGrupo(id) and e.srvGrupo.getOrDefault(id, "2") != "0"

proc textoLimparTodas(apagar, midias: bool, gruposMantidos: int): string =
  result = if apagar: t("Todas as conversas foram apagadas", "All chats were deleted", "Se eliminaron todos los chats")
           else: t("Todas as conversas foram limpas", "All chats were cleared", "Se vaciaron todos los chats")
  if midias: result.add t(", junto com as mídias", ", along with media", ", junto con los archivos")
  result.add "."
  if gruposMantidos > 0:
    result.add t(" Os grupos de que você participa continuam na lista, vazios.",
                 " Groups you're in stay in the list, empty.",
                 " Los grupos de los que formas parte siguen en la lista, vacíos.")

proc cmdLimparTodas(e: var Estado, payload: string) =
  ## no WhatsApp também (1/0), apagar as conversas da lista (1/0), apagar as mídias (1/0).
  ## Só aqui: mexe só no banco deste computador. No WhatsApp: manda clearChat/deleteChat (o celular e os outros
  ## aparelhos fazem o mesmo) e só mexe aqui no que o WhatsApp aceitou.
  let f = campos(payload, 3)
  if f.len < 3: return
  let noWhatsapp = f[0] == "1"
  let apagar = f[1] == "1"
  let delMidias = f[2] == "1"
  if noWhatsapp and e.modo != mConectado:
    enviarEvento(EV_ERRO, t("Sem conexão com o WhatsApp. Nenhuma conversa foi mexida.",
      "No connection to WhatsApp. No chat was changed.",
      "Sin conexión con WhatsApp. No se cambió ningún chat."))
    return
  var conversas: seq[ConversaParaLimpar]
  var gruposMantidos = 0
  for id in idsParaLimparTodas(e):
    let apagarEsta = apagar and not participaDoGrupo(e, id)
    if apagar and not apagarEsta: inc gruposMantidos
    conversas.add paraLimpar(e, id, apagarEsta)
  let aceitas = if noWhatsapp: enviarLimpezaAoWhatsapp(e, conversas, delMidias) else: initHashSet[string]()
  var falhas = 0
  var mudouEstadoConv = false
  garantirEstadoConv(e)
  for c in conversas:
    if noWhatsapp and c.chatJid notin aceitas:
      inc falhas
    elif c.apagar:
      e.convArq.del(c.chatJid)
      e.convFix.del(c.chatJid)
      e.convSil.del(c.chatJid)
      mudouEstadoConv = true
      removerConversaLocal(e, c.chatJid, delMidias, atualizarLista = false)
    else:
      discard esvaziarConversa(e, c.chatJid, delMidias)
  if mudouEstadoConv: salvarEstadoConv(e)
  # Com tudo feito, o que sobra na pasta é mídia sem conversa (de conversa limpa pelo celular, por exemplo).
  if delMidias and falhas == 0: apagarMidiaBaixada()
  atualizarChats(e)
  e.ultimoChats = 0
  if falhas > 0:
    enviarEvento(EV_ERRO, refusedText(falhas, conversas.len))
  else:
    enviarEvento(EV_ACAO_OK, textoLimparTodas(apagar, delMidias, gruposMantidos))

# ---------------------------------------------------------------------------------------------
# Mais opções: Pesquisar na conversa e Exportar conversa (só o banco local: nada vai ao servidor)
# ---------------------------------------------------------------------------------------------
const BUSCA_PAGINA = 300   ## mensagens lidas (e decifradas) por vez: a busca para na primeira que casar

proc cmdBuscarNaConversa(e: var Estado, payload: string) =
  ## chatId, termo, antesDeId. Procura da mais nova para a mais antiga (ou a partir da anterior a `antesDeId`,
  ## para "procurar a próxima"), uma página por vez, no thread do WPP: a tela não trava.
  let f = campos(payload, 3)
  if f.len < 2 or f[0].len == 0: return
  let q = normalizarBusca(f[1].strip())
  let antes = if f.len > 2: f[2] else: ""
  var achada = ""
  if q.len > 0 and abrirBancoLeitura():
    var vistos = initHashSet[string]()
    if antes.len > 0: vistos.incl antes
    var cursor = antes
    var paginas = 0
    try:
      while achada.len == 0 and paginas < 400:
        inc paginas
        let pag = carregarMsgsRecentes(f[0], BUSCA_PAGINA, cursor)
        var novas = 0
        for k in countdown(pag.len - 1, 0):
          let m = pag[k]
          if m.id in vistos: continue
          vistos.incl m.id
          inc novas
          if q in normalizarBusca(m.texto) or (m.transcricao.len > 0 and q in normalizarBusca(m.transcricao)):
            achada = m.id
            break
        if pag.len < BUSCA_PAGINA or novas == 0: break
        cursor = pag[0].id
    except Exception:
      registrarExcecao("Erro ao pesquisar na conversa")
  enviarEvento(EV_BUSCA_CONVERSA, f[0] & SEP_CAMPO & limpar(f[1]) & SEP_CAMPO & achada)

proc nomeArquivoSeguro(nome: string): string =
  for c in nome:
    result.add (if c in {'\\', '/', ':', '*', '?', '"', '<', '>', '|'} or c < ' ': '_' else: c)
  result = result.strip()
  if result.len == 0: result = t("conversa", "chat", "chat")
  if result.len > 80: result = result[0 ..< 80]

proc textoExportado(m: MsgInfo): string =
  ## Como o "Exportar conversa" do WhatsApp sem mídia: a legenda ou "<Mídia oculta>".
  let texto = m.texto.strip()
  let midiaOculta = t("<Mídia oculta>", "<Media omitted>", "<Multimedia omitido>")
  if m.tipo in ["chat", "", "text"] or texto.len > 0 and m.tipo notin ["ptt", "audio"]:
    return (if texto.len > 0: texto else: midiaOculta)
  if m.ehAudio and m.transcricao.len > 0:
    (if m.tipo == "audio": t("<Áudio> ", "<Audio> ", "<Audio> ")
     else: t("<Mensagem de voz> ", "<Voice message> ", "<Mensaje de voz> ")) & m.transcricao
  else: midiaOculta

proc cmdExportarConversa(e: var Estado, payload: string) =
  ## chatId, nome. Todas as mensagens guardadas neste computador, da mais antiga para a mais nova.
  let f = campos(payload, 2)
  if f.len < 2 or f[0].len == 0: return
  var msgs: seq[MsgInfo]
  try:
    if abrirBancoLeitura(): msgs = carregarMsgs(f[0])
  except Exception:
    registrarExcecao("Erro ao ler a conversa para exportar")
  if msgs.len == 0:
    enviarEvento(EV_ERRO, t("Não há mensagens desta conversa guardadas neste computador para exportar.",
                            "There are no messages from this chat stored on this computer to export.",
                            "No hay mensajes de este chat guardados en este equipo para exportar."))
    return
  var linhas: seq[string]
  for m in msgs:
    let sentAt = fromUnix(m.t).local
    let quando = if m.t > 0: i18n.shortDate(sentAt) & sentAt.format(" HH:mm") else: m.hora
    let autor = if m.euMesmo: t("Você", "You", "Tú") elif m.remetente.len > 0: m.remetente else: f[1]
    linhas.add "[" & quando & "] " & autor & ": " & textoExportado(m)
  let base = pastaDownloads() / (t("Conversa do WhatsApp com ", "WhatsApp chat with ", "Chat de WhatsApp con ") & nomeArquivoSeguro(f[1]))
  var caminho = base & ".txt"
  var n = 2
  while fileExists(caminho):
    caminho = base & " (" & $n & ").txt"
    inc n
  try:
    createDir(pastaDownloads())
    writeFile(caminho, "\xEF\xBB\xBF" & linhas.join("\r\n") & "\r\n")   # com BOM: o Bloco de Notas abre certo
  except Exception:
    registrarExcecao("Erro ao gravar a conversa exportada")
    enviarEvento(EV_ERRO, t("Não foi possível gravar o arquivo na pasta Downloads.",
                            "Couldn't save the file in the Downloads folder.",
                            "No se pudo guardar el archivo en la carpeta Descargas."))
    return
  enviarEvento(EV_ACAO_OK, t("Conversa exportada: ", "Chat exported: ", "Chat exportado: ") & $msgs.len &
               (if msgs.len == 1: t(" mensagem", " message", " mensaje") else: t(" mensagens", " messages", " mensajes")) &
               t(" em ", " in ", " en ") & extractFilename(caminho) &
               t(", na pasta Downloads.", ", in the Downloads folder.", ", en la carpeta Descargas."))
