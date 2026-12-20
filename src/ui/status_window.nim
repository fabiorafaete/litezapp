## Status window: creation, window messages and keyboard.
import winim/lean
import accessibility, audio, i18n, key_press, message_popup, shortcut_rules, status_playback, web_video, winutil, wppapi
import status_actions, status_controls, status_data, status_host, status_player, status_reply, status_video,
  status_webvideo
from app_log import registrarExcecao

proc handleStatusCommand(hwnd: HWND, id, code: int): bool =
  ## WM_COMMAND: buttons, list and reply field. false = not handled here.
  if id == ID_STATUS_RESP_EDIT and code == 0x0300:   # EN_CHANGE: Enviar só com texto
    atualizarControlesVozStatus()
    return true
  if id == ID_STATUS_LISTA and code == LBN_SELCHANGE_STATUS:
    atualizarDetalheStatus()
    atualizarBotoesPlayerStatus()
    return true
  if id == ID_STATUS_LISTA and code == LBN_DBLCLK_STATUS:
    abrirStatusDoGrupo(SendMessageW(hwndListaStatus, LB_GETCURSEL_STATUS, 0, 0).int)
    return true
  if id == ID_STATUS_LISTA and code == LBN_SETFOCUS_STATUS:
    # O foco volta pra lista (Shift+Tab a partir dos botões): acompanha o
    # contato que está realmente tocando agora, caso a reprodução tenha avançado para outro.
    if statusGrupoAtual >= 0 and statusGrupoAtual < gruposStatus.len and
       SendMessageW(hwndListaStatus, LB_GETCURSEL_STATUS, 0, 0).int != statusGrupoAtual:
      discard SendMessageW(hwndListaStatus, LB_SETCURSEL_STATUS, statusGrupoAtual.WPARAM, 0)
      atualizarTextoReproduzir()
    return true
  if id == ID_STATUS_ANTERIOR:
    voltarStatus()
    return true
  if id == ID_STATUS_PAUSAR:
    alternarPausaStatus()
    return true
  if id == ID_STATUS_PROXIMO:
    avancarStatus()
    return true
  if id == ID_STATUS_VISTOS:
    consultarQuemViuStatusAtual()
    return true
  if id == ID_STATUS_EXCLUIR:
    excluirMeuStatusAtual()
    return true
  if id == ID_STATUS_RESPONDER:
    abrirBarraRespostaStatus()
    return true
  if id == ID_STATUS_CURTIR:
    alternarCurtirStatusAtual()
    return true
  if id == ID_STATUS_RESP_EMOJIS:
    abrirSeletorEmojisStatus()
    return true
  if id == ID_STATUS_RESP_VOZ:
    alternarGravacaoStatus()
    return true
  if id == ID_STATUS_RESP_REPROD:
    reproduzirPreviaStatus()
    return true
  if id == ID_STATUS_RESP_ENVIAR:
    enviarRespostaStatusAtual()
    return true
  if id == ID_STATUS_RESP_CANCELAR:
    cancelarOuDescartarRespostaStatus()
    return true
  if id == ID_STATUS_FECHAR:
    discard DestroyWindow(hwnd)
    return true
  false

proc releaseStatusWindow() =
  ## WM_DESTROY: stops everything, forgets the window and gives the focus back to the main window.
  descartarVozStatus(atualizarUi = false)
  pararVideoWebStatus()
  hwndPainelVideoStatus = 0
  pararMidiaStatus()
  destroyVideo()
  limparCacheStatus()
  forgetStatusControls()
  resetReplyState()
  carregandoStatus = false
  statusGrupoAtual = -1
  statusIdxAtual = -1
  statusGrupoVeioDeRecentes = false
  filaRecentesSessao.setLen(0)
  posFilaRecentesSessao = -1
  chatScreen.windowClosed()

