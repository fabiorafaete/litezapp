# LiteZapp — Mensagens agendadas.
# Parte do wppapi.nim: é incluído por ele (include) e não compila sozinho. A ordem dos includes importa.
# De 10 minutos a 14 dias à frente, com a DLL que tem LzAgendarMensagem: vai pelo servidor do WhatsApp, como no
# app oficial, e sai na hora mesmo com o PC desligado. Fora disso (ou se o servidor recusar): o próprio LiteZapp
# guarda e envia na hora marcada; aí só sai com ele aberto e conectado, e avisa o atraso.

const
  AGENDA_SERVIDOR_MIN = 10 * 60           # regras do WhatsApp
  AGENDA_SERVIDOR_MAX = 14 * 24 * 60 * 60
  AGENDA_SERVIDOR_FOLGA = 60              # s de conexão, depois da hora, esperando o aviso do servidor de que ela saiu

var
  agendadasProx {.threadvar.}: float
  agendadasConexao {.threadvar.}: int      # conexão em que se espera o aviso (Estado.conexaoSeq)
  agendadasConexaoEm {.threadvar.}: float  # quando essa conexão começou

proc agendaCabeNoServidor*(quando, agora: int64): bool =
  ## O WhatsApp só aceita guardar de 10 minutos a 14 dias à frente; fora disso, só o LiteZapp aberto envia.
  quando - agora in AGENDA_SERVIDOR_MIN.int64 .. AGENDA_SERVIDOR_MAX.int64

proc horaAgendadaTexto(quando: int64): string =
  let d = fromUnix(quando).local
  i18n.dayAndMonth(d) & i18n.t(" às ", " at ", " a las ") & d.format("HH:mm")

