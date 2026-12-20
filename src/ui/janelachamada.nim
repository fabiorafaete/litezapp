## The call window (voice and video): creating it, its keyboard and its messages. The parts are in call_*.nim,
## the rules in core/chamadas.nim, the requests in core/wppapi.nim and the sounds in core/sons.nim.
## Everything runs on the interface thread: events arrive through two queues announced with WM_WPP_CHAMADA.
##
## Buttons (the same as WhatsApp): ringing: Answer, Decline. In a call: Microphone, Camera, Share PC sound,
## Add participant, Raise hand (group calls only) and End.
##
## Keyboard in the window: Tab goes through the lists and buttons, Enter activates, Control D microphone, Control E camera,
## Alt H raises or lowers the hand, Esc declines or cancels, Alt F4 declines or ends. The lists of participants and of
## who waits for approval come first, and Applications opens the menu of the selected person.

import winim/lean
import acessibilidade, call_actions, call_camera, call_events, call_layout, call_participants, call_records,
  call_screen, call_session, call_shortcuts, call_start, call_state, call_waiting_room, chamadas, i18n, somdopc,
  videochamada, wppapi
from winutil import leitorDeTelaAtivo, traduzirTeclaAcesso

export nomeParticipante, souEu, chamadaAtiva, alternarMicrofoneLigacao, alternarCameraLigacao, solicitarLigacao,
  atualizarNomeChamada, listaChamadasAtivas, acharChamadaAtiva, entrarEmChamadaAtiva, entrarNoLinkChamada,
  resolverNome, ehProprio, contatosLigacao, abrirConversaLigacao, aoMudarChamadasAtivas

const
  WINDOW_CLASS = "LiteZappChamada"
  ID_BTN_A = 301
  ID_BTN_B = 302
  ID_BTN_C = 303
  ID_BTN_D = 304   ## som do PC
  ID_BTN_E = 305   ## adicionar participante
  ID_PARTICIPANTS = 306   ## participantes da chamada
  ID_WAITING = 307  ## aguardando aprovação (chamada por link)
  ID_BTN_F = 308   ## levantar / abaixar a mão (id próprio: as listas também mandam WM_COMMAND)
  ID_BTN_APPROVE = 309   ## "Aprovar Fulano": logo depois da lista "Aguardando aprovação"
  ID_BTN_DECLINE = 310   ## "Recusar Fulano"

var
  originalListProc: WNDPROC
  originalWaitingProc: WNDPROC
  originalButtonProc: WNDPROC

proc focusNext(atual: HWND, voltar: bool) =
  let b = tabStops()
  if b.len == 0: return
  let i = b.find(atual)
  let n = if i < 0: 0 elif voltar: (i + b.len - 1) mod b.len else: (i + 1) mod b.len
  discard SetFocus(b[n])

proc handleAltKey(msg: UINT, wp: WPARAM, repetida: bool): bool =
  ## Alt H (levantar / abaixar a mão), de qualquer controle da janela. WM_SYSCHAR do H é engolido: sem menu,
  ## o Windows apitaria.
  if msg == WM_SYSCHAR: return wp in [WPARAM(ord('h')), WPARAM(ord('H'))]
  if msg == WM_SYSKEYDOWN and wp == ord('H').WPARAM and not keyDown(VK_CONTROL) and not keyDown(VK_SHIFT):
    if not repetida: toggleHand()
    return true

proc handleCommonKey(wp: WPARAM, repetida: bool): bool =
  ## Iguais com o foco nos botões, nas listas ou na janela: Control D (microfone), Control E (câmera), Esc e, com
  ## alguém em "Aguardando aprovação", Control A (aprova), Control R (recusa) e Control Shift A (aprova todos).
  ## Control A e R agem sobre quem está selecionado na lista (sem seleção, a primeira pessoa).
  if keyDown(VK_CONTROL) and keyDown(VK_SHIFT) and not keyDown(VK_MENU) and wp == ord('A').WPARAM and hasWaiting():
    if not repetida: approveAll()
    return true
  let soCtrl = keyDown(VK_CONTROL) and not keyDown(VK_SHIFT) and not keyDown(VK_MENU)
  if soCtrl and wp in [ord('A').WPARAM, ord('R').WPARAM] and hasWaiting():
    if not repetida:
      if SendMessageW(waitingList, LB_GETCURSEL, 0, 0) < 0: discard SendMessageW(waitingList, LB_SETCURSEL, 0, 0)
      approveSelected(wp == ord('A').WPARAM)
    return true
  if soCtrl and wp == ord('D').WPARAM:
    if not repetida: toggleMicrophone()
    return true
  if soCtrl and wp == ord('E').WPARAM:
    if not repetida: toggleCamera()
    return true
  if wp == VK_ESCAPE.WPARAM:
    if not repetida and call.ativa and call.fase in {faseRecebendo, faseChamando, faseTocando}: endCall()
    return true