proc wndProcStatus(hwnd: HWND, msg: UINT, wParam: WPARAM, lParam: LPARAM): LRESULT {.stdcall.} =
  try:
    case msg
    of WM_SIZE:
      posicionarControlesStatus(hwnd)
      return 0
    of WM_COMMAND:
      let id = (wParam and 0xFFFF).int
      let code = ((wParam shr 16) and 0xFFFF).int
      if handleStatusCommand(hwnd, id, code): return 0
    of WM_HSCROLL:
      if lParam != 0 and cast[HWND](lParam) == hwndTrackVolumeStatus:
        let pos = SendMessageW(hwndTrackVolumeStatus, TBM_GETPOS_STATUS, 0, 0).int
        let v = definirVolumeReproducao(pos)
        mpvDefinirVolume(v)
        if videoWebNoStatus(): definirVolumeVideoWebStatus(v)
        falar(t("Volume ", "Volume ", "Volumen ") & $v & "%")
        return 0
    of WM_VKEYTOITEM:
      # A lista envia esta mensagem quando recebe teclas, pois usa LBS_WANTKEYBOARDINPUT.
      if (wParam.int and 0xFFFF) == VK_RETURN:
        abrirStatusDoGrupo(SendMessageW(hwndListaStatus, LB_GETCURSEL_STATUS, 0, 0).int)
        return -2 # consome Enter para não mover o foco nem ativar outro controle
      return -1
    of WM_KEYDOWN:
      if wParam == VK_ESCAPE:
        if statusRespAberta: fecharBarraRespostaStatus(true)
        else: discard DestroyWindow(hwnd)
        return 0
    of WM_SETFOCUS:
      if statusGrupoAtual >= 0 and hwndCanvasStatus != 0 and IsWindowVisible(hwndCanvasStatus) != 0:
        discard SetFocus(hwndCanvasStatus)
      elif hwndListaStatus != 0 and IsWindowEnabled(hwndListaStatus) != 0 and
         IsWindowVisible(hwndListaStatus) != 0:
        discard SetFocus(hwndListaStatus)
      return 0
    of WM_VIDEO_WEB:
      aoEventoVideoWebStatus()
      return 0
    of WM_CLOSE:
      discard DestroyWindow(hwnd)
      return 0
    of WM_DESTROY:
      releaseStatusWindow()
      return 0
    else: discard
    DefWindowProcW(hwnd, msg, wParam, lParam)
  except Exception:
    registrarExcecao("Erro na janela de Status")
    return DefWindowProcW(hwnd, msg, wParam, lParam)

type
  StatusKey = object
    ## A key press in the Status window and the state read once, when it arrived.
    wParam: WPARAM
    focus: HWND
    inText, inReply: bool   ## focus in the text of the Status / in the reply field
    ctrl, shift, alt: bool
    repeated: bool          ## automatic repetition (key held down)

proc asks(key: StatusKey, a: ShortcutAction): bool = asks(a, key.wParam, key.ctrl, key.alt, key.shift)

proc plain(key: StatusKey): bool = not key.ctrl and not key.alt

proc isStatusCommand(key: StatusKey): bool =
  for a in ShortcutAction:
    if plStatus in placesOf(a) and key.asks(a): return true

proc swallowStatusChar(msg: ptr MSG, key: StatusKey): bool =
  ## Characters of keys that the handlers below already take.
  if key.alt and (key.wParam == ord('r').WPARAM or key.wParam == ord('R').WPARAM or
                  key.wParam == ord('v').WPARAM or key.wParam == ord('V').WPARAM):
    return true
  if key.inReply and msg.message == WM_CHAR and key.wParam == VK_RETURN.WPARAM and not key.shift:
    return true
  if not key.inReply and not statusRespAberta and not key.ctrl and not key.alt and not key.shift and
     statusGrupoAtual >= 0 and not meuStatusAtivo() and
     (key.wParam in ord('1').WPARAM .. ord('8').WPARAM or
      key.wParam == ord('r').WPARAM or key.wParam == ord('R').WPARAM or
      key.wParam == ord('l').WPARAM or key.wParam == ord('L').WPARAM or
      (key.wParam == VK_RETURN.WPARAM and key.focus != hwndListaStatus and
       key.focus notin [hwndBtnStatusAnterior, hwndBtnStatusPausar,
                       hwndBtnStatusProximo, hwndBtnStatusVistos, hwndBtnStatusExcluir,
                       hwndBtnStatusResponder, hwndBtnStatusCurtir, hwndFecharStatus])):
    return true
  false

