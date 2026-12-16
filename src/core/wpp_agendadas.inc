# LiteZapp — Mensagens agendadas.
# Parte do wppapi.nim: é incluído por ele (include) e não compila sozinho. A ordem dos includes importa.
# De 10 minutos a 14 dias à frente, com a DLL que tem LzAgendarMensagem: vai pelo servidor do WhatsApp, como no
# app oficial, e sai na hora mesmo com o PC desligado. Fora disso (ou se o servidor recusar): o próprio LiteZapp
# guarda e envia na hora marcada; aí só sai com ele aberto e conectado, e avisa o atraso.

const
  AGENDA_SERVIDOR_MIN = 10 * 60           # regras do WhatsApp
  AGENDA_SERVIDOR_MAX = 14 * 24 * 60 * 60
  AGENDA_SERVIDOR_FOLGA = 15 * 60         # depois da hora, a do servidor sai da lista (já foi entregue)

var agendadasProx {.threadvar.}: float

proc horaAgendadaTexto(quando: int64): string =
  let d = fromUnix(quando).local
  d.format("dd/MM") & i18n.t(" às ", " at ", " a las ") & d.format("HH:mm")

proc cmdAgendar(e: var Estado, payload: string) =
  let f = campos(payload, 5)
  if f.len < 5: return
  let texto = f[4].strip()
  let quando = (try: parseBiggestInt(f[2]).int64 except ValueError: 0'i64)
  if f[0].len == 0 or texto.len == 0 or quando <= 0: return
  var ag = Agendada(chatId: normalizarJid(f[0]), grupo: f[1] == "1", nome: f[3], texto: texto, quando: quando)
  let falta = quando - getTime().toUnix()
  var noServidor = false
  if falta >= AGENDA_SERVIDOR_MIN - 60 and falta <= AGENDA_SERVIDOR_MAX and neonizeAgendaNoServidor() and
     goRodando and neonizeConectado():
    let r = neonizeAgendarMensagem(resolverDestinoEnvio(e, ag.chatId), texto, quando)
    if r.erro.len == 0:
      ag.msgId = r.msgId
      ag.rkid = r.rkid
      noServidor = true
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
  if ag.rkid.len > 0:
    if not goRodando or not neonizeConectado():
      enviarEvento(EV_ERRO, i18n.t("Sem conexão: não deu para cancelar no WhatsApp. Tente de novo conectado.",
                                   "Offline: could not cancel it on WhatsApp. Try again when connected.",
                                   "Sin conexión: no se pudo cancelar en WhatsApp. Inténtelo conectado."))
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

proc tickAgendadas(e: var Estado) {.gcsafe.} =
  ## A cada 5 s: o que já deu a hora vai para a fila de envio (a mesma das mensagens digitadas).
  let agora = epochTime()
  if agora < agendadasProx: return
  agendadasProx = agora + 5.0
  var vencidas: seq[Agendada]
  try: vencidas = carregarAgendadas(getTime().toUnix())
  except CatchableError: return
  var locais = 0
  for a in vencidas:
    if a.rkid.len > 0:                  # o servidor do WhatsApp é quem envia; aqui só some da lista depois
      if getTime().toUnix() - a.quando > AGENDA_SERVIDOR_FOLGA:
        try: removerAgendada(a.id) except CatchableError: discard
      continue
    inc locais
    try: removerAgendada(a.id)          # sai da lista antes de ir para a fila: nunca envia duas vezes
    except CatchableError: continue
    enfileirarSaida(e, CMD_ENVIAR, a.chatId & SEP_CAMPO & (if a.grupo: "1" else: "0") & SEP_CAMPO & a.texto)
    let atraso = getTime().toUnix() - a.quando
    var aviso = i18n.t("Mensagem agendada enviada para ", "Scheduled message sent to ", "Mensaje programado enviado a ") &
                (if a.nome.len > 0: a.nome else: a.chatId)
    if atraso > 120:
      aviso.add i18n.t(", com atraso: era para ", ", late: it was due ", ", con retraso: era para ") & horaAgendadaTexto(a.quando)
    enviarEvento(EV_ACAO_OK, aviso & ".")
  if locais > 0 and e.modo == mConectado: tickSaidas(e)
