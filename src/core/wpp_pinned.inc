# LiteZapp — Mensagens fixadas e favoritas.
# Parte do wppapi.nim: é incluído por ele (include) e não compila sozinho. A ordem dos includes importa.

# ---------------------------------------------------------------------------------------------
# Mensagens fixadas e favoritas.
# ---------------------------------------------------------------------------------------------
# O WhatsApp só aceita 24 h, 7 dias e 30 dias. "Sempre" vai como 30 dias (o maior prazo possível).
# Fixar/desafixar vai pelo Neonize (PinInChatMessage). O WhatsApp não tem consulta das fixadas: a lista é a
# local, atualizada pelo que se fixa aqui e pelas fixações que chegam como mensagem (celular, outros participantes
# e histórico) em registrarPinRecebido.
# ---------------------------------------------------------------------------------------------
const
  LIMITE_FIXADAS = 4
  SEG_24H = 86400'i64
  SEG_7D = 604800'i64
  SEG_30D = 2592000'i64

type
  FixadaW = object
    id: string
    fixadoEm, expiraEm: int64   ## segundos (epoch); expiraEm 0 = sem prazo conhecido
    quem, previa: string        ## autor e texto informados pelo servidor (valem quando a mensagem não está no banco local)

var fixadasPorChat {.threadvar.}: Table[string, seq[FixadaW]]

proc agoraSeg(): int64 = int64(epochTime())

proc idBaseMsg*(id: string): string =
  ## Chave estável da mensagem. O mesmo id chega como "true_<chat>_<HASH>_out" (tela), sem o sufixo (servidor) e com o
  ## chat em @lid ou @c.us: só o HASH do meio identifica a mensagem de verdade.
  let i1 = id.find('_')
  if i1 >= 0:
    let i2 = id.find('_', i1 + 1)
    if i2 >= 0:
      let i3 = id.find('_', i2 + 1)
      let fim = if i3 < 0: id.len else: i3
      if fim - (i2 + 1) >= 8: return id[i2 + 1 ..< fim]
  if id.endsWith("_out"): id[0 ..< id.len - 4]
  elif id.endsWith("_in"): id[0 ..< id.len - 3]
  else: id

proc umaLinha(s: string): string = s.multiReplace(("\t", " "), ("\r", " "), ("\n", " "))

proc semId(l: seq[FixadaW], id: string): seq[FixadaW] =
  for x in l:
    if x.id != id: result.add x

proc temId(l: seq[FixadaW], id: string, porBase = false): bool =
  ## porBase: compara só o HASH da mensagem (o id pode vir com ou sem _out/_in).
  for x in l:
    if (if porBase: idBaseMsg(x.id) == idBaseMsg(id) else: x.id == id): return true

proc lerFixadasDoBanco(chat: string): seq[FixadaW] =
  ## Formato gravado: uma fixada por linha, "id<TAB>fixadoEm<TAB>expiraEm<TAB>quem<TAB>prévia".
  try:
    for linha in fixadasLerLocal(chat).splitLines:
      let c = linha.split('\t')
      if c.len < 3 or c[0].len == 0: continue
      var f = FixadaW(id: c[0], fixadoEm: parseBiggestInt(c[1]), expiraEm: parseBiggestInt(c[2]))
      if c.len > 4:
        f.quem = c[3]
        f.previa = c[4]
      result.add f
  except Exception:
    discard

proc gravarFixadasNoBanco(chat: string, lista: seq[FixadaW]) =
  var linhas: seq[string]
  for f in lista:
    linhas.add f.id & "\t" & $f.fixadoEm & "\t" & $f.expiraEm & "\t" & umaLinha(f.quem) & "\t" & umaLinha(f.previa)
  try: fixadasGravarLocal(chat, linhas.join("\n"))
  except Exception: escreverLog("FIXADAS: não gravou no banco local: " & getCurrentExceptionMsg())

const LIMITE_OCULTAS = 300
var fixadasOcultas {.threadvar.}: Table[string, seq[string]]   ## chaves (idBaseMsg) das fixadas cuja mensagem o usuário apagou
var ultimoPayloadFix {.threadvar.}: Table[string, string]      ## último EV_FIXADAS enviado por conversa

proc ocultasDe(chat: string): seq[string] =
  if not fixadasOcultas.hasKey(chat):
    var l: seq[string]
    try:
      for x in fixadasLerLocal("ocultas:" & chat).splitLines:
        if x.len > 0: l.add x
    except Exception: discard
    fixadasOcultas[chat] = l
  fixadasOcultas[chat]

