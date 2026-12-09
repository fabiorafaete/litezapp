# LiteZapp — Comandos da conversa: arquivar, silenciar e limpar.
# Parte do wppapi.nim: é incluído por ele (include) e não compila sozinho. A ordem dos includes importa.

proc ultimaChaveConversa(e: var Estado, id: string): tuple[msgId: string, euMesmo: bool, participante: string, ts: int64] =
  ## Última mensagem da conversa (chave e hora), que o WhatsApp pede em arquivar e limpar.
  result.ts = if e.chatsHist.hasKey(id): int64(e.chatsHist[id].lastMsgTimestamp) else: getTime().toUnix()
  let ultimas = carregarMsgsRecentes(id, 1)
  if ultimas.len > 0:
    let ult = ultimas[^1]
    result.msgId = ult.id
    result.euMesmo = ult.euMesmo
    if ehGrupo(id) and not ult.euMesmo:
      result.participante = e.msgRemetentes.getOrDefault(ult.id, "")
    if ult.t > 0: result.ts = ult.t

proc cmdArquivar(e: var Estado, payload: string) =
  ## chatId, grupo (1/0), arquivar (1/0). Vale aqui na hora e é repassado ao WhatsApp se houver conexão.
  let f = campos(payload, 3)
  if f.len < 3 or f[0].len == 0: return
  let arq = f[2] == "1"
  garantirEstadoConv(e)
  e.convArq[f[0]] = arq
  if arq: e.convFix[f[0]] = false      # como no WhatsApp: arquivar desafixa
  salvarEstadoConv(e)
  reenviarListaChats(e)
  var noWhatsapp = false
  if e.modo == mConectado:
    # Sincroniza com o celular e os outros aparelhos (app state "archive", como no WhatsApp).
    let id = normalizarJid(f[0])
    let u = ultimaChaveConversa(e, id)
    let err = neonizeSendAppState(codificarPatchArquivar(id, arq, u.msgId, u.euMesmo, u.participante, u.ts,
                                                         int64(epochTime() * 1000.0)))
    noWhatsapp = err.len == 0
    if noWhatsapp:
      if arq: e.srvArquivadas.incl f[0] else: e.srvArquivadas.excl f[0]
      if arq: e.srvFixadas.excl f[0]
      if e.chatsHist.hasKey(id):
        e.chatsHist[id].archived = arq
        if arq: e.chatsHist[id].pinned = 0'u32
    else:
      escreverLog("ARQUIVAR (" & id & "): " & err)
  let acao = if arq: "arquivada" else: "desarquivada"
  enviarEvento(EV_ACAO_OK, "Conversa " & acao & (if noWhatsapp: "." else: " neste computador."))

proc cmdSilenciar(e: var Estado, payload: string) =
  ## chatId, grupo (1/0), até quando (0 = ativar notificações; -1 = para sempre; senão segundos Unix).
  let f = campos(payload, 3)
  if f.len < 3 or f[0].len == 0: return
  var ate = 0'i64
  try: ate = parseBiggestInt(f[2])
  except ValueError: return
  garantirEstadoConv(e)
  e.convSil[f[0]] = ate
  salvarEstadoConv(e)
  reenviarListaChats(e)
  let agora = agoraConv()
  # Neonize: repassar ao WhatsApp com SendAppState (patch Mute; evento 48 já chega). Por ora vale só aqui.
  let aviso = " Só neste computador."
  if ate == 0:
    enviarEvento(EV_ACAO_OK, "Notificações ativadas." & aviso)
  elif ate < 0:
    enviarEvento(EV_ACAO_OK, "Notificações silenciadas para sempre." & aviso)
  elif ate - agora <= 9 * 3600:
    enviarEvento(EV_ACAO_OK, "Notificações silenciadas por 8 horas." & aviso)
  else:
    enviarEvento(EV_ACAO_OK, "Notificações silenciadas por 1 semana." & aviso)

