# Session: start, reconnect, QR code and pairing by number.
# Part of wppapi.nim: included by it, does not compile alone. The order of the includes matters.

proc cmdIniciar(e: var Estado) =
  restaurarChatsSalvos(e)
  sendStarred(e)
  if e.listaSalva.len > 0:
    enviarEvento(EV_CHATS_CACHE, e.listaSalva)
  restoreOutgoing(e)
  if not hasSavedSession(e.cfg):
    e.modo = mOciosa
    enviarEvento(EV_PRONTO)
    return
  iniciarReconexao(e, true, t("Iniciando a conexão com o WhatsApp. Aguarde.", "Starting the connection to WhatsApp. Please wait.", "Iniciando la conexión con WhatsApp. Espera un momento."))

proc sessaoViva(e: var Estado): bool =
  goRodando and neonizeConectado() and neonizeLogado()

proc pararServidorGuardando(e: var Estado) =
  ## Reinício forçado da conexão: fecha só o socket, grava o que a DLL ainda entrega (já confirmado
  ## ao WhatsApp) e só então para o cliente. Stop direto descartaria esses eventos.
  if goRodando:
    neonizeDesconectarSocket()
    let limite = epochTime() + 1.5
    var quietoDesde = epochTime()
    while epochTime() < limite:
      if neonizeTemEventos():
        processarEventosNeonize(e)
        quietoDesde = epochTime()
      elif epochTime() - quietoDesde > 0.4:
        break
      sleep(50)
    if e.modo == mConectado: e.modo = mReconectando   # o socket foi fechado: segue reconectando
  pararServidor(e)

proc tickReconectando(e: var Estado) =
  let agora = epochTime()
  if agora < e.reconProx: return
  inc e.reconTent
  e.reconProx = agora + atrasoReconexao(e.reconTent)
  if e.reconFaseDesde == 0: e.reconFaseDesde = agora
  if not temInternet():
    # Sem internet: mantém a sessão salva e aguarda a rede voltar sem derrubar para o login.
    e.reconInicio = agora
    e.reconFaseDesde = agora
    e.reconProx = agora + 3.0
    return
  let limite = 45.0
  if e.reconInicial and agora - e.reconInicio > limite and not e.neonizeOnline and e.reconTent > 6 and
     not garantirServidor(e, CMD_INICIAR, ""):
    pararServidor(e)
    enviarEvento(EV_ERRO, t("O WhatsApp demorou demais para responder. Escolha como conectar para tentar de novo.", "WhatsApp took too long to respond. Choose how to connect to try again.", "WhatsApp tardó demasiado en responder. Elige cómo conectarte para intentarlo de nuevo."))
    desistirReconexao(e, "", false)
    return
  if not e.reconAvisou and agora - e.reconInicio > 8.0:
    e.reconAvisou = true
    if not e.reconInicial: enviarEvento(EV_STATUS, e.reconMsg)

  if e.reconForcar:
    e.reconForcar = false
    pararServidorGuardando(e)
    e.reconProx = agora + 1.0
    return

  if not garantirServidor(e, CMD_INICIAR, ""):
    if e.falhaServidor == fsFatal: desistirReconexao(e, t("Não foi possível iniciar o motor Neonize.", "Couldn't start the Neonize engine.", "No se pudo iniciar el motor Neonize."), false)
    return

  if e.reconInicial and not hasSavedSession(e.cfg):
    desistirReconexao(e, "", false)
    return

  if sessaoViva(e):
    concluirReconexao(e)
    return

  if agora - e.reconFaseDesde > 25.0:
    e.reconFaseDesde = agora
    e.reconForcar = true

  e.reconProx = agora + 0.5

proc cmdQr(e: var Estado, forcar: bool) =
  pararServidor(e)
  zerarFilaOffline(e)
  e.ultimaUrl = ""
  e.ultimoStatus = ""
  e.viaFone = false
  if not garantirServidor(e, CMD_QR, if forcar: "1" else: ""):
    enviarEvento(EV_PRONTO)
    return
  e.modo = mLogin
  e.viaFone = false
  e.iniciouEm = epochTime()
  e.ultimoRestartQr = epochTime()
  e.ultimoPoll = 0
  e.ultimaUrl = ""
  e.ultimoStatus = "QRCODE"

