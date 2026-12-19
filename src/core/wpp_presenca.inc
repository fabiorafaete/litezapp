# LiteZapp — Presença (online / visto por último), identificação por LID e detecção de troca de rede.
# Parte do wppapi.nim: é incluído por ele (include) e não compila sozinho. A ordem dos includes importa.

proc formatarVistoPorUltimo(tUnix: int64): string =
  if tUnix <= 0: return ""
  var t = tUnix
  if t > 9999999999'i64: t = t div 1000
  let seg = max(0'i64, getTime().toUnix() - t)
  let mins = seg div 60
  if mins < 1: return i18n.t("último visto agora há pouco", "last seen a moment ago", "última vez hace un momento")
  if mins < 60:
    return i18n.t("último visto há " & $mins & (if mins == 1: " minuto" else: " minutos"),
                  "last seen " & $mins & (if mins == 1: " minute" else: " minutes") & " ago",
                  "última vez hace " & $mins & (if mins == 1: " minuto" else: " minutos"))
  if mins < 1440:
    let h = mins div 60
    let m = mins mod 60
    result = i18n.t("último visto há " & $h & (if h == 1: " hora" else: " horas"),
                    "last seen " & $h & (if h == 1: " hour" else: " hours"),
                    "última vez hace " & $h & (if h == 1: " hora" else: " horas"))
    if m > 0:
      result &= i18n.t(" e " & $m & (if m == 1: " minuto" else: " minutos"),
                       " and " & $m & (if m == 1: " minute" else: " minutes") & " ago",
                       " y " & $m & (if m == 1: " minuto" else: " minutos"))
    else:
      result &= i18n.t("", " ago", "")
    return
  let dt = fromUnix(t).local
  let hora = dt.format("HH:mm")
  let dias = mins div 1440
  if dias == 1:
    return i18n.t("último visto ontem às " & hora, "last seen yesterday at " & hora, "última vez ayer a las " & hora)
  if dias in 2 .. 6:
    return i18n.t("último visto há " & $dias & " dias às " & hora, "last seen " & $dias & " days ago at " & hora,
                  "última vez hace " & $dias & " días a las " & hora)
  i18n.t("último visto dia " & dt.format("dd/MM/yyyy") & " às " & hora,
         "last seen on " & dt.format("MM/dd/yyyy") & " at " & hora,
         "última vez el " & dt.format("dd/MM/yyyy") & " a las " & hora)

proc resolverFoneDeLid(e: var Estado, lid: string): string {.gcsafe.} =
  ## Telefone de um @lid pela base local do whatsmeow (GetPNFromLID, sem rede). As rotas HTTP antigas
  ## (wppconnect) não existem mais: com elas o telefone de quem chegava como @lid nunca era achado.
  if e.lidFone.hasKey(lid): return e.lidFone[lid]
  {.cast(gcsafe).}:
    result = foneDoLid(e, lid)
  if result.len > 0: e.lidFone[lid] = result

from std/net import nil

proc redeAtual(): string =
  ## Endereço da rede principal ("" = sem rede). Muda quando o computador troca de internet.
  try: result = net.`$`(net.getPrimaryIPAddr())
  except Exception: result = ""

const
  PRES_MAX = 512
  PRES_ONLINE_VALIDO = 180.0  ## "online" sem notícia nova expira em 3 min (a assinatura é refeita antes disso)
  PRES_REASSINAR = 40.0       ## o servidor esquece a assinatura: refaz enquanto a conversa está aberta
  PRES_MAX_GRUPO = 100        ## participantes assinados por grupo aberto
  PRES_RECALCULO = 5.0        ## releitura do cache para a conversa aberta (online que expirou)

type PresSlot = object
  usado: bool
  tam: int
  chave: array[24, char]
  online: bool
  t: float
  offT: int64

var presSlots: array[PRES_MAX, PresSlot]
var lockPres: Lock
var presDirty = false
initLock(lockPres)

proc presSet(chave: string, online: bool, offT: int64) =
  let k = chave[0 ..< min(chave.len, 23)]
  if k.len == 0: return
  acquire(lockPres)
  try:
    var idx = -1
    var livre = -1
    for i in 0 ..< PRES_MAX:
      if presSlots[i].usado:
        var igual = presSlots[i].tam == k.len
        if igual:
          for c in 0 ..< k.len:
            if presSlots[i].chave[c] != k[c]:
              igual = false
              break
        if igual:
          idx = i
          break
      elif livre < 0: livre = i
    if idx < 0:
      idx = if livre >= 0: livre else: 0
      presSlots[idx].usado = true
      presSlots[idx].tam = k.len
      presSlots[idx].offT = 0
      for c in 0 ..< k.len: presSlots[idx].chave[c] = k[c]
    presSlots[idx].online = online
    presSlots[idx].t = epochTime()
    presDirty = true
    if offT > 0: presSlots[idx].offT = offT
  finally:
    release(lockPres)

proc presGet(chave: string, online: var bool, t: var float, offT: var int64): bool =
  let k = chave[0 ..< min(chave.len, 23)]
  if k.len == 0: return false
  acquire(lockPres)
  try:
    for i in 0 ..< PRES_MAX:
      if presSlots[i].usado and presSlots[i].tam == k.len:
        var igual = true
        for c in 0 ..< k.len:
          if presSlots[i].chave[c] != k[c]:
            igual = false
            break
        if igual:
          online = presSlots[i].online
          t = presSlots[i].t
          offT = presSlots[i].offT
          return true
  finally:
    release(lockPres)
  false


var statusDirty = false

proc statusSinalizar() =
  acquire(lockPres)
  try:
    statusDirty = true
  finally:
    release(lockPres)

proc statusConsumirDirty(): bool =
  acquire(lockPres)
  try:
    result = statusDirty
    statusDirty = false
  finally:
    release(lockPres)

proc digitosDe(id: string): string =
  ## Chave do cache de presença: só os dígitos da parte de usuário do JID (telefone ou LID).
  for c in parteUsuario(id):
    if c in Digits: result.add c

proc textoDoCache(ids: openArray[string], agora: float): string =
  var melhorT = 0.0
  for id in ids:
    let dig = digitosDe(id)
    var on0 = false
    var t0 = 0.0
    var off0 = 0'i64
    if presGet(dig, on0, t0, off0) and t0 > melhorT:
      melhorT = t0
      if on0:
        result = if agora - t0 < PRES_ONLINE_VALIDO: "online" else: ""
      elif off0 > 0:
        result = formatarVistoPorUltimo(off0)

# ---------------------------------------------------------------------------------------------
# Presença da conversa aberta (Neonize): SendPresence("available") + SubscribePresence por contato;
# a resposta chega pelo evento 20 (tratarPresencaNeonize) e vai para o cache presSet/presGet.
# Individual: "online" / "último visto ...". Grupo: quantos participantes estão online ("3 online").
# ---------------------------------------------------------------------------------------------
proc idsDaPessoaPres(e: var Estado, jid: string): seq[string] =
  ## Telefone e @lid da pessoa: a presença pode chegar por qualquer um dos dois (hoje o servidor costuma
  ## mandar pelo @lid mesmo quando a conversa é pelo telefone).
  result = jidsDaPessoa(jid)
  if result.len == 0: result.add jid
  let jn = normalizarJid(jid)
  if e.lidFone.hasKey(jn) and normalizarJid(e.lidFone[jn]) notin result: result.add normalizarJid(e.lidFone[jn])

proc idsDePresenca(e: var Estado, chatId: string): seq[string] =
  ## Quem assinar: o contato (telefone e LID) ou os participantes do grupo, sem o próprio usuário.
  if ehGrupo(chatId):
    if not e.grupoParticipantes.hasKey(chatId): atualizarGruposNeonize(e)
    for p in e.grupoParticipantes.getOrDefault(chatId, @[]):
      if p.jid.len == 0 or jidEhMeu(p.jid, e.meusIds): continue
      result.add p.jid
      if result.len >= PRES_MAX_GRUPO: break
  else:
    if chatId.endsWith("@lid"): discard resolverFoneDeLid(e, chatId)
    result = idsDaPessoaPres(e, chatId)   # assina o telefone e o @lid

proc textoPresenca(e: var Estado, chatId: string): string =
  let agora = epochTime()
  if not ehGrupo(chatId):
    return textoDoCache(idsDaPessoaPres(e, chatId), agora)
  var n = 0
  for p in e.grupoParticipantes.getOrDefault(chatId, @[]):
    if p.jid.len == 0 or jidEhMeu(p.jid, e.meusIds): continue
    var ids = @[p.jid]
    if e.lidFone.hasKey(p.jid): ids.add e.lidFone[p.jid]
    if textoDoCache(ids, agora) == "online": inc n
  if n > 0: $n & " online" else: ""

proc emitirPresenca(e: var Estado, chatId: string, forcar = false) =
  let t = textoPresenca(e, chatId)
  if forcar or t != e.ultimoTextoPres:
    e.ultimoTextoPres = t
    enviarEvento(EV_PRESENCA, chatId & SEP_CAMPO & t)

proc cmdPresenca(e: var Estado, payload: string) =
  let chatId = payload.strip()
  if chatId.len == 0: return
  if chatId.endsWith("@lid") and not e.lidFone.hasKey(chatId) and resolverFoneDeLid(e, chatId).len > 0:
    reenviarListaChats(e)
  let agora = epochTime()
  let mudouChat = e.presencaChat != chatId
  if mudouChat:
    e.presencaChat = chatId
    e.presencaLogs = 0
  if e.modo == mConectado and (mudouChat or agora - e.ultimaAssinatura > PRES_REASSINAR):
    e.ultimaAssinatura = agora
    if not e.setOnlineFeito:
      let err = neonizeSendPresence(true)
      e.setOnlineFeito = err.len == 0
      if err.len > 0: escreverLog("PRESENCA: SendPresence: " & err)
    for id in idsDePresenca(e, chatId):
      let err = neonizeSubscribePresence(id)
      if err.len > 0 and e.presencaLogs < 8:
        inc e.presencaLogs
        escreverLog("PRESENCA: SubscribePresence (" & id & "): " & err)
  e.presencaProx = agora + PRES_RECALCULO
  emitirPresenca(e, chatId, forcar = mudouChat)

proc tratarPresencaNeonize(e: var Estado, payload: string) {.gcsafe.} =
  ## Evento 20: grava no cache pelo JID que veio (telefone ou LID) e, se for LID, também pelo telefone.
  let p = decodificarPresence(payload)
  let jid = jidParaString(p.de)
  if jid.len == 0: return
  let online = not p.indisponivel
  presSet(digitosDe(jid), online, p.lastSeen)
  if jid.endsWith("@lid"):
    let fone = resolverFoneDeLid(e, jid)
    if fone.len > 0: presSet(digitosDe(fone), online, p.lastSeen)
  if e.presencaChat.len > 0 and e.presencaChat == e.chatId:
    emitirPresenca(e, e.presencaChat)

proc tratarDigitandoNeonize(e: var Estado, payload: string) {.gcsafe.} =
  ## Evento 19: alguém está escrevendo ou gravando áudio. Só vale para a conversa aberta; a tela fala e mostra.
  if e.chatId.len == 0: return
  let p = decodificarChatPresence(payload)
  if p.deMim: return
  let chat = jidParaString(p.chat)
  if chat.len == 0: return
  var mesma = chat == e.chatId or (digitosDe(chat).len > 0 and digitosDe(chat) == digitosDe(e.chatId))
  if not mesma and chat.endsWith("@lid"):
    let fone = resolverFoneDeLid(e, chat)
    mesma = fone.len > 0 and digitosDe(fone) == digitosDe(e.chatId)
  if not mesma: return
  let remetente = jidParaString(p.remetente)
  # Grupo: quem está escrevendo, como nas mensagens: o nome salvo; quem não está salvo, o "~perfil" (sem
  # perfil, o número). Resolvido aqui porque quem escreve chega quase sempre como @lid, que a tela não traduz.
  var nome = ""
  if ehGrupo(e.chatId) and remetente.len > 0:
    {.cast(gcsafe).}:
      nome = nomeParaMostrar(resolverNomeContatoMsg(e, remetente, ""))
    if nome == NOME_LID_DESCONHECIDO: nome = ""
  enviarEvento(EV_DIGITANDO, e.chatId & SEP_CAMPO & remetente & SEP_CAMPO &
    $p.estado & SEP_CAMPO & $p.midia & SEP_CAMPO & nome.replace(SEP_CAMPO, ' '))

proc tickPresenca(e: var Estado) =
  ## Conversa aberta: refaz a assinatura antes de expirar e tira o "online" que ficou velho.
  if e.modo != mConectado or e.chatId.len == 0: return
  let agora = epochTime()
  # Depois de reconectar a assinatura é zerada (presencaChat = ""): refaz para a conversa que continua aberta.
  if e.chatId != e.presencaChat or agora - e.ultimaAssinatura > PRES_REASSINAR:
    cmdPresenca(e, e.chatId)
  elif agora >= e.presencaProx:
    e.presencaProx = agora + PRES_RECALCULO
    emitirPresenca(e, e.chatId)
