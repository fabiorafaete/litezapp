## Parte de chatview.nim (incluída com `include`: mesmo módulo, mesmas variáveis e mesma ordem).
## Vídeo de link (YouTube, TikTok, Instagram...) tocado dentro da conversa.
##
## O botão "Reproduzir vídeo <título>" é uma linha própria da lista, logo acima da mensagem que traz o link. Todas
## as linhas de uma mensagem apontam para ela em linhaMsg, e a última é sempre a da mensagem.
## Regras em core/regras_player.nim, player em videoweb.nim, títulos em core/titulosvideo.nim.
## Chave geral: Configurações, categoria Reprodução (config.videoNaConversa). Desligada, videosDaMsg não acha vídeo.

var
  titulosConhecidos = initTable[string, string]()   ## endereço do vídeo -> título já conhecido
  titulosLidos = initHashSet[string]()         ## endereços já procurados no banco
  videoWebMsgId = ""                           ## mensagem e endereço do vídeo aberto no player
  videoWebUrl = ""
  webVideoSpoken = vwParado                    ## last state told to the person

proc videosDaMsg(m: MsgUi): seq[InfoVideo] =
  ## Só análise local do texto, sem rede. Na ordem do texto, sem repetir o mesmo vídeo.
  if not config.videoNaConversa() or m.id.len == 0 or '.' notin m.texto or linkCount(m) == 0: return
  for l in extrairLinks(m.texto):
    var info: InfoVideo
    if not analisarVideo(l.url, info): continue
    var repetido = false
    for v in result:
      if v.urlPagina == info.urlPagina: repetido = true
    if not repetido: result.add info

proc rotuloVideo(m: MsgUi, v: InfoVideo): string =
  if videoWebMsgId == m.id and videoWebUrl == v.urlPagina:
    case estadoVideoWeb()
    of vwCarregando: return t("Carregando", "Loading", "Cargando")
    of vwTocando: return t("Pausar", "Pause", "Pausar")
    else: discard
  result = t("Reproduzir vídeo", "Play video", "Reproducir video")
  let titulo = titulosConhecidos.getOrDefault(v.urlPagina, tituloLocal(v))
  if titulo.len > 0: result &= " " & titulo

proc linhasDaMsg(m: MsgUi): seq[string] =
  ## O que a mensagem ocupa na lista: os botões de vídeo e, por último, a própria mensagem.
  for v in videosDaMsg(m): result.add rotuloVideo(m, v)
  result.add formatarLinhaCompleta(m)

proc posicaoBotaoVideo(r: int): int =
  ## Na linha r há um botão de vídeo? Devolve qual deles na mensagem (0 = o primeiro); -1 = é a mensagem.
  if r < 0 or r + 1 >= linhaMsg.len or linhaMsg[r + 1] != linhaMsg[r] or linhaMsg[r] >= msgsAtuais.len: return -1
  var ini = r
  while ini > 0 and linhaMsg[ini - 1] == linhaMsg[r]: dec ini
  r - ini

proc atualizarBotoesVideo(msgId = "", url = "") =
  ## Refaz só os rótulos dos botões (da mensagem ou do endereço dados), sem mexer no resto da lista.
  var r = 0
  while r < linhaMsg.len:
    let k = posicaoBotaoVideo(r)
    if k >= 0:
      let m = msgsAtuais[linhaMsg[r]]
      if msgId.len == 0 or m.id == msgId:
        let vs = videosDaMsg(m)
        if k < vs.len and (url.len == 0 or vs[k].urlPagina == url):
          let novo = rotuloVideo(m, vs[k])
          updateMediaRow(r, novo)
    inc r

