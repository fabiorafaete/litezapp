## Status lists that arrive from WhatsApp: the complete list, live updates, new names and what was seen on the phone.
import std/[json, strutils]
import winim/lean
import accessibility, i18n, status_playback, wppapi
import status_controls, status_data, status_host, status_player

var
  focarMeuStatusAoAtualizar* = false

proc requestStatusList*() =
  ## Asks for the complete list, unless it was already asked for.
  if not carregandoStatus:
    carregandoStatus = true
    enviarComando(CMD_LISTAR_STATUS)

proc redesenharListasStatus(rep: tuple[ativa: bool, msgId, groupKey: string]) =
  ## Depois de reagrupar: mantém o Status que estava tocando e atualiza a aba Status e a janela de Status.
  if rep.ativa: localizarStatusPosReagrupamento(rep.msgId, rep.groupKey)
  if chatScreen.tabActive(): chatScreen.refreshTab("")
  if hwndJanelaStatus != 0 and hwndListaStatus != 0:
    renderizarListaStatus(false, chatIdGrupoAtivo())

proc reaplicarNomesStatusPelaLista*() =
  ## A lista de conversas ganhou nomes (agenda sincronizada): os Status que ficaram só com o número ou "Contato"
  ## passam a mostrar o nome já, sem esperar o serviço mandar a lista de Status de novo (ele só manda quando
  ## algo muda do lado dele, e antes isso só se resolvia fechando e abrindo o app).
  var mudou = false
  for it in itensStatus.mitems:
    if it.fromMe or ehNomeDefinitivo(it.contato): continue
    let novo = nomeAutorStatus(it.chatId, it.contato)
    if novo != it.contato:
      it.contato = novo
      mudou = true
  if not mudou: return
  let rep = capturarReproducaoAtiva()
  gruposStatus = agruparStatus(itensStatus)
  redesenharListasStatus(rep)

proc iniciarSincronizacaoStatusAoConectar*() =
  ## Carrega Status diretamente da sessão ao conectar e mantém em memória com atualizações ao vivo.
  statusSincronizadoUmaVez = false
  ultimoErroStatusLista = ""
  itensStatus.setLen(0)
  gruposStatus.setLen(0)
  statusGruposVisiveis.setLen(0)
  if chatScreen.tabActive():
    chatScreen.refreshTab("")
  requestStatusList()

proc prefetchNextStatuses() =
  ## Downloads ahead the media of the first unread Status of each contact (at most 8).
  var agendados = 0
  let pastaCache = pastaCacheStatus()
  for g in gruposStatus:
    if g.fromMe or g.indices.len == 0: continue
    var idxAlvo = g.indices[0]
    for idx in g.indices:
      if not itensStatus[idx].visto:
        idxAlvo = idx
        break
    let it = itensStatus[idxAlvo]
    if it.media and it.chatId.len > 0 and it.messageId.len > 0 and
       buscarCacheStatusWpp(it.messageId, pastaCache).len == 0:
      agendarPrefetchStatus(it.chatId, it.messageId, baixarMidiaStatusWpp)
      inc agendados
      if agendados >= 8: break

proc updateStatusTab(erro: string, estavaCarregando: bool) =
  ## The complete list arrived and the Status tab is on screen: shows it and says the result.
  let estavaVazioCarregando = statusGruposVisiveis.len == 0
  chatScreen.refreshTab(ultimoErroStatusLista)
  if focarMeuStatusAoAtualizar:
    focarMeuStatusAoAtualizar = false
    if gruposStatus.len > 0 and gruposStatus[0].fromMe:
      let nMeu = gruposStatus[0].indices.len
      for visIx, gIx in statusGruposVisiveis:
        if gIx == 0:
          chatScreen.focusTabRow(visIx)
          break
      falar(t("Meu status, ", "My status, ", "Mi estado, ") & (if nMeu == 1: t("1 atualização", "1 update", "1 actualización") else: $nMeu & t(" atualizações", " updates", " actualizaciones")) & t(", agora.", ", now.", ", ahora."), false)
  elif itensStatus.len == 0:
    if estavaVazioCarregando or estavaCarregando:
      falar(if erro.len > 0: erro else: t("Nenhum status disponível.", "No status available.", "Ningún estado disponible."))
  elif estavaVazioCarregando:
    falar(chatScreen.countText(), false)