proc fixadasAtivas(chat: string): seq[FixadaW] =
  ## Lista do chat sem as vencidas e sem as apagadas, da mais recente para a mais antiga.
  ## Na primeira consulta de cada conversa (ou depois de reiniciar o programa) parte do que está no banco local.
  let agora = agoraSeg()
  if not fixadasPorChat.hasKey(chat): fixadasPorChat[chat] = lerFixadasDoBanco(chat)
  let ocultas = ocultasDe(chat)
  for f in fixadasPorChat[chat]:
    if f.id.len > 0 and (f.expiraEm == 0 or f.expiraEm > agora) and idBaseMsg(f.id) notin ocultas:
      result.add f
  result.sort(proc (a, b: FixadaW): int = cmp(b.fixadoEm, a.fixadoEm))
  fixadasPorChat[chat] = result

proc cortarPrevia(texto: string): string =
  var t = limpar(texto).strip()
  if t.len > 80:
    var n = 80
    while n > 0 and (ord(t[n]) and 0xC0) == 0x80: dec n   # não corta no meio de um caractere UTF-8
    t = t[0 ..< n] & "..."
  if t.len == 0: t = i18n.t("Mensagem", "Message", "Mensaje")
  t

proc previaFixada(cache: seq[MsgInfo], f: FixadaW): (string, string) =
  ## Autor e texto da fixada: do banco local quando a mensagem está lá; senão do que o servidor informou.
  let base = idBaseMsg(f.id)
  for m in cache:
    if idBaseMsg(m.id) != base: continue
    return ((if m.euMesmo: t("Você", "You", "Tú") elif m.remetente.len > 0: m.remetente else: t("Contato", "Contact", "Contacto")), cortarPrevia(m.texto))
  ((if f.quem.len > 0: f.quem else: t("Contato", "Contact", "Contacto")),
   (if f.previa.len > 0: cortarPrevia(f.previa) else: t("Mensagem fixada", "Pinned message", "Mensaje fijado")))

proc emitirFixadas(chat: string, forcar: bool) =
  ## Manda para a tela a lista atual. forcar = sempre, mesmo vazia (é assim que a tela se corrige após uma falha);
  ## sem forcar, só se mudou desde o último envio (usado pela atualização periódica).
  var lista = fixadasAtivas(chat)
  var cache: seq[MsgInfo]
  if lista.len > 0:
    try: cache = carregarCacheChat(chat)
    except Exception: cache = @[]
  var vivas: seq[FixadaW]
  var regs: seq[string]
  for f in lista:
    let base = idBaseMsg(f.id)
    var apagada = f.previa == TXT_APAGADA
    for m in cache:
      if idBaseMsg(m.id) == base and m.texto == TXT_APAGADA: apagada = true
    if apagada: continue   # como no WhatsApp: mensagem apagada deixa de estar fixada
    vivas.add f
    let (quem, previa) = previaFixada(cache, f)
    regs.add(f.id & SEP_CAMPO & limpar(quem) & SEP_CAMPO & previa & SEP_CAMPO & $f.fixadoEm & SEP_CAMPO & $f.expiraEm)
  if vivas.len != lista.len: fixadasPorChat[chat] = vivas
  let payload = chat & SEP_GRUPO & regs.join($SEP_REG)
  if not forcar and ultimoPayloadFix.getOrDefault(chat) == payload: return
  ultimoPayloadFix[chat] = payload
  gravarFixadasNoBanco(chat, vivas)   # a lista sobrevive a fechar a conversa e ao reiniciar o programa
  enviarEvento(EV_FIXADAS, payload)

proc ocultarFixadas(chat: string, ids: seq[string]) {.gcsafe.} =
  ## Apagar a mensagem (para mim ou para todos) tira a fixação da tela, como no WhatsApp. Não chama o servidor:
  ## "para todos" já remove a fixação lá, e "para mim" não pode desafixar para os outros participantes.
  var oc = ocultasDe(chat)
  for id in ids:
    let b = idBaseMsg(id)
    if b.len > 0 and b notin oc: oc.add b
  if oc.len > LIMITE_OCULTAS: oc = oc[oc.len - LIMITE_OCULTAS .. ^1]
  fixadasOcultas[chat] = oc
  try: fixadasGravarLocal("ocultas:" & chat, oc.join("\n"))
  except Exception: discard
  emitirFixadas(chat, true)

proc segundosDaDuracao(dur: string): int64 =
  if dur == "24h": SEG_24H elif dur == "sempre": SEG_30D else: SEG_7D

const ERR_MSG_NOT_FOUND = "mensagem não encontrada"   # i18n-ok: internal error id, log only (compared by the callers)