proc handleCancelAndPauseKeys(key: StatusKey): bool =
  ## Esc cancels the reply or closes the window; Space pauses the recording.
  if key.wParam == VK_ESCAPE:
    if statusVozEstado != 0:
      cancelarOuDescartarRespostaStatus()
    elif statusRespAberta:
      fecharBarraRespostaStatus(true)
    else:
      fecharJanelaStatus()
    return true
  if statusVozEstado == 1 and key.wParam == VK_SPACE and not key.ctrl and not key.alt:
    if not key.repeated: discard alternarPausaGravacao()
    return true
  false

proc handleReplyFieldKey(key: StatusKey): bool =
  ## Enter sends the reply; Ctrl+A selects it.
  if key.wParam == VK_RETURN and not key.shift and not key.ctrl and not key.alt:
    if not key.repeated: enviarRespostaStatusAtual()
    return true
  if key.wParam == ord('A').WPARAM and key.ctrl and not key.alt and not key.shift:
    discard SendMessageW(hwndEditRespStatus, EM_SETSEL, 0, -1)
    return true
  false

proc handleButtonAndDeleteKeys(key: StatusKey): bool =
  ## Enter and Space press the focused button (once, however long the key is held); Delete removes my Status.
  if key.wParam in [VK_RETURN.WPARAM, VK_SPACE.WPARAM] and not key.ctrl and not key.alt and
     key.focus in [hwndBtnStatusAnterior, hwndBtnStatusPausar,
                   hwndBtnStatusProximo, hwndBtnStatusVistos, hwndBtnStatusExcluir,
                   hwndBtnStatusResponder, hwndBtnStatusCurtir, hwndBtnRespEmojisStatus, hwndBtnRespVozStatus,
                   hwndBtnRespReprodStatus, hwndBtnRespEnviarStatus, hwndBtnRespCancelarStatus,
                   hwndFecharStatus]:
    if not key.repeated: discard SendMessageW(key.focus, BM_CLICK, 0, 0)
    return true
  if key.wParam == VK_DELETE.WPARAM and not key.repeated and not key.ctrl and not key.alt and not key.shift and
     not key.inText and meuStatusAtivo():
    excluirMeuStatusAtual()
    return true
  false

proc handleReactAndViewersKeys(key: StatusKey): bool =
  ## Chooses a reaction; shows who viewed my Status.
  if key.asks(saStatusReact) and not key.repeated and not meuStatusAtivo():
    if statusGrupoAtual < 0:
      falar(t("Reproduza o status de um contato para reagir.", "Play someone's status to react.", "Reproduce el estado de un contacto para reaccionar."))
    else:
      let focoAnt = key.focus
      var emojiEsc = ""
      let escolheu = escolherReacaoRapida(hwndJanelaStatus, true, emojiEsc)
      if focoAnt != 0 and IsWindow(focoAnt) != 0 and IsWindowVisible(focoAnt) != 0:
        discard SetFocus(focoAnt)
      if escolheu:
        reagirStatusAtualCom(emojiEsc)
    return true
  if key.asks(saStatusViewers) and not key.repeated and meuStatusAtivo():
    consultarQuemViuStatusAtual()
    return true
  false

