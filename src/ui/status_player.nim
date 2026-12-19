## Status window: the list of contacts and the playback (open, next, previous, pause, volume, seen).
import std/strutils
import winim/lean
import acessibilidade, audio, i18n, statusplayer, videoweb, winutil, wppapi
import status_controls, status_data, status_host, status_reply, status_webvideo
from std/times import epochTime
from banco import DURACAO_STATUS_SEG

proc definirVolumeStatus(vol: int): int =
  let v = definirVolumeReproducao(vol)
  mpvDefinirVolume(v)
  if videoWebNoStatus(): definirVolumeVideoWebStatus(v)
  if hwndTrackVolumeStatus != 0:
    discard SendMessageW(hwndTrackVolumeStatus, TBM_SETPOS_STATUS, 1, v.LPARAM)
  v

proc ajustarVolumeComFala*(delta: int): int =
  result = definirVolumeStatus(volumeReproducao + delta)
  falar(t("Volume ", "Volume ", "Volumen ") & $result & "%")

proc fecharJanelaStatus*() =
  if hwndJanelaStatus != 0: discard DestroyWindow(hwndJanelaStatus)

proc atualizarDetalheStatus*() =
  let grupoIx = SendMessageW(hwndListaStatus, LB_GETCURSEL_STATUS, 0, 0).int
  if grupoIx != statusGrupoAtual or gruposStatus.len == 0: pararVideoWebStatus()   # o resumo toma o quadro
  atualizarTextoReproduzir()
  if gruposStatus.len == 0:
    exibirResumoStatus(t("Nenhum status disponível.", "No status available.", "Ningún estado disponible."))
    return
  if grupoIx < 0 or grupoIx >= gruposStatus.len:
    exibirResumoStatus(t("Selecione um contato na lista.", "Select a contact in the list.", "Selecciona un contacto de la lista."))
    return
  if grupoIx == statusGrupoAtual: return   # já está sendo reproduzido; não sobrescreve o player
  let grupo = gruposStatus[grupoIx]
  let naoVistos = naoVistosDoGrupo(grupo, itensStatus)
  let lidas = grupo.indices.len - naoVistos
  var texto = grupo.contato & " — " &
    (if naoVistos > 0:
       $naoVistos & (if naoVistos == 1: t(" não lida", " unread", " no leída") else: t(" não lidas", " unread", " no leídas")) &
       (if lidas > 0: ", " & $lidas & (if lidas == 1: t(" lida", " read", " leída") else: t(" lidas", " read", " leídas")) else: "")
     else:
       $grupo.indices.len & (if grupo.indices.len == 1: t(" lida", " read", " leída") else: t(" lidas", " read", " leídas"))) & "\r\n\r\n"
  for statusIx in grupo.indices:
    let item = itensStatus[statusIx]
    let visTxt =
      if grupo.fromMe:
        (if item.viewCount == 1: t(" — 1 visualização", " — 1 view", " — 1 visualización")
         elif item.viewCount > 1: " — " & $item.viewCount & t(" visualizações", " views", " visualizaciones")
         else: "")
      elif item.visto: t(" (lida)", " (read)", " (leída)")
      else: ""
    texto.add (if item.horario.len > 0: item.horario & " — " else: "") & rotuloTipoStatus(item.tipo) & visTxt & "\r\n"
  texto.add t("\r\nPressione Enter, ou use o botão Reproduzir Status, para tocar os Status desta pessoa.", "\r\nPress Enter, or use the Play status button, to play this person's status.", "\r\nPulsa Enter, o usa el botón Reproducir estado, para ver los estados de esta persona.")
  exibirResumoStatus(texto)

