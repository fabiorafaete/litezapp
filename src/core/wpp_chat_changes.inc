# Chat list marked as changed, messages piled up while offline, and read receipts.
# Part of wppapi.nim: included by it, does not compile alone. The order of the includes matters.

proc registrarPinRecebido(chat, alvoId: string, fixar: bool, quandoSeg, segundos: int64) {.gcsafe.}   # em wpp_pinned.inc
proc atualizarBloqueados(e: var Estado) {.gcsafe.}   # em wpp_chat_commands.inc
proc tratarStatusNeonize(e: var Estado, nm: PbNeonizeMessage, autor: string) {.gcsafe.}   # em wpp_status_receive.inc
proc tratarStatusHistorico(e: var Estado, wm: PbWebMessage): bool {.gcsafe.}   # em wpp_status_receive.inc
proc tratarPresencaNeonize(e: var Estado, payload: string) {.gcsafe.}   # em wpp_presence.inc
proc tratarDigitandoNeonize(e: var Estado, payload: string) {.gcsafe.}   # em wpp_presence.inc
proc meuJidParaEnquete(): string {.gcsafe.}   # em wpp_polls.inc
proc registrarEnqueteRecebida(chatCanon, msgId: string, m: PbE2EMessage, info: string, substituir: bool) {.gcsafe.}   # em wpp_polls.inc
proc tratarVotoNeonize(e: var Estado, payload: string, nm: PbNeonizeMessage, chatCanon, senderCanon: string) {.gcsafe.}   # em wpp_polls.inc
proc votosQueEsperavam(e: var Estado, msgId: string) {.gcsafe.}   # em wpp_polls.inc
proc registrarVotosDoHistorico(e: Estado, chatCanon, msgId: string, opcoes: seq[string], votos: seq[PbVotoHistorico]) {.gcsafe.}   # em wpp_polls.inc

proc removerConversaLocal(e: var Estado, chatCanon: string, apagarMidias = false,
                          atualizarLista = true) {.gcsafe.}   # em wpp_chat_commands.inc

var
  histPedidoEm {.threadvar.}: Table[string, float]    ## quando o histórico antigo da conversa foi pedido ao celular
  histRespostaEm {.threadvar.}: Table[string, float]  ## quando o celular respondeu (HistorySync ON_DEMAND) para a conversa
  histPushEm {.threadvar.}: float                     ## último bloco de histórico enviado pelo celular por conta própria

proc reloadGroupLater(e: Estado, groupId: string) {.gcsafe.}   # em wpp_group_data.inc

proc emRajadaOffline(e: Estado): bool {.gcsafe.}

proc marcarChatsDirty(e: var Estado, imediato: bool = false) =
  ## Agrupa várias mudanças numa única atualização da lista. O prazo não é adiado a cada nova
  ## mensagem: numa rajada (mensagens acumuladas ao reabrir o app), a lista sai no máximo em 0,2 s
  ## (2 s enquanto elas chegam).
  if imediato:
    e.chatsDirty = false
    atualizarChats(e)
  elif not e.chatsDirty:
    e.chatsDirty = true
    # Montar a lista custa caro: a cada 0,2 s, tomava mais tempo que gravar as mensagens acumuladas.
    e.chatsFlushEm = epochTime() + (if emRajadaOffline(e): 2.0 else: 0.2)

proc emRajadaOffline(e: Estado): bool =
  ## Mensagens acumuladas (app fechado, PC desligado, sem rede) chegando juntas logo após conectar,
  ## antes do OfflineSyncCompleted. Caso esse evento não chegue, termina 30 s depois da última
  ## mensagem acumulada, ou 90 s depois de conectar se não veio nenhuma.
  if e.offlineSyncConcluido or e.offlineDesde <= 0: return false
  if e.offlineUltima > 0: epochTime() - e.offlineUltima < 30.0
  else: epochTime() - e.offlineDesde < 90.0

proc anotarAcumulada(e: var Estado, tMsg: int64): bool =
  ## true se a mensagem foi enviada antes desta conexão e chegou na entrega das acumuladas.
  result = not e.offlineSyncConcluido and tMsg > 0 and normalizarTempoSeg(tMsg) < int64(e.offlineDesde)
  if result: e.offlineUltima = epochTime()

proc avisarResumoOffline(e: var Estado) =
  ## Fala um resumo único das mensagens acumuladas que entraram sem aviso individual.
  if e.msgsOfflineSuprimidas <= 0: return
  let n = e.msgsOfflineSuprimidas
  e.msgsOfflineSuprimidas = 0
  let qtd = if n == 1: t("Mais 1 mensagem nova recebida", "1 more new message received", "1 mensaje nuevo más recibido")
            else: t("Mais " & $n & " mensagens novas recebidas", $n & " more new messages received", $n & " mensajes nuevos más recibidos")
  enviarEvento(EV_PROGRESSO, qtd & t(" enquanto o LiteZapp estava desconectado.", " while LiteZapp was disconnected.", " mientras LiteZapp estaba desconectado."))

proc tipoReciboLeitura(e: Estado, played: bool = false): string =
  if played:
    if e.confirmacaoLeitura: "played" else: "played-self"
  else:
    if e.confirmacaoLeitura: "read" else: "read-self"

proc enviarReciboLeituraChat(e: var Estado, chatId: string, msgIds: seq[string],
                             played: bool = false) =
  if e.modo != mConectado or chatId.len == 0 or msgIds.len == 0: return
  let tipo = tipoReciboLeitura(e, played)
  let agora = getTime().toUnix()
  if not ehGrupo(chatId):
    let err = neonizeMarkRead(chatId, chatId, msgIds, agora, tipo)
    if err.len > 0:
      try: escreverLog("MarkRead (" & chatId & "): " & err)
      except Exception: discard
    return
  var porRem = initTable[string, seq[string]]()
  for id in msgIds:
    let rem = senderOf(e, id)
    if not porRem.hasKey(rem): porRem[rem] = @[]
    porRem[rem].add id
  for rem, idsRem in porRem:
    let err = neonizeMarkRead(chatId, rem, idsRem, agora, tipo)
    if err.len > 0:
      try: escreverLog("MarkRead grupo (" & chatId & "): " & err)
      except Exception: discard
