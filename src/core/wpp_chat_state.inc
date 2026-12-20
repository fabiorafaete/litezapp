# LiteZapp — Conversas arquivadas, fixadas e silenciadas: estado guardado no banco e campos extras da lista.
# Parte do wppapi.nim: é incluído por ele (include) e não compila sozinho. A ordem dos includes importa.
#
# Regra: o que o usuário escolheu AQUI vale sempre (convArq / convFix / convSil, gravados no banco). Só quando a
# conversa nunca foi mexida aqui vale o que o servidor informou (srvArquivadas / srvFixadas / srvSilencio).
# Exceção: o silêncio (convSil) vale só até o servidor confirmar o mesmo estado; depois vale o servidor (conciliarSilencio).


proc agoraConv(): int64 = int64(epochTime())

proc garantirEstadoConv(e: var Estado) =
  if e.convCarregado: return
  e.convCarregado = true
  try:
    for linha in metaLer("conv_estado").splitLines():
      let p = linha.split('\t')
      if p.len < 3: continue
      if p[0] == "a":
        e.convArq[p[1]] = p[2] == "1"
      elif p[0] == "f":
        e.convFix[p[1]] = p[2] == "1"
      elif p[0] == "s":
        try: e.convSil[p[1]] = parseBiggestInt(p[2])
        except ValueError: discard
  except Exception:
    registrarExcecao("Erro ao ler arquivadas, fixadas e silenciadas")

proc salvarEstadoConv(e: var Estado) =
  var linhas: seq[string]
  let agora = agoraConv()
  for id, v in e.convArq:
    if not v and id notin e.srvArquivadas: continue          # desarquivada e o servidor concorda: nada a lembrar
    linhas.add "a\t" & id & "\t" & (if v: "1" else: "0")
  for id, v in e.convFix:
    # Desafixar também fica gravado: ao abrir, o banco da sessão ou a lista salva ainda podem trazer a
    # conversa como fixada. Sai daqui quando o WhatsApp confirmar (ChatPinEv) ou a conversa for apagada.
    linhas.add "f\t" & id & "\t" & (if v: "1" else: "0")
  for id, v in e.convSil:
    if v > 0 and v <= agora: continue                        # silêncio já venceu
    linhas.add "s\t" & id & "\t" & $v
  try: metaGravar("conv_estado", linhas.join("\n"))
  except Exception: registrarExcecao("Erro ao gravar arquivadas, fixadas e silenciadas")

proc arquivadaEf(e: var Estado, id: string): bool =
  garantirEstadoConv(e)
  if e.convArq.hasKey(id): e.convArq[id] else: id in e.srvArquivadas

proc fixadaEf(e: var Estado, id: string): bool =
  ## Conversa arquivada não fica fixada (como no WhatsApp).
  if arquivadaEf(e, id): return false
  if e.convFix.hasKey(id): return e.convFix[id]
  for other, pinned in e.convFix:      # the pin may have arrived with the @lid, before the number was known
    if other.endsWith("@lid") and normalizarJid(e.lidFone.getOrDefault(other)) == id: return pinned
  id in e.srvFixadas

proc silencioEf(e: var Estado, id: string): int64 =
  ## 0 = não silenciada; -1 = para sempre; senão, até quando (segundos Unix).
  garantirEstadoConv(e)
  result = if e.convSil.hasKey(id): e.convSil[id] else: e.srvSilencio.getOrDefault(id, 0)
  if result > 0 and result <= agoraConv(): result = 0

proc silencioAtivo(v: int64, agora: int64): bool = v == -1 or v > agora

proc conciliarSilencio(e: var Estado) =
  ## O que escolhemos aqui (convSil) vale só até o servidor confirmar o mesmo estado (silenciada ou não).
  ## Depois disso o servidor passa a valer, e o que for mudado no celular ou em outro aparelho aparece aqui.
  ## Se o envio ao WhatsApp falhou, o servidor continua discordando e a escolha local segue valendo.
  garantirEstadoConv(e)
  let agora = agoraConv()
  var confirmadas: seq[string]
  for id, v in e.convSil:
    if silencioAtivo(v, agora) == silencioAtivo(e.srvSilencio.getOrDefault(id, 0), agora):
      confirmadas.add id
  if confirmadas.len > 0:
    for id in confirmadas: e.convSil.del id
    salvarEstadoConv(e)