proc cmdLimparConversa(e: var Estado, payload: string) =
  ## chatId, grupo (1/0), apagar mídias (1/0). Roda no thread do WPP: a tela já avisou "aguarde" e segue livre.
  let f = campos(payload, 3)
  if f.len < 3 or f[0].len == 0: return
  let id = normalizarJid(f[0])
  if e.modo != mConectado:
    enviarEvento(EV_ERRO, "Sem conexão com o WhatsApp. Não foi possível limpar a conversa.")
    return
  let delMidias = f[2] == "1"
  let u = ultimaChaveConversa(e, id)
  let patch = codificarPatchClearChat(id, u.msgId, u.euMesmo, u.participante, u.ts, delMidias,
                                      int64(epochTime() * 1000.0))
  let err = neonizeSendAppState(patch)
  if err.len > 0:
    try: escreverLog("ClearChat (" & id & "): " & err)
    except Exception: discard
    enviarEvento(EV_ERRO, "Não foi possível limpar a conversa: " & err)
    return
  var midias = false
  if delMidias:
    try:
      discard apagarMidiasDoChat(id)
      midias = true
    except Exception:
      registrarExcecao("Erro ao apagar as mídias da conversa")
  esvaziarConversaLocal(id)
  e.ultimasHist.del(id)
  e.naoLidas[id] = 0
  if e.chatsHist.hasKey(id):
    var c = e.chatsHist[id]
    c.unreadCount = 0'u32
    c.markedAsUnread = false
    e.chatsHist[id] = c
  if id == e.chatId: emitirListaMsgsParaGui(id, @[])
  atualizarChats(e)
  e.ultimoChats = 0
  enviarEvento(EV_ACAO_OK, if midias: "Conversa limpa e mídias apagadas." else: "Conversa limpa.")

proc cmdFixarConversa(e: var Estado, payload: string) =
  ## chatId, grupo (1/0), fixar (1/0). Até 3 conversas fixadas; as fixadas ficam no topo da lista.
  let f = campos(payload, 3)
  if f.len < 3 or f[0].len == 0: return
  let id = f[0]
  let fixar = f[2] == "1"
  garantirEstadoConv(e)
  if fixar:
    var total = 0
    for c in e.chatsSync:
      if c.id != id and fixadaEf(e, c.id): inc total
    if total >= LIMITE_CONV_FIXADAS:
      enviarEvento(EV_ERRO, "Você só pode fixar até 3 conversas. Desafixe uma antes.")
      return
  e.convFix[id] = fixar
  salvarEstadoConv(e)
  reenviarListaChats(e)
  var noWhatsapp = false
  if e.modo == mConectado:
    # Sincroniza com o celular e os outros aparelhos (app state "pin_v1", como no WhatsApp).
    let err = neonizeSendAppState(codificarPatchFixarConversa(id, fixar, int64(epochTime() * 1000.0)))
    noWhatsapp = err.len == 0
    if noWhatsapp:
      if fixar: e.srvFixadas.incl id else: e.srvFixadas.excl id
      if e.chatsHist.hasKey(id): e.chatsHist[id].pinned = (if fixar: 1'u32 else: 0'u32)
    else:
      escreverLog("FIXAR_CONVERSA (" & id & "): " & err)
  enviarEvento(EV_ACAO_OK, "Conversa " & (if fixar: "fixada" else: "desafixada") &
               (if noWhatsapp: "." else: " neste computador."))

proc cmdSairGrupo(e: var Estado, payload: string) =
  ## chatId do grupo.
  let id = payload
  if id.len == 0 or not ehGrupo(id): return
  if e.modo != mConectado:
    enviarEvento(EV_ERRO, "Sem conexão com o WhatsApp. Não foi possível sair do grupo.")
    return
  # Neonize: LeaveGroup; no sucesso: e.srvGrupo[id] = "0", reenviarListaChats, EV_ACAO_OK "Você saiu do grupo."
  acaoIndisponivel("Sair do grupo")

proc cmdAdicionarMembros(e: var Estado, payload: string) =
  ## chatId do grupo, números dos contatos separados por vírgula.
  let f = campos(payload, 2)
  if f.len < 2 or f[0].len == 0 or not ehGrupo(f[0]): return
  var nums: seq[string]
  for n in f[1].split(','):
    if n.len > 0: nums.add n
  if nums.len == 0: return
  if e.modo != mConectado:
    enviarEvento(EV_ERRO, "Sem conexão com o WhatsApp. Não foi possível adicionar os membros.")
    return
  # Neonize: UpdateGroupParticipants(grupo, nums, "add").
  acaoIndisponivel("Adicionar membros")

