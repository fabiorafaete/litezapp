## Parte de chatview.nim (incluída com `include`: mesmo módulo, mesmas variáveis e mesma ordem).
## Mensagem de áudio (PTT = false) e vídeo dentro da conversa, na libmpv (mediaplayer.nim).
## A mensagem de voz (PTT) continua toda em chatview_audio.inc, sem passar por aqui.

proc atualizarLinhaMidia(msgId: string) =
  ## Refaz a linha da mensagem (rótulo "Reproduzir/Pausar ..."), sem mexer na seleção nem no foco.
  if msgId.len == 0 or hwndListMsg == 0: return
  for i in 0 ..< msgsAtuais.len:
    if msgsAtuais[i].id != msgId: continue
    let r = linhaDaMsg(i)
    if r >= 0:
      let novo = formatarLinhaCompleta(msgsAtuais[i])
      if r < linhasTela.len:
        if linhasTela[r] == novo: return
        linhasTela[r] = novo
      substituirLinha(r, novo)
    return

proc posicionarPainelVideo() =
  ## Canto superior direito da lista de mensagens, 16:9, por cima dela (a lista não pinta por baixo).
  if hwndPainelVideo == 0 or hwndListMsg == 0: return
  var rc: RECT
  if GetWindowRect(hwndListMsg, rc.addr) == 0: return
  discard MapWindowPoints(0, hwndPai, cast[ptr POINT](rc.addr), 2)
  let larLista = int(rc.right - rc.left)
  let altLista = int(rc.bottom - rc.top)
  var w = min(480, larLista div 2)
  var h = w * 9 div 16
  if h > altLista:
    h = altLista
    w = h * 16 div 9
  if w < 2 or h < 2: return
  discard SetWindowPos(hwndPainelVideo, HWND_TOP, int32(rc.right) - w.int32, rc.top, w.int32, h.int32,
                       SWP_NOACTIVATE)
  ajustarVideoWeb()

proc iniciarMidiaDoArquivo(msgId, caminho: string) =
  midiaAguardandoId = ""
  var cm = mcNenhuma
  for m in msgsAtuais:
    if m.id == msgId:
      cm = classeMidia(m)
      break
  if not usaLibMpv(cm) or caminho.len == 0:
    atualizarLinhaMidia(msgId)
    return
  let video = cm == mcVideo
  if video: posicionarPainelVideo()
  var erro = ""
  if not playMedia(caminho, video, hwndPainelVideo, erro):
    midiaMsgId = ""
    discard ShowWindow(hwndPainelVideo, SW_HIDE)
    atualizarLinhaMidia(msgId)
    falar(t("Erro ao reproduzir: ", "Playback error: ", "Error al reproducir: ") & erro)
    return
  midiaMsgId = msgId
  discard ShowWindow(hwndPainelVideo, if video: SW_SHOW else: SW_HIDE)
  if cm == mcAudio: notificarAudioReproduzido(msgId)
  atualizarLinhaMidia(msgId)

proc reproduzirMidiaMsg(m: MsgUi) =
  ## Enter na mensagem de áudio/vídeo: Reproduzir -> Pausar -> Reproduzir (pausa sem recriar nada).
  if not msgEhMidiaMpv(m): return
  if midiaMsgId == m.id and midiaCarregada():
    discard togglePause()
    atualizarLinhaMidia(m.id)
    return
  if midiaAguardandoId == m.id:   # ainda baixando: Enter desiste
    pararMidiaChat()
    return
  pararMidiaChat()
  # Uma fonte de som por vez: a voz (e a fila de vozes) do miniaudio para.
  msgIdAguardandoDownload = ""
  filaAudios.setLen(0)
  indiceFilaAtual = -1
  pararReproducao()
  atualizarBotaoReproduzir()
  usarVelocidadeSalva()
  let arqCache = caminhoCacheParaId(m.id)
  if arqCache.len > 0:
    iniciarMidiaDoArquivo(m.id, arqCache)
    return
  midiaAguardandoId = m.id
  midiaEsperaDesde = int64(GetTickCount64())
  midiaEsperaAnunciada = false
  atualizarLinhaMidia(m.id)
  enviarComando(CMD_BAIXAR_AUDIO, m.id)