# ---------------------------------------------------------------------------------------------
# Conversas trancadas: as que o celular informou trancadas na sincronização e as trancadas aqui.
# Trancar aqui vai ao WhatsApp (patch "lock"); a trava feita no celular chega pelo evento AppState (55).
# ---------------------------------------------------------------------------------------------

const META_TRANCADAS = "conv_trancadas"
const META_CODIGO_TRANCADAS = "codigo_trancadas"   ## código secreto do WhatsApp (UserPassword, em hexadecimal)

proc guardarCodigoTrancadas(e: var Estado, codigo: string) =
  ## Chega pelo AppState "setting_chatLock" quando a pessoa cria, muda ou tira o código no celular.
  let hex = toHex(codigo)
  try: metaGravar(META_CODIGO_TRANCADAS, hex)
  except Exception: registrarExcecao("Erro ao gravar o código das conversas trancadas")
  enviarEvento(EV_CODIGO_TRANCADAS, hex)

proc forgetLockedChats(e: var Estado) =
  ## Another sign-in: the next list reads the locked chats and the code from the database again, and tells the screen.
  e.trancCarregado = false
  e.trancadas.clear()

proc garantirTrancadas(e: var Estado) =
  if e.trancCarregado: return
  e.trancCarregado = true
  try: enviarEvento(EV_CODIGO_TRANCADAS, metaLer(META_CODIGO_TRANCADAS))
  except Exception: registrarExcecao("Erro ao ler o código das conversas trancadas")
  try:
    for linha in metaLer(META_TRANCADAS).splitLines():
      if linha.len > 0: e.trancadas.incl linha
  except Exception:
    registrarExcecao("Erro ao ler as conversas trancadas")

proc trancadaEf(e: var Estado, id: string): bool =
  garantirTrancadas(e)
  id in e.trancadas

proc definirTrancada(e: var Estado, id: string, trancar: bool): bool =
  ## true quando mudou (e grava).
  garantirTrancadas(e)
  if id.len == 0 or (id in e.trancadas) == trancar: return false
  if trancar: e.trancadas.incl id else: e.trancadas.excl id
  var linhas: seq[string]
  for x in e.trancadas: linhas.add x
  try: metaGravar(META_TRANCADAS, linhas.join("\n"))
  except Exception: registrarExcecao("Erro ao gravar as conversas trancadas")
  true

proc montarPayloadChats(e: var Estado, chats: seq[ChatInfo]): string =
  ## Um registro por conversa: id, nome, não lidas, arquivada (1/0), silenciada até (0, -1 ou segundos Unix),
  ## fixada (1/0) e, só em grupo, a situação no grupo (0 = não participa, 1 = pode adicionar membros,
  ## 2 = participa sem poder adicionar), tipo de comunidade (C = avisos, S = subgrupo, vazio = comum), id e nome da
  ## comunidade. O grupo-pai da comunidade não vai (ver comOculta). As fixadas vão para o topo da lista.
  ## Depois: prévia da última mensagem e se foi enviada por mim (1/0), como no WhatsApp. O campo 17 vai vazio (era o
  ## perfil, que hoje já está no nome): as listas salvas no disco contam com a posição dos seguintes.
  ## Depois: horário (segundos Unix) e duração em segundos (áudio/vídeo/voz) da última mensagem.
  ## Por último: trancada (1/0).
  var fixas, demais: seq[string]
  for c in chats:
    if c.id in e.comOculta: continue
    let fx = fixadaEf(e, c.id)
    let com = e.srvCom.getOrDefault(c.id, "")
    let paiCom = if com.len > 2: com[2 .. ^1] else: ""
    var foneChat = ""
    if not ehGrupo(c.id):
      if c.id.endsWith("@lid"):
        if e.lidFone.hasKey(c.id): foneChat = extrairNumeroJid(e.lidFone[c.id])
        if foneChat.len < 8:
          let reg = buscarRegistroAgenda(e.contatosAgenda, c.id, parteUsuario(c.id), e.lidFone)
          if reg.numero.len >= 8: foneChat = reg.numero
      else:
        foneChat = extrairNumeroJid(c.id)
    let reg = limpar(c.id) & SEP_CAMPO & limpar(c.nome) & SEP_CAMPO & $c.naoLidas & SEP_CAMPO &
              (if arquivadaEf(e, c.id): "1" else: "0") & SEP_CAMPO & $silencioEf(e, c.id) & SEP_CAMPO &
              (if fx: "1" else: "0") & SEP_CAMPO &
              (if ehGrupo(c.id): e.srvGrupo.getOrDefault(c.id, "") else: "") & SEP_CAMPO &
              (if com.len > 0: com[0 .. 0] else: "") & SEP_CAMPO & limpar(paiCom) & SEP_CAMPO &
              limpar(e.comNomePai.getOrDefault(paiCom, "")) & SEP_CAMPO &
              (if c.id in e.comAnuncio: "1" else: "") & SEP_CAMPO &
              (if ehMeuContato(e, c.id): "1" else: "") & SEP_CAMPO &
              limpar(c.ultimaMsg) & SEP_CAMPO & (if c.ultimaDeMim: "1" else: "0") & SEP_CAMPO &
              $c.ultimoAck & SEP_CAMPO & limpar(c.ultimoAutor) & SEP_CAMPO & limpar(foneChat) & SEP_CAMPO &
              SEP_CAMPO & $c.t & SEP_CAMPO & $c.ultimaDuracao & SEP_CAMPO &
              (if trancadaEf(e, c.id): "1" else: "0")
    if fx: fixas.add reg else: demais.add reg
  (fixas & demais).join($SEP_REG)

