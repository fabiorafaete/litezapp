# LiteZapp — Ciclo de vida da sessão Neonize via FFI direto (Go / whatsmeow em bin\neonize-windows-amd64.dll).
# Parte do wppapi.nim: é incluído por ele (include) e não compila sozinho. A ordem dos includes importa.

proc wininetConectado(flags: ptr DWORD, reservado: DWORD): int32
  {.stdcall, dynlib: "wininet.dll", importc: "InternetGetConnectedState".}

proc temInternet(): bool =
  var f: DWORD = 0
  wininetConectado(addr f, 0) != 0

proc atualizarAgendaContatos(e: var Estado, forcar: bool = false) {.gcsafe.}
proc atualizarNomesParticipantes(e: var Estado, apenas: HashSet[string]) {.gcsafe.}
proc atualizarPerfisNaTela(e: var Estado) {.gcsafe.}
proc atualizarGruposNeonize(e: var Estado, forcar: bool = false) {.gcsafe.}
proc resetarSyncStatus() {.gcsafe.}
proc reiniciarEtapaMidia() {.gcsafe.}   # em wpp_history.inc

proc atualizarPrivacidadeLeitura(e: var Estado, forcar: bool = false) =
  let ps = neonizeGetPrivacySettings(forcar)
  if ps.erro.len == 0 and ps.readReceipts != 0:
    e.privacidadeCarregada = true
    e.confirmacaoLeitura = ps.readReceipts != 7

proc agendarReleituraAgenda(e: var Estado, atraso = 2.0) =
  ## Eventos que chegam em rajada (AppStateSyncComplete por coleção, ContactSync, um PushName por mensagem):
  ## uma releitura só da agenda, logo depois (tickConectado), em vez de reler os contatos a cada evento.
  let quando = epochTime() + atraso
  if e.agendaRecarregarEm == 0.0 or quando < e.agendaRecarregarEm: e.agendaRecarregarEm = quando

proc agendarPerfisNaTela(e: var Estado, atraso = 1.0) =
  ## Nome de perfil novo (e.perfisNovos): vai para a tela uma vez só, logo depois (tickConectado), em vez de a
  ## cada mensagem que traz um nome. Percorrer todos os grupos é caro em contas com muitos.
  if e.perfisTelaEm == 0.0: e.perfisTelaEm = epochTime() + atraso

proc concluirBootstrapNeonize(e: var Estado, completo: bool) {.gcsafe.} =
  if not e.syncPrimeira: return
  e.syncPrimeira = false
  # Com conversas já gravadas, o bootstrap não se repete ao abrir de novo: o restante chega
  # como mensagens novas / histórico sob demanda, a partir do que já está no banco.
  if completo or e.chatsHist.len > 0 or hasSavedMessages():
    try: marcarBootstrapConcluido()
    except Exception: discard
  if completo:
    bootProgresso(e.bootPctAtual, 100, t("Sincronizando conversas", "Syncing chats", "Sincronizando chats"))
    enviarEvento(EV_BOOT_FIM, "1")
  else:
    enviarEvento(EV_BOOT_FIM, "0")
  e.chatsDirty = false
  # Releitura final da agenda com tudo o que chegou (e, uma vez por pareamento, o pedido da cópia completa);
  # ela mesma atualiza a lista de conversas.
  if e.modo == mConectado: atualizarAgendaContatos(e, forcar = true)
  else: atualizarChats(e)

proc forgetAccount(e: var Estado) {.gcsafe.}      # wppapi.nim
proc restoreOutgoing(e: var Estado) {.gcsafe.}    # wpp_outgoing.inc

proc checkAccount(e: var Estado) =
  ## Disconnected from the phone and connected again with another number: the chats here are of the other account.
  let (ok, device) = neonizeGetMe()
  let user = device.jid.user
  if not ok or user.len == 0: return
  try:
    let before = metaLer("account")
    if before.len > 0 and before != user:
      escreverLog("Another account: the chats of the previous one were cleared.")
      forgetAccount(e)
      clearLocalData()
      sendStarred(e)
      enviarEvento(EV_CHATS_CACHE, "")     # the window may be showing the saved list of the other account
    if before != user: metaGravar("account", user)
  except Exception: registrarExcecao("Could not check the account")