proc carregarTitulosVideo(msgs: openArray[MsgUi]) =
  ## Antes de montar a lista: títulos que o banco já tem, numa leitura só.
  var faltam: seq[string]
  for m in msgs:
    for v in videosDaMsg(m):
      if v.urlPagina notin titulosLidos:
        titulosLidos.incl v.urlPagina
        if not titulosConhecidos.hasKey(v.urlPagina): faltam.add v.urlPagina
  if faltam.len == 0: return
  for (url, titulo) in lerTitulosVideo(faltam): titulosConhecidos[url] = titulo

proc pedirTitulosQueFaltam() =
  ## Depois de montar a lista: o que o banco não tinha vai para a fila, a mensagem mais nova primeiro.
  var faltam: seq[InfoVideo]
  for m in msgsAtuais:
    for v in videosDaMsg(m):
      if not titulosConhecidos.hasKey(v.urlPagina): faltam.add v
  if faltam.len > 0: pedirTitulosVideo(faltam, hwndPai)

proc esquecerTitulosVideo() =
  ## Saída da conta: os títulos vieram das mensagens dela.
  esquecerPedidosTitulo()
  titulosConhecidos.clear()
  titulosLidos.clear()

proc guardarTituloVideo(url, titulo: string) =
  if titulosConhecidos.getOrDefault(url) == titulo: return
  titulosConhecidos[url] = titulo
  enviarComando(CMD_TITULO_VIDEO, url & SEP_CAMPO & titulo.replace($SEP_CAMPO, " "))
  if url != videoWebUrl: atualizarBotoesVideo(url = url)   # no vídeo aberto, entra na próxima troca do rótulo

proc aoTituloVideo*() =
  ## WM_TITULO_VIDEO: troca só o rótulo do botão, se o link ainda estiver na tela.
  var r: TituloVideo
  while proximoTituloVideo(r): guardarTituloVideo(r.url, r.titulo)

proc announceWebVideo() =
  ## Once per change: the same state comes from the key and, next, from the page.
  let state = estadoVideoWeb()
  if state == webVideoSpoken: return
  webVideoSpoken = state
  case state
  of vwCarregando: falar(t("Carregando.", "Loading.", "Cargando."))
  of vwTocando: announcePlayback(paused = false)
  of vwPausado: announcePlayback(paused = true)
  else: discard

proc pararVideoDeLink() =
  ## Fecha o player e devolve a memória. Chamado por pararMidiaChat: conversa fechada, outra mídia, saída.
  if videoWebUrl.len == 0: return
  let antes = videoWebMsgId
  videoWebMsgId = ""
  videoWebUrl = ""
  webVideoSpoken = vwParado
  pararVideoWeb()
  discard ShowWindow(hwndPainelVideo, SW_HIDE)
  atualizarBotoesVideo(msgId = antes)

proc reproduzirVideoDeLink(m: MsgUi, v: InfoVideo) =
  ## Botão do vídeo: Reproduzir -> Pausar -> Reproduzir. O estado é falado por announceWebVideo.
  if videoWebMsgId == m.id and videoWebUrl == v.urlPagina:
    if estadoVideoWeb() in {vwTocando, vwPausado}:
      alternarVideoWeb()
      atualizarBotoesVideo(msgId = m.id)
      announceWebVideo()
    return                       # ainda carregando: um segundo Enter não desfaz o primeiro
  # Uma fonte de som por vez: o outro vídeo, a mensagem de áudio e a voz param antes.
  pararMidiaChat()
  pararVideoWebStatus()          # o player é um só: o vídeo de link de um Status também para
  atualizarBotoesPlayerStatus()
  msgIdAguardandoDownload = ""
  filaAudios.setLen(0)
  indiceFilaAtual = -1
  pararReproducao()
  atualizarBotaoReproduzir()
  posicionarPainelVideo()
  discard ShowWindow(hwndPainelVideo, SW_SHOWNA)
  if not iniciarVideoWeb(v, hwndPainelVideo, hwndPai):
    discard ShowWindow(hwndPainelVideo, SW_HIDE)
    falar(t("Erro ao reproduzir: o componente de vídeo do Windows (Microsoft Edge WebView2) não está disponível.",
            "Playback error: the Windows video component (Microsoft Edge WebView2) is not available.",
            "Error al reproducir: el componente de video de Windows (Microsoft Edge WebView2) no está disponible."))
    return
  videoWebMsgId = m.id
  videoWebUrl = v.urlPagina
  atualizarBotoesVideo(msgId = m.id)
  announceWebVideo()

