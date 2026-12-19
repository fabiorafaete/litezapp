## Parte de chatview.nim (incluída com `include`: mesmo módulo, mesmas variáveis e mesma ordem).
## Mensagens de voz e áudio: reprodução, fila de áudios e gravação.

proc msgEhVoz(m: MsgUi): bool =
  m.texto.startsWith("Mensagem de voz")

proc msgEhImagemVideo(m: MsgUi): bool =
  m.chave.len == 0 and (m.texto.startsWith("Imagem") or m.texto.startsWith("Vídeo"))

proc classeMidia(m: MsgUi): MidiaChat =
  ## Pelo protocolo (tipo + MIME do documento), nunca pela extensão. Envio local ainda sem id: nada.
  ## Postagem de canal também não: o arquivo dela não é baixado aqui.
  if m.chave.len != 0 or m.id.len == 0 or ehApagada(m) or chatAbertoId.endsWith("@newsletter"): mcNenhuma
  else: classificarMidiaComRotulo(m.tipo, m.mime, m.texto)

proc msgEhMidiaMpv(m: MsgUi): bool =
  ## Mensagem de áudio (PTT = false) ou vídeo: toca na libmpv (chatview_midia.inc), não no player da voz.
  usaLibMpv(classeMidia(m))

proc msgEhReproduzivel(m: MsgUi): bool =
  ## Player da voz (miniaudio): mensagem de voz e o que não é mensagem de áudio/vídeo da libmpv.
  m.chave.len == 0 and not m.texto.startsWith("Vídeo") and not msgEhMidiaMpv(m) and
    (m.ehAudio or msgEhVoz(m) or m.texto.startsWith("Áudio"))

proc pararMidiaChat*() =
  ## Para a mensagem de áudio/vídeo, oculta o painel de vídeo e destrói a instância da libmpv.
  ## O vídeo de link (WebView2) para junto: quem chama daqui quer a conversa sem nenhuma mídia aberta.
  pararVideoDeLink()
  let antes = if midiaMsgId.len > 0: midiaMsgId else: midiaAguardandoId
  midiaAguardandoId = ""
  midiaMsgId = ""
  stopAndDestroy()
  if hwndPainelVideo != 0: discard ShowWindow(hwndPainelVideo, SW_HIDE)
  if antes.len > 0: atualizarLinhaMidia(antes)

proc qtdLinksMsg(m: MsgUi): int =
  ## Links abríveis no texto (regras em linkregras). Envio local ainda sem mensagem real e mensagem apagada: 0.
  if m.chave.len != 0 or ehApagada(m): 0 else: contarLinks(m.texto)

proc rotuloBotaoReprod(t: string) =
  if getWinText(hwndBtnReprod) != t:
    setWinText(hwndBtnReprod, t)

proc indiceMsgSelecionada*(): int =
  let row = SendMessageW(hwndListMsg, LB_GETCURSEL, 0, 0).int
  if row >= 0 and row < linhaMsg.len: linhaMsg[row] else: -1

proc linhaDaMsg(i: int): int =
  ## Linha da própria mensagem. Os botões de vídeo dela, quando há, ficam nas linhas logo acima.
  for r in countdown(linhaMsg.len - 1, 0):
    if linhaMsg[r] == i: return r
  -1