proc cmdFone(e: var Estado, fone: string) =
  enviarEvento(EV_STATUS, t("Solicitando código de pareamento...", "Requesting the pairing code...", "Solicitando el código de vinculación..."))
  pararServidor(e)
  zerarFilaOffline(e)
  e.ultimaUrl = ""
  e.viaFone = true
  e.modo = mLogin
  e.iniciouEm = epochTime()
  e.ultimoPoll = 0
  e.ultimoStatus = "PHONECODE"

  if not garantirServidor(e, CMD_FONE, fone):
    e.modo = mOciosa
    enviarEvento(EV_PRONTO)
    return

  # Aguarda o handshake inicial (sinalizado pelo primeiro callback de QR/canal aberto) antes de chamar PairPhone.
  var prontoParaPair = false
  var t0 = epochTime()
  while epochTime() - t0 < 12.0:
    if encerrandoApp or not goRodando: break
    var ev: NeonizeEvent
    while popNeonizeEvent(ev):
      case ev.kind
      of nekQr:
        prontoParaPair = true
      of nekEvent:
        if ev.eventId == 3:
          e.neonizeOnline = true
          entrarConectado(e)
          return
      of nekSaiu:
        e.modo = mOciosa
        enviarEvento(EV_ERRO, t("Conexão interrompida antes do pareamento.", "The connection was interrupted before pairing.", "La conexión se interrumpió antes de la vinculación."))
        enviarEvento(EV_PRONTO)
        return
      of nekLogin:
        handleLoginResult(e, ev.payload)
        if e.modo == mOciosa: return
    if prontoParaPair: break
    sleep(80)

  # The UI sends the forms the number may have, the likeliest first: the first one WhatsApp accepts wins.
  var ret: PbPairPhoneRet
  for number in fone.split(','):
    if number.len == 0: continue
    ret = neonizeParearTelefone(number, true)
    if ret.erro.len == 0 and ret.code.len > 0: break
    escreverLog("PAIR_PHONE (" & number & "): " & ret.erro)
    if not triesOtherForm(ret.erro): break
  if ret.erro.len == 0 and ret.code.len > 0:
    enviarEvento(EV_CODIGO, ret.code)
  else:
    pararServidor(e)
    e.modo = mOciosa
    enviarEvento(EV_ERRO, pairingErrorText(ret.erro))
    enviarEvento(EV_PRONTO)

proc guardarEventosAoEncerrar(e: var Estado) =
  ## Fechamento do app (botão Fechar, bandeja, desligar o PC). O WhatsApp considera entregue o que a
  ## DLL já recebeu (mensagens, blocos de histórico): se o processo sai antes de gravar, isso nunca
  ## mais volta e a sincronização "para" ao reabrir. Por isso: fecha só o socket (nada novo chega),
  ## grava tudo o que ainda está na fila, para o cliente e salva a lista de conversas para a próxima abertura.
  let estavaConectado = e.modo in {mConectado, mReconectando}
  e.modo = mOciosa                     # sem rede daqui em diante: nada de recibos, histórico ou reconexão
  var processou = false
  try:
    if neonizeTemEventos():
      processarEventosNeonize(e)
      processou = true
    if goRodando:
      neonizeDesconectarSocket()
      let limite = epochTime() + 3.0
      var quietoDesde = epochTime()
      while epochTime() < limite:
        if neonizeTemEventos():
          processarEventosNeonize(e)
          processou = true
          quietoDesde = epochTime()
        elif epochTime() - quietoDesde > 0.6:
          break
        sleep(50)
    neonizeParar()
    e.neonizeOnline = false
    if neonizeTemEventos():
      processarEventosNeonize(e)
      processou = true
  except Exception:
    registrarExcecao("Encerramento: falha ao gravar eventos pendentes do Neonize")
  if processou and estavaConectado and e.chatsAplicadas:
    try:
      var ok = false
      let chats = listarChats(e, ok, exigirRodando = false)
      if ok and chats.len > 0:
        let payload = montarPayloadChats(e, chats)
        if payload.len > 0 and payload != e.listaSalva:
          e.listaSalva = payload
          salvarListaChats(payload)
        salvarTemposChats(e)
    except Exception:
      registrarExcecao("Encerramento: falha ao salvar a lista de conversas")
