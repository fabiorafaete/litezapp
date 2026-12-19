## Status window: creation, window messages and keyboard.
import winim/lean
import acessibilidade, audio, i18n, msgmenu, statusplayer, videoweb, winutil, wppapi
import status_actions, status_controls, status_data, status_host, status_player, status_reply, status_webvideo
from registro import registrarExcecao

proc wndProcStatus(hwnd: HWND, msg: UINT, wParam: WPARAM, lParam: LPARAM): LRESULT {.stdcall.} =
  try:
    case msg
    of WM_SIZE:
      posicionarControlesStatus(hwnd)
      return 0
    of WM_COMMAND:
      let id = (wParam and 0xFFFF).int
      let code = ((wParam shr 16) and 0xFFFF).int
      if id == ID_STATUS_RESP_EDIT and code == 0x0300:   # EN_CHANGE: Enviar só com texto
        atualizarControlesVozStatus()
        return 0
      if id == ID_STATUS_LISTA and code == LBN_SELCHANGE_STATUS:
        atualizarDetalheStatus()
        atualizarBotoesPlayerStatus()
        return 0
      if id == ID_STATUS_LISTA and code == LBN_DBLCLK_STATUS:
        abrirStatusDoGrupo(SendMessageW(hwndListaStatus, LB_GETCURSEL_STATUS, 0, 0).int)
        return 0
      if id == ID_STATUS_LISTA and code == LBN_SETFOCUS_STATUS:
        # O foco volta pra lista (Shift+Tab a partir dos botões): acompanha o
        # contato que está realmente tocando agora, caso a reprodução tenha avançado para outro.
        if statusGrupoAtual >= 0 and statusGrupoAtual < gruposStatus.len and
           SendMessageW(hwndListaStatus, LB_GETCURSEL_STATUS, 0, 0).int != statusGrupoAtual:
          discard SendMessageW(hwndListaStatus, LB_SETCURSEL_STATUS, statusGrupoAtual.WPARAM, 0)
          atualizarTextoReproduzir()
        return 0
      if id == ID_STATUS_ANTERIOR:
        voltarStatus()
        return 0
      if id == ID_STATUS_PAUSAR:
        alternarPausaStatus()
        return 0
      if id == ID_STATUS_PROXIMO:
        avancarStatus()
        return 0
      if id == ID_STATUS_VISTOS:
        consultarQuemViuStatusAtual()
        return 0
      if id == ID_STATUS_EXCLUIR:
        excluirMeuStatusAtual()
        return 0
      if id == ID_STATUS_RESPONDER:
        abrirBarraRespostaStatus()
        return 0
      if id == ID_STATUS_CURTIR:
        alternarCurtirStatusAtual()
        return 0
      if id == ID_STATUS_RESP_EMOJIS:
        abrirSeletorEmojisStatus()
        return 0
      if id == ID_STATUS_RESP_VOZ:
        alternarGravacaoStatus()
        return 0
      if id == ID_STATUS_RESP_REPROD:
        reproduzirPreviaStatus()
        return 0
      if id == ID_STATUS_RESP_ENVIAR:
        enviarRespostaStatusAtual()
        return 0
      if id == ID_STATUS_RESP_CANCELAR:
        cancelarOuDescartarRespostaStatus()
        return 0
      if id == ID_STATUS_FECHAR:
        discard DestroyWindow(hwnd)
        return 0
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
      descartarVozStatus(atualizarUi = false)
      pararVideoWebStatus()
      hwndPainelVideoStatus = 0
      pararMidiaStatus()
      destruirMpv()
      limparCacheStatus()
      hwndJanelaStatus = 0
      hwndListaStatus = 0
      hwndCanvasStatus = 0
      hwndLblTextoStatus = 0
      hwndEditTextoStatus = 0
      hwndFecharStatus = 0
      hwndBarraStatus = 0
      hwndBtnStatusAnterior = 0
      hwndBtnStatusPausar = 0
      hwndBtnStatusProximo = 0
      hwndBtnStatusVistos = 0
      hwndBtnStatusExcluir = 0
      hwndBtnStatusResponder = 0
      hwndBtnStatusCurtir = 0
      hwndLblRespStatus = 0
      hwndEditRespStatus = 0
      hwndBtnRespEmojisStatus = 0
      hwndBtnRespVozStatus = 0
      hwndBtnRespReprodStatus = 0
      hwndBtnRespEnviarStatus = 0
      hwndBtnRespCancelarStatus = 0
      hwndLblVolumeStatus = 0
      hwndTrackVolumeStatus = 0
      resetReplyState()
      replyRequestFinished()
      carregandoStatus = false
      statusGrupoAtual = -1
      statusIdxAtual = -1
      statusGrupoVeioDeRecentes = false
      filaRecentesSessao.setLen(0)
      posFilaRecentesSessao = -1
      chatScreen.windowClosed()
      return 0
    else: discard
    DefWindowProcW(hwnd, msg, wParam, lParam)
  except Exception:
    registrarExcecao("Erro na janela de Status")
    return DefWindowProcW(hwnd, msg, wParam, lParam)

