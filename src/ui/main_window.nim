## Creates the main window and receives its messages.

import winim/lean
import std/strutils
import accessibility, winutil, qr_view, wppapi, web_video, main_menu, background, sounds, transcription_choices,
  transcription_model, transcription, app_updater, theme, app_log, i18n, media_player, video_title_fetcher,
  chat_opening, chat_tabs, chat_window_creation, chat_windows, chatview, link_video_player, media_playback,
  voice_transcripts
import composer_preview, link_preview_fetcher, account_menu, accounts, app_events, global_shortcuts, incoming_links, locked_chats, login_screen, main_commands, main_screens, main_timers, main_window_state,
  sync_progress, window_closing, window_focus, window_return
import crash_report

proc announceTranscriptionModel(ready: bool) =
  if ready:
    if transcricaoAtivaNasConfigs():
      falar(t("Componentes da transcrição prontos.",
        "Transcription components are ready.", "Los componentes de transcripción están listos."), false)
  else:
    let detalhe = ultimoErroDownloadModelo()
    if not detalhe.toLowerAscii().contains("cancelado"):
      falar(t("Não foi possível baixar o componente de transcrição. Verifique sua conexão.",
        "Couldn't download the transcription component. Check your connection.",
        "No se pudo descargar el componente de transcripción. Revisa tu conexión."), false)