proc buttonProc(hwnd: HWND, msg: UINT, wp: WPARAM, lp: LPARAM): LRESULT {.stdcall.} =
  ## Teclado dos botões: Control D, Control E, Alt H, Enter, Esc e Tab (a janela não tem gerenciador de diálogo).
  if msg in [WM_SYSKEYDOWN, WM_SYSCHAR] and handleAltKey(msg, wp, (lp and (1 shl 30)) != 0): return 0
  if msg == WM_KEYDOWN:
    let repetida = (lp and (1 shl 30)) != 0
    if handleCommonKey(wp, repetida): return 0
    if wp == VK_RETURN.WPARAM:
      if not repetida: discard SendMessageW(hwnd, BM_CLICK, 0, 0)
      return 0
    if wp == VK_TAB.WPARAM:
      focusNext(hwnd, keyDown(VK_SHIFT))
      return 0
  elif msg == WM_CHAR:
    if wp in [VK_RETURN.WPARAM, VK_ESCAPE.WPARAM, VK_TAB.WPARAM, 1, 4, 5, 18]:   # Control A/D/E/R: sem beep do Windows
      return 0
  CallWindowProcW(originalButtonProc, hwnd, msg, wp, lp)

proc waitingProc(hwnd: HWND, msg: UINT, wp: WPARAM, lp: LPARAM): LRESULT {.stdcall.} =
  ## Lista "Aguardando aprovação": Delete recusa a pessoa selecionada; Aplicações (ou Shift F10) abre Aprovar /
  ## Recusar. Control A/R/Shift A, Control D/E, Alt H, Tab e Esc vêm do tratamento comum da janela.
  if msg in [WM_SYSKEYDOWN, WM_SYSCHAR] and handleAltKey(msg, wp, (lp and (1 shl 30)) != 0): return 0
  if msg == WM_KEYDOWN:
    let repetida = (lp and (1 shl 30)) != 0
    if handleCommonKey(wp, repetida): return 0
    if wp == VK_DELETE.WPARAM and not keyDown(VK_CONTROL) and not keyDown(VK_SHIFT) and not keyDown(VK_MENU):
      if not repetida: approveSelected(false)   # Delete só aqui, na lista (Control A/R valem na janela toda)
      return 0
    if wp == VK_APPS.WPARAM or (wp == VK_F10.WPARAM and keyDown(VK_SHIFT)):
      if not repetida: showWaitingMenu(hwnd)
      return 0
    if wp == VK_TAB.WPARAM:
      focusNext(hwnd, keyDown(VK_SHIFT))
      return 0
  elif msg == WM_CONTEXTMENU:
    showWaitingMenu(hwnd)
    return 0
  elif msg == WM_CHAR:
    if wp in [VK_RETURN.WPARAM, VK_ESCAPE.WPARAM, VK_TAB.WPARAM, 1, 4, 5, 18]: return 0   # 1/18 = Control A/R
  elif msg == WM_GETDLGCODE:
    return DLGC_WANTARROWS or DLGC_WANTCHARS
  elif msg == WM_SETFOCUS:
    if SendMessageW(hwnd, LB_GETCURSEL, 0, 0) < 0 and waiting.len > 0:
      discard SendMessageW(hwnd, LB_SETCURSEL, 0, 0)
    if not leitorDeTelaAtivo():
      let i = int(SendMessageW(hwnd, LB_GETCURSEL, 0, 0))
      if i >= 0 and i < waiting.len: falar(ROTULO_AGUARDANDO & ". " & waitingName(waiting[i]))
  CallWindowProcW(originalWaitingProc, hwnd, msg, wp, lp)