proc enviarPinNeonize(e: var Estado, chat, id: string, fixar: bool, dur: string): string =
  ## Fixa ou desafixa a mensagem para todos. "" = enviado; senão o motivo (vai para o log).
  let chatNorm = normalizarJid(chat)
  var idReal = id
  var euMesmo = false
  var achou = false
  let base = idBaseMsg(id)
  for m in carregarCacheChat(chat):
    if m.id == id or idBaseMsg(m.id) == base:
      idReal = m.id
      euMesmo = m.euMesmo
      achou = true
      break
  if not achou: return ERR_MSG_NOT_FOUND
  var participante = ""
  if ehGrupo(chatNorm) and not euMesmo:
    participante = senderOf(e, idReal)
    if participante.len == 0: return "autor da mensagem desconhecido"   # i18n-ok: internal error, only goes to the log
  let bytes = codificarPinMensagem(chatNorm, euMesmo, idReal, participante, fixar,
                                   segundosDaDuracao(dur), int64(epochTime() * 1000.0))
  let ret = neonizeSendRawMessage(chatNorm, bytes)
  ret.erro

proc erroFixar(pin, grupo: bool): string =
  result = if pin: t("Falha ao fixar a mensagem.", "Failed to pin the message.", "Error al fijar el mensaje.")
           else: t("Falha ao desafixar a mensagem.", "Failed to unpin the message.", "Error al desfijar el mensaje.")
  if grupo:
    result.add t(" Em alguns grupos só os administradores podem fixar mensagens.",
                 " In some groups only admins can pin messages.",
                 " En algunos grupos solo los administradores pueden fijar mensajes.")

proc desafixarNoServidor(e: var Estado, chat: string, grupo: bool, id, dur: string): bool =
  ## Desafixa para todos; se a mensagem já não existe aqui (apagada), só a esconde. false = erro já avisado.
  let err = enviarPinNeonize(e, chat, id, false, dur)
  if err.len == 0: return true
  if err == ERR_MSG_NOT_FOUND:
    ocultarFixadas(chat, @[id])
    return true
  escreverLog("DESAFIXAR (" & id & "): " & err)
  enviarEvento(EV_ERRO, erroFixar(false, grupo))
  false

proc registrarPinRecebido(chat, alvoId: string, fixar: bool, quandoSeg, segundos: int64) {.gcsafe.} =
  ## Fixação que chegou como mensagem: feita no celular, por outro participante ou vinda do histórico.
  ## A mais recente vale (o histórico pode trazer fixar e desafixar fora de ordem).
  if chat.len == 0 or alvoId.len == 0: return
  {.cast(gcsafe).}:
    try:
      var lista = fixadasAtivas(chat)
      let base = idBaseMsg(alvoId)
      var anterior = -1'i64
      for f in lista:
        if idBaseMsg(f.id) == base: anterior = f.fixadoEm
      if anterior > quandoSeg: return
      var resto: seq[FixadaW]
      for f in lista:
        if idBaseMsg(f.id) != base: resto.add f
      if fixar:
        let expira = quandoSeg + (if segundos > 0: segundos else: SEG_7D)
        if expira <= agoraSeg(): return          # já venceu (histórico antigo)
        var id = alvoId
        for m in carregarCacheChat(chat):
          if idBaseMsg(m.id) == base:
            id = m.id                            # mesmo ID da tela
            break
        resto.add FixadaW(id: id, fixadoEm: quandoSeg, expiraEm: expira)
        resto.sort(proc (a, b: FixadaW): int = cmp(b.fixadoEm, a.fixadoEm))
        if resto.len > LIMITE_FIXADAS: resto.setLen(LIMITE_FIXADAS)   # como no WhatsApp: sai a mais antiga
      elif anterior < 0:
        return                                   # desafixou algo que nem estava na lista
      fixadasPorChat[chat] = resto
      emitirFixadas(chat, false)                 # grava no banco; a tela só recebe se for a conversa aberta
    except Exception:
      registrarExcecao("FIXADAS: falha ao aplicar fixação recebida")

proc cmdListarFixadas(e: var Estado, payload: string) =
  let f = campos(payload, 2)
  if f.len < 2 or f[0].len == 0: return
  let chat = f[0]
  emitirFixadas(chat, true)   # lista local (o que se fixou aqui e o que chegou do celular e do histórico)
  e.ultimoFixadas = epochTime()