proc moveStatusFocus(foco: HWND, shiftOn: bool) =
  ## Tab and Shift+Tab: the order changes when the Status on screen is mine.
  let focoAtual =
    if hwndCanvasStatus != 0 and GetParent(foco) == hwndCanvasStatus: hwndCanvasStatus
    else: foco
  var visiveis: seq[HWND]
  let ordem =
    if meuStatusAtivo():
      @[
        hwndBtnStatusVistos,
        hwndBtnStatusExcluir,
        hwndBtnStatusAnterior,
        hwndBtnStatusProximo,
        hwndFecharStatus,
        hwndListaStatus,
        hwndCanvasStatus,
        hwndEditTextoStatus,
        hwndBtnStatusPausar,
        hwndTrackVolumeStatus
      ]
    else:
      @[
        hwndListaStatus,
        hwndCanvasStatus,
        hwndEditTextoStatus,
        hwndEditRespStatus,
        hwndBtnRespEmojisStatus,
        hwndBtnRespVozStatus,
        hwndBtnRespReprodStatus,
        hwndBtnRespEnviarStatus,
        hwndBtnRespCancelarStatus,
        hwndBtnStatusResponder,
        hwndBtnStatusCurtir,
        hwndBtnStatusAnterior,
        hwndBtnStatusPausar,
        hwndBtnStatusProximo,
        hwndTrackVolumeStatus,
        hwndFecharStatus
      ]
  for h in ordem:
    if h != 0 and IsWindowVisible(h) != 0 and IsWindowEnabled(h) != 0:
      visiveis.add h
  if visiveis.len > 0:
    let pos = visiveis.find(focoAtual)
    let prox =
      if pos < 0: 0
      elif shiftOn: (pos - 1 + visiveis.len) mod visiveis.len
      else: (pos + 1) mod visiveis.len
    discard SetFocus(visiveis[prox])

proc handleCtrlKeys(key: StatusKey): bool =
  ## Ctrl+A and Ctrl+arrows (previous and next Status).
  if key.wParam == ord('A').WPARAM and not key.shift and key.inText:
    discard SendMessageW(hwndEditTextoStatus, EM_SETSEL, 0, -1)
    return true
  if key.wParam == VK_RIGHT.WPARAM and not key.inText:
    avancarStatus()
    return true
  if key.wParam == VK_LEFT.WPARAM and not key.inText:
    voltarStatus()
    return true
  false

proc handleLikeAndReactionKeys(key: StatusKey): bool =
  ## Likes, or sends one of the quick reactions.
  if key.asks(saStatusLike):
    if not key.repeated: alternarCurtirStatusAtual()
    return true
  for i in 0 .. min(REACOES_STATUS.high, REACTIONS.high):
    if key.asks(REACTIONS[i]):
      if not key.repeated: reagirStatusAtualCom(REACOES_STATUS[i])
      return true
  false

proc handleViewerCommands(key: StatusKey): bool =
  ## Reply, reading, time of the video, next and previous Status.
  if key.asks(saSayPosition) and not statusRespAberta and videoWebNoStatus() and
     (key.focus == hwndCanvasStatus or key.focus == hwndListaStatus):
    if not key.repeated: falarTempoVideoWebStatus()
    return true
  if key.asks(saStatusReply) and not key.repeated:
    if statusGrupoAtual >= 0 and not meuStatusAtivo() and not statusRespAberta:
      abrirBarraRespostaStatus()
    else:
      repetirLeituraStatus()
    return true
  if key.asks(saStatusLike):
    repetirLeituraStatus()
    return true
  if key.asks(saStatusPrevious):
    voltarStatus()
    return true
  if key.asks(saStatusNext):
    avancarStatus()
    return true
  false