proc sendStarred(e: var Estado) =
  ## Every starred message, always the whole list: what the window showed before the answer is corrected by it.
  e.starredChanged = false
  var ids: seq[string]
  try:
    for id in starredIds(): ids.add id
  except Exception: registrarExcecao("Could not read the starred messages")
  enviarEvento(EV_FAVORITAS, ids.join(","))

proc reenviarListaChats(e: var Estado) =
  ## Depois de arquivar/fixar/silenciar: manda a lista de novo na hora, sem esperar a próxima atualização.
  if e.chatsSync.len == 0: return
  let p = montarPayloadChats(e, e.chatsSync)
  if p != e.listaSalva:
    e.listaSalva = p
    salvarListaChats(p)
  enviarListaChats(p)

proc jidsAppStateConversa(e: var Estado, id: string): tuple[patch: string, locais: seq[string]] {.gcsafe.}

proc sendStatePatches[T](e: Estado, targets: seq[T], label: string,
                         encode: proc (part: seq[T]): string {.gcsafe.}): seq[bool] =
  ## Tells WhatsApp about the change of several chats. Says which ones it accepted; none without a connection.
  if e.modo != mConectado: return newSeq[bool](targets.len)
  sendInParts(targets, proc (part: seq[T]): string {.gcsafe.} =
    result = neonizeSendAppState(encode(part))
    if result.len > 0: escreverLog(label & " (" & $part.len & "): " & result))

proc patchJids(e: var Estado, ids: seq[string]): seq[string] =
  for id in ids: result.add jidsAppStateConversa(e, id).patch

proc cmdTrancarConversa(e: var Estado, payload: string) =
  ## Vale aqui na hora e vai ao WhatsApp pelo patch "lock": o celular e os outros aparelhos também trancam.
  ## Se o envio falhar, a conversa continua trancada (ou destrancada) neste computador.
  let f = payload.split(SEP_CAMPO)
  if f.len < 2: return
  let ids = chatIdsOf(f[0])
  if ids.len == 0: return
  let trancar = f[1] == "1"
  var changed = false
  for id in ids:
    if definirTrancada(e, id, trancar): changed = true
  if changed: reenviarListaChats(e)
  let nowMs = int64(epochTime() * 1000.0)
  let accepted = sendStatePatches(e, patchJids(e, ids), "TRANCAR",
    proc (part: seq[string]): string {.gcsafe.} = encodeLockPatch(part, trancar, nowMs))
  if ids.len > 1:
    enviarEvento(EV_ACAO_OK, doneText((if trancar: caLock else: caUnlock), ids.len) & whereText(accepted))
    return
  let noWhatsapp = accepted[0]
  let aviso =
    if trancar and noWhatsapp:
      t("Conversa trancada. Ela fica em Conversas trancadas, no topo da lista.",
        "Chat locked. It is now in Locked chats, at the top of the list.",
        "Chat bloqueado. Ahora está en Chats bloqueados, arriba de la lista.")
    elif trancar:
      t("Conversa trancada só neste computador. Ela fica em Conversas trancadas, no topo da lista.",
        "Chat locked on this computer only. It is now in Locked chats, at the top of the list.",
        "Chat bloqueado solo en este equipo. Ahora está en Chats bloqueados, arriba de la lista.")
    elif noWhatsapp:
      t("Conversa destrancada. Ela volta para a lista de conversas.",
        "Chat unlocked. It goes back to the chat list.",
        "Chat desbloqueado. Vuelve a la lista de chats.")
    else:
      t("Conversa destrancada só neste computador. Ela volta para a lista de conversas.",
        "Chat unlocked on this computer only. It goes back to the chat list.",
        "Chat desbloqueado solo en este equipo. Vuelve a la lista de chats.")
  enviarEvento(EV_ACAO_OK, aviso)

