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
    enviarEvento(EV_ERRO, t("Tempo limite esgotado para pareamento.", "Pairing timed out.", "Se agotó el tiempo de la vinculación."))
    enviarEvento(EV_PRONTO)
    return
  if goRodando and neonizeConectado() and neonizeLogado():
    entrarConectado(e)

proc tickHistorico(e: var Estado) {.gcsafe.}
proc tickSaidas(e: var Estado) {.gcsafe.}
proc tickAgendadas(e: var Estado) {.gcsafe.}
proc tickStatus(e: var Estado) {.gcsafe.}
proc tickMidias(e: var Estado) {.gcsafe.}
proc avisarEtapaDownload(e: var Estado) {.gcsafe.}

const
  HIST_ESPERA_RECONECTAR = 60.0   ## segundos de conexão sem o histórico principal antes de reconectar
  HIST_ESPERA_MAXIMA = 180.0      ## depois disso a sincronização inicial termina com o que chegou
  HIST_MAX_RECONEXOES = 2

proc aguardandoHistoricoInicial(e: Estado, agora: float): bool =
  ## Sincronização inicial ainda sem o histórico principal do celular (INITIAL_BOOTSTRAP, RECENT ou FULL),
  ## dentro do tempo máximo de espera. Enquanto isso ela não é dada por concluída: antes, terminava logo após
  ## o OfflineSync e a lista ficava vazia ou só com as poucas conversas do NON_BLOCKING_DATA.
  e.histEsperaDesde > 0.0 and not e.histInicialRecebido and agora - e.histEsperaDesde < HIST_ESPERA_MAXIMA

proc vigiarHistoricoInicial(e: var Estado, agora: float) =
  ## O pacote do histórico pode ficar no servidor e só ser entregue numa nova conexão (visto no log: chegou um
  ## segundo depois de reconectar). Sem ele após HIST_ESPERA_RECONECTAR, reconecta guardando a sessão (como ao
  ## voltar da suspensão), no máximo HIST_MAX_RECONEXOES vezes por pareamento.
  if e.modo != mConectado or e.histReconexoes >= HIST_MAX_RECONEXOES: return
  if agora - e.bootConectadoEm < HIST_ESPERA_RECONECTAR: return
  inc e.histReconexoes
  try: escreverLog("Histórico do celular não chegou em " & $int(agora - e.histEsperaDesde) &
                   " s: reconectando para recebê-lo (tentativa " & $e.histReconexoes & ").")
  except Exception: discard
  iniciarReconexao(e, false, t("Aguardando as conversas do celular. Reconectando para recebê-las.", "Waiting for the chats from the phone. Reconnecting to receive them.", "Esperando los chats del teléfono. Reconectando para recibirlos."))
  e.reconForcar = true


proc tickGroupReload(e: var Estado) {.gcsafe.}   # wpp_group_data.inc

proc tickConectado(e: var Estado) =
  let agora = epochTime()
  if e.retomou:
    e.retomou = false
    let rede = redeAtual()
    let mudouRede = rede.len == 0 or (e.ipRede.len > 0 and rede != e.ipRede)
    if agora - e.ultimoCheck > 180.0 or mudouRede or not temInternet():
      iniciarReconexao(e, false, t("Retomando a conexão com o WhatsApp.", "Resuming the connection to WhatsApp.", "Retomando la conexión con WhatsApp."))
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
  tickAgendadas(e)

  # Com mensagens acumuladas ainda chegando, estas duas releituras (mais de 1 s cada) esperam o fim delas.
  if e.syncPrimeira or not emRajadaOffline(e):
    if e.agendaRecarregarEm > 0.0 and agora >= e.agendaRecarregarEm:
      atualizarAgendaContatos(e, forcar = true)   # zera agendaRecarregarEm e perfisTelaEm
    if e.perfisTelaEm > 0.0 and agora >= e.perfisTelaEm:
      atualizarPerfisNaTela(e)                    # zera perfisTelaEm

  if e.msgsOfflineSuprimidas > 0 and not emRajadaOffline(e):
    avisarResumoOffline(e)

  if e.syncPrimeira and e.bootConectadoEm > 0:
    if aguardandoHistoricoInicial(e, agora):
      vigiarHistoricoInicial(e, agora)
    elif e.offlineSyncConcluido and agora - e.bootConectadoEm > 6.0:
      concluirBootstrapNeonize(e, e.histInicialRecebido)
    elif e.chatsHist.len > 0 and agora - e.bootConectadoEm > 25.0:
      concluirBootstrapNeonize(e, false)

  if e.chatsDirty and agora >= e.chatsFlushEm:
    e.chatsDirty = false
    # Também durante a sincronização inicial: a lista aparece com o que já chegou, em vez de só depois
    # que concluirBootstrapNeonize roda (isso só zera chatsDirty sem nunca atualizar a tela antes dela).
    atualizarChats(e)
    if haComandoPendente(): return
  tickGroupReload(e)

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
    avisarEtapaDownload(e)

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
