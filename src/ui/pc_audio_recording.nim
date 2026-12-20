## Records the sound of the computer: all of it or the chosen apps.

import winim/lean
import accessibility, winutil, audio, message_popup, i18n
import chat_access, chat_layout, chat_windows, open_chat_state, typing_state

const
  ID_MENU_AUDIO_SISTEMA = 9101
  ID_MENU_AUDIO_APPS = 9102
  ID_MENU_AUDIO_VOZ = 9103
  ID_DLG_AUDIO_LISTA = 9110
  ID_DLG_AUDIO_GRAVAR = 9111
  ID_DLG_AUDIO_CANCELAR = 9112

var incluirMinhaVozAudioPc = true
  ## Marcada por padrão: a voz entra junto. Desmarcada: só o som do computador.

var appsJanelaAudio: seq[tuple[pid: DWORD, titulo: string]]

var dlgAudioProcAntigo: WNDPROC

var dlgAudioPediuOk = false

var dlgAudioPediuCancela = false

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

proc procDlgAudio(hwnd: HWND, msg: UINT, wParam: WPARAM, lParam: LPARAM): LRESULT {.stdcall.} =
  ## O clique em OK/Cancelar chega aqui (o laço não vê o WM_COMMAND, que é enviado por dentro).
  if msg == WM_COMMAND:
    let id = (wParam and 0xFFFF).int
    if id == ID_DLG_AUDIO_GRAVAR:
      dlgAudioPediuOk = true
      discard PostMessageW(hwnd, WM_NULL, 0, 0)
      return 0
    if id in [ID_DLG_AUDIO_CANCELAR, IDCANCEL.int]:   # IDCANCEL: the X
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
  while IsWindow(dlg) != 0 and nextModalMessage(msg):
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