proc aoMidiaChatPronta*(msgId, caminho: string): bool =
  ## EV_AUDIO_PRONTO: true se o arquivo era da mensagem de áudio/vídeo que esperava o download.
  if msgId.len == 0 or msgId != midiaAguardandoId: return false
  iniciarMidiaDoArquivo(msgId, caminho)
  true

proc aoErroMidiaChat*() =
  ## EV_ERRO enquanto esperava o download: a linha volta a "Reproduzir ...".
  if midiaAguardandoId.len == 0: return
  let id = midiaAguardandoId
  midiaAguardandoId = ""
  atualizarLinhaMidia(id)

proc aoEventoMidiaChat*() =
  ## WM_MIDIA_CHAT (a libmpv avisou): no fim ou erro, para tudo e libera a memória da libmpv.
  case processarEventosMidia()
  of fmNada: discard
  of fmTerminou: pararMidiaChat()
  of fmErro:
    pararMidiaChat()
    falar(t("Erro ao reproduzir a mídia.", "Couldn't play the media.", "Error al reproducir el archivo."))

proc tratarTeclaMidia(wParam: WPARAM, foco: HWND, ctrlOn, shiftOn, altOn: bool): bool =
  ## Atalhos só enquanto há mensagem de áudio/vídeo carregada; fora disso as setas seguem como sempre.
  ## Nos campos de texto, Shift/Ctrl+setas continuam selecionando e movendo o cursor.
  if not midiaCarregada() or altOn or foco == hwndEditMsg or foco == hwndEditBusca: return false
  if shiftOn and wParam in [VK_RIGHT.WPARAM, VK_LEFT.WPARAM]:
    let passo = if ctrlOn: 30.0 else: 5.0
    seekRelative(if wParam == VK_RIGHT: passo else: -passo)
    return true
  if ctrlOn and not shiftOn and wParam in [VK_UP.WPARAM, VK_DOWN.WPARAM]:
    falar(t("Volume ", "Volume ", "Volumen ") & $adjustVolume(if wParam == VK_UP: 5 else: -5) & "%")
    return true
  if foco == hwndListMsg and not ctrlOn and wParam == ord('V').WPARAM:
    falar(mudarVelocidadeMidia(if shiftOn: -1 else: 1))
    return true
  if foco == hwndListMsg and not ctrlOn and not shiftOn:
    if wParam == ord('T').WPARAM:
      let t = textoPosicaoMidia()
      if t.len > 0: falar(t)
      return true
  false

proc aoMidiaPronta*(payload: string) =
  try:
    let resposta = parseJson(payload)
    if resposta{"status"}.getStr() != "success":
      falar(resposta{"message"}.getStr(t("Não consegui preparar a prévia desta mídia.", "Could not prepare this media preview.", "No pude preparar la vista previa de este archivo.")))
      return
    let caminho = resposta{"response", "path"}.getStr()
    if caminho.len == 0:
      falar(t("O WhatsApp não retornou o arquivo para visualização.", "WhatsApp did not return the file to view.", "WhatsApp no devolvió el archivo para verlo."))
      return
    let abriu = abrirArquivoMidia(hwndPai, caminho)
    if abriu.ok: falar(t("Mídia aberta no aplicativo padrão.", "Media opened in the default app.", "Archivo abierto en la aplicación predeterminada."))
    else: falar(abriu.mensagem)
  except CatchableError:
    falar(t("Não consegui interpretar o resultado da prévia de mídia.", "Could not read the media preview result.", "No pude interpretar el resultado de la vista previa."))