proc renderizarListaStatus*(selecionarPrimeiro: bool, manterChatId: string = "", avisoVazio: string = "") =
  if hwndListaStatus == 0: return
  discard SendMessageW(hwndListaStatus, WM_SETREDRAW, 0, 0)
  try:
    discard SendMessageW(hwndListaStatus, LB_RESETCONTENT_STATUS, 0, 0)
    if gruposStatus.len == 0:
      let msgVazia = if avisoVazio.len > 0: avisoVazio else: t("Nenhum status disponível.", "No status available.", "Ningún estado disponible.")
      listaAdicionar(hwndListaStatus, msgVazia)
      discard SendMessageW(hwndListaStatus, LB_SETCURSEL_STATUS, 0, 0)
      discard SendMessageW(hwndListaStatus, LB_SETCARETINDEX, 0, 0)
      atualizarTextoReproduzir()
    else:
      var linhaDoChatId = -1
      for ix, grupo in gruposStatus:
        listaAdicionar(hwndListaStatus, textoLinhaGrupoStatus(grupo, itensStatus))
        if manterChatId.len > 0 and linhaDoChatId < 0:
          for i in grupo.indices:
            if itensStatus[i].chatId == manterChatId:
              linhaDoChatId = ix
              break
      if linhaDoChatId >= 0:
        discard SendMessageW(hwndListaStatus, LB_SETCURSEL_STATUS, linhaDoChatId.WPARAM, 0)
        discard SendMessageW(hwndListaStatus, LB_SETCARETINDEX, linhaDoChatId.WPARAM, 0)
        if statusGrupoAtual < 0: atualizarDetalheStatus()
        else: atualizarTextoReproduzir()
      elif selecionarPrimeiro:
        discard SendMessageW(hwndListaStatus, LB_SETCURSEL_STATUS, 0, 0)
        discard SendMessageW(hwndListaStatus, LB_SETCARETINDEX, 0, 0)
        atualizarDetalheStatus()
      else:
        atualizarTextoReproduzir()
  finally:
    discard SendMessageW(hwndListaStatus, WM_SETREDRAW, 1, 0)
    discard InvalidateRect(hwndListaStatus, nil, TRUE)
  atualizarBotoesPlayerStatus()

proc mostrarCarregandoStatus*(ligado: bool) =
  carregandoStatus = ligado
  if hwndBarraStatus != 0:
    discard SendMessageW(hwndBarraStatus, PBM_SETMARQUEE_STATUS, ligado.WPARAM, 30)
    discard ShowWindow(hwndBarraStatus, if ligado: SW_SHOW else: SW_HIDE)
  if ligado:
    if statusGrupoAtual < 0:
      exibirResumoStatus(t("Carregando status...", "Loading status...", "Cargando estados..."))
  else:
    atualizarBotoesPlayerStatus()

proc tocarStatusAtual*(prefixoFala = "") =
  if statusGrupoAtual < 0 or statusGrupoAtual >= gruposStatus.len: return
  let grupo = gruposStatus[statusGrupoAtual]
  if statusIdxAtual < 0 or statusIdxAtual >= grupo.indices.len: return
  let item = itensStatus[grupo.indices[statusIdxAtual]]
  if item.t > 0 and item.t < int64(epochTime()) - DURACAO_STATUS_SEG:
    let contatoAlvo = grupo.contato.toLowerAscii()
    if podarStatusExpiradosMemoria():
      localizarStatusPosReagrupamento("", contatoAlvo)
      if statusGrupoAtual < 0 or statusGrupoAtual >= gruposStatus.len or
         gruposStatus[statusGrupoAtual].indices.len == 0:
        falar(t("Este status expirou.", "This status has expired.", "Este estado ha caducado."))
        fecharJanelaStatus()
        return
      if statusIdxAtual < 0 or statusIdxAtual >= gruposStatus[statusGrupoAtual].indices.len:
        statusIdxAtual = 0
      renderizarListaStatus(false, chatIdGrupoAtivo())
      tocarStatusAtual(prefixoFala)
      return
  let total = grupo.indices.len
  let prox = proximoItemStatusParaPrefetch()
  if hwndJanelaStatus != 0:
    setWinText(hwndJanelaStatus, t("Status de ", "Status from ", "Estado de ") & item.contato & " (" & $(statusIdxAtual + 1) & t(" de ", " of ", " de ") & $total & ")")
  let focoMudou = hwndCanvasStatus != 0 and GetFocus() != hwndCanvasStatus
  let caminhoCache =
    if item.media and item.messageId.len > 0:
      buscarCacheStatusWpp(item.messageId, pastaCacheStatus())
    else: ""
  fecharBarraRespostaStatus(false, retomarPlayback = false)
  pararVideoWebStatus()
  chatScreen.stopChatMedia()   # um som por vez: a mensagem de áudio/vídeo da conversa para ao abrir um Status
  iniciarItemStatus(
    ItemPlayerStatus(
      contato: item.contato,
      chatId: item.chatId,
      tipo: item.tipo,
      texto: item.texto,
      horario: item.horario,
      messageId: item.messageId,
      media: item.media,
      jaVisto: item.visto or item.fromMe,
      fromMe: item.fromMe,
      viewCount: item.viewCount,
      curtidasCount: item.curtidasCount,
      reacaoMinha: item.reacaoMinha,
      corFundo: item.corFundo,
      corTexto: item.corTexto,
      indice: statusIdxAtual + 1,
      total: total
    ),
    prox.chatId,
    prox.messageId,
    baixarMidiaStatusWpp,
    prefixoFala,
    focoMudou,
    caminhoCache
  )
  iniciarVideoWebStatus(item)   # Status de texto com link de vídeo: toca sozinho
  atualizarBotoesPlayerStatus()