proc handlePlaybackKeys(key: StatusKey): bool =
  ## Arrows, Enter, Space, Page Up and Page Down.
  if key.wParam in [VK_RIGHT.WPARAM, VK_LEFT.WPARAM] and
     (key.focus == hwndCanvasStatus or ((playerTemMidiaTemporal() or videoWebNoStatus()) and key.focus == hwndListaStatus)):
    if videoWebNoStatus():
      saltarVideoWebStatus(if key.wParam == VK_RIGHT.WPARAM: 5 else: -5)
    elif playerTemMidiaTemporal():
      discard buscarPlayerStatus(if key.wParam == VK_RIGHT.WPARAM: 5.0 else: -5.0)
    return true
  if not key.shift and key.wParam in [VK_UP.WPARAM, VK_DOWN.WPARAM] and key.focus == hwndCanvasStatus:
    if playerTemMidiaTemporal() or videoWebNoStatus():
      discard ajustarVolumeComFala(if key.wParam == VK_UP.WPARAM: 5 else: -5)
    return true
  if key.wParam == VK_RETURN and not key.shift and not key.ctrl and not key.alt and not key.repeated and
     not statusRespAberta and statusGrupoAtual >= 0 and not meuStatusAtivo() and
     key.focus != hwndListaStatus:
    abrirBarraRespostaStatus()
    return true
  if not key.inText and key.wParam == VK_SPACE.WPARAM and
     key.focus notin [hwndBtnStatusAnterior, hwndBtnStatusProximo,
                       hwndBtnStatusVistos, hwndBtnStatusExcluir, hwndBtnStatusResponder, hwndFecharStatus]:
    if not key.repeated: alternarPausaStatus()
    return true
  if not key.inText:
    if key.wParam == VK_PRIOR.WPARAM:
      voltarStatus()
      return true
    if key.wParam == VK_NEXT.WPARAM:
      avancarStatus()
      return true
  false

proc processarMensagemStatus*(msg: ptr MSG): bool =
  if hwndJanelaStatus == 0: return false
  let foco = GetFocus()
  let key = StatusKey(
    wParam: msg.wParam,
    focus: foco,
    inText: hwndEditTextoStatus != 0 and foco == hwndEditTextoStatus,
    inReply: hwndEditRespStatus != 0 and foco == hwndEditRespStatus,
    ctrl: (GetKeyState(VK_CONTROL) and 0x8000) != 0,
    shift: (GetKeyState(VK_SHIFT) and 0x8000) != 0,
    alt: (GetKeyState(VK_MENU) and 0x8000) != 0,
    repeated: (msg.lParam and (1 shl 30)) != 0)

  if msg.message in [WM_CHAR.UINT, WM_SYSCHAR.UINT]:
    if swallowStatusChar(msg, key): return true
    return IsDialogMessage(hwndJanelaStatus, msg) != 0

  if msg.message in [WM_KEYDOWN.UINT, WM_SYSKEYDOWN.UINT]:
    let typing = key.inText or key.inReply
    if handleCancelAndPauseKeys(key): return true
    if key.inReply:
      if handleReplyFieldKey(key): return true
      # Typing: the field gets everything else, except the voice reply and Tab.
      if not key.asks(saRecordVoice) and key.wParam != VK_TAB:
        return false
    if handleButtonAndDeleteKeys(key): return true
    if not (typing and key.plain) and handleReactAndViewersKeys(key): return true
    if key.asks(saRecordVoice) and not key.repeated and not meuStatusAtivo() and statusGrupoAtual >= 0:
      atalhoGravacaoStatus()
      return true
    if key.wParam == VK_TAB.WPARAM and not key.ctrl and not key.alt:
      moveStatusFocus(foco, key.shift)
      return true
    if key.ctrl and not key.alt and handleCtrlKeys(key): return true
    if not typing and not statusRespAberta and statusGrupoAtual >= 0 and not meuStatusAtivo():
      if handleLikeAndReactionKeys(key): return true
    if not typing and handleViewerCommands(key): return true
    if not key.alt and handlePlaybackKeys(key): return true
    if key.repeated and not typing and key.isStatusCommand: return true     # held down: no character to beep
  IsDialogMessage(hwndJanelaStatus, msg) != 0