proc WindowProc(hwnd: HWND, msg: UINT, wParam: WPARAM, lParam: LPARAM): LRESULT {.stdcall.} =
  try:
    if ehTaskbarCriada(msg):
      recriarBandeja(hwnd)            # o Explorer reiniciou: o ícone da bandeja precisa ser posto de novo
      return 0
    case msg
    of WM_ACTIVATE:
      handleActivation(wParam)
      return 0
    of 0x0211:   # WM_ENTERMENULOOP (tecla Alt, Barra de Menus ou Menu do Sistema)
      mainMenuOpen = true
      return 0
    of 0x0212:   # WM_EXITMENULOOP
      leaveMenuLoop()
      return 0
    of WM_SETFOCUS:
      if mainMenuOpen:
        pendingFocusAfterMenu = true
      elif configJanelaAberta(): focarConfig()
      else: restoreGlobalFocus()
      return 0
    of WM_TIMER:
      handleTimer(wParam)
      return 0
    of WM_NOTIFY:
      if currentScreen == tChat and handleChatNotify(lParam): return 0
      return DefWindowProc(hwnd, msg, wParam, lParam)
    of WM_CTLCOLORSTATIC:
      return cast[LRESULT](theme.tratarCorControle(cast[HDC](wParam), deEdicao = false))
    of WM_CTLCOLOREDIT, WM_CTLCOLORLISTBOX:
      return cast[LRESULT](theme.tratarCorControle(cast[HDC](wParam), deEdicao = true))
    of WM_SETTINGCHANGE:
      theme.recarregarSeSistema(lParam)   # ignora trocas de configuração do Windows que não são de tema
      return 0
    of WM_MIDIA_CHAT:
      onChatMediaEvent()
      return 0
    of WM_VIDEO_WEB:
      onWebVideoEvent()
      return 0
    of WM_TITULO_VIDEO:
      onVideoTitle()
      return 0
    of WM_LINK_PREVIEW:
      onLinkPreview()
      return 0
    of WM_WPP_EVENTO:
      var k = 0
      var s = ""
      while proximoEvento(k, s):
        # One event that fails goes to the log and is skipped: it does not close the program or stop the next ones.
        marcarTarefa("evento " & nomeEvento(k) & " (" & $s.len & " bytes)")
        try: handleEvent(k, s)
        except Exception: registrarExcecao("TELA: erro ao tratar " & nomeEvento(k) & " (" & $s.len & " bytes)")
        marcarTarefa("")
      return 0
    of WM_LZ_ATUALIZACAO:
      handleUpdateProgress(hwnd)
      return 0
    of WM_BANDEJA:
      handleTrayClick(hwnd, lParam)
      return 0
    of WM_ABRIR_INSTANCIA:
      accountsChanged()                    # it may come from an account that was just removed
      restoreFromTray()                    # o usuário abriu o programa de novo: mostra a cópia que já roda
      return 0
    of WM_COPYDATA:
      return receiveLink(hwnd, lParam)
    of WM_CLOSE_ACCOUNT:
      return handleCloseRequest(hwnd, wParam)
    of 0x0117:   # WM_INITMENUPOPUP
      if isAccountsMenu(cast[HMENU](wParam)):
        fillAccountsMenu()
      return 0
    of WM_ABRIR_LINK:
      openPendingLink()
      return 0
    of WM_HOTKEY:
      runGlobalShortcut(wParam)
      return 0
    of WM_ANNOUNCE_LIST:
      finishListAnnouncement()
      return 0
    of WM_LOAD_HISTORY:
      loadLocalHistory()
      return 0
    of WM_MODELO_TRANSCRICAO:
      announceTranscriptionModel(wParam != 0)
      return 0
    of WM_TRANSCRICAO_MSG:
      handleTranscriptResults()
      return 0
    of WM_COMMAND:
      handleCommand(hwnd, wParam)
      return 0
    of WM_ENABLE:
      # A dialog closed: the locked chats that waited for it close now, not in the next check.
      if wParam != 0: discard PostMessageW(hwnd, WM_TIMER, TIMER_DEVICES_ID, 0)
      return DefWindowProc(hwnd, msg, wParam, lParam)
    of WM_SHOWWINDOW:
      if wParam == 0: closeVault()         # to the tray: the locked chats ask for the PIN again
      return DefWindowProc(hwnd, msg, wParam, lParam)
    of WM_SIZE:
      if wParam == SIZE_MINIMIZED: closeVault()
      var rc: RECT
      discard GetClientRect(hwnd, rc.addr)
      doLayout(rc.right.int, rc.bottom.int)
      return 0
    of 0x0218:   # WM_POWERBROADCAST: o Windows acordou de suspensão/hibernação
      if wParam == 0x07 or wParam == 0x12:   # PBT_APMRESUMESUSPEND / PBT_APMRESUMEAUTOMATIC
        notificarRetomada()
      return 1
    of 0x0011:   # WM_QUERYENDSESSION: o Windows vai desligar/reiniciar/sair da conta
      return 1   # permite; o fechamento seguro acontece em WM_ENDSESSION
    of 0x0016:   # WM_ENDSESSION: sem isto o processo é morto sem gravar o que o WhatsApp já entregou
      if wParam != 0:
        removerBandeja(hwnd)
        pararSons()
        enviarComando(CMD_ENCERRAR, "1")
        stopTranscripts(waitMs = 300)
        aguardarEncerramentoWpp(4.5)   # o Windows dá ~5 s antes de encerrar à força
      return 0
    of WM_CLOSE:
      if not mayClose(hwnd): return 0
      return DefWindowProc(hwnd, msg, wParam, lParam)
    of WM_DESTROY:
      handleDestroy(hwnd)
      return 0
    else:
      return DefWindowProc(hwnd, msg, wParam, lParam)
  except Exception:
    registrarExcecao("Erro na janela principal")
    return DefWindowProc(hwnd, msg, wParam, lParam)

