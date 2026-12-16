# LiteZapp — Mensagens agendadas: o próprio LiteZapp guarda e envia na hora marcada.
# Parte do wppapi.nim: é incluído por ele (include) e não compila sozinho. A ordem dos includes importa.
# Só sai com o LiteZapp aberto e conectado; se estava fechado na hora, sai assim que conectar e avisa o atraso.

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
  try:
    registrarAgendada(Agendada(chatId: normalizarJid(f[0]), grupo: f[1] == "1", nome: f[3], texto: texto, quando: quando))
  except CatchableError as ex:
    escreverLog("AGENDAR: não gravou: " & ex.msg)
    enviarEvento(EV_ERRO, i18n.t("Não foi possível agendar a mensagem.", "Could not schedule the message.",
                                 "No se pudo programar el mensaje."))
    return
  agendadasProx = 0.0
  enviarEvento(EV_ACAO_OK, i18n.t("Mensagem agendada para ", "Message scheduled for ", "Mensaje programado para ") &
               horaAgendadaTexto(quando) & ".")

proc cmdDesagendar(e: var Estado, payload: string) =
  let id = (try: parseBiggestInt(payload.strip()).int64 except ValueError: 0'i64)
  if id <= 0: return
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
  for a in vencidas:
    try: removerAgendada(a.id)          # sai da lista antes de ir para a fila: nunca envia duas vezes
    except CatchableError: continue
    enfileirarSaida(e, CMD_ENVIAR, a.chatId & SEP_CAMPO & (if a.grupo: "1" else: "0") & SEP_CAMPO & a.texto)
    let atraso = getTime().toUnix() - a.quando
    var aviso = i18n.t("Mensagem agendada enviada para ", "Scheduled message sent to ", "Mensaje programado enviado a ") &
                (if a.nome.len > 0: a.nome else: a.chatId)
    if atraso > 120:
      aviso.add i18n.t(", com atraso: era para ", ", late: it was due ", ", con retraso: era para ") & horaAgendadaTexto(a.quando)
    enviarEvento(EV_ACAO_OK, aviso & ".")
  if vencidas.len > 0 and e.modo == mConectado: tickSaidas(e)