proc createViewerControls(inst: HINSTANCE) =
  ## List, Status picture, its text and the playback controls.
  hwndBarraStatus = CreateWindowExW(0, "msctls_progress32", "",
    WS_CHILD or PBS_MARQUEE_STATUS, 12, 12, 876, 22, hwndJanelaStatus, cast[HMENU](ID_STATUS_BARRA), inst, nil)
  hwndListaStatus = CreateWindowExW(WS_EX_CLIENTEDGE, "LISTBOX", "",
    WS_CHILD or WS_VISIBLE or WS_TABSTOP or WS_VSCROLL or LBS_NOTIFY or LBS_NOINTEGRALHEIGHT or LBS_WANTKEYBOARDINPUT,
    12, 12, 290, 540, hwndJanelaStatus, cast[HMENU](ID_STATUS_LISTA), inst, nil)
  definirNomeAcessivel(hwndBarraStatus, t("Carregando status", "Loading status", "Cargando estados"))
  definirNomeAcessivel(hwndListaStatus, t("Contatos com status", "Contacts with status", "Contactos con estado"))
  hwndCanvasStatus = criarCanvasStatus(hwndJanelaStatus, inst, 314, 12, 560, 440, ID_STATUS_DETALHE)
  # Saída do vídeo de link (WebView2): filha do quadro, sem WS_TABSTOP; o player a desabilita, então nunca
  # recebe foco nem teclas. Oculta; só aparece enquanto o vídeo de link de um Status de texto toca.
  if hwndCanvasStatus != 0:
    hwndPainelVideoStatus = CreateWindowExW(0, "STATIC", "",
      WS_CHILD or WS_CLIPSIBLINGS or WS_CLIPCHILDREN or SS_BLACKRECT, 0, 34, 1, 1, hwndCanvasStatus, 0, inst, nil)
  hwndLblTextoStatus = CreateWindowExW(0, "STATIC", t("Texto do status", "Status text", "Texto del estado"),
    WS_CHILD or SS_LEFT, 314, 356, 560, 18, hwndJanelaStatus, 0, inst, nil)
  hwndEditTextoStatus = CreateWindowExW(WS_EX_CLIENTEDGE, "EDIT", "",
    WS_CHILD or WS_TABSTOP or WS_VSCROLL or WS_HSCROLL or ES_MULTILINE or ES_READONLY or ES_AUTOVSCROLL or ES_AUTOHSCROLL,
    314, 376, 560, 76, hwndJanelaStatus, cast[HMENU](ID_STATUS_TEXTO), inst, nil)
  discard EnableWindow(hwndEditTextoStatus, FALSE)
  hwndBtnStatusAnterior = CreateWindowExW(0, "BUTTON", t("Anterior", "Previous", "Anterior"),
    WS_CHILD or WS_VISIBLE or WS_TABSTOP, 314, 500, 110, 30, hwndJanelaStatus, cast[HMENU](ID_STATUS_ANTERIOR), inst, nil)
  hwndBtnStatusPausar = CreateWindowExW(0, "BUTTON", t("Reproduzir", "Play", "Reproducir"),
    WS_CHILD or WS_VISIBLE or WS_TABSTOP, 432, 500, 110, 30, hwndJanelaStatus, cast[HMENU](ID_STATUS_PAUSAR), inst, nil)
  hwndBtnStatusProximo = CreateWindowExW(0, "BUTTON", t("Próximo", "Next", "Siguiente"),
    WS_CHILD or WS_VISIBLE or WS_TABSTOP, 550, 500, 110, 30, hwndJanelaStatus, cast[HMENU](ID_STATUS_PROXIMO), inst, nil)
  hwndLblVolumeStatus = CreateWindowExW(0, "STATIC", t("Volume", "Volume", "Volumen"),
    WS_CHILD or WS_VISIBLE or SS_LEFT, 668, 505, 70, 20, hwndJanelaStatus, 0, inst, nil)
  hwndTrackVolumeStatus = CreateWindowExW(0, "msctls_trackbar32", "",
    WS_CHILD or WS_VISIBLE or WS_TABSTOP or TBS_HORZ_STATUS or TBS_AUTOTICKS_STATUS,
    742, 500, 130, 30, hwndJanelaStatus, cast[HMENU](ID_STATUS_VOLUME), inst, nil)
  discard SendMessageW(hwndTrackVolumeStatus, TBM_SETRANGE_STATUS, 1, (0'i32 or (100'i32 shl 16)).LPARAM)
  discard SendMessageW(hwndTrackVolumeStatus, TBM_SETPOS_STATUS, 1, volumeReproducao.LPARAM)
  desligarVisualStyles(hwndTrackVolumeStatus)

