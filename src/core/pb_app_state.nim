## App state: archive, mute, pin, lock, clear and delete chats, the same on every device.

import pb_jid, pb_wire

type
  MutacaoApp = tuple[indices: seq[string], version: int32, valor: string]

proc codificarPatchInfoN(patchType: int32, mutacoes: openArray[MutacaoApp], tsMs: int64): string =
  ## Neonize PatchInfo: 1 timestamp, 2 tipo (1 CRITICAL_BLOCK, 2 CRITICAL_UNBLOCK_LOW, 3 REGULAR_LOW,
  ## 4 REGULAR_HIGH, 5 REGULAR), 3 MutationInfo repetido {1 índice, 2 versão, 3 SyncActionValue}.
  ## The DLL reads the time in nanoseconds and writes it over the one inside each value: in milliseconds, every change
  ## left dated 1970 and lost to any older one.
  result = ""
  addI64(result, 1, tsMs * 1_000_000)
  addI32(result, 2, patchType)
  for m in mutacoes:
    var mut = ""
    for idx in m.indices:
      addStr(mut, 1, idx)
    addI32(mut, 2, m.version)
    addMsgField(mut, 3, m.valor)
    addMsgField(result, 3, mut)

proc codificarPatchInfo(patchType: int32, indices: seq[string], version: int32,
                        syncActionValue: string, tsMs: int64): string =
  codificarPatchInfoN(patchType, [(indices, version, syncActionValue)], tsMs)

proc codificarIntervaloMsgs(chatJid, lastMsgId: string, lastFromMe: bool, lastParticipantJid: string,
                            lastMsgTsSec: int64): string =
  ## SyncActionMessageRange: 1 lastMessageTimestamp, 2 lastSystemMessageTimestamp, 3 messages {1 key, 2 timestamp}.
  result = ""
  addI64(result, 1, lastMsgTsSec)
  addI64(result, 2, lastMsgTsSec)
  if lastMsgId.len > 0:
    var mk = ""
    addStr(mk, 1, jidParaWhatsAppString(chatJid))
    addBool(mk, 2, lastFromMe)
    addStr(mk, 3, lastMsgId)
    if lastParticipantJid.len > 0:
      addStr(mk, 4, jidParaWhatsAppString(lastParticipantJid))
    var sm = ""
    addMsgField(sm, 1, mk)
    addI64(sm, 2, lastMsgTsSec)
    addMsgField(result, 3, sm)

proc valorPinConversa(fixar: bool, agoraMs: int64): string =
  var act = ""
  addBool(act, 1, fixar)
  result = ""
  addI64(result, 1, agoraMs)
  addMsgField(result, 5, act)