proc createMainControls(hInst: HINSTANCE) =
  template btn(texto: string, id: int): HWND =
    CreateWindowW("BUTTON", texto, WS_CHILD or WS_TABSTOP or BS_PUSHBUTTON,
      0, 0, 0, 0, hwndMain, cast[HMENU](id), hInst, nil)
  template rotulo(texto: string): HWND =
    CreateWindowW("STATIC", texto, WS_CHILD or SS_LEFT, 0, 0, 0, 0, hwndMain, 0, hInst, nil)
  template campo(id: int, estilo: DWORD): HWND =
    CreateWindowExW(WS_EX_CLIENTEDGE, "EDIT", "", WS_CHILD or WS_TABSTOP or estilo,
      0, 0, 0, 0, hwndMain, cast[HMENU](id), hInst, nil)

  hwndLblStatus = rotulo("Escolha como conectar ao WhatsApp.")
  hwndLblWelcome = rotulo("Boas-vindas")   # name of the field below; applyLoginTexts sets the language
  hwndEditWelcome = CreateWindowExW(WS_EX_CLIENTEDGE, "EDIT", "",
    WS_CHILD or WS_TABSTOP or WS_VSCROLL or WS_HSCROLL or ES_MULTILINE or ES_READONLY or ES_AUTOVSCROLL or ES_AUTOHSCROLL,
    0, 0, 0, 0, hwndMain, 0, hInst, nil)
  hwndBtnPhone = btn("Conectar por número de telefone", ID_BTN_PHONE)
  hwndBtnQr = btn("Conectar por QR Code", ID_BTN_QRCODE)

  hwndQrView = criarQrView(hwndMain, hInst)
  hwndBtnQrToPhone = btn("Conectar por número", ID_BTN_QR_TO_PHONE)

  hwndLblPhone = rotulo("Número de telefone")
  hwndEditPhone = campo(ID_EDIT_PHONE, ES_AUTOHSCROLL.DWORD)
  hwndBtnGenerate = btn("Gerar código", ID_BTN_GENERATE)
  hwndLblCode = rotulo("Código de pareamento")
  hwndEditCode = campo(ID_EDIT_CODE, (ES_READONLY or ES_AUTOHSCROLL).DWORD)
  hwndBtnRepeat = btn("Repetir código", ID_BTN_REPEAT)
  hwndBtnBack = btn("Voltar", ID_BTN_BACK)
  hwndLblNotice = rotulo("Termo de aceite")   # nome do campo abaixo (o leitor usa o rótulo anterior)
  hwndEditNotice = CreateWindowExW(WS_EX_CLIENTEDGE, "EDIT", "",
    WS_CHILD or WS_TABSTOP or WS_VSCROLL or WS_HSCROLL or ES_MULTILINE or ES_READONLY or ES_AUTOVSCROLL or ES_AUTOHSCROLL,
    0, 0, 0, 0, hwndMain, 0, hInst, nil)
  hwndBtnAccept = btn("Aceitar", ID_BTN_ACCEPT)

  for h in [hwndLblStatus, hwndLblWelcome, hwndEditWelcome, hwndBtnPhone, hwndBtnQr, hwndBtnQrToPhone, hwndLblPhone,
            hwndEditPhone, hwndBtnGenerate, hwndLblCode, hwndEditCode, hwndBtnRepeat, hwndBtnBack, hwndLblNotice, hwndEditNotice, hwndBtnAccept]:
    setFont(h, hFontUI)
  applyLoginTexts()

  createChatControls(hwndMain, hInst, hFontUI)
  applyChatTexts()

  hwndProgress = CreateWindowExW(0, "msctls_progress32",
    t("Progresso da sincronização", "Sync progress", "Progreso de la sincronización"), WS_CHILD,
    0, 0, 0, 0, hwndMain, 0, hInst, nil)
  discard SendMessageW(hwndProgress, 0x0406, 0, 100)             # PBM_SETRANGE32 0..100

proc createMainWindow*() =
  showAccountInTitle = proc () {.nimcall.} = refreshUnreadCount()
  let hInst = GetModuleHandle(nil)
  let className = newWideCString(windowClass())
  var wc = WNDCLASSW(
    lpfnWndProc: WindowProc,
    hInstance: hInst,
    lpszClassName: cast[LPCWSTR](className[0].addr),
    hCursor: LoadCursor(0, IDC_ARROW),
    hbrBackground: cast[HBRUSH](COLOR_WINDOW + 1)
  )
  discard RegisterClassW(wc.addr)
  hwndMain = CreateWindowExW(0, cast[LPCWSTR](className[0].addr), programTitle(),
    WS_OVERLAPPEDWINDOW, CW_USEDEFAULT, CW_USEDEFAULT, 1000, 680, 0, 0, hInst, nil)
  theme.aplicarFundoJanela(hwndMain)
  createMainControls(hInst)
  criarMenuPrincipal(hwndMain, hFontUI)
  discard registrarBandeja(hwndMain)