proc processarMensagemStatus*(msg: ptr MSG): bool =
  if hwndJanelaStatus == 0: return false
  let foco = GetFocus()
  let naCaixaTexto = hwndEditTextoStatus != 0 and foco == hwndEditTextoStatus
  let naCaixaResp = hwndEditRespStatus != 0 and foco == hwndEditRespStatus
  let ctrlOn = (GetKeyState(VK_CONTROL) and 0x8000) != 0
  let shiftOn = (GetKeyState(VK_SHIFT) and 0x8000) != 0
  let altOn = (GetKeyState(VK_MENU) and 0x8000) != 0

  if msg.message in [WM_CHAR.UINT, WM_SYSCHAR.UINT]:
    if altOn and (msg.wParam == ord('r').WPARAM or msg.wParam == ord('R').WPARAM or
                  msg.wParam == ord('v').WPARAM or msg.wParam == ord('V').WPARAM):
      return true
    if naCaixaResp and msg.message == WM_CHAR and msg.wParam == VK_RETURN.WPARAM and not shiftOn:
      return true
    if not naCaixaResp and not statusRespAberta and not ctrlOn and not altOn and not shiftOn and
       statusGrupoAtual >= 0 and not meuStatusAtivo() and
       (msg.wParam in ord('1').WPARAM .. ord('8').WPARAM or
        msg.wParam == ord('r').WPARAM or msg.wParam == ord('R').WPARAM or
        msg.wParam == ord('l').WPARAM or msg.wParam == ord('L').WPARAM or
        (msg.wParam == VK_RETURN.WPARAM and foco != hwndListaStatus and
         foco notin [hwndBtnStatusAnterior, hwndBtnStatusPausar,
                     hwndBtnStatusProximo, hwndBtnStatusVistos, hwndBtnStatusExcluir,
                     hwndBtnStatusResponder, hwndBtnStatusCurtir, hwndFecharStatus])):
      return true
    return IsDialogMessage(hwndJanelaStatus, msg) != 0

  if msg.message in [WM_KEYDOWN.UINT, WM_SYSKEYDOWN.UINT]:
    let rep = (msg.lParam and (1 shl 30)) != 0
    if msg.wParam == VK_ESCAPE:
      if statusVozEstado != 0:
        cancelarOuDescartarRespostaStatus()
      elif statusRespAberta:
        fecharBarraRespostaStatus(true)
      else:
        fecharJanelaStatus()
      return true
    if statusVozEstado == 1 and msg.wParam == VK_SPACE and not ctrlOn and not altOn:
      if not rep: discard alternarPausaGravacao()
      return true
    if naCaixaResp:
      if msg.wParam == VK_RETURN and not shiftOn and not ctrlOn and not altOn:
        if not rep: enviarRespostaStatusAtual()
        return true
      if msg.wParam == ord('A').WPARAM and ctrlOn and not altOn and not shiftOn:
        discard SendMessageW(hwndEditRespStatus, EM_SETSEL, 0, -1)
        return true
      if not (msg.wParam == ord('R').WPARAM and ctrlOn and not altOn and not shiftOn) and
         msg.wParam != VK_TAB:
        return false
    if msg.wParam in [VK_RETURN.WPARAM, VK_SPACE.WPARAM] and not rep and not ctrlOn and not altOn and
       foco in [hwndBtnStatusAnterior, hwndBtnStatusPausar,
                hwndBtnStatusProximo, hwndBtnStatusVistos, hwndBtnStatusExcluir,
                hwndBtnStatusResponder, hwndBtnStatusCurtir, hwndBtnRespEmojisStatus, hwndBtnRespVozStatus,
                hwndBtnRespReprodStatus, hwndBtnRespEnviarStatus, hwndBtnRespCancelarStatus,
                hwndFecharStatus]:
      discard SendMessageW(foco, BM_CLICK, 0, 0)
      return true
    if msg.wParam == VK_DELETE.WPARAM and not rep and not ctrlOn and not altOn and not shiftOn and
       not naCaixaTexto and meuStatusAtivo():
      excluirMeuStatusAtual()
      return true
    if altOn and not ctrlOn and not shiftOn:
      if msg.wParam == ord('R').WPARAM and not rep and not meuStatusAtivo():
        if statusGrupoAtual < 0:
          falar(t("Reproduza o status de um contato para reagir.", "Play someone's status to react.", "Reproduce el estado de un contacto para reaccionar."))
        else:
          let focoAnt = foco
          var emojiEsc = ""
          let escolheu = escolherReacaoRapida(hwndJanelaStatus, true, emojiEsc)
          if focoAnt != 0 and IsWindow(focoAnt) != 0 and IsWindowVisible(focoAnt) != 0:
            discard SetFocus(focoAnt)
          if escolheu:
            reagirStatusAtualCom(emojiEsc)
        return true
      if msg.wParam == ord('V').WPARAM and not rep and meuStatusAtivo():
        consultarQuemViuStatusAtual()
        return true
    if msg.wParam == VK_TAB.WPARAM and not ctrlOn and not altOn:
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
      return true
    if ctrlOn and not altOn:
      if msg.wParam == ord('A').WPARAM and not shiftOn and naCaixaTexto:
        discard SendMessageW(hwndEditTextoStatus, EM_SETSEL, 0, -1)
        return true
      if msg.wParam == ord('R').WPARAM and not shiftOn and not rep and not meuStatusAtivo() and statusGrupoAtual >= 0:
        atalhoGravacaoStatus()
        return true
      if msg.wParam == VK_RIGHT.WPARAM and not naCaixaTexto:
        avancarStatus()
        return true
      if msg.wParam == VK_LEFT.WPARAM and not naCaixaTexto:
        voltarStatus()
        return true
    elif not altOn and not shiftOn and not statusRespAberta and statusGrupoAtual >= 0 and not meuStatusAtivo():
      let k = msg.wParam.int
      if k == ord('L') and not naCaixaTexto:
        if not rep: alternarCurtirStatusAtual()
        return true
      let dig =
        if k >= ord('1') and k <= ord('8'): k - ord('1')
        elif k >= VK_NUMPAD1 and k <= VK_NUMPAD8: k - VK_NUMPAD1
        else: -1
      if dig >= 0 and dig < REACOES_STATUS.len:
        if not rep: reagirStatusAtualCom(REACOES_STATUS[dig])
        return true
    if not altOn:
      if msg.wParam in [VK_RIGHT.WPARAM, VK_LEFT.WPARAM] and
         (foco == hwndCanvasStatus or ((playerTemMidiaTemporal() or videoWebNoStatus()) and foco == hwndListaStatus)):
        if videoWebNoStatus():
          saltarVideoWebStatus(if msg.wParam == VK_RIGHT.WPARAM: 5 else: -5)
        elif playerTemMidiaTemporal():
          discard buscarPlayerStatus(if msg.wParam == VK_RIGHT.WPARAM: 5.0 else: -5.0)
        return true
      if not shiftOn and msg.wParam in [VK_UP.WPARAM, VK_DOWN.WPARAM] and foco == hwndCanvasStatus:
        if playerTemMidiaTemporal() or videoWebNoStatus():
          discard ajustarVolumeComFala(if msg.wParam == VK_UP.WPARAM: 5 else: -5)
        return true
      if msg.wParam == VK_RETURN and not shiftOn and not ctrlOn and not altOn and not rep and
         not statusRespAberta and statusGrupoAtual >= 0 and not meuStatusAtivo() and
         foco != hwndListaStatus:
        abrirBarraRespostaStatus()
        return true
      if not naCaixaTexto and msg.wParam == VK_SPACE.WPARAM and
         foco notin [hwndBtnStatusAnterior, hwndBtnStatusProximo,
                     hwndBtnStatusVistos, hwndBtnStatusExcluir, hwndBtnStatusResponder, hwndFecharStatus]:
        alternarPausaStatus()
        return true
      if msg.wParam == ord('R').WPARAM and not shiftOn and not rep:
        if statusGrupoAtual >= 0 and not meuStatusAtivo() and not statusRespAberta:
          abrirBarraRespostaStatus()
        else:
          repetirLeituraStatus()
        return true
      if not naCaixaTexto and msg.wParam == ord('L').WPARAM:
        repetirLeituraStatus()
        return true
      if not naCaixaTexto:
        if msg.wParam in [VK_PRIOR.WPARAM, ord('P').WPARAM]:
          voltarStatus()
          return true
        if msg.wParam in [VK_NEXT.WPARAM, ord('N').WPARAM]:
          avancarStatus()
          return true
  IsDialogMessage(hwndJanelaStatus, msg) != 0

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
    WS_CHILD or WS_TABSTOP or WS_VSCROLL or ES_MULTILINE or ES_READONLY or ES_AUTOVSCROLL,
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
    WS_CHILD or WS_TABSTOP or WS_VSCROLL or ES_MULTILINE or ES_AUTOVSCROLL or ES_WANTRETURN,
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