proc participantsProc(hwnd: HWND, msg: UINT, wp: WPARAM, lp: LPARAM): LRESULT {.stdcall.} =
  ## Lista de participantes: setas percorrem (padrão da lista); Enter aciona "Ver vídeo de <nome>"; o menu de
  ## contexto tem também Abrir conversa e Bloquear. Tab/Shift+Tab, Control D/E, Alt H e Esc como nos botões.
  if msg in [WM_SYSKEYDOWN, WM_SYSCHAR] and handleAltKey(msg, wp, (lp and (1 shl 30)) != 0): return 0
  if msg == WM_KEYDOWN:
    let repetida = (lp and (1 shl 30)) != 0
    if handleCommonKey(wp, repetida): return 0
    if wp == VK_RETURN.WPARAM:
      if not repetida: activateParticipant()
      return 0
    if wp == VK_APPS.WPARAM or (wp == VK_F10.WPARAM and keyDown(VK_SHIFT)):
      if not repetida: showParticipantMenu()
      return 0
    if wp == VK_TAB.WPARAM:
      focusNext(hwnd, keyDown(VK_SHIFT))
      return 0
  elif msg == WM_CONTEXTMENU:
    showParticipantMenu()
    return 0
  elif msg == WM_CHAR:
    if wp in [VK_RETURN.WPARAM, VK_ESCAPE.WPARAM, VK_TAB.WPARAM, 1, 4, 5, 18]: return 0
  elif msg == WM_GETDLGCODE:
    return DLGC_WANTARROWS or DLGC_WANTCHARS
  elif msg == WM_SETFOCUS:
    # Chegando pelo Tab: já com o 1º participante selecionado. Sem leitor de tela, o app fala.
    if SendMessageW(hwnd, LB_GETCURSEL, 0, 0) < 0 and participants.len > 0:
      discard SendMessageW(hwnd, LB_SETCURSEL, 0, 0)
    if not leitorDeTelaAtivo():
      let i = selectedParticipant()
      if i >= 0:
        let p = participants[i]
        falar(ROTULO_PARTICIPANTES & ". " & rotuloParticipante(nomeParticipante(p), p, isWatching(p)))
  CallWindowProcW(originalListProc, hwnd, msg, wp, lp)

proc callWindowProc(hwnd: HWND, msg: UINT, wp: WPARAM, lp: LPARAM): LRESULT {.stdcall.} =
  case msg
  of WM_WPP_CHAMADA:
    drainEvents()
    return 0
  of WM_TIMER:
    if wp == ID_TIMER.WPARAM: onTimer()
    elif wp == ID_TIMER_RECORDS.WPARAM: savePhoneRecords()
    elif wp == ID_TIMER_ANNOUNCEMENTS.WPARAM: speakAnnouncements()
    return 0
  of WM_HOTKEY:
    let a = int(wp) - ID_SHORTCUT_BASE
    if a == ord(atAtender): answerCall()
    elif a == ord(atRecusar): endCall()
    elif a == ord(atMicrofone): toggleMicrophone()
    return 0
  of WM_COMMAND:
    let id = int(wp and 0xFFFF)
    let notif = int((wp shr 16) and 0xFFFF)
    if notif == BN_CLICKED and id in [ID_BTN_A, ID_BTN_B, ID_BTN_C, ID_BTN_D, ID_BTN_E, ID_BTN_F]:
      if id == ID_BTN_A:
        if call.fase == faseRecebendo: answerCall() else: toggleMicrophone()
      elif id == ID_BTN_B: endCall()
      elif id == ID_BTN_C: toggleCamera()
      elif id == ID_BTN_D: togglePcSound()
      elif id == ID_BTN_E: addParticipants()
      else: toggleHand()
    elif notif == BN_CLICKED and id in [ID_BTN_APPROVE, ID_BTN_DECLINE]:
      approveSelected(id == ID_BTN_APPROVE)
    elif id == ID_WAITING and notif == LBN_SELCHANGE:
      labelWaitingButtons()
    elif id == ID_PARTICIPANTS and notif == LBN_DBLCLK:
      activateParticipant()
    return 0
  of WM_VIDEO_CAMERA:
    onCameraStopped(int(wp), int(lp))
    return 0
  of WM_SIZE:
    layoutWindow()
    return 0
  of WM_GETMINMAXINFO:
    if videoMode:
      let mm = cast[ptr MINMAXINFO](lp)
      mm.ptMinTrackSize = POINT(x: 520, y: 420)
      return 0
  of WM_CLOSE:
    # Alt+F4 / fechar: enquanto toca equivale a recusar; em ligação, a encerrar (FECHAR_JANELA_RECUSA).
    if call.ativa:
      if FECHAR_JANELA_RECUSA: endCall()
    else: discard ShowWindow(hwnd, SW_HIDE)
    return 0
  of WM_SYSKEYDOWN, WM_SYSCHAR:
    if handleAltKey(msg, wp, (lp and (1 shl 30)) != 0): return 0
  of WM_KEYDOWN:
    let repetida = (lp and (1 shl 30)) != 0
    if wp == VK_TAB.WPARAM and call.ativa:
      discard SetFocus(if isShown(mainButton): mainButton else: endButton)
      return 0
    if handleCommonKey(wp, repetida): return 0
  of WM_SETFOCUS:
    if call.ativa:
      discard SetFocus(if isShown(mainButton): mainButton else: endButton)
    return 0
  of WM_ACTIVATE:
    if (wp and 0xFFFF) != WA_INACTIVE.WPARAM:
      let ant = cast[HWND](lp)
      if ant != 0 and ant != callWindow and IsChild(callWindow, ant) == 0 and previousWindow == 0:
        previousWindow = ant
        if ant == mainWindow:
          let f = GetFocus()
          if f != 0 and f != callWindow and IsChild(callWindow, f) == 0:
            previousControl = f
      if call.ativa:
        discard SetFocus(if isShown(mainButton): mainButton else: endButton)
    return 0
  of WM_DESTROY:
    for a in AcaoAtalho: releaseShortcut(a)
    return 0
  else: discard
  DefWindowProcW(hwnd, msg, wp, lp)