proc enviarComunidade(avisos, admin: string, regs: seq[string]) =
  ## Vai pelo EV_FIXADAS com o prefixo "COM": COM SEP_GRUPO idAvisos SEP_GRUPO admin(1/0/?) SEP_GRUPO regs
  ## (reg = id SEP_CAMPO nome SEP_CAMPO p participa / d disponível; regs separados por SEP_REG).
  enviarEvento(EV_FIXADAS, "COM" & SEP_GRUPO & avisos & SEP_GRUPO & admin & SEP_GRUPO & regs.join($SEP_REG))

proc cmdComunidade(e: var Estado, payload: string) =
  ## idAvisos, idComunidade.
  let f = campos(payload, 2)
  if f.len < 2 or f[0].len == 0 or f[1].len == 0: return
  if e.modo != mConectado: return
  # Neonize: GetSubGroups(comunidade) -> regs (id SEP_CAMPO nome SEP_CAMPO p|d); admin "?" = não se sabe.
  e.comAdmin[f[0]] = "?"
  enviarComunidade(f[0], "?", @[])

proc cmdEntrarSubgrupo(e: var Estado, payload: string) =
  ## idSubgrupo, idComunidade, idAvisos.
  let f = campos(payload, 3)
  if f.len < 3 or f[0].len == 0 or not ehGrupo(f[0]): return
  if e.modo != mConectado:
    enviarEvento(EV_ERRO, "Sem conexão com o WhatsApp. Não foi possível pedir entrada no grupo.")
    return
  # Neonize: JoinGroupWithLink / JoinGroupWithInvite; depois cmdComunidade(e, f[2] & SEP_CAMPO & f[1]).
  acaoIndisponivel("Entrar no grupo da comunidade")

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
    enviarEvento(EV_ERRO, "Sem conexão com o WhatsApp. Não foi possível " &
                 (if bloquear: "bloquear" else: "desbloquear") & " o contato.")
    emitirBloqueados(e)        # a tela desfaz o estado otimista
    return
  let r = neonizeUpdateBlocklist(jid, bloquear)
  if r.erro.len > 0:
    escreverLog("BLOQUEAR (" & jid & "): " & r.erro)
    enviarEvento(EV_ERRO, "Não foi possível " & (if bloquear: "bloquear" else: "desbloquear") & " o contato.")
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
  enviarEvento(EV_ACAO_OK, if bloquear: "Contato bloqueado." else: "Contato desbloqueado.")

proc removerConversaLocal(e: var Estado, chatCanon: string, apagarMidias = false) {.gcsafe.} =
  ## Conversa apagada (aqui ou no celular): sai da lista, da memória e do banco.
  e.chatsHist.del(chatCanon)
  e.ultimasHist.del(chatCanon)
  e.naoLidas.del(chatCanon)
  if apagarMidias:
    try: discard apagarMidiasDoChat(chatCanon)
    except CatchableError: discard
  apagarConversaLocal(chatCanon)
  if chatCanon == e.chatId:
    emitirListaMsgsParaGui(chatCanon, @[])
  if e.modo == mConectado: marcarChatsDirty(e, imediato = true)

proc cmdApagarConversa(e: var Estado, payload: string) =
  ## chatId, grupo (1/0), apagar mídias (1/0). Apaga no WhatsApp (app state "deleteChat") e depois aqui.
  let f = campos(payload, 3)
  if f.len < 3 or f[0].len == 0: return
  let id = normalizarJid(f[0])
  if e.modo != mConectado:
    enviarEvento(EV_ERRO, "Sem conexão com o WhatsApp. Não foi possível apagar a conversa.")
    return
  let delMidias = f[2] == "1"
  let u = ultimaChaveConversa(e, id)
  let err = neonizeSendAppState(codificarPatchApagarConversa(id, u.msgId, u.euMesmo, u.participante, u.ts,
                                                             delMidias, int64(epochTime() * 1000.0)))
  if err.len > 0:
    escreverLog("APAGAR_CONVERSA (" & id & "): " & err)
    enviarEvento(EV_ERRO, "Não foi possível apagar a conversa.")
    return
  e.convArq.del(f[0])
  e.convFix.del(f[0])
  e.convSil.del(f[0])
  salvarEstadoConv(e)
  removerConversaLocal(e, id, delMidias)
  enviarEvento(EV_ACAO_OK, "Conversa apagada.")
