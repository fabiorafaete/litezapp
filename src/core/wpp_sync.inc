# LiteZapp — Reconexão automática, atualização da lista de conversas e sincronização inicial (bootstrap).
# Parte do wppapi.nim: é incluído por ele (include) e não compila sozinho. A ordem dos includes importa.

proc atrasoReconexao(tentativa: int): float =
  const degraus = [2.0, 3.0, 5.0, 8.0, 12.0, 20.0, 30.0, 45.0, 60.0]
  degraus[min(max(tentativa, 1), degraus.len) - 1]

proc zerarFilaOffline(e: var Estado) =
  ## Nova conexão a caminho: o WhatsApp vai entregar o que chegou enquanto o app estava fechado
  ## (ou sem rede) e terminar com OfflineSyncCompleted. Zera aqui, e não ao concluir a conexão,
  ## porque esse evento pode chegar antes de o estado virar "conectado".
  e.offlineSyncConcluido = false
  e.offlineDesde = epochTime()
  e.offlineUltima = 0.0
  e.avisosOffline = 0
  e.msgsOfflineSuprimidas = 0

proc iniciarReconexao(e: var Estado, inicial: bool = false, msg: string = "") =
  if e.modo == mReconectando and not inicial: return
  e.modo = mReconectando
  e.reconInicial = inicial
  e.reconAvisou = false
  e.reconTent = 0
  e.reconStarts = 0
  e.reconFalhasSessao = 0
  e.reconInicio = epochTime()
  e.reconProx = 0
  e.reconStartEm = 0
  e.reconQrDesde = 0
  e.reconZumbiDesde = 0
  e.reconFaseDesde = 0
  e.reconStatus = ""
  e.reconForcar = false
  e.reconZumbis = 0
  e.botsLoaded = false
  zerarFilaOffline(e)
  e.reconMsg =if msg.len > 0: msg else: t("Conexão com o WhatsApp perdida. Reconectando automaticamente.", "Connection to WhatsApp lost. Reconnecting automatically.", "Se perdió la conexión con WhatsApp. Reconectando automáticamente.")

proc offlineAgora(e: var Estado): bool =
  if e.modo == mReconectando:
    enviarEvento(EV_ERRO, t("Reconectando ao WhatsApp. Tente novamente em alguns instantes.", "Reconnecting to WhatsApp. Try again in a few moments.", "Reconectando con WhatsApp. Inténtalo de nuevo en unos instantes."))
    return true
  false

proc cmdParticipantesGrupo(e: var Estado, payload: string) {.gcsafe.}

proc aplicarChats(e: var Estado, chats: seq[ChatInfo]) =
  e.falhas = 0
  conciliarSilencio(e)       # silêncio confirmado pelo servidor deixa de ser "escolha local" (vale o que o celular mudar)
  var chatsAtualizados = chats
  e.chatsSync = chatsAtualizados
  e.idsBusca.setLen(0)
  for c in chatsAtualizados: e.idsBusca.add c.id
  var avisos = 0
  for idxChat, c in chatsAtualizados:
    let antes = e.naoLidas.getOrDefault(c.id, 0)
    let suprimida = e.chatsNotifSuprimidas.getOrDefault(c.id, -1)
    if suprimida >= c.naoLidas and c.naoLidas > antes:
      e.chatsNotifSuprimidas.del(c.id)
    elif (not e.primeiraLista) and c.naoLidas > antes and avisos < 3:
      inc avisos
      if silencioEf(e, c.id) == 0 and not arquivadaEf(e, c.id):
        var prev = t("Nova mensagem", "New message", "Mensaje nuevo")
        if e.ultimasHist.hasKey(c.id):
          let u = e.ultimasHist[c.id]
          if not u.euMesmo and u.texto.len > 0:
            prev = (if ehGrupo(c.id) and u.autor.len > 0: u.autor & ": " else: "") & displayPreview(u.texto)
        enviarEvento(EV_NOVA, limpar(c.id) & SEP_CAMPO & (if ehGrupo(c.id): "1" else: "0") & SEP_CAMPO &
                              limpar(c.nome) & SEP_CAMPO & limpar(prev))
    elif (not e.primeiraLista) and c.id != e.chatId and
         (c.naoLidas > antes or c.t > e.tVisto.getOrDefault(c.id, c.t)):
      e.syncPendente = true
    if e.chatsNotifSuprimidas.hasKey(c.id) and c.naoLidas <= suprimida:
      e.chatsNotifSuprimidas.del(c.id)
    e.tVisto[c.id] = c.t
    e.naoLidas[c.id] = c.naoLidas
  e.chatsSync = chatsAtualizados
  e.primeiraLista = false
  let payloadChats = montarPayloadChats(e, chatsAtualizados)
  if chatsAtualizados.len > 0:
    if payloadChats != e.listaSalva:
      e.listaSalva = payloadChats
      salvarListaChats(payloadChats)
    salvarTemposChats(e)
  e.chatsAplicadas = true
  enviarListaChats(payloadChats)

proc atualizarChats(e: var Estado) =
  var ok = false
  let chats = listarChats(e, ok)
  if not ok:
    inc e.falhas
    if e.falhas >= 2 and e.modo == mConectado:
      iniciarReconexao(e)
    return
  aplicarChats(e, chats)

proc bootProgresso(ultimo: var int, pct: int, rotulo: string) =
  let p = max(1, min(100, pct))
  if p <= ultimo: return
  ultimo = p
  enviarEvento(EV_BOOT_PROGRESSO, $p & SEP_CAMPO & rotulo & " " & $p & "%")