proc codificarPatchArquivar*(chatJid: string, arquivar: bool, lastMsgId: string, lastFromMe: bool,
                             lastParticipantJid: string, lastMsgTsSec: int64, agoraMs: int64): string =
  ## appstate.BuildArchive (whatsmeow): REGULAR_LOW, ["archive", jid] versão 3 com archiveChatAction (17)
  ## {1 archived, 2 messageRange}; arquivar também desafixa (["pin_v1", jid], como no WhatsApp).
  let chatWa = jidParaWhatsAppString(chatJid)
  var act = ""
  addBool(act, 1, arquivar)
  addMsgField(act, 2, codificarIntervaloMsgs(chatJid, lastMsgId, lastFromMe, lastParticipantJid, lastMsgTsSec))
  var val = ""
  addI64(val, 1, agoraMs)
  addMsgField(val, 17, act)
  var muts: seq[MutacaoApp] = @[(@["archive", chatWa], 3'i32, val)]
  if arquivar: muts.add((@["pin_v1", chatWa], 5'i32, valorPinConversa(false, agoraMs)))
  codificarPatchInfoN(3'i32, muts, agoraMs)

type
  ConversaParaLimpar* = tuple[chatJid, lastMsgId: string, lastFromMe: bool, lastParticipantJid: string,
                                    lastMsgTsSec: int64, apagar: bool, wireJid: string]
    ## A conversa, a última mensagem dela (o WhatsApp pede) e o que fazer: apagar = sai da lista (deleteChat);
    ## senão só as mensagens saem (clearChat). `wireJid`: the @lid the phone keeps the chat under.

proc mutacaoConversa(c: ConversaParaLimpar, deleteMedia: bool, agoraMs: int64): MutacaoApp =
  ## appstate.BuildDeleteChat / BuildClearChat (whatsmeow), versão 6: deleteChatAction (22) ou
  ## clearChatAction (21), as duas com {1 messageRange}.
  var act = ""
  addMsgField(act, 1, codificarIntervaloMsgs(c.wireJid, c.lastMsgId, c.lastFromMe, c.lastParticipantJid,
                                             c.lastMsgTsSec))
  var val = ""
  addI64(val, 1, agoraMs)
  let chatWa = jidParaWhatsAppString(c.wireJid)
  let delStr = if deleteMedia: "1" else: "0"
  if c.apagar:
    addMsgField(val, 22, act)
    (@["deleteChat", chatWa, delStr], 6'i32, val)
  else:
    addMsgField(val, 21, act)
    (@["clearChat", chatWa, delStr, "0"], 6'i32, val)

proc codificarPatchConversasN*(conversas: openArray[ConversaParaLimpar], deleteMedia: bool,
                               agoraMs: int64 = 0): string =
  ## Limpar ou apagar conversas via AppStateSync (REGULAR_HIGH = 4): uma mutação por conversa, todas no mesmo
  ## envio (é assim que "Limpar todas as conversas" vai de uma vez).
  var muts: seq[MutacaoApp]
  for c in conversas: muts.add mutacaoConversa(c, deleteMedia, agoraMs)
  codificarPatchInfoN(4'i32, muts, agoraMs)


proc codificarPatchContato*(jid, nomeCompleto, primeiroNome, lidJid: string, agoraMs: int64): string =
  ## Salva/edita na agenda do celular: CRITICAL_UNBLOCK_LOW (2), ["contact", jid] versão 2 com
  ## contactAction (3) {1 fullName, 2 firstName, 3 lidJID, 4 saveOnPrimaryAddressbook}.
  var act = ""
  addStr(act, 1, nomeCompleto)
  addStr(act, 2, primeiroNome)
  if lidJid.len > 0: addStr(act, 3, lidJid)
  addBool(act, 4, true)
  var val = ""
  addI64(val, 1, agoraMs)
  addMsgField(val, 3, act)
  codificarPatchInfo(2'i32, @["contact", jidParaWhatsAppString(jid)], 2'i32, val, agoraMs)

proc codificarPedidoRecuperacaoAppState*(colecao: string, agoraSeg: int64): string =
  ## waE2E.Message pedindo ao celular uma cópia completa de uma coleção de AppState que falhou na verificação
  ## (LTHash), como o WhatsApp Web faz (whatsmeow BuildAppStateRecoveryRequest):
  ## Message.protocolMessage (12) { type (2) = PEER_DATA_OPERATION_REQUEST_MESSAGE (16),
  ##   peerDataOperationRequestMessage (16) { peerDataOperationRequestType (1) = COMPANION_SYNCD_SNAPSHOT_FATAL_RECOVERY (8),
  ##     syncdCollectionFatalRecoveryRequest (7) { collectionName (1), timestamp (2) } } }
  ## A resposta chega como mensagem para o próprio aparelho e o whatsmeow a aplica sozinho (handleAppStateRecovery).
  var req = ""
  addStr(req, 1, colecao)
  addI64(req, 2, agoraSeg)
  var pedido = ""
  addI32(pedido, 1, 8'i32)
  addMsgField(pedido, 7, req)
  var proto = ""
  addI32(proto, 2, 16'i32)
  addMsgField(proto, 16, pedido)
  addMsgField(result, 12, proto)

# Silêncio de conversa no LiteZapp: 0 = não silenciada; -1 = para sempre; senão até quando (segundos Unix).
# Em PbConversation.muteEndTime (uint64) o -1 fica guardado como cast (o maior valor): "para sempre" ganha
# de qualquer prazo ao juntar as fontes pelo maior valor.
proc silencioParaPb*(silencio: int64): uint64 {.inline.} = cast[uint64](silencio)

proc silencioDePb*(muteEndTime: uint64): int64 {.inline.} = cast[int64](muteEndTime)

proc silencioDeMuteAction*(muted: bool, muteEndMs: int64): int64 =
  ## MuteAction do WhatsApp (evento 48): o fim vem em milissegundos e -1 (ou ausente) = para sempre.
  if not muted: 0'i64
  elif muteEndMs > 0: muteEndMs div 1000
  else: -1'i64

proc codificarPatchSilenciar*(chatJid: string, silencio: int64, agoraMs: int64): string =
  ## PatchInfo de appstate.BuildMute (whatsmeow): REGULAR_HIGH (4), índice ["mute", jid], versão 2,
  ## SyncActionValue.muteAction (4) {1 muted, 2 muteEndTimestamp em ms; -1 = para sempre}.
  var act = ""
  addBool(act, 1, silencio != 0)
  if silencio != 0:
    addI64(act, 2, (if silencio < 0: -1'i64 else: silencio * 1000))
  var val = ""
  addI64(val, 1, agoraMs)
  addMsgField(val, 4, act)
  codificarPatchInfo(4'i32, @["mute", jidParaWhatsAppString(chatJid)], 2'i32, val, agoraMs)

proc codificarPatchTrancar*(chatJid: string, trancar: bool, agoraMs: int64): string =
  ## Trancar conversa (WAWebLockChatSync): REGULAR_LOW (3), índice ["lock", jid], versão 7,
  ## SyncActionValue {1 timestamp, 50 lockChatAction {1 locked}}.
  var act = ""
  addBool(act, 1, trancar)
  var val = ""
  addI64(val, 1, agoraMs)
  addMsgField(val, 50, act)
  codificarPatchInfo(3'i32, @["lock", jidParaWhatsAppString(chatJid)], 7'i32, val, agoraMs)

proc decodificarTravaAppState*(buf: string): tuple[ok: bool, jid: string, trancada: bool] =
  ## Evento AppState (55) da Neonize: 1 = índice (repetido), 2 = SyncActionValue. Só interessa o
  ## índice ["lock", jid] com lockChatAction (50) {1 locked}; sem o valor, é ignorado (como no WhatsApp Web).
  var pos = 0
  var campo, wt: int
  var indice: seq[string]
  var valor = ""
  while lerTag(buf, pos, campo, wt):
    if campo == 1 and wt == 2: indice.add lerSlice(buf, pos)
    elif campo == 2 and wt == 2: valor = lerSlice(buf, pos)
    else: pularCampo(buf, pos, wt)
  if indice.len < 2 or indice[0] != "lock" or valor.len == 0: return
  var acao = ""
  var temAcao = false
  pos = 0
  while lerTag(valor, pos, campo, wt):
    if campo == 50 and wt == 2:
      acao = lerSlice(valor, pos)
      temAcao = true
    else: pularCampo(valor, pos, wt)
  if not temAcao: return
  pos = 0
  while lerTag(acao, pos, campo, wt):
    if campo == 1 and wt == 0:
      result = (true, indice[1], lerVarint(acao, pos) != 0)
    else: pularCampo(acao, pos, wt)

type
  PbSenhaUsuario* = object      ## waUserPassword.UserPassword (o código secreto, já transformado)
    transformador*: int         ## 0 nenhum, 1 PBKDF2-HMAC-SHA512, 2 PBKDF2-HMAC-SHA384
    sal*: string                ## argumento em bytes (asBlob)
    iteracoes*: int             ## argumento numérico (asUnsignedInteger)
    dado*: string               ## transformedData

proc decodificarSenhaUsuario*(buf: string): PbSenhaUsuario =
  ## 1 encoding, 2 transformer, 3 transformerArg {1 key, 2 value {1 asBlob, 2 asUnsignedInteger}}, 4 dado.
  ## Os nomes dos argumentos não importam: o de bytes é o sal e o numérico é o número de iterações.
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    if campo == 2 and wt == 0: result.transformador = int(lerVarint(buf, pos))
    elif campo == 4 and wt == 2: result.dado = lerSlice(buf, pos)
    elif campo == 3 and wt == 2:
      let arg = lerSlice(buf, pos)
      var p2 = 0
      while lerTag(arg, p2, campo, wt):
        if campo == 2 and wt == 2:
          let v = lerSlice(arg, p2)
          var p3 = 0
          while lerTag(v, p3, campo, wt):
            if campo == 1 and wt == 2: result.sal = lerSlice(v, p3)
            elif campo == 2 and wt == 0: result.iteracoes = int(lerVarint(v, p3))
            else: pularCampo(v, p3, wt)
        else: pularCampo(arg, p2, wt)
    else: pularCampo(buf, pos, wt)

proc decodificarCodigoTrancadasAppState*(buf: string): tuple[ok: bool, codigo: string] =
  ## Evento AppState (55) com índice ["setting_chatLock"]: SyncActionValue.chatLockSettings (51)
  ## {1 hideLockedChats, 2 secretCode (UserPassword)}. codigo = bytes do UserPassword; vazio = sem código.
  var pos = 0
  var campo, wt: int
  var indice: seq[string]
  var valor = ""
  while lerTag(buf, pos, campo, wt):
    if campo == 1 and wt == 2: indice.add lerSlice(buf, pos)
    elif campo == 2 and wt == 2: valor = lerSlice(buf, pos)
    else: pularCampo(buf, pos, wt)
  if indice.len < 1 or indice[0] != "setting_chatLock": return
  var ajustes = ""
  var tem = false
  pos = 0
  while lerTag(valor, pos, campo, wt):
    if campo == 51 and wt == 2:
      ajustes = lerSlice(valor, pos)
      tem = true
    else: pularCampo(valor, pos, wt)
  if not tem: return
  result.ok = true
  pos = 0
  while lerTag(ajustes, pos, campo, wt):
    if campo == 2 and wt == 2: result.codigo = lerSlice(ajustes, pos)
    else: pularCampo(ajustes, pos, wt)

proc codificarPatchFixarConversa*(chatJid: string, fixar: bool, agoraMs: int64): string =
  ## PatchInfo de appstate.BuildPin (whatsmeow): REGULAR_LOW (3), índice ["pin_v1", jid], versão 5,
  ## SyncActionValue.pinAction (5) {pinned}.
  codificarPatchInfo(3'i32, @["pin_v1", jidParaWhatsAppString(chatJid)], 5'i32,
                     valorPinConversa(fixar, agoraMs), agoraMs)

type
  StarTarget* = tuple[msgId: string, fromMe: bool, participant: string]
    ## `participant`: who sent it, only in groups and only when it is not mine.
  ReadTarget* = tuple[chatJid, lastMsgId: string, lastFromMe: bool, lastParticipantJid: string, lastMsgTsSec: int64]
    ## The chat and its last message, which WhatsApp asks for.

proc encodeStarPatch*(chatJid: string, messages: openArray[StarTarget], starred: bool, nowMs: int64): string =
  ## appstate.BuildStar (whatsmeow): REGULAR_HIGH (4), ["star", chat, id, fromMe, sender or "0"], version 2,
  ## SyncActionValue.starAction (2) {1 starred}. All the messages go in the same patch.
  var act = ""
  addBool(act, 1, starred)
  var val = ""
  addI64(val, 1, nowMs)
  addMsgField(val, 2, act)
  var muts: seq[MutacaoApp]
  for m in messages:
    muts.add((@["star", jidParaWhatsAppString(chatJid), m.msgId, (if m.fromMe: "1" else: "0"),
                (if m.participant.len > 0: jidParaWhatsAppString(m.participant) else: "0")], 2'i32, val))
  codificarPatchInfoN(4'i32, muts, nowMs)

proc encodeReadPatch*(chats: openArray[ReadTarget], read: bool, nowMs: int64): string =
  ## appstate.BuildMarkChatAsRead (whatsmeow): REGULAR_LOW (3), ["markChatAsRead", chat], version 3,
  ## SyncActionValue.markChatAsReadAction (20) {1 read, 2 messageRange}.
  var muts: seq[MutacaoApp]
  for c in chats:
    var act = ""
    addBool(act, 1, read)
    addMsgField(act, 2, codificarIntervaloMsgs(c.chatJid, c.lastMsgId, c.lastFromMe, c.lastParticipantJid, c.lastMsgTsSec))
    var val = ""
    addI64(val, 1, nowMs)
    addMsgField(val, 20, act)
    muts.add((@["markChatAsRead", jidParaWhatsAppString(c.chatJid)], 3'i32, val))
  codificarPatchInfoN(3'i32, muts, nowMs)

proc decodeStarEvent*(buf: string): tuple[chatJid: PbJid, msgId: string, starred: bool] =
  ## MessageStar (event 53): 1 ChatJID, 4 MessageID, 6 Action {1 starred}.
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    if campo == 1 and wt == 2: result.chatJid = decodificarJid(lerSlice(buf, pos))
    elif campo == 4 and wt == 2: result.msgId = lerSlice(buf, pos)
    elif campo == 6 and wt == 2:
      let act = lerSlice(buf, pos)
      var p = 0
      while lerTag(act, p, campo, wt):
        if campo == 1 and wt == 0: result.starred = lerVarint(act, p) != 0
        else: pularCampo(act, p, wt)
    else: pularCampo(buf, pos, wt)

proc isFromFullSync*(buf: string, field: int): bool =
  ## FromFullSync of an event: ChatDelete (51) and ChatClear (54) keep it in field 4; MessageDeleteForMe (52), in 7.
  ## Those events are history being read again. Obeying them would delete messages that came later.
  var pos = 0
  var campo, wt: int
  while lerTag(buf, pos, campo, wt):
    if campo == field and wt == 0: return lerVarint(buf, pos) != 0
    pularCampo(buf, pos, wt)

proc codificarPatchDeleteMessageForMe*(chatJid, msgId: string, fromMe: bool,
                                       participantJid: string, msgTsSec: int64,
                                       deleteMedia: bool = true,
                                       agoraMs: int64 = 0): string =
  ## Constrói `PatchInfo` (`REGULAR_HIGH=4`) para apagar mensagem "para mim" via AppStateSync.
  let chatWa = jidParaWhatsAppString(chatJid)
  let partWa = if participantJid.len > 0: jidParaWhatsAppString(participantJid) else: "0"
  let fromStr = if fromMe: "1" else: "0"
  var act = ""
  addBool(act, 1, deleteMedia)
  addI64(act, 2, msgTsSec)
  var val = ""
  addI64(val, 1, agoraMs)
  addMsgField(val, 18, act)
  codificarPatchInfo(4'i32, @["deleteMessageForMe", chatWa, msgId, fromStr, partWa],
                     3'i32, val, agoraMs)


proc syncedCollection*(event: string): tuple[name: string, fromPhone: bool] =
  ## AppStateSyncComplete (event 56): name of the collection that was read whole, such as "regular_low", and if it is
  ## the copy that was asked to the phone (Recovery 3). The others bring no events on the first fetch.
  (decodificarStrCampo1(event), readNumber(event, 3) != 0)