proc atualizarBotaoReproduzir*() =
  atualizarBotaoReprodStatus()
  if estadoVoz == 2:
    discard EnableWindow(hwndBtnReprod, TRUE)
    if tocando and msgIdTocandoAtual == "previa":
      rotuloBotaoReprod(if pausado: t("Continuar", "Resume", "Continuar") else: t("Pausar", "Pause", "Pausar"))
    else:
      rotuloBotaoReprod(t("Reproduzir", "Play", "Reproducir"))
    return
  let idx = indiceMsgSelecionada()
  if idx >= 0 and idx < msgsAtuais.len and msgEhReproduzivel(msgsAtuais[idx]):
    discard EnableWindow(hwndBtnReprod, TRUE)
    let id = msgsAtuais[idx].id
    if tocando and id == msgIdTocandoAtual:
      rotuloBotaoReprod(if pausado: t("Continuar", "Resume", "Continuar") else: t("Pausar", "Pause", "Pausar"))
    elif msgIdAguardandoDownload == id:
      rotuloBotaoReprod(t("Cancelar", "Cancel", "Cancelar"))
    else:
      rotuloBotaoReprod(t("Reproduzir", "Play", "Reproducir"))
  else:
    discard EnableWindow(hwndBtnReprod, FALSE)
    rotuloBotaoReprod(t("Reproduzir", "Play", "Reproducir"))

proc verificarEsperaDownload*() =
  if midiaAguardandoId.len > 0 and not midiaEsperaAnunciada and midiaEsperaDesde > 0 and
     int64(GetTickCount64()) - midiaEsperaDesde > 1500:
    midiaEsperaAnunciada = true
    falar(t("Baixando.", "Downloading.", "Descargando."))
  if msgIdAguardandoDownload.len == 0:
    esperaAnunciada = true
    return
  if not esperaAnunciada and esperaDesde > 0 and
     int64(GetTickCount64()) - esperaDesde > 1500:
    esperaAnunciada = true
    falar(t("Baixando.", "Downloading.", "Descargando."))

proc agendarPrefetchProximoFila*() =
  let proxIdx = indiceFilaAtual + 1
  if proxIdx >= 0 and proxIdx < filaAudios.len:
    let proxId = filaAudios[proxIdx]
    if caminhoCacheParaId(proxId).len == 0:
      enviarComando(CMD_PREFETCH_AUDIO, proxId)

proc notificarAudioReproduzido*(msgId: string) =
  if chatAbertoId.len == 0 or msgId.len == 0: return
  for m in msgsAtuais:
    if m.id == msgId:
      if not m.euMesmo:
        enviarComando(CMD_MARCAR_REPRODUZIDO, chatAbertoId & SEP_CAMPO & msgId)
      return

var audioSelecaoPendente = ""   ## próximo áudio tocando sozinho: a seleção só vai até ele na próxima seta

proc iniciarReproducaoPorId*(msgId: string, falarInicio: bool = true, moverSelecao: bool = true) =
  if not moverSelecao:
    audioSelecaoPendente = msgId
  else:
    audioSelecaoPendente = ""
  for i in 0 ..< msgsAtuais.len:
    if moverSelecao and msgsAtuais[i].id == msgId:
      let r = linhaDaMsg(i)
      if r >= 0 and SendMessageW(hwndListMsg, LB_GETCURSEL, 0, 0).int != r:
        discard SendMessageW(hwndListMsg, LB_SETCURSEL, r.WPARAM, 0)
      break

  let arqCache = caminhoCacheParaId(msgId)
  var erro = ""
  if arqCache.len > 0:
    msgIdAguardandoDownload = ""
    if tocarArquivoLocal(arqCache, msgId, erro):
      notificarAudioReproduzido(msgId)
      atualizarBotaoReproduzir()
      agendarPrefetchProximoFila()
    else:
      atualizarBotaoReproduzir()
      falar(t("Erro ao reproduzir: ", "Couldn't play: ", "Error al reproducir: ") & erro)
      pararReproducao()
  else:
    msgIdAguardandoDownload = msgId
    esperaDesde = int64(GetTickCount64())
    esperaAnunciada = not falarInicio
    atualizarBotaoReproduzir()
    enviarComando(CMD_BAIXAR_AUDIO, msgId)