# ---------------------------------------------------------------------------------------------
# Mensagens temporárias de conversa individual (grupo usa gruposMeta.ephemeralTimer)
# Fontes: histórico do celular (Conversation.ephemeralExpiration), aviso ao vivo (ProtocolMessage
# EPHEMERAL_SETTING), o prazo que vem nas mensagens (ContextInfo.expiration) e a mudança feita aqui.
# Vale sempre a mais recente (ts). Sem registro, a tela mostra o padrão do WhatsApp: desativadas.
# ---------------------------------------------------------------------------------------------

const META_TEMPORARIAS = "conv_temporarias"

proc garantirTemporarias(e: var Estado) =
  if e.tempCarregado: return
  e.tempCarregado = true
  try:
    for linha in metaLer(META_TEMPORARIAS).splitLines():
      let p = linha.split('\t')
      if p.len < 3 or p[0].len == 0: continue
      try: e.convTemp[p[0]] = (seg: parseBiggestInt(p[1]), ts: parseBiggestInt(p[2]))
      except ValueError: discard
  except Exception:
    registrarExcecao("Erro ao ler as mensagens temporárias")

proc salvarTemporarias(e: var Estado) =
  var linhas: seq[string]
  for id, v in e.convTemp: linhas.add id & "\t" & $v.seg & "\t" & $v.ts
  try: metaGravar(META_TEMPORARIAS, linhas.join("\n"))
  except Exception: registrarExcecao("Erro ao gravar as mensagens temporárias")

proc temporariasDaConversa(e: var Estado, jid: string): int64 =
  ## Segundos (0 = desativadas); -1 = nunca informado. Procura pelo telefone e pelo @lid da pessoa.
  garantirTemporarias(e)
  result = -1
  var melhorTs = int64.low
  for j in jidsDaPessoa(jid):
    if e.convTemp.hasKey(j) and e.convTemp[j].ts > melhorTs:
      melhorTs = e.convTemp[j].ts
      result = e.convTemp[j].seg

proc avisarTemporariasNaTela(e: var Estado, jid: string) =
  ## EV_INFO_CONTATO só com as temporárias ("t"): a tela de dados do contato aberta se atualiza sozinha.
  let seg = temporariasDaConversa(e, jid)
  if seg < 0: return
  enviarEvento(EV_INFO_CONTATO, limpar(jid) & SEP_GRUPO & "" & SEP_GRUPO & "" & SEP_GRUPO & "t" & SEP_GRUPO & $seg)

proc registrarTemporarias(e: var Estado, jid: string, seg, ts: int64, avisar = true) =
  ## Guarda o prazo se for mais novo que o já conhecido (ts em segundos Unix; 0 = sem data, só vale se não
  ## houver nada guardado). Grupos ficam de fora (já vêm em gruposMeta).
  let id = normalizarJid(jid)
  if id.len == 0 or ehGrupo(id) or seg < 0: return
  garantirTemporarias(e)
  var tsAtual = int64.low
  var segAtual = -1'i64
  for j in jidsDaPessoa(id):
    if e.convTemp.hasKey(j) and e.convTemp[j].ts > tsAtual:
      tsAtual = e.convTemp[j].ts
      segAtual = e.convTemp[j].seg
  if segAtual >= 0 and ts < tsAtual: return
  if segAtual == seg and ts == tsAtual: return
  for j in jidsDaPessoa(id): e.convTemp.del j
  e.convTemp[id] = (seg: seg, ts: ts)
  salvarTemporarias(e)
  if avisar and segAtual != seg: avisarTemporariasNaTela(e, id)