proc ehJanelaDaChamada*(h: HWND): bool =
  ## A janela da chamada ou um controle dela: o laço principal entrega as teclas direto a ela, sem passar pelos
  ## atalhos da conversa (Control R lá grava áudio; aqui recusa quem pediu para entrar).
  callWindow != 0 and h != 0 and (h == callWindow or IsChild(callWindow, h) != 0)

proc traduzirTeclaChamada*(msg: var MSG) = traduzirTeclaAcesso(callWindow, msg)
  ## Alt+letra dos botões da janela da chamada (Alt+H tem tratamento próprio).

proc saveProfileName(chave, nome: string) {.nimcall.} =
  enviarComando(CMD_PERFIL_LIGACAO, chave & SEP_CH & nome)

proc iniciarChamadas*(pai: HWND, hInst: HINSTANCE) =
  ## Cria a janela (oculta) e liga a fila de eventos de ligação. Chamar uma vez, na thread da interface.
  if windowCreated: return
  aoNovoPerfil = saveProfileName
  var wc: WNDCLASSEXW
  wc.cbSize = sizeof(WNDCLASSEXW).UINT
  wc.lpfnWndProc = callWindowProc
  wc.hInstance = hInst
  wc.hCursor = LoadCursorW(0, IDC_ARROW)
  wc.hbrBackground = cast[HBRUSH](COLOR_BTNFACE + 1)
  wc.lpszClassName = WINDOW_CLASS
  if RegisterClassExW(addr wc) == 0 and GetLastError() != ERROR_CLASS_ALREADY_EXISTS: return

  var area = RECT(left: 0, top: 0, right: WIDTH_2_BUTTONS, bottom: HEIGHT_COMPACT)
  let estilo = (WS_POPUP or WS_CAPTION or WS_SYSMENU).DWORD
  let estiloEx = (WS_EX_APPWINDOW or WS_EX_NOACTIVATE).DWORD
  discard AdjustWindowRectEx(addr area, estilo, FALSE, estiloEx)
  let w = area.right - area.left
  let h = area.bottom - area.top
  let (x, y) = cornerPosition(w, h)
  callWindow = CreateWindowExW(estiloEx, WINDOW_CLASS, t("Ligação", "Call", "Llamada"), estilo, x, y, w, h, 0, 0, hInst, nil)
  if callWindow == 0: return

  template filho(classe, texto: string, estiloExtra: DWORD, id: int): HWND =
    CreateWindowExW(0, classe, texto, WS_CHILD or estiloExtra, 0, 0, 0, 0, callWindow, cast[HMENU](id), hInst, nil)
  titleLabel = filho("STATIC", "", WS_VISIBLE or SS_LEFT, 0)
  statusLabel = filho("STATIC", "", WS_VISIBLE or SS_LEFT, 0)
  # O rótulo vem logo antes da lista: é dele que o leitor de tela tira o nome "Participantes da ligação".
  participantsLabel = filho("STATIC", ROTULO_PARTICIPANTES, SS_LEFT, 0)
  participantsList = CreateWindowExW(WS_EX_CLIENTEDGE, "LISTBOX", ROTULO_PARTICIPANTES,
                              WS_CHILD or WS_TABSTOP or WS_VSCROLL or LBS_NOTIFY or LBS_NOINTEGRALHEIGHT,
                              0, 0, 0, 0, callWindow, cast[HMENU](ID_PARTICIPANTS), hInst, nil)
  # "Aguardando aprovação": criada antes dos participantes (ordem do leitor de tela), escondida até alguém pedir.
  waitingLabel = filho("STATIC", ROTULO_AGUARDANDO, SS_LEFT, 0)
  waitingList = CreateWindowExW(WS_EX_CLIENTEDGE, "LISTBOX", ROTULO_AGUARDANDO,
                               WS_CHILD or WS_TABSTOP or WS_VSCROLL or LBS_NOTIFY or LBS_NOINTEGRALHEIGHT,
                               0, 0, 0, 0, callWindow, cast[HMENU](ID_WAITING), hInst, nil)
  approveButton = filho("BUTTON", t("Aprovar", "Approve", "Aprobar"), WS_TABSTOP or BS_PUSHBUTTON, ID_BTN_APPROVE)
  declineButton = filho("BUTTON", t("Recusar", "Decline", "Rechazar"), WS_TABSTOP or BS_PUSHBUTTON, ID_BTN_DECLINE)
  mainButton = filho("BUTTON", t("Atender", "Answer", "Contestar"), WS_TABSTOP or BS_PUSHBUTTON, ID_BTN_A)
  cameraButton = filho("BUTTON", rotuloCamera(false), WS_TABSTOP or BS_PUSHBUTTON, ID_BTN_C)
  pcSoundButton = filho("BUTTON", rotuloSomPc(false), WS_TABSTOP or BS_PUSHBUTTON or BS_MULTILINE, ID_BTN_D)
  addButton = filho("BUTTON", ROTULO_ADICIONAR_PARTICIPANTE, WS_TABSTOP or BS_PUSHBUTTON or BS_MULTILINE, ID_BTN_E)
  handButton = filho("BUTTON", rotuloBotaoMao(false), WS_TABSTOP or BS_PUSHBUTTON, ID_BTN_F)
  endButton = filho("BUTTON", t("Recusar", "Decline", "Rechazar"), WS_TABSTOP or BS_PUSHBUTTON, ID_BTN_B)
  hintLabel = filho("STATIC", "", WS_VISIBLE or SS_LEFT, 0)
  # Palco: sem foco nem clique (WS_DISABLED), para o teclado ficar sempre nos botões. O nome é lido pelo leitor de tela.
  videoPanel = filho("STATIC", t("Vídeo", "Video", "Video"), SS_BLACKRECT or WS_DISABLED or WS_CLIPSIBLINGS or WS_CLIPCHILDREN, 0)
  ownVideoPanel = filho("STATIC", t("Sua câmera", "Your camera", "Tu cámara"), SS_BLACKRECT or WS_DISABLED or WS_CLIPSIBLINGS or WS_CLIPCHILDREN, 0)

  let fonte = CreateFontW(-20, 0, 0, 0, FW_NORMAL, 0, 0, 0, DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS,
                          CLEARTYPE_QUALITY, DEFAULT_PITCH or FF_DONTCARE, "Segoe UI")
  callFont = fonte
  for hc in [titleLabel, statusLabel, waitingLabel, waitingList, participantsLabel, participantsList, hintLabel]:
    discard SendMessageW(hc, WM_SETFONT, cast[WPARAM](fonte), 1)
  for hb in @(allButtons()) & @[approveButton, declineButton]:
    discard SendMessageW(hb, WM_SETFONT, cast[WPARAM](fonte), 1)
    let anterior = cast[WNDPROC](SetWindowLongPtrW(hb, GWLP_WNDPROC, cast[LONG_PTR](buttonProc)))
    if originalButtonProc == nil: originalButtonProc = anterior   # todos são BUTTON: o mesmo procedimento
  originalListProc = cast[WNDPROC](SetWindowLongPtrW(participantsList, GWLP_WNDPROC, cast[LONG_PTR](participantsProc)))
  originalWaitingProc = cast[WNDPROC](SetWindowLongPtrW(waitingList, GWLP_WNDPROC, cast[LONG_PTR](waitingProc)))
  iniciarVideo(callWindow, videoPanel, ownVideoPanel)
  windowCreated = true
  layoutWindow()
  mainWindow = pai
  definirJanelaChamada(callWindow)
  drainEvents()        # algum evento pode ter chegado antes da janela existir

proc applyTexts() =
  ## Troca de idioma com o programa aberto: os rótulos fixos da janela; os demais saem de updateScreen.
  if not windowCreated: return
  setText(participantsLabel, ROTULO_PARTICIPANTES)
  setText(participantsList, ROTULO_PARTICIPANTES)
  setText(waitingLabel, ROTULO_AGUARDANDO)
  setText(waitingList, ROTULO_AGUARDANDO)
  setText(addButton, ROTULO_ADICIONAR_PARTICIPANTE)
  setText(videoPanel, t("Vídeo", "Video", "Video"))
  setText(ownVideoPanel, t("Sua câmera", "Your camera", "Tu cámara"))
  if call.ativa: updateScreen()

aoMudarIdioma(applyTexts)