proc avancarFilaAudio*() =
  if indiceFilaAtual < 0 or filaAudios.len == 0:
    atualizarBotaoReproduzir()
    return

  inc indiceFilaAtual
  if indiceFilaAtual >= filaAudios.len:
    audioSelecaoPendente = ""
    # Igual ao WhatsApp: som de fim quando uma sequência de áudios (mais de um) termina.
    if filaAudios.len > 1: tocarSom(sFimAudios)
    pararReproducao()
    atualizarBotaoReproduzir()
    return

  let proxId = filaAudios[indiceFilaAtual]
  # Não move a seleção (o leitor de tela leria a mensagem por cima do áudio): só o som do WhatsApp.
  # A próxima seta na lista leva até o áudio que está tocando.
  tocarSom(sProximoAudio)
  iniciarReproducaoPorId(proxId, falarInicio = false, moverSelecao = false)

proc irParaAudioTocando(): bool =
  ## Seta na lista depois que o próximo áudio começou sozinho: a seleção vai até ele. Devolve true se foi.
  if audioSelecaoPendente.len == 0: return false
  let id = audioSelecaoPendente
  audioSelecaoPendente = ""
  for i in 0 ..< msgsAtuais.len:
    if msgsAtuais[i].id == id:
      let r = linhaDaMsg(i)
      if r < 0: return false
      discard SendMessageW(hwndListMsg, LB_SETCURSEL, r.WPARAM, 0)
      return true
  false

proc buscarNoAudioAtual*(deltaSeg: float) =
  case buscarRelativo(deltaSeg)
  of 0:
    if pausado: falar(textoPosicaoAudio())
  of 1:
    avancarFilaAudio()
  else: discard

proc reproduzirMensagemSelecionada*() =
  let idx = indiceMsgSelecionada()
  if idx < 0 or idx >= msgsAtuais.len:
    return

  let m = msgsAtuais[idx]
  if not msgEhReproduzivel(m):
    return

  if tocando and m.id == msgIdTocandoAtual:
    if pausado: discard retomarReproducao()
    else: discard pausarReproducao()
    atualizarBotaoReproduzir()
    return

  if msgIdAguardandoDownload == m.id:
    msgIdAguardandoDownload = ""
    pararReproducao()
    atualizarBotaoReproduzir()
    return

  msgIdAguardandoDownload = ""
  pararReproducao()
  pararMidiaChat()

  velocidadeAtual = config.velocidadeAudio().float32   # a última escolhida com V / Shift+V
  filaAudios.setLen(0)
  filaAudios.add(m.id)

  if msgEhVoz(m):
    for i in (idx + 1) ..< msgsAtuais.len:
      if msgEhVoz(msgsAtuais[i]):
        filaAudios.add(msgsAtuais[i].id)
      else:
        break

  indiceFilaAtual = 0
  iniciarReproducaoPorId(m.id, falarInicio = true)

proc reproduzirPrevia() =
  if arqVoz.len == 0: return
  if tocando and msgIdTocandoAtual == "previa":
    if pausado: discard retomarReproducao()
    else: discard pausarReproducao()
    atualizarBotaoReproduzir()
    return
  filaAudios.setLen(0)
  indiceFilaAtual = -1
  velocidadeAtual = 1.0
  msgIdAguardandoDownload = ""
  pararMidiaChat()
  var erro = ""
  if not tocarArquivoLocal(arqVoz, "previa", erro):
    falar(t("Erro ao reproduzir: ", "Couldn't play: ", "Error al reproducir: ") & erro)
  atualizarBotaoReproduzir()

proc descartarVoz*(avisar: bool = true, moverFoco: bool = true) =
  if estadoVoz == 0: return
  if avisar: tocarSom(sCancelarGravacao)
  if tocando and msgIdTocandoAtual == "previa": pararReproducao()
  if gravando: discard pararGravacao(false)
  if arqVoz.len > 0:
    try: removeFile(arqVoz)
    except Exception: discard
  arqVoz = ""
  estadoVoz = 0
  atualizarMinhaPresenca()
  atualizarBarraVoz()
  atualizarBotaoReproduzir()
  if moverFoco: discard SetFocus(hwndBtnGravar)

