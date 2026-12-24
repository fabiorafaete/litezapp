## Records the sound of the computer: all of it or the chosen apps.

import winim/lean
import accessibility, winutil, audio, message_popup, i18n
import chat_access, chat_layout, chat_windows, open_chat_state, message_typing

const
  ID_MENU_AUDIO_SYSTEM = 9101
  ID_MENU_AUDIO_APPS = 9102
  ID_MENU_AUDIO_VOICE = 9103
  ID_DLG_AUDIO_LIST = 9110
  ID_DLG_AUDIO_RECORD = 9111
  ID_DLG_AUDIO_CANCEL = 9112

var includeMyVoiceInPcAudio = true
  ## Marcada por padrão: a voz entra junto. Desmarcada: só o som do computador.

var audioWindowApps: seq[tuple[pid: DWORD, titulo: string]]

var audioDialogOldProc: WNDPROC

var audioDialogOk = false

var audioDialogCancelled = false

proc startPcRecording() =
  if openChatId.len == 0:
    falar(t("Abra uma conversa primeiro.", "Open a chat first.", "Abre un chat primero."))
    return
  if blockedByReadOnly(): return
  if voiceState != 0:
    falar(t("Já existe uma gravação em andamento.", "A recording is already in progress.", "Ya hay una grabación en curso."))
    return
  if iniciarGravacaoComputador(includeMyVoiceInPcAudio):
    voiceState = 1
    refreshOwnPresence()
    refreshVoiceBar()
    discard SetFocus(hwndBtnRecord)

proc visitAudioWindow(h: HWND, lp: LPARAM): WINBOOL {.stdcall.} =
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
  for a in audioWindowApps:
    if a.pid == pid: return
  audioWindowApps.add((pid: pid, titulo: titulo))

proc listOpenApps(): seq[tuple[pid: DWORD, titulo: string]] =
  audioWindowApps.setLen(0)
  discard EnumWindows(visitAudioWindow, 0)
  audioWindowApps

proc audioDialogProc(hwnd: HWND, msg: UINT, wParam: WPARAM, lParam: LPARAM): LRESULT {.stdcall.} =
  ## O clique em OK/Cancelar chega aqui (o laço não vê o WM_COMMAND, que é enviado por dentro).
  if msg == WM_COMMAND:
    let id = (wParam and 0xFFFF).int
    if id == ID_DLG_AUDIO_RECORD:
      audioDialogOk = true
      discard PostMessageW(hwnd, WM_NULL, 0, 0)
      return 0
    if id in [ID_DLG_AUDIO_CANCEL, IDCANCEL.int]:   # IDCANCEL: the X
      audioDialogCancelled = true
      discard PostMessageW(hwnd, WM_NULL, 0, 0)
      return 0
  if audioDialogOldProc != nil:
    return CallWindowProcW(audioDialogOldProc, hwnd, msg, wParam, lParam)
  DefWindowProcW(hwnd, msg, wParam, lParam)

