# LiteZapp — Ciclo de vida da sessão Neonize via FFI direto (Go / whatsmeow em bin\neonize-windows-amd64.dll).
# Parte do wppapi.nim: é incluído por ele (include) e não compila sozinho. A ordem dos includes importa.

proc wininetConectado(flags: ptr DWORD, reservado: DWORD): int32
  {.stdcall, dynlib: "wininet.dll", importc: "InternetGetConnectedState".}

proc temInternet(): bool =
  var f: DWORD = 0
  wininetConectado(addr f, 0) != 0

proc atualizarAgendaContatos(e: var Estado, forcar: bool = false) {.gcsafe.}
proc atualizarGruposNeonize(e: var Estado, forcar: bool = false) {.gcsafe.}
proc resetarSyncStatus() {.gcsafe.}

proc atualizarPrivacidadeLeitura(e: var Estado, forcar: bool = false) =
  let ps = neonizeGetPrivacySettings(forcar)
  if ps.erro.len == 0 and ps.readReceipts != 0:
    e.privacidadeCarregada = true
    e.confirmacaoLeitura = ps.readReceipts != 7

proc concluirBootstrapNeonize(e: var Estado, completo: bool) {.gcsafe.} =
  if not e.syncPrimeira: return
  e.syncPrimeira = false
  # Com conversas já gravadas, o bootstrap não se repete ao abrir de novo: o restante chega
  # como mensagens novas / histórico sob demanda, a partir do que já está no banco.
  if completo or e.chatsHist.len > 0 or idsChatsLocais().len > 0:
    try: marcarBootstrapConcluido()
    except Exception: discard
  if completo:
    bootProgresso(e.bootPctAtual, 100, "Sincronizando conversas")
    enviarEvento(EV_BOOT_FIM, "1")
  else:
    enviarEvento(EV_BOOT_FIM, "0")
  e.chatsDirty = false
  atualizarChats(e)

proc entrarConectado(e: var Estado) =
  esquecerMemoriaChat()
  resetarSyncStatus()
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
  e.syncPrimeira = bancoPrecisaBootstrap() and idsChatsLocais().len == 0
  e.histAnunciar = e.syncPrimeira
  e.bootPctAtual = 0
  e.bootConectadoEm = epochTime()
  salvarMarcadorSessao()
  enviarEvento(EV_CONECTADO, if temInternet(): "1" else: "0")
  if e.syncPrimeira:
    bootProgresso(e.bootPctAtual, 1, "Sincronizando conversas")
  garantirMeusIdsWpp(e)
  atualizarPrivacidadeLeitura(e, forcar = true)
  atualizarAgendaContatos(e, forcar = true)
  atualizarGruposNeonize(e, forcar = true)
  e.ultimoChats = epochTime()
  if not e.syncPrimeira and (e.chatsHist.len > 0 or idsChatsLocais().len > 0 or e.contatosAgenda.len > 0 or e.gruposMeta.len > 0):
    atualizarChats(e)

proc retomarConectado(e: var Estado) =
  resetarSyncStatus()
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
  e.syncPrimeira = bancoPrecisaBootstrap() and idsChatsLocais().len == 0
  e.histAnunciar = e.syncPrimeira
  e.bootPctAtual = 0
  e.bootConectadoEm = epochTime()
  salvarMarcadorSessao()
  if e.syncPrimeira:
    bootProgresso(e.bootPctAtual, 1, "Sincronizando conversas")
  garantirMeusIdsWpp(e)
  atualizarPrivacidadeLeitura(e, forcar = false)
  atualizarAgendaContatos(e, forcar = true)
  atualizarGruposNeonize(e, forcar = true)
  if not e.syncPrimeira and (e.chatsHist.len > 0 or idsChatsLocais().len > 0 or e.contatosAgenda.len > 0 or e.gruposMeta.len > 0):
    atualizarChats(e)

proc liberarDesktopOculto() =
  discard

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