proc updateStatusWindow(rep: tuple[ativa: bool, msgId, groupKey: string], erro, chatIdSelJanela: string,
                        estavaCarregando, mudou, onStatusTab: bool) =
  ## The complete list arrived and the Status window is open: keeps the Status that was playing and the selection.
  if rep.ativa:
    localizarStatusPosReagrupamento(rep.msgId, rep.groupKey)
  else:
    statusGrupoAtual = -1
    statusIdxAtual = -1
  if estavaCarregando:
    mostrarCarregandoStatus(false)
  if hwndListaStatus != 0:
    let msgVazia = if erro.len > 0: erro else: t("Nenhum status disponível", "No status available", "Ningún estado disponible")
    let chatManter = chatIdGrupoAtivo(chatIdSelJanela)
    renderizarListaStatus(chatManter.len == 0, manterChatId = chatManter, avisoVazio = msgVazia)
    if itensStatus.len == 0:
      exibirResumoStatus(msgVazia)
      if not onStatusTab and estavaCarregando: falar(msgVazia)
    elif erro.len > 0 and estavaCarregando:
      falar(erro, false)
  if erro.len == 0 and statusGrupoAtual >= 0 and playerAguardandoConexao():
    tocarStatusAtual()
  if estavaCarregando or mudou:
    discard RedrawWindow(hwndJanelaStatus, nil, 0, RDW_INVALIDATE or RDW_UPDATENOW or RDW_ALLCHILDREN)
    discard SetWindowPos(hwndJanelaStatus, 0, 0, 0, 0, 0,
      SWP_NOMOVE or SWP_NOSIZE or SWP_NOZORDER or SWP_NOACTIVATE or SWP_FRAMECHANGED)
    if hwndListaStatus != 0 and not rep.ativa:
      NotifyWinEvent(EVENT_OBJECT_NAMECHANGE, hwndListaStatus, OBJID_CLIENT, 1)

proc mostrarListaStatus*(pai: HWND, payload: string) =
  let rep = capturarReproducaoAtiva()
  let selJanelaAntes =
    if hwndListaStatus != 0: SendMessageW(hwndListaStatus, LB_GETCURSEL_STATUS, 0, 0).int else: -1
  let chatIdSelJanela =
    if selJanelaAntes >= 0 and selJanelaAntes < gruposStatus.len and gruposStatus[selJanelaAntes].indices.len > 0:
      itensStatus[gruposStatus[selJanelaAntes].indices[0]].chatId
    else: ""

  var erro = ""
  var aindaConectando = false
  try:
    aindaConectando = parseJson(payload){"status"}.getStr() == "loading"
  except CatchableError: discard
  if aindaConectando:
    carregandoStatus = true
    ultimoErroStatusLista = ""
    if chatScreen.tabActive():
      chatScreen.refreshTab("")
    if hwndJanelaStatus != 0 and hwndListaStatus != 0 and itensStatus.len == 0:
      mostrarCarregandoStatus(true)
      renderizarListaStatus(true, avisoVazio = t("Carregando status...", "Loading status...", "Cargando estados..."))
    return
  let novos = analisarStatusPayload(payload, erro)
  var mudou = false
  if erro.len == 0:
    mudou = mesclarStatus(novos, reconciliarAusentes = true)
    ultimoErroStatusLista = ""
    statusSincronizadoUmaVez = true
    prefetchNextStatuses()
  else:
    ultimoErroStatusLista = erro
    if itensStatus.len == 0:
      gruposStatus = @[]
      mudou = true
  let estavaCarregando = carregandoStatus
  carregandoStatus = false

  let onStatusTab = chatScreen.tabActive()
  if onStatusTab:
    updateStatusTab(erro, estavaCarregando)

  if hwndJanelaStatus != 0:
    updateStatusWindow(rep, erro, chatIdSelJanela, estavaCarregando, mudou, onStatusTab)

proc registrarStatusAoVivo*(payload: string) =
  ## Um Status novo chegou pelo webhook (tempo real), independente da janela estar aberta.
  var erro = ""
  let novos = analisarStatusPayload(payload, erro)
  if novos.len == 0: return
  let rep = capturarReproducaoAtiva()
  if not mesclarStatus(novos): return
  redesenharListasStatus(rep)

proc aoStatusVistoExterno*(statusId: string) =
  ## Atualiza a lista/contador quando um Status é marcado como visto no celular (onack).
  marcarStatusItemVisto(statusId.strip())

proc aoStatusVisto*(payload: string) =
  try:
    let resposta = parseJson(payload)
    if resposta{"status"}.getStr() == "success":
      let sid = resposta{"response", "statusId"}.getStr()
      if sid.len > 0: marcarStatusItemVisto(sid)
      else: marcarItemAtualVistoEReordenar()
  except CatchableError:
    discard