proc chooseAudioApps() =
  ## Lista de aplicativos com janela visível. Espaço marca. Enter grava. Esc cancela.
  let apps = listOpenApps()
  if apps.len == 0:
    falar(t("Nenhum aplicativo aberto para gravar.", "No open app to record.", "Ninguna aplicación abierta para grabar."))
    discard SetFocus(hwndBtnPcAudio)
    return
  let dlg = criarDialogoModal(hwndChatParent, t("Selecionar aplicativos para gravar", "Select apps to record", "Seleccionar aplicaciones para grabar"), 480, 420)
  if dlg == 0: return
  let fonte = fontePadraoDialogo(hChatFont)
  let lst = criarControleDlg(dlg, "LISTBOX", "",
    WS_TABSTOP or WS_VSCROLL or LBS_MULTIPLESEL or LBS_NOTIFY or LBS_NOINTEGRALHEIGHT,
    12, 12, 440, 300, ID_DLG_AUDIO_LIST, fonte, WS_EX_CLIENTEDGE)
  discard criarControleDlg(dlg, "BUTTON", t("Gravar selecionados", "Record selected", "Grabar seleccionadas"),
    WS_TABSTOP or BS_DEFPUSHBUTTON, 12, 328, 200, 36, ID_DLG_AUDIO_RECORD, fonte)
  discard criarControleDlg(dlg, "BUTTON", t("Cancelar", "Cancel", "Cancelar"),
    WS_TABSTOP or BS_PUSHBUTTON, 224, 328, 140, 36, ID_DLG_AUDIO_CANCEL, fonte)
  definirNomeAcessivel(lst, t("Aplicativos abertos. Espaço marca ou desmarca.", "Open apps. Space checks or unchecks.", "Aplicaciones abiertas. Espacio marca o desmarca."))
  for a in apps: listaAdicionar(lst, a.titulo)
  discard SendMessageW(lst, 0x019E, 0, 0)   # LB_SETCARETINDEX
  audioDialogOk = false
  audioDialogCancelled = false
  audioDialogOldProc = cast[WNDPROC](SetWindowLongPtrW(dlg, -4, cast[LONG_PTR](audioDialogProc)))
  discard EnableWindow(hwndChatParent, FALSE)
  discard SetForegroundWindow(dlg)
  discard SetFocus(lst)
  falar(t("Selecionar aplicativos para gravar. ", "Select apps to record. ", "Seleccionar aplicaciones para grabar. ") & apps[0].titulo)

  var pids: seq[uint32]
  var confirmou = false
  var msg: MSG
  darTeclas(dlg)
  while IsWindow(dlg) != 0 and nextModalMessage(msg):
    traduzirTeclaAcesso(dlg, msg)
    if audioDialogCancelled: break
    if audioDialogOk:
      confirmou = true
      break
    if msg.message == WM_KEYDOWN or msg.message == WM_SYSKEYDOWN:
      if msg.wParam == VK_ESCAPE or (msg.message == WM_SYSKEYDOWN and msg.wParam == VK_F4): break
      let idf = GetDlgCtrlID(GetFocus())
      if msg.wParam == VK_RETURN and (msg.lParam and (1 shl 30)) == 0 and idf != ID_DLG_AUDIO_CANCEL:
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
  if audioDialogOldProc != nil and IsWindow(dlg) != 0:
    discard SetWindowLongPtrW(dlg, -4, cast[LONG_PTR](audioDialogOldProc))
    audioDialogOldProc = nil
  discard EnableWindow(hwndChatParent, TRUE)
  if IsWindow(dlg) != 0: discard DestroyWindow(dlg)
  discard SetForegroundWindow(hwndChatParent)
  pcAudioButtonName(false)
  if not confirmou:
    discard SetFocus(hwndBtnPcAudio)
    falar(t("Recolhido.", "Collapsed.", "Contraído."))
    return
  if pids.len == 0:
    discard SetFocus(hwndBtnPcAudio)
    falar(t("Nenhum aplicativo marcado. Recolhido.", "No app checked. Collapsed.", "Ninguna aplicación marcada. Contraído."))
    return
  if openChatId.len == 0 or blockedByReadOnly() or voiceState != 0:
    discard SetFocus(hwndBtnPcAudio)
    falar(t("Já existe uma gravação em andamento.", "A recording is already in progress.", "Ya hay una grabación en curso."))
    return
  let gravou = iniciarGravacaoAplicativos(pids, includeMyVoiceInPcAudio)
  if gravou:
    voiceState = 1
    refreshOwnPresence()
    refreshVoiceBar()
    discard SetFocus(hwndBtnSend)
    falar(t("Enviar disponível.", "Send is available.", "Enviar disponible."))
  else:
    discard SetFocus(hwndBtnPcAudio)

proc openPcAudioMenu*() =
  ## Enter, Espaço ou Ctrl+Shift+R neste botão: abre o menu. Não inicia a gravação.
  if hwndBtnPcAudio == 0: return
  if openChatId.len == 0:
    falar(t("Abra uma conversa primeiro.", "Open a chat first.", "Abre un chat primero."))
    return
  if blockedByReadOnly(): return
  pcAudioButtonName(true)
  falar(t("Expandido.", "Expanded.", "Expandido."))
  let hMenu = CreatePopupMenu()
  discard AppendMenuW(hMenu, MF_STRING, ID_MENU_AUDIO_SYSTEM.UINT_PTR, t("Gravar todo o áudio do sistema", "Record all system audio", "Grabar todo el audio del sistema"))
  discard AppendMenuW(hMenu, MF_STRING, ID_MENU_AUDIO_APPS.UINT_PTR, t("Selecionar aplicativos para gravar", "Select apps to record", "Seleccionar aplicaciones para grabar"))
  discard AppendMenuW(hMenu, MF_SEPARATOR, 0, "")
  let marcaVoz = UINT(MF_STRING) or UINT(if includeMyVoiceInPcAudio: MF_CHECKED else: MF_UNCHECKED)
  discard AppendMenuW(hMenu, marcaVoz, ID_MENU_AUDIO_VOICE.UINT_PTR, t("Incluir minha voz", "Include my voice", "Incluir mi voz"))
  let voice = MenuCheck(id: ID_MENU_AUDIO_VOICE, onChange: proc(checked: bool) =
    includeMyVoiceInPcAudio = checked
    falar(if checked: t("Marcado. Minha voz incluída.", "Checked. My voice is included.", "Marcado. Mi voz incluida.")
          else: t("Desmarcado. Só o áudio do computador, sem a sua voz.", "Unchecked. Only the computer audio, without your voice.", "Desmarcado. Solo el audio del ordenador, sin tu voz.")))
  let cmd = mostrarPopup(hwndChatParent, hMenu, hwndBtnPcAudio, semVolta = true, checks = [voice])
  pcAudioButtonName(false)
  case cmd
  of ID_MENU_AUDIO_SYSTEM:
    startPcRecording()
  of ID_MENU_AUDIO_APPS:
    chooseAudioApps()
  else:
    falar(t("Recolhido.", "Collapsed.", "Contraído."))
    discard SetFocus(hwndBtnPcAudio)