proc abrirStatusDoGrupo*(grupoIx: int) =
  discard podarStatusExpiradosMemoria()
  if gruposStatus.len == 0:
    falar(t("Nenhum status disponível.", "No status available.", "Ningún estado disponible."))
    return
  if grupoIx < 0 or grupoIx >= gruposStatus.len:
    falar(t("Selecione um contato na lista antes de reproduzir.", "Select a contact in the list before playing.", "Selecciona un contacto de la lista antes de reproducir."))
    return
  let alvoContato = gruposStatus[grupoIx].contato.toLowerAscii()
  let alvoChatId =
    if gruposStatus[grupoIx].indices.len > 0: itensStatus[gruposStatus[grupoIx].indices[0]].chatId
    else: ""
  gruposStatus = agruparStatus(itensStatus)
  var novoIx = acharGrupoPorChave(alvoContato)
  if novoIx < 0: novoIx = min(grupoIx, gruposStatus.high)
  let gSel = gruposStatus[novoIx]
  filaRecentesSessao.setLen(0)
  posFilaRecentesSessao = -1
  statusGrupoVeioDeRecentes = not gSel.fromMe and naoVistosDoGrupo(gSel, itensStatus) > 0
  if statusGrupoVeioDeRecentes:
    for cg in gruposStatus:
      if not cg.fromMe and naoVistosDoGrupo(cg, itensStatus) > 0:
        filaRecentesSessao.add cg.contato.toLowerAscii()
    posFilaRecentesSessao = filaRecentesSessao.find(alvoContato)
    statusIdxAtual = primeiroIdxNaoVisto(gSel)
  else:
    statusIdxAtual = 0
  statusGrupoAtual = novoIx
  renderizarListaStatus(false, manterChatId = alvoChatId)
  tocarStatusAtual()

proc fimDosStatus() =
  pararVideoWebStatus()
  pararMidiaStatus()
  falar(t("Fim dos status.", "End of status.", "Fin de los estados."))
  fecharJanelaStatus()

proc avancarStatus*() =
  if statusGrupoAtual < 0 or statusGrupoAtual >= gruposStatus.len: return
  if statusIdxAtual + 1 < gruposStatus[statusGrupoAtual].indices.len:
    inc statusIdxAtual
    tocarStatusAtual()
  elif statusGrupoVeioDeRecentes:
    gruposStatus = agruparStatus(itensStatus)
    let prox = proximoContatoNaoLidoNaFila()
    if prox.grupoIx >= 0:
      posFilaRecentesSessao = prox.posFila
      statusGrupoAtual = prox.grupoIx
      statusIdxAtual = primeiroIdxNaoVisto(gruposStatus[prox.grupoIx])
      renderizarListaStatus(false, manterChatId = chatIdGrupoAtivo())
      tocarStatusAtual(t("Próximo contato: ", "Next contact: ", "Siguiente contacto: ") & gruposStatus[statusGrupoAtual].contato & ". ")
    else:
      fimDosStatus()
  else:
    fimDosStatus()

proc voltarStatus*() =
  if statusGrupoAtual < 0:
    falar(t("Não há status anterior.", "There is no previous status.", "No hay un estado anterior."))
    return
  if statusIdxAtual > 0:
    dec statusIdxAtual
    tocarStatusAtual()
    return
  if statusGrupoVeioDeRecentes and posFilaRecentesSessao > 0:
    gruposStatus = agruparStatus(itensStatus)
    for p in countdown(posFilaRecentesSessao - 1, 0):
      let prevG = acharGrupoPorChave(filaRecentesSessao[p])
      if prevG >= 0 and gruposStatus[prevG].indices.len > 0:
        posFilaRecentesSessao = p
        statusGrupoAtual = prevG
        statusIdxAtual = gruposStatus[prevG].indices.high
        renderizarListaStatus(false, manterChatId = chatIdGrupoAtivo())
        tocarStatusAtual()
        return
  falar(t("Não há status anterior.", "There is no previous status.", "No hay un estado anterior."))

