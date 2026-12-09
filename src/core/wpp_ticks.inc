# LiteZapp — Laços periódicos: login e conectado via Neonize FFI.
# Parte do wppapi.nim: é incluído por ele (include) e não compila sozinho. A ordem dos includes importa.

proc tickLogin(e: var Estado) =
  let agora = epochTime()
  if agora - e.ultimoPoll < 0.35: return
  e.ultimoPoll = agora
  let limite = if e.viaFone: 180.0 else: 600.0
  if agora - e.iniciouEm > limite:
    e.modo = mOciosa
    fecharSessao(e)
    enviarEvento(EV_ERRO, "Tempo limite esgotado para pareamento.")
    enviarEvento(EV_PRONTO)
    return
  if goRodando and neonizeConectado() and neonizeLogado():
    entrarConectado(e)

proc tickHistorico(e: var Estado) {.gcsafe.}
proc tickSaidas(e: var Estado) {.gcsafe.}
proc tickStatus(e: var Estado) {.gcsafe.}
proc tickMidias(e: var Estado) {.gcsafe.}


proc tickConectado(e: var Estado) =
  let agora = epochTime()
  if e.retomou:
    e.retomou = false
    let rede = redeAtual()
    let mudouRede = rede.len == 0 or (e.ipRede.len > 0 and rede != e.ipRede)
    if agora - e.ultimoCheck > 180.0 or mudouRede or not temInternet():
      iniciarReconexao(e, false, "Retomando a conexão com o WhatsApp.")
      e.reconForcar = true
      return
    if not goRodando or not neonizeConectado():
      iniciarReconexao(e)
      return
    e.ultimoChats = 0
    e.ultimoMsgs = 0
    e.presencaChat = ""
    e.presencaProx = 0
    e.setOnlineFeito = false

  if agora - e.ultimoCheck > 15.0:
    e.ultimoCheck = agora
    let rd = redeAtual()
    if rd.len > 0: e.ipRede = rd
    if not goRodando or not neonizeConectado():
      iniciarReconexao(e)
      return

  tickSaidas(e)

  if e.msgsOfflineSuprimidas > 0 and not emRajadaOffline(e):
    avisarResumoOffline(e)

  if e.syncPrimeira and e.bootConectadoEm > 0:
    if e.offlineSyncConcluido and agora - e.bootConectadoEm > 6.0:
      concluirBootstrapNeonize(e, true)
    elif e.chatsHist.len > 0 and agora - e.bootConectadoEm > 25.0:
      concluirBootstrapNeonize(e, false)

  if e.chatsDirty and agora >= e.chatsFlushEm:
    e.chatsDirty = false
    if not e.syncPrimeira:
      atualizarChats(e)
      if haComandoPendente(): return

  if e.chatId.len > 0 and agora - e.ultimoMsgs > 5.0 and e.emitirMsgsPendente:
    e.ultimoMsgs = agora
    sincronizarMensagensDoChat(e, false)

  # Histórico e mídias só depois das mensagens acumuladas; pedidos de histórico por conversa esperam
  # o celular terminar de mandar o histórico que ele envia sozinho ao conectar.
  if not e.syncPrimeira and not haComandoPendente() and
     (e.offlineSyncConcluido or agora - ultimaRetomadaEm > 15.0):
    if agora - histPushEm > 20.0:
      tickHistorico(e)
    tickMidias(e)

var proxBandejaEm {.threadvar.}: float

proc atualizarEstadoBandeja(e: var Estado) =
  ## Conectado só com internet e API no ar; "sincronizando" enquanto chegam o bootstrap e as
  ## mensagens acumuladas (até o OfflineSyncCompleted). O histórico antigo em segundo plano não conta.
  let agora = epochTime()
  if agora < proxBandejaEm: return
  proxBandejaEm = agora + 0.5
  let est =
    if e.modo != mConectado or not e.neonizeOnline or not temInternet(): 0
    elif e.syncPrimeira or emRajadaOffline(e): 1
    else: 2
  if est != e.trayEstado:
    e.trayEstado = est
    enviarEvento(EV_BANDEJA, $est)