proc entrarConectado(e: var Estado) =
  checkAccount(e)
  e.esperaConnectedEv = true
  esquecerMemoriaChat()
  forgetLockedChats(e)
  resetarSyncStatus()
  reiniciarEtapaMidia()
  ultimaRetomadaEm = epochTime()
  ausentesMsg.clear()
  e.modo = mConectado
  e.neonizeOnline = true
  e.ultimoChats = 0
  e.ultimoMsgs = 0
  e.ultimoPresenca = 0
  e.ultimoCheck = epochTime()
  e.primeiraLista = true
  e.falhas = 0
  e.naoLidas = initTable[string, int]()
  e.chatsNotifSuprimidas.clear()
  e.reconInicial = false
  e.reconAvisou = false
  e.syncPendente = false
  e.syncJaRodou = true
  e.histIniciado = false
  e.histProgIniciado = false
  e.histProgConcluidos = false
  e.chatsAplicadas = false
  e.syncAvisaFim = false
  e.syncPrimeira = bancoPrecisaBootstrap() and not hasSavedMessages()
  e.histAnunciar = e.syncPrimeira
  e.bootPctAtual = 0
  e.bootConectadoEm = epochTime()
  # Aparelho recém-conectado: começa a espera pelo histórico principal do celular (vigiarHistoricoInicial).
  e.histInicialRecebido = false
  e.histReconexoes = 0
  e.histEsperaDesde = if e.syncPrimeira: e.bootConectadoEm else: 0.0
  salvarMarcadorSessao()
  try: escreverLog("ABERTURA: conectado ao WhatsApp.")
  except Exception: discard
  enviarEvento(EV_CONECTADO, if temInternet(): "1" else: "0")
  if e.syncPrimeira:
    bootProgresso(e.bootPctAtual, 1, t("Sincronizando conversas", "Syncing chats", "Sincronizando chats"))
  restoreOutgoing(e)
  garantirMeusIdsWpp(e)
  atualizarPrivacidadeLeitura(e, forcar = true)
  atualizarAgendaContatos(e, forcar = true)
  atualizarGruposNeonize(e, forcar = true)
  e.ultimoChats = epochTime()
  if not e.syncPrimeira and (e.chatsHist.len > 0 or hasSavedMessages() or e.contatosAgenda.len > 0 or e.gruposMeta.len > 0):
    atualizarChats(e)

proc retomarConectado(e: var Estado) =
  e.esperaConnectedEv = true
  resetarSyncStatus()
  reiniciarEtapaMidia()
  ultimaRetomadaEm = epochTime()
  ausentesMsg.clear()
  histAutoPedido.clear()
  e.emitirMsgsPendente = true
  e.modo = mConectado
  e.neonizeOnline = true
  e.falhas = 0
  e.ultimoCheck = epochTime()
  e.ultimoChats = 0
  e.ultimoMsgs = 0
  e.presencaChat = ""
  e.presencaProx = 0
  e.setOnlineFeito = false
  e.syncPendente = false
  e.syncJaRodou = true
  e.histIniciado = false
  e.histProgIniciado = false
  e.histProgConcluidos = false
  e.syncPrimeira = bancoPrecisaBootstrap() and not hasSavedMessages()
  e.histAnunciar = e.syncPrimeira
  e.bootPctAtual = 0
  e.bootConectadoEm = epochTime()
  # Reconexão (ou app reaberto) no meio da sincronização inicial: a espera pelo histórico continua de onde
  # estava; com conversas já gravadas, não há o que esperar.
  try: escreverLog("ABERTURA: conexão retomada.")
  except Exception: discard
  if not e.syncPrimeira: e.histEsperaDesde = 0.0
  elif e.histEsperaDesde == 0.0: e.histEsperaDesde = e.bootConectadoEm
  salvarMarcadorSessao()
  if e.syncPrimeira:
    bootProgresso(e.bootPctAtual, 1, t("Sincronizando conversas", "Syncing chats", "Sincronizando chats"))
  garantirMeusIdsWpp(e)
  atualizarPrivacidadeLeitura(e, forcar = false)
  atualizarAgendaContatos(e, forcar = true)
  atualizarGruposNeonize(e, forcar = true)
  if not e.syncPrimeira and (e.chatsHist.len > 0 or hasSavedMessages() or e.contatosAgenda.len > 0 or e.gruposMeta.len > 0):
    atualizarChats(e)

proc fecharSessao(e: var Estado, timeoutMs: int = 15000) =
  neonizeParar()
  e.neonizeOnline = false

proc pararServidor(e: var Estado) =
  neonizeParar()
  e.neonizeOnline = false

proc soltarServidor(e: var Estado) =
  neonizeParar()
  e.neonizeOnline = false

proc garantirServidor(e: var Estado, kind: int, payload: string): bool =
  e.falhaServidor = fsNenhuma
  if goRodando: return true
  var erro = ""
  # Só o login (QR/telefone) descarta eventos antigos; reconectar a sessão salva grava tudo o que já chegou.
  if not iniciarNeonize(arquivoBancoSessao(), erro, limparFila = kind in [CMD_QR, CMD_FONE]):
    e.falhaServidor = fsFatal
    enviarEvento(EV_ERRO, erro)
    return false
  true