proc alternarPausaStatus*() =
  ## Botão único Reproduzir/Pausar (e Espaço): contato da lista ainda não aberto = começa a tocar os
  ## Status dele; senão pausa ou retoma o que está tocando.
  let sel = if hwndListaStatus != 0: SendMessageW(hwndListaStatus, LB_GETCURSEL_STATUS, 0, 0).int else: -1
  if sel >= 0 and sel != statusGrupoAtual:
    abrirStatusDoGrupo(sel)
  elif statusGrupoAtual < 0:
    falar(t("Selecione um contato na lista de Status.", "Select a contact in the Status list.", "Selecciona un contacto de la lista de Estados."))
  elif videoWebNoStatus():
    alternarPausaVideoWebStatus()
  elif not alternarPausaPlayerStatus():
    falar(t("Este status não pode ser pausado.", "This status can't be paused.", "Este estado no se puede pausar."))
  atualizarBotoesPlayerStatus()

proc retomarStatusSeAguardandoConexao*() =
  if hwndJanelaStatus != 0 and statusGrupoAtual >= 0 and playerAguardandoConexao():
    tocarStatusAtual()

proc statusEstaTocando*(): bool = statusJanelaAberta() and statusGrupoAtual >= 0 and tocando

proc aoEventoVideoWebStatus*() =
  ## WM_VIDEO_WEB na janela de Status: o vídeo começou, terminou ou falhou (ou a página trouxe o título).
  let titulo = tomarTituloDaPagina()
  if videoWebStatusUrl.len == 0: return
  if titulo.len > 0: chatScreen.saveVideoTitle(videoWebStatusUrl, titulo)
  case estadoVideoWeb()
  of vwTerminou:
    pararVideoWebStatus()
    avancarStatus()              # como no fim de um Status de vídeo; ele mesmo atualiza os botões
    return
  of vwFalhou:
    pararVideoWebStatus()
    falar(t("Erro. Não foi possível reproduzir este vídeo.", "Error. Couldn't play this video.",
            "Error. No se pudo reproducir este video."))
  else: discard
  atualizarBotoesPlayerStatus()

proc marcarStatusItemVisto*(messageId: string) =
  ## Marca um Status como visto por ID, preservando a seleção/reprodução ativa após reordenar.
  if messageId.len == 0: return
  var ixAlvo = -1
  for i, item in itensStatus:
    if item.messageId == messageId:
      ixAlvo = i
      break
  if ixAlvo < 0 or itensStatus[ixAlvo].visto: return
  itensStatus[ixAlvo].visto = true
  marcarStatusVistoLocal(messageId)

  let rep = capturarReproducaoAtiva()
  let chatIdAlvo = itensStatus[ixAlvo].chatId
  # A ordem da lista só muda quando ela é carregada de novo: ao ver, só atualiza "lida"/"não lidas",
  # sem tirar o contato do lugar enquanto a pessoa navega.
  for g in gruposStatus.mitems:
    if ixAlvo in g.indices:
      g.visto = true
      for ix in g.indices:
        if not itensStatus[ix].visto:
          g.visto = false
          break

  if chatScreen.tabActive():
    chatScreen.refreshTab("")
  if hwndJanelaStatus != 0 and hwndListaStatus != 0:
    renderizarListaStatus(false, chatIdGrupoAtivo(chatIdAlvo))
    if not rep.ativa:
      atualizarDetalheStatus()

proc marcarItemAtualVistoEReordenar*() =
  ## Marca o Status atual como visto e atualiza a contagem imediatamente.
  if statusGrupoAtual < 0 or statusGrupoAtual >= gruposStatus.len: return
  if statusIdxAtual < 0 or statusIdxAtual >= gruposStatus[statusGrupoAtual].indices.len: return
  let ix = gruposStatus[statusGrupoAtual].indices[statusIdxAtual]
  marcarStatusItemVisto(itensStatus[ix].messageId)
