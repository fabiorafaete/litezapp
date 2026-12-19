## Parte de chatview.nim (incluída com `include`: mesmo módulo, mesmas variáveis e mesma ordem).
## Vídeo de link (YouTube, TikTok, Instagram...) num Status de texto.
##
## Como num Status de vídeo: começa sozinho ao abrir o Status, no mesmo quadro do player, e usa os mesmos controles
## (botão Reproduzir/Pausar, Espaço, setas, volume). Ao terminar, passa para o próximo Status.
## O player é o mesmo da conversa (videoweb.nim): uma instância só, então abrir um fecha o outro.
## Chave geral: a mesma da conversa (Configurações, categoria Reprodução, config.videoNaConversa).

proc videoDoStatusTexto(item: ItemStatusUi, info: var InfoVideo): bool =
  ## Primeiro vídeo do texto de um Status de texto. Só análise local, sem rede.
  if not config.videoNaConversa() or '.' notin item.texto: return false
  if item.media and item.tipo.toLowerAscii() notin ["chat", "text"]: return false
  for l in extrairLinks(item.texto):
    if analisarVideo(l.url, info): return true
  false

proc videoWebNoStatus(): bool =
  ## true enquanto o vídeo de link do Status está aberto (carregando, tocando ou pausado).
  videoWebStatusUrl.len > 0 and videoWebAtivo()

proc posicionarPainelVideoStatus() =
  ## Mesma área do vídeo de um Status de vídeo: o quadro todo, menos o cabeçalho com o nome.
  if hwndPainelVideoStatus == 0 or hwndCanvasStatus == 0: return
  var rc: RECT
  discard GetClientRect(hwndCanvasStatus, rc.addr)
  let yVid = 34'i32
  discard MoveWindow(hwndPainelVideoStatus, 0, yVid, max(1, rc.right), max(1, rc.bottom - yVid), TRUE)
  if videoWebStatusUrl.len > 0: ajustarVideoWeb()

proc definirVolumeVideoWebStatus(vol: int) =
  ## O volume do Status vale também para o vídeo de link (o player só aceita passo, então vai a diferença).
  discard ajustarVolumeVideoWeb(vol - ajustarVolumeVideoWeb(0))

proc pararVideoWebStatus() =
  ## Fecha o vídeo de link do Status. Quem chama atualiza os botões.
  if videoWebStatusUrl.len == 0: return
  videoWebStatusUrl = ""
  pararVideoWeb()
  if hwndPainelVideoStatus != 0: discard ShowWindow(hwndPainelVideoStatus, SW_HIDE)

proc iniciarVideoWebStatus(item: ItemStatusUi) =
  ## Status de texto com link de vídeo: o vídeo começa sozinho. Sem vídeo no texto, não faz nada.
  var info: InfoVideo
  if hwndPainelVideoStatus == 0 or not videoDoStatusTexto(item, info): return
  pararVideoDeLink()   # uma fonte de som por vez: o vídeo de link da conversa para
  definirVolumeVideoWebStatus(volumeReproducao)
  posicionarPainelVideoStatus()
  discard ShowWindow(hwndPainelVideoStatus, SW_SHOWNA)
  if not iniciarVideoWeb(info, hwndPainelVideoStatus, hwndJanelaStatus):
    discard ShowWindow(hwndPainelVideoStatus, SW_HIDE)
    falar(t("Erro ao reproduzir: o componente de vídeo do Windows (Microsoft Edge WebView2) não está disponível.",
            "Playback error: the Windows video component (Microsoft Edge WebView2) is not available.",
            "Error al reproducir: el componente de video de Windows (Microsoft Edge WebView2) no está disponible."), false)
    return
  videoWebStatusUrl = info.urlPagina

proc alternarPausaVideoWebStatus() =
  ## Botão Reproduzir/Pausar e Espaço, como no Status de vídeo.
  case estadoVideoWeb()
  of vwTocando, vwPausado:
    let pausar = estadoVideoWeb() == vwTocando
    alternarVideoWeb()
    falar(if pausar: t("Pausado.", "Paused.", "Pausado.") else: t("Retomado.", "Resumed.", "Reanudado."))
  else:
    falar(t("Carregando vídeo.", "Loading video.", "Cargando video."))

proc saltarVideoWebStatus(segundos: int) =
  ## Setas no quadro do Status, com a mesma fala do Status de vídeo.
  if estadoVideoWeb() notin {vwTocando, vwPausado}:
    falar(t("Carregando vídeo.", "Loading video.", "Cargando video."))
    return
  saltarVideoWeb(segundos)
  falar(if segundos >= 0: t("Avançou ", "Skipped forward ", "Avanzaste ") & $segundos & t(" segundos.", " seconds.", " segundos.")
        else: t("Voltou ", "Went back ", "Retrocediste ") & $(-segundos) & t(" segundos.", " seconds.", " segundos."), false)

proc falarTempoVideoWebStatus() =
  ## T no Status: mesma leitura da conversa ("1:05 de 3:20").
  let p = posicaoVideoWeb()
  if p.tempo < 0:
    falar(t("Carregando vídeo.", "Loading video.", "Cargando video."))
    return
  falar(tempoTexto(p.tempo) & (if p.duracao > 0: t(" de ", " of ", " de ") & tempoTexto(p.duracao) else: ""))

proc aoEventoVideoWebStatus() =
  ## WM_VIDEO_WEB na janela de Status: o vídeo começou, terminou ou falhou (ou a página trouxe o título).
  let titulo = tomarTituloDaPagina()
  if videoWebStatusUrl.len == 0: return
  if titulo.len > 0: guardarTituloVideo(videoWebStatusUrl, titulo)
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