proc enviarVozRevisada() =
  if estadoVoz != 2 or arqVoz.len == 0 or chatAbertoId.len == 0: return
  let arq = arqVoz
  if tocando and msgIdTocandoAtual == "previa": pararReproducao()
  arqVoz = ""
  estadoVoz = 0
  atualizarMinhaPresenca()
  atualizarBarraVoz()
  atualizarBotaoReproduzir()
  enviarComando(CMD_ENVIAR_AUDIO, chatAbertoId & SEP_CAMPO &
    (if ehGrupoId(chatAbertoId): "1" else: "0") & SEP_CAMPO & arq)

proc alternarGravacao*() =
  if chatAbertoId.len == 0:
    falar(t("Abra uma conversa primeiro.", "Open a chat first.", "Abre un chat primero."))
    return
  if estadoVoz == 0:
    pararMidiaChat()   # o microfone não grava a mensagem de áudio/vídeo que estava tocando
    if iniciarGravacao():
      estadoVoz = 1
      atualizarMinhaPresenca()
      atualizarBarraVoz()
      discard SetFocus(hwndBtnGravar)
  elif estadoVoz == 1:
    # Parou para ouvir antes de enviar: som de parar gravação do WhatsApp (o de envio toca ao mandar).
    let arq = pararGravacao(true, somEnvio = false)
    if arq.len > 0:
      tocarSom(sPararGravacao)
      arqVoz = arq
      estadoVoz = 2
      atualizarMinhaPresenca()
      atualizarBarraVoz()
      atualizarBotaoReproduzir()
      discard SetFocus(hwndBtnReprod)
    else:
      estadoVoz = 0
      atualizarMinhaPresenca()
      atualizarBarraVoz()
      discard SetFocus(hwndBtnGravar)

proc ajustarFocoVoz(foco: HWND) =
  ## Se o botão que tinha o foco sumiu da barra (mudou o estado da gravação), o foco vai para o campo.
  if foco in [hwndBtnReprod, hwndBtnEmojis, hwndBtnAnexar, hwndBtnEnviar, hwndBtnGravar, hwndBtnAudioPc, hwndBtnDescartar] and
     foco notin botoesBarra():
    discard SetFocus(hwndEditMsg)

proc atalhoGravacao(foco: HWND) =
  ## Ctrl+R: inicia a gravação; com ela em andamento, finaliza e já envia (mesmas regras e sons de antes).
  case estadoVoz
  of 0:
    pararMidiaChat()
    if iniciarGravacao():
      estadoVoz = 1
      atualizarMinhaPresenca()
      atualizarBarraVoz()
      # Gravando: o foco vai para Enviar, pronto para mandar com Enter.
      if hwndBtnEnviar != 0 and IsWindowVisible(hwndBtnEnviar) != 0: discard SetFocus(hwndBtnEnviar)
      return
  of 1:
    let arq = pararGravacao(true)
    if arq.len > 0:
      arqVoz = arq
      estadoVoz = 2
      atualizarMinhaPresenca()
      enviarVozRevisada()
    else:
      estadoVoz = 0
      atualizarMinhaPresenca()
      atualizarBarraVoz()
      falar(t("Gravação muito curta. Descartada.", "Recording too short. Discarded.", "Grabación demasiado corta. Descartada."))
  else:
    enviarVozRevisada()   # gravação pronta (veio do botão): Ctrl+R envia
  ajustarFocoVoz(foco)

const
  ID_MENU_AUDIO_SISTEMA = 9101
  ID_MENU_AUDIO_APPS = 9102
  ID_MENU_AUDIO_VOZ = 9103
  ID_DLG_AUDIO_LISTA = 9110
  ID_DLG_AUDIO_GRAVAR = 9111
  ID_DLG_AUDIO_CANCELAR = 9112

proc nomeBotaoAudioPc(expandido: bool) =
  definirNomeAcessivel(hwndBtnAudioPc, rotuloAudioSistema(expandido))