proc createReplyControls(inst: HINSTANCE) =
  ## Actions on the Status and the reply bar, which starts hidden.
  hwndBtnStatusVistos = CreateWindowExW(0, "BUTTON", t("Ver quem viu", "See who viewed", "Ver quién lo vio"),
    WS_CHILD or WS_TABSTOP, 314, 564, 180, 30, hwndJanelaStatus, cast[HMENU](ID_STATUS_VISTOS), inst, nil)
  hwndBtnStatusExcluir = CreateWindowExW(0, "BUTTON", t("Excluir status", "Delete status", "Eliminar estado"),
    WS_CHILD or WS_TABSTOP, 502, 564, 160, 30, hwndJanelaStatus, cast[HMENU](ID_STATUS_EXCLUIR), inst, nil)
  hwndBtnStatusResponder = CreateWindowExW(0, "BUTTON", t("Responder", "Reply", "Responder"),
    WS_CHILD or WS_TABSTOP, 314, 564, 130, 30, hwndJanelaStatus, cast[HMENU](ID_STATUS_RESPONDER), inst, nil)
  hwndBtnStatusCurtir = CreateWindowExW(0, "BUTTON", t("Curtir ❤️", "Like ❤️", "Me gusta ❤️"),
    WS_CHILD or WS_TABSTOP, 452, 564, 130, 30, hwndJanelaStatus, cast[HMENU](ID_STATUS_CURTIR), inst, nil)
  hwndLblRespStatus = CreateWindowExW(0, "STATIC", t("Resposta", "Reply", "Respuesta"),
    WS_CHILD or SS_LEFT, 314, 370, 560, 18, hwndJanelaStatus, 0, inst, nil)
  hwndEditRespStatus = CreateWindowExW(WS_EX_CLIENTEDGE, "EDIT", "",
    WS_CHILD or WS_TABSTOP or WS_VSCROLL or ES_MULTILINE or ES_AUTOVSCROLL or ES_AUTOHSCROLL or ES_WANTRETURN,
    314, 390, 560, 52, hwndJanelaStatus, cast[HMENU](ID_STATUS_RESP_EDIT), inst, nil)
  hwndBtnRespEmojisStatus = CreateWindowExW(0, "BUTTON", t("Emojis", "Emojis", "Emojis"),
    WS_CHILD or WS_TABSTOP, 314, 446, 90, 30, hwndJanelaStatus, cast[HMENU](ID_STATUS_RESP_EMOJIS), inst, nil)
  hwndBtnRespVozStatus = CreateWindowExW(0, "BUTTON", t("Mensagem de voz", "Voice message", "Mensaje de voz"),
    WS_CHILD or WS_TABSTOP, 412, 446, 140, 30, hwndJanelaStatus, cast[HMENU](ID_STATUS_RESP_VOZ), inst, nil)
  hwndBtnRespReprodStatus = CreateWindowExW(0, "BUTTON", t("Reproduzir gravação", "Play recording", "Reproducir grabación"),
    WS_CHILD or WS_TABSTOP, 314, 446, 160, 30, hwndJanelaStatus, cast[HMENU](ID_STATUS_RESP_REPROD), inst, nil)
  hwndBtnRespEnviarStatus = CreateWindowExW(0, "BUTTON", t("Enviar", "Send", "Enviar"),
    WS_CHILD or WS_TABSTOP, 560, 446, 96, 30, hwndJanelaStatus, cast[HMENU](ID_STATUS_RESP_ENVIAR), inst, nil)
  hwndBtnRespCancelarStatus = CreateWindowExW(0, "BUTTON", t("Cancelar", "Cancel", "Cancelar"),
    WS_CHILD or WS_TABSTOP, 664, 446, 96, 30, hwndJanelaStatus, cast[HMENU](ID_STATUS_RESP_CANCELAR), inst, nil)
  for h in [hwndLblRespStatus, hwndEditRespStatus, hwndBtnRespEmojisStatus,
            hwndBtnRespVozStatus, hwndBtnRespReprodStatus,
            hwndBtnRespEnviarStatus, hwndBtnRespCancelarStatus]:
    discard EnableWindow(h, FALSE)