proc acionarBotaoVideo(): bool =
  ## Enter, Espaço ou clique duplo na linha selecionada: true se ela era um botão de vídeo.
  let r = SendMessageW(hwndListMsg, LB_GETCURSEL, 0, 0).int
  let k = posicaoBotaoVideo(r)
  if k < 0: return false
  let m = msgsAtuais[linhaMsg[r]]
  let vs = videosDaMsg(m)
  if k < vs.len: reproduzirVideoDeLink(m, vs[k])
  true

proc aoEventoVideoWeb*() =
  ## WM_VIDEO_WEB: o player mudou de estado sozinho (começou, terminou, falhou) ou a página trouxe o título.
  let titulo = tomarTituloDaPagina()
  if titulo.len > 0 and videoWebUrl.len > 0: guardarTituloVideo(videoWebUrl, titulo)
  if videoWebUrl.len == 0: return
  case estadoVideoWeb()
  of vwTerminou: pararVideoDeLink()
  of vwFalhou:
    pararVideoDeLink()
    falar(t("Erro. Não foi possível reproduzir este vídeo.", "Error. Couldn't play this video.",
            "Error. No se pudo reproducir este video."))
  of vwTocando, vwPausado:
    atualizarBotoesVideo(msgId = videoWebMsgId)
    announceWebVideo()
  else: discard                  # carregando: o título novo entra junto com "Pausar"

proc tratarTeclaVideoWeb(wParam: WPARAM, foco: HWND, ctrlOn, shiftOn, altOn: bool): bool =
  ## Mesmos atalhos da mensagem de áudio/vídeo, só enquanto há vídeo de link aberto.
  ## Nos campos de texto, Shift/Ctrl+setas continuam selecionando e movendo o cursor.
  if not videoWebAtivo() or videoWebUrl.len == 0 or altOn or foco == hwndEditMsg or foco == hwndEditBusca: return false
  if shiftOn and wParam in [VK_RIGHT.WPARAM, VK_LEFT.WPARAM]:
    let passo = if ctrlOn: 30 else: 5
    saltarVideoWeb(if wParam == VK_RIGHT: passo else: -passo)
    return true
  if ctrlOn and not shiftOn and wParam in [VK_UP.WPARAM, VK_DOWN.WPARAM]:
    falar(t("Volume ", "Volume ", "Volumen ") & $ajustarVolumeVideoWeb(if wParam == VK_UP: 5 else: -5) & "%")
    return true
  if foco == hwndListMsg and not ctrlOn and not shiftOn and wParam == ord('T').WPARAM:
    let p = posicaoVideoWeb()
    if p.tempo >= 0:
      falar(tempoTexto(p.tempo) & (if p.duracao > 0: t(" de ", " of ", " de ") & tempoTexto(p.duracao) else: ""))
    return true
  false

proc aplicarVideoNaConversa() =
  ## A opção mudou em Configurações: os botões aparecem ou somem já na conversa aberta.
  if not config.videoNaConversa():
    pararVideoDeLink()
    pararVideoWebStatus()        # a mesma chave vale para o vídeo de link dos Status
    atualizarBotoesPlayerStatus()
    esquecerPedidosTitulo()
  if msgsAtuais.len == 0: return
  let i = indiceMsgSelecionada()
  reconstruirLista(todasMsgs.len - msgsAtuais.len, (if i >= 0: msgsAtuais[i].id else: ""), false)

config.aoMudarVideoNaConversa(aplicarVideoNaConversa)