var incluirMinhaVozAudioPc = true
  ## Marcada por padrão: a voz entra junto. Desmarcada: só o som do computador.

proc comecarGravacaoComputador() =
  if chatAbertoId.len == 0:
    falar(t("Abra uma conversa primeiro.", "Open a chat first.", "Abre un chat primero."))
    return
  if bloqueadoSomenteLeitura(): return
  if estadoVoz != 0:
    falar(t("Já existe uma gravação em andamento.", "A recording is already in progress.", "Ya hay una grabación en curso."))
    return
  if iniciarGravacaoComputador(incluirMinhaVozAudioPc):
    estadoVoz = 1
    atualizarMinhaPresenca()
    atualizarBarraVoz()
    discard SetFocus(hwndBtnGravar)

var appsJanelaAudio: seq[tuple[pid: DWORD, titulo: string]]

proc visitarJanelaAudio(h: HWND, lp: LPARAM): WINBOOL {.stdcall.} =
  result = true
  if IsWindowVisible(h) == 0: return
  if GetWindow(h, 4) != 0: return   # GW_OWNER: janela possuída não é um aplicativo à parte
  let n = GetWindowTextLengthW(h)
  if n <= 0: return
  var w = newSeq[uint16](n.int + 1)
  if GetWindowTextW(h, cast[ptr uint16](w[0].addr), n.int32 + 1) <= 0: return
  let titulo = $cast[WideCString](w[0].addr)
  if titulo.len == 0: return
  var pid: DWORD = 0
  discard GetWindowThreadProcessId(h, pid.addr)
  if pid == 0 or pid == GetCurrentProcessId(): return
  for a in appsJanelaAudio:
    if a.pid == pid: return
  appsJanelaAudio.add((pid: pid, titulo: titulo))

proc listarAplicativosAbertos(): seq[tuple[pid: DWORD, titulo: string]] =
  appsJanelaAudio.setLen(0)
  discard EnumWindows(visitarJanelaAudio, 0)
  appsJanelaAudio

var dlgAudioProcAntigo: WNDPROC
var dlgAudioPediuOk = false
var dlgAudioPediuCancela = false

proc procDlgAudio(hwnd: HWND, msg: UINT, wParam: WPARAM, lParam: LPARAM): LRESULT {.stdcall.} =
  ## O clique em OK/Cancelar chega aqui (o laço não vê o WM_COMMAND, que é enviado por dentro).
  if msg == WM_COMMAND:
    let id = (wParam and 0xFFFF).int
    if id == ID_DLG_AUDIO_GRAVAR:
      dlgAudioPediuOk = true
      discard PostMessageW(hwnd, WM_NULL, 0, 0)
      return 0
    if id == ID_DLG_AUDIO_CANCELAR:
      dlgAudioPediuCancela = true
      discard PostMessageW(hwnd, WM_NULL, 0, 0)
      return 0
  if dlgAudioProcAntigo != nil:
    return CallWindowProcW(dlgAudioProcAntigo, hwnd, msg, wParam, lParam)
  DefWindowProcW(hwnd, msg, wParam, lParam)