proc cmdAgendar(e: var Estado, payload: string) =
  let f = campos(payload, 5)
  if f.len < 5: return
  let texto = f[4].strip()
  let quando = (try: parseBiggestInt(f[2]).int64 except ValueError: 0'i64)
  if f[0].len == 0 or texto.len == 0 or quando <= 0: return
  var ag = Agendada(chatId: normalizarJid(f[0]), grupo: f[1] == "1", nome: f[3], texto: texto, quando: quando)
  var noServidor = false
  if not agendaCabeNoServidor(quando, getTime().toUnix()):
    escreverLog("AGENDAR: fora do prazo do WhatsApp (10 minutos a 14 dias), fica no LiteZapp.")
  elif not neonizeAgendaNoServidor():
    escreverLog("AGENDAR: a DLL não tem LzAgendarMensagem, fica no LiteZapp.")
  elif not goRodando or not neonizeConectado():
    escreverLog("AGENDAR: sem conexão, fica no LiteZapp.")
  else:
    let r = neonizeAgendarMensagem(resolverDestinoEnvio(e, ag.chatId), texto, quando)
    if r.erro.len == 0:
      ag.msgId = r.msgId
      ag.rkid = r.rkid
      noServidor = true
      escreverLog("AGENDAR: guardada no servidor do WhatsApp.")
    else:
      escreverLog("AGENDAR: servidor recusou, fica no LiteZapp: " & r.erro)
  try:
    registrarAgendada(ag)
  except CatchableError as ex:
    escreverLog("AGENDAR: não gravou: " & ex.msg)
    enviarEvento(EV_ERRO, i18n.t("Não foi possível agendar a mensagem.", "Could not schedule the message.",
                                 "No se pudo programar el mensaje."))
    return
  agendadasProx = 0.0
  var aviso = i18n.t("Mensagem agendada para ", "Message scheduled for ", "Mensaje programado para ") &
              horaAgendadaTexto(quando) & "."
  aviso.add(if noServidor:
              i18n.t(" Sai mesmo com o computador desligado.", " It goes out even with the computer off.",
                     " Sale aunque la computadora esté apagada.")
            else:
              i18n.t(" O LiteZapp precisa estar aberto nessa hora.", " LiteZapp must be open at that time.",
                     " LiteZapp debe estar abierto a esa hora."))
  enviarEvento(EV_ACAO_OK, aviso)

proc cmdDesagendar(e: var Estado, payload: string) =
  let id = (try: parseBiggestInt(payload.strip()).int64 except ValueError: 0'i64)
  if id <= 0: return
  var ag: Agendada
  try:
    for a in carregarAgendadas():
      if a.id == id: ag = a
  except CatchableError: discard
  if ag.rkid.len > 0 and ag.ack != ACK_FALHA:   # recusada pelo WhatsApp: não há o que cancelar lá
    if not goRodando or not neonizeConectado():
      enviarEvento(EV_ERRO, i18n.t("Sem conexão: não deu para cancelar no WhatsApp. Tente de novo conectado.",
                                   "Offline: could not cancel it on WhatsApp. Try again when connected.",
                                   "Sin conexión: no se pudo cancelar en WhatsApp. Inténtalo con conexión."))
      return
    let erro = neonizeDesagendarMensagem(resolverDestinoEnvio(e, ag.chatId), ag.msgId, ag.rkid)
    if erro.len > 0:
      escreverLog("AGENDAR: servidor não cancelou: " & erro)
      enviarEvento(EV_ERRO, i18n.t("O WhatsApp não cancelou o agendamento.", "WhatsApp did not cancel the scheduled message.",
                                   "WhatsApp no canceló la programación."))
      return
  try: removerAgendada(id)
  except CatchableError as ex:
    escreverLog("AGENDAR: não cancelou: " & ex.msg)
    return
  enviarEvento(EV_ACAO_OK, i18n.t("Agendamento cancelado.", "Scheduled message canceled.", "Programación cancelada."))

proc publicarAgendada(e: var Estado, a: Agendada) =
  ## O servidor do WhatsApp já enviou: sai da lista e entra na conversa, na hora marcada, como as outras.
  let chat = normalizarJid(a.chatId)
  let emCache = carregarCacheChat(chat)
  let msg = MsgInfo(id: a.msgId, remetente: "Eu", texto: a.texto, hora: horaLocalCurta(a.quando), euMesmo: true,
                    t: a.quando, ack: max(a.ack, ACK_ENVIADA), tAck: a.quando, tipo: "chat")
  gravarEAvisar(e, chat, emCache, mesclarMensagens(emCache, @[msg]))
  removerAgendada(a.id)                 # só depois de gravada: uma falha no meio tenta de novo, sem duplicar (mesmo id)
  if not e.ultimasHist.hasKey(chat) or e.ultimasHist[chat].t <= a.quando:
    var conv = if e.chatsHist.hasKey(chat): e.chatsHist[chat] else: PbConversation(id: chat)
    conv.lastMsgTimestamp = uint64(a.quando)
    conv.conversationTimestamp = max(conv.conversationTimestamp, uint64(a.quando))
    e.chatsHist[chat] = conv
    e.ultimasHist[chat] = (limpar(msg.texto), true, msg.ack, a.quando, "", "", 0)
  if e.modo == mConectado: marcarChatsDirty(e)
  enviarEvento(EV_ACAO_OK, i18n.t("Mensagem agendada enviada para ", "Scheduled message sent to ", "Mensaje programado enviado a ") &
               (if a.nome.len > 0: a.nome else: a.chatId) & ", " & horaAgendadaTexto(a.quando) & ".")

proc tratarAgendadaPublicada(e: var Estado, payload: string) {.gcsafe.} =
  ## Aviso do servidor: a agendada saiu ou foi recusada. Recusada fica na lista, com o texto, até ser retirada.
  let aviso = decodificarAvisoAgendada(payload)
  if aviso.rkid.len == 0: return
  try:
    for a in carregarAgendadas():
      if a.rkid != aviso.rkid: continue
      if aviso.erro.len == 0:
        escreverLog("AGENDAR: o servidor do WhatsApp enviou a mensagem.")
        publicarAgendada(e, a)
      else:
        escreverLog("AGENDAR: o servidor do WhatsApp não enviou: " & aviso.erro)
        anotarAckAgendada(@[a.msgId], ACK_FALHA)
        enviarEvento(EV_ERRO, i18n.t("O WhatsApp não enviou a mensagem agendada para ", "WhatsApp did not send the scheduled message to ",
                                     "WhatsApp no envió el mensaje programado a ") & (if a.nome.len > 0: a.nome else: a.chatId) &
                     i18n.t(". Ela continua em Mensagens agendadas.", ". It remains in Scheduled messages.",
                            ". Sigue en Mensajes programados."))
      return
  except Exception: registrarExcecao("Agendada publicada")

# --- Agendadas por outras pessoas: a mensagem chega antes, trancada, e o servidor manda a chave na hora marcada. ---

proc receberAgendada(e: var Estado, parte: AgendadaRecebida) =
  ## Guarda a parte que chegou. Com a mensagem e a chave, ela entra como uma recebida comum (nome, som, não lidas).
  if parte.rkid.len == 0: return
  try:
    let a = guardarAgendadaRecebida(parte)
    if a.eventoB64.len == 0 or a.chave.len == 0: return
    let r = neonizeAbrirAgendada(a.eventoB64, a.chave, a.quando)
    if r.erro.len > 0: escreverLog("AGENDADA: a recebida não abriu: " & r.erro)
    else: tratarMensagemNeonize(e, base64.decode(r.eventoB64))
    removerAgendadaRecebida(a.rkid)
  except Exception: registrarExcecao("Agendada recebida")

proc guardarAgendadaTrancada(e: var Estado, rkid, payload: string) {.gcsafe.} =
  receberAgendada(e, AgendadaRecebida(rkid: rkid, eventoB64: base64.encode(payload)))

proc tratarAgendadaRevelada(e: var Estado, payload: string) {.gcsafe.} =
  let r = decodificarAgendadaRevelada(payload)
  receberAgendada(e, AgendadaRecebida(rkid: r.rkid, chave: r.chave, quando: r.quando))

proc tickAgendadas(e: var Estado) {.gcsafe.} =
  ## A cada 5 s: o que já deu a hora vai para a fila de envio (a mesma das mensagens digitadas).
  let agora = epochTime()
  if agora < agendadasProx: return
  agendadasProx = agora + 5.0
  if e.conexaoSeq != agendadasConexao or agendadasConexaoEm == 0.0:
    agendadasConexao = e.conexaoSeq
    agendadasConexaoEm = agora
  var vencidas: seq[Agendada]
  try: vencidas = carregarAgendadas(getTime().toUnix())
  except CatchableError: return
  var locais = 0
  for a in vencidas:
    if a.rkid.len > 0:                  # o servidor do WhatsApp é quem envia e avisa (tratarAgendadaPublicada)
      # O aviso pode se perder: passado o tempo, com a conexão de pé, vale como enviada (ele aceitou a mensagem).
      if a.ack != ACK_FALHA and getTime().toUnix() - a.quando > AGENDA_SERVIDOR_FOLGA and
         agora - agendadasConexaoEm > AGENDA_SERVIDOR_FOLGA.float:
        escreverLog("AGENDAR: sem o aviso do servidor depois da hora, vale como enviada.")
        try: publicarAgendada(e, a)
        except Exception: registrarExcecao("Agendada publicada")
      continue
    inc locais
    try: removerAgendada(a.id)          # sai da lista antes de ir para a fila: nunca envia duas vezes
    except CatchableError: continue
    enfileirarSaida(e, CMD_ENVIAR, a.chatId & SEP_CAMPO & (if a.grupo: "1" else: "0") & SEP_CAMPO & a.texto)
    let atraso = getTime().toUnix() - a.quando
    var aviso = i18n.t("Enviando a mensagem agendada para ", "Sending the scheduled message to ", "Enviando el mensaje programado a ") &
                (if a.nome.len > 0: a.nome else: a.chatId)
    if atraso > 120:
      aviso.add i18n.t(", com atraso: era para ", ", late: it was due ", ", con retraso: era para ") & horaAgendadaTexto(a.quando)
    enviarEvento(EV_ACAO_OK, aviso & ".")
  if locais > 0 and e.modo == mConectado: tickSaidas(e)