proc cmdFixar(e: var Estado, payload: string) =
  ## payload: chatId, msgId, fixar(1/0), duração("24h"/"7d"/"sempre"), id a substituir (quando já há 4)
  let f = campos(payload, 5)
  if f.len < 3 or f[0].len == 0 or f[1].len == 0: return
  let chat = f[0]
  let id = f[1]
  let fixar = f[2] == "1"
  let dur = if f.len > 3 and f[3].len > 0: f[3] else: "7d"
  let substituir = if f.len > 4: f[4] else: ""
  let grupo = ehGrupo(chat)
  if offlineAgora(e):
    emitirFixadas(chat, true)
    return
  try:
    var lista = fixadasAtivas(chat)
    if fixar:
      var aviso = ""
      if not temId(lista, id) and lista.len >= LIMITE_FIXADAS:
        if substituir.len == 0:
          enviarEvento(EV_ERRO, t("Limite de ", "Limit of ", "Límite de ") & $LIMITE_FIXADAS &
                       t(" mensagens fixadas. Desafixe uma para fixar outra.", " pinned messages. Unpin one to pin another.",
                         " mensajes fijados. Desfija uno para fijar otro."))
          return
        # Como no WhatsApp: no limite, a mais antiga é desafixada para dar lugar à nova.
        let velha = if temId(lista, substituir): substituir else: lista[^1].id
        if not desafixarNoServidor(e, chat, grupo, velha, dur): return
        lista = semId(lista, velha)
        fixadasPorChat[chat] = lista
        aviso = t(" A mais antiga foi desafixada.", " The oldest one was unpinned.", " El más antiguo se desfijó.")
      let err = enviarPinNeonize(e, chat, id, true, dur)
      if err.len > 0:
        escreverLog("FIXAR (" & id & "): " & err)
        enviarEvento(EV_ERRO, erroFixar(true, grupo))
        return
      let agora = agoraSeg()
      let expira = agora + segundosDaDuracao(dur)
      fixadasPorChat[chat] = semId(lista, id) & FixadaW(id: id, fixadoEm: agora, expiraEm: expira)
      enviarEvento(EV_ACAO_OK, t("Mensagem fixada.", "Message pinned.", "Mensaje fijado.") & aviso)
    else:
      if not desafixarNoServidor(e, chat, grupo, id, dur): return
      fixadasPorChat[chat] = semId(lista, id)
      enviarEvento(EV_ACAO_OK, t("Mensagem desafixada.", "Message unpinned.", "Mensaje desfijado."))
    e.ultimoMsgs = 0
  except Exception:
    registrarExcecao("Falha ao fixar mensagem")
    enviarEvento(EV_ERRO, t("Falha inesperada ao fixar a mensagem.", "Unexpected failure while pinning the message.", "Error inesperado al fijar el mensaje."))
  finally:
    emitirFixadas(chat, true)   # sucesso ou falha: a tela sempre recebe o estado real

proc cmdFavoritar(e: var Estado, payload: string) =
  ## payload: chat, star (1/0), ids separated by commas. The window already shows the new state: `sendStarred`
  ## confirms it, or undoes it when WhatsApp did not accept the change.
  let f = campos(payload, 3)
  if f.len < 3 or f[2].len == 0: return
  defer: sendStarred(e)
  if offlineAgora(e): return
  let chat = normalizarJid(f[0])
  let star = f[1] == "1"
  var targets: seq[StarTarget]
  for id in f[2].split(','):
    let found = messagesWhere("id = ?", id, 1)
    if found.len == 0: continue
    let sender = if found[0].msg.euMesmo or not ehGrupo(chat): "" else: senderOf(e, id)
    if ehGrupo(chat) and not found[0].msg.euMesmo and sender.len == 0:
      escreverLog("STAR (" & id & "): unknown sender")
      continue
    targets.add (id, found[0].msg.euMesmo, sender)
  let err = if targets.len == 0: "no message found"
            else: neonizeSendAppState(encodeStarPatch(jidsAppStateConversa(e, chat).patch, targets, star,
                                                      int64(epochTime() * 1000.0)))
  if err.len > 0:
    escreverLog("STAR (" & chat & "): " & err)
    enviarEvento(EV_ERRO, if star: t("Não foi possível favoritar.", "Couldn't star the message.", "No se pudo destacar el mensaje.")
                          else: t("Não foi possível desfavoritar.", "Couldn't unstar the message.", "No se pudo quitar el destacado."))
    return
  for target in targets: saveStarred(target.msgId, chat, star)
  enviarEvento(EV_ACAO_OK,
    if star: (if targets.len == 1: t("Mensagem favoritada.", "Message starred.", "Mensaje destacado.")
              else: $targets.len & t(" mensagens favoritadas.", " messages starred.", " mensajes destacados."))
    elif targets.len == 1: t("Mensagem removida das favoritas.", "Message unstarred.", "Mensaje quitado de los destacados.")
    else: $targets.len & t(" mensagens removidas das favoritas.", " messages unstarred.", " mensajes quitados de los destacados."))