proc escolherAplicativosAudio() =
  ## Lista de aplicativos com janela visível. Espaço marca. Enter grava. Esc cancela.
  let apps = listarAplicativosAbertos()
  if apps.len == 0:
    falar(t("Nenhum aplicativo aberto para gravar.", "No open app to record.", "Ninguna aplicación abierta para grabar."))
    discard SetFocus(hwndBtnAudioPc)
    return
  let dlg = criarDialogoModal(hwndPai, t("Selecionar aplicativos para gravar", "Select apps to record", "Seleccionar aplicaciones para grabar"), 480, 420)
  if dlg == 0: return
  let fonte = fontePadraoDialogo(hFonteChat)
  let lst = criarControleDlg(dlg, "LISTBOX", "",
    WS_TABSTOP or WS_VSCROLL or LBS_MULTIPLESEL or LBS_NOTIFY or LBS_NOINTEGRALHEIGHT,
    12, 12, 440, 300, ID_DLG_AUDIO_LISTA, fonte, WS_EX_CLIENTEDGE)
  discard criarControleDlg(dlg, "BUTTON", t("Gravar selecionados", "Record selected", "Grabar seleccionadas"),
    WS_TABSTOP or BS_DEFPUSHBUTTON, 12, 328, 200, 36, ID_DLG_AUDIO_GRAVAR, fonte)
  discard criarControleDlg(dlg, "BUTTON", t("Cancelar", "Cancel", "Cancelar"),
    WS_TABSTOP or BS_PUSHBUTTON, 224, 328, 140, 36, ID_DLG_AUDIO_CANCELAR, fonte)
  definirNomeAcessivel(lst, t("Aplicativos abertos. Espaço marca ou desmarca.", "Open apps. Space checks or unchecks.", "Aplicaciones abiertas. Espacio marca o desmarca."))
  for a in apps: listaAdicionar(lst, a.titulo)
  discard SendMessageW(lst, 0x019E, 0, 0)   # LB_SETCARETINDEX
  dlgAudioPediuOk = false
  dlgAudioPediuCancela = false
  dlgAudioProcAntigo = cast[WNDPROC](SetWindowLongPtrW(dlg, -4, cast[LONG_PTR](procDlgAudio)))
  discard EnableWindow(hwndPai, FALSE)
  discard SetForegroundWindow(dlg)
  discard SetFocus(lst)
  falar(t("Selecionar aplicativos para gravar. ", "Select apps to record. ", "Seleccionar aplicaciones para grabar. ") & apps[0].titulo)

  var pids: seq[uint32]
  var confirmou = false
  var msg: MSG
  darTeclas(dlg)
  while IsWindow(dlg) != 0 and GetMessage(msg.addr, 0, 0, 0) > 0:
    traduzirTeclaAcesso(dlg, msg)
    if dlgAudioPediuCancela: break
    if dlgAudioPediuOk:
      confirmou = true
      break
    if msg.message == WM_KEYDOWN or msg.message == WM_SYSKEYDOWN:
      if msg.wParam == VK_ESCAPE or (msg.message == WM_SYSKEYDOWN and msg.wParam == VK_F4): break
      let idf = GetDlgCtrlID(GetFocus())
      if msg.wParam == VK_RETURN and (msg.lParam and (1 shl 30)) == 0 and idf != ID_DLG_AUDIO_CANCELAR:
        confirmou = true
        break
    if IsDialogMessageW(dlg, msg.addr) != 0:
      if msg.message == WM_KEYDOWN and msg.wParam == VK_SPACE and not leitorDeTelaAtivo():
        let i = SendMessageW(lst, 0x019F, 0, 0).int   # LB_GETCARETINDEX
        if i >= 0 and i < apps.len:
          let marcado = SendMessageW(lst, 0x0187, i.WPARAM, 0) > 0   # LB_GETSEL
          falar(apps[i].titulo & (if marcado: t(", marcado", ", checked", ", marcado") else: t(", desmarcado", ", unchecked", ", desmarcado")))
      continue
    discard TranslateMessage(msg.addr)
    discard DispatchMessage(msg.addr)

  if confirmou:
    for i in 0 ..< apps.len:
      if SendMessageW(lst, 0x0187, i.WPARAM, 0) > 0:
        pids.add(uint32(apps[i].pid))
    # O item em foco conta, mesmo sem Espaço: é o aplicativo que a pessoa escolheu.
    if pids.len == 0:
      let i = SendMessageW(lst, 0x019F, 0, 0).int
      if i >= 0 and i < apps.len: pids.add(uint32(apps[i].pid))
  if dlgAudioProcAntigo != nil and IsWindow(dlg) != 0:
    discard SetWindowLongPtrW(dlg, -4, cast[LONG_PTR](dlgAudioProcAntigo))
    dlgAudioProcAntigo = nil
  discard EnableWindow(hwndPai, TRUE)
  if IsWindow(dlg) != 0: discard DestroyWindow(dlg)
  discard SetForegroundWindow(hwndPai)
  nomeBotaoAudioPc(false)
  if not confirmou:
    discard SetFocus(hwndBtnAudioPc)
    falar(t("Recolhido.", "Collapsed.", "Contraído."))
    return
  if pids.len == 0:
    discard SetFocus(hwndBtnAudioPc)
    falar(t("Nenhum aplicativo marcado. Recolhido.", "No app checked. Collapsed.", "Ninguna aplicación marcada. Contraído."))
    return
  if chatAbertoId.len == 0 or bloqueadoSomenteLeitura() or estadoVoz != 0:
    discard SetFocus(hwndBtnAudioPc)
    falar(t("Já existe uma gravação em andamento.", "A recording is already in progress.", "Ya hay una grabación en curso."))
    return
  let gravou = iniciarGravacaoAplicativos(pids, incluirMinhaVozAudioPc)
  if gravou:
    estadoVoz = 1
    atualizarMinhaPresenca()
    atualizarBarraVoz()
    discard SetFocus(hwndBtnEnviar)
    falar(t("Enviar disponível.", "Send is available.", "Enviar disponible."))
  else:
    discard SetFocus(hwndBtnAudioPc)