proc mostrarJanelaStatus(pai: HWND, focarLista = true) =
  if hwndJanelaStatus != 0:
    discard SetForegroundWindow(hwndJanelaStatus)
    return
  cbMarcarVisto = proc (chatId, messageId: string) =
    marcarStatusItemVisto(messageId)
    if chatId.len > 0 and messageId.len > 0:
      enviarComando(CMD_MARCAR_STATUS_VISTO, chatId & SEP_CAMPO & messageId)
  cbFimMidia = proc () = avancarStatus()
  cbEstadoMudou = proc () = atualizarBotoesPlayerStatus()

  let inst = GetModuleHandle(nil)
  let nomeClasse = "LiteZappStatusView"
  var wc = WNDCLASSW(lpfnWndProc: wndProcStatus, hInstance: inst,
    lpszClassName: nomeClasse, hCursor: LoadCursor(0, IDC_ARROW),
    hbrBackground: cast[HBRUSH](COLOR_WINDOW + 1))
  discard RegisterClassW(wc.addr)
  hwndJanelaStatus = CreateWindowExW(WS_EX_APPWINDOW or WS_EX_CONTROLPARENT, nomeClasse, t("Status do WhatsApp", "WhatsApp status", "Estados de WhatsApp"),
    WS_OVERLAPPEDWINDOW or WS_VISIBLE, CW_USEDEFAULT, CW_USEDEFAULT, 900, 620,
    pai, 0, inst, nil)
  if hwndJanelaStatus == 0: return
  createViewerControls(inst)
  createReplyControls(inst)
  resetReplyState()
  hwndFecharStatus = CreateWindowExW(0, "BUTTON", t("Fechar", "Close", "Cerrar"),
    WS_CHILD or WS_VISIBLE or WS_TABSTOP,
    754, 564, 120, 30, hwndJanelaStatus, cast[HMENU](ID_STATUS_FECHAR), inst, nil)
  discard SendMessageW(hwndListaStatus, WM_SETFONT, cast[WPARAM](GetStockObject(DEFAULT_GUI_FONT)), TRUE)
  for h in [hwndLblTextoStatus, hwndEditTextoStatus, hwndBtnStatusAnterior,
            hwndBtnStatusPausar, hwndBtnStatusProximo, hwndBtnStatusVistos, hwndBtnStatusExcluir,
            hwndBtnStatusResponder, hwndBtnStatusCurtir, hwndLblRespStatus, hwndEditRespStatus,
            hwndBtnRespEmojisStatus, hwndBtnRespVozStatus, hwndBtnRespReprodStatus,
            hwndBtnRespEnviarStatus, hwndBtnRespCancelarStatus,
            hwndLblVolumeStatus, hwndFecharStatus]:
    discard SendMessageW(h, WM_SETFONT, cast[WPARAM](GetStockObject(DEFAULT_GUI_FONT)), TRUE)
  discard SendMessageW(hwndJanelaStatus, WM_SIZE, 0, 0)
  atualizarBotoesPlayerStatus()
  discard ShowWindow(hwndJanelaStatus, SW_SHOW)
  discard UpdateWindow(hwndJanelaStatus)
  if focarLista:
    discard SetFocus(hwndListaStatus)

proc abrirJanelaStatusComGrupo*(pai: HWND, grupoIx: int) =
  ## Abre a janela de Status diretamente no contato escolhido da lista principal.
  let temGrupo = grupoIx >= 0 and grupoIx < gruposStatus.len
  mostrarJanelaStatus(pai, focarLista = not temGrupo)
  if hwndJanelaStatus == 0: return
  mostrarCarregandoStatus(carregandoStatus)
  renderizarListaStatus(false)
  if temGrupo:
    discard SendMessageW(hwndListaStatus, LB_SETCURSEL_STATUS, grupoIx.WPARAM, 0)
    discard SendMessageW(hwndListaStatus, LB_SETCARETINDEX, grupoIx.WPARAM, 0)
    abrirStatusDoGrupo(grupoIx)
  else:
    atualizarDetalheStatus()