proc abrirMenuAudioComputador*() =
  ## Enter, Espaço ou Ctrl+Shift+R neste botão: abre o menu. Não inicia a gravação.
  if hwndBtnAudioPc == 0: return
  if chatAbertoId.len == 0:
    falar(t("Abra uma conversa primeiro.", "Open a chat first.", "Abre un chat primero."))
    return
  if bloqueadoSomenteLeitura(): return
  nomeBotaoAudioPc(true)
  falar(t("Expandido.", "Expanded.", "Expandido."))
  let hMenu = CreatePopupMenu()
  discard AppendMenuW(hMenu, MF_STRING, ID_MENU_AUDIO_SISTEMA.UINT_PTR, t("Gravar todo o áudio do sistema", "Record all system audio", "Grabar todo el audio del sistema"))
  discard AppendMenuW(hMenu, MF_STRING, ID_MENU_AUDIO_APPS.UINT_PTR, t("Selecionar aplicativos para gravar", "Select apps to record", "Seleccionar aplicaciones para grabar"))
  discard AppendMenuW(hMenu, MF_SEPARATOR, 0, "")
  let marcaVoz = UINT(MF_STRING) or UINT(if incluirMinhaVozAudioPc: MF_CHECKED else: MF_UNCHECKED)
  discard AppendMenuW(hMenu, marcaVoz, ID_MENU_AUDIO_VOZ.UINT_PTR, t("Incluir minha voz", "Include my voice", "Incluir mi voz"))
  let cmd = mostrarPopup(hwndPai, hMenu, hwndBtnAudioPc, semVolta = true)
  nomeBotaoAudioPc(false)
  case cmd
  of ID_MENU_AUDIO_VOZ:
    incluirMinhaVozAudioPc = not incluirMinhaVozAudioPc
    falar(if incluirMinhaVozAudioPc: t("Minha voz incluída.", "My voice is included.", "Mi voz incluida.") else: t("Só o áudio do computador, sem a sua voz.", "Only the computer audio, without your voice.", "Solo el audio del ordenador, sin tu voz."))
    discard SetFocus(hwndBtnAudioPc)
  of ID_MENU_AUDIO_SISTEMA:
    comecarGravacaoComputador()
  of ID_MENU_AUDIO_APPS:
    escolherAplicativosAudio()
  else:
    falar(t("Recolhido.", "Collapsed.", "Contraído."))
    discard SetFocus(hwndBtnAudioPc)
