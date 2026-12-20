## Accessible "New status" dialog: text, photo or video, voice, and who can view it. Each part is in a
## new_status_*.nim module; here are opening, the message loop and closing. The audience rules are in
## status_audience.nim, the modal base in status_modal.nim and the controls in new_status_controls.nim.

import winim/lean
import accessibility, audio, contact_rules, i18n, new_status_commands, new_status_keyboard, new_status_media,
  new_status_posting, new_status_privacy, new_status_state, new_status_text, new_status_voice, new_status_controls,
  status_audience, status_modal, status_rules, winutil

export notificarPublicacaoStatus, CbStatusPublicado

var
  newContacts: seq[ItemContatoUi]
  contactsChanged = false

proc atualizarContatosNovoStatus*(novos: seq[ItemContatoUi]) =
  ## Mantém a lista de privacidade sincronizada caso `/all-contacts` termine com o diálogo aberto.
  if openDialog == 0 or IsWindow(openDialog) == 0: return
  newContacts = novos
  contactsChanged = true

proc reloadContactsIfRequested(d: NewStatusDialog) =
  ## The address book changed while the window was open.
  if contactsChanged:
    contactsChanged = false
    d.audience.contatosPrivTodos = filtrarContatosSalvos(newContacts)
    if d.telaAtual == stPrivacidade:
      d.fillPrivacyList()
      if d.audience.modoPriv != mpsContatos:
        d.updateScreen(GetFocus())

proc handleDroppedFile(d: NewStatusDialog) =
  let arqDrop = takeDroppedFile()
  if arqDrop.len > 0:
    d.useMedia(arqDrop, deClipboard = false,
                           focoErro = (if d.midiaCaminho.len > 0: d.ui.btnMidiaTrocar else: d.ui.btnMidiaEscolher))

proc handleTimer(d: NewStatusDialog, timer: WPARAM) =
  if timer == TIMER_VOICE and d.vozEstado == evsGravando and not d.vozPausada:
    inc d.vozSegundos
    if d.vozSegundos mod 10 == 0: falar($d.vozSegundos & t(" segundos.", " seconds.", " segundos."), false)
    if d.vozSegundos >= MAX_DURACAO_VIDEO_STATUS_SEG: d.toggleRecording()
  elif timer == TIMER_PREVIEW and d.vozPreviaTocando and not tocando:
    d.vozPreviaTocando = false
    discard KillTimer(d.dlg, TIMER_PREVIEW)
    setWinText(d.ui.btnVozOuvir, t("Ouvir", "Play", "Escuchar"))
  elif timer == TIMER_PRIVACY_SEARCH:
    discard KillTimer(d.dlg, TIMER_PRIVACY_SEARCH)
    if d.telaAtual == stPrivacidade and IsWindowVisible(d.ui.lstPrivCont) != 0:
      falar(textoContagemContatos(d.contatosPrivVisiveis.len))

proc runLoop(d: NewStatusDialog) =
  var msg: MSG
  darTeclas(d.dlg)
  while not d.encerrarDlg and IsWindow(d.dlg) != 0 and nextModalMessage(msg):
    traduzirTeclaAcesso(d.dlg, msg)
    d.reloadContactsIfRequested()
    d.handleDroppedFile()

    if msg.message == WM_TIMER and msg.hwnd == d.dlg:
      d.handleTimer(msg.wParam)
      continue

    let foco = GetFocus()
    if msg.message in [WM_KEYDOWN.UINT, WM_SYSKEYDOWN.UINT] and d.handleKeyDown(msg, foco): continue

    if msg.message == WM_CHAR and msg.wParam == VK_RETURN.WPARAM and (foco == d.ui.edTexto or foco == d.ui.edLegenda):
      if (GetKeyState(VK_SHIFT) and 0x8000) == 0: continue

    if IsDialogMessage(d.dlg, msg.addr) == 0:
      discard TranslateMessage(msg.addr)
      discard DispatchMessage(msg.addr)
    d.syncTextState()
    # The X asks before discarding, like Esc. The question clears the X request when it closes.
    if modalClosedByX() and not d.encerrarDlg and d.confirmDiscard(): d.encerrarDlg = true

proc resetSharedState(contatosSalvos: seq[ItemContatoUi]) =
  postPending = false
  postFinished = false
  postOk = false
  postKind = ""
  postError = ""
  discard takeDroppedFile()
  contactsChanged = false
  newContacts = contatosSalvos

proc showFirstScreen(d: NewStatusDialog, pai: HWND) =
  d.updateScreen(d.ui.btnMenuTexto)
  discard EnableWindow(pai, FALSE)
  discard SetForegroundWindow(d.dlg)
  discard SetFocus(d.ui.btnMenuTexto)
  if not leitorDeTelaAtivo():   # a screen reader already says the title and "dialog"
    falar(t("Novo status, diálogo.", "New status, dialog.", "Nuevo estado, diálogo."))

proc abrirNovoStatusDialogo*(pai: HWND, hFont: HFONT,
                             contatosSalvos: seq[ItemContatoUi],
                             aoPublicar: CbStatusPublicado) =
  ## Abre o diálogo modal acessível "Novo status" (Texto, Foto ou vídeo, Voz, Privacidade).
  if pai == 0: return
  if openDialog != 0 and IsWindow(openDialog) != 0:
    discard SetForegroundWindow(openDialog)
    return

  resetSharedState(contatosSalvos)
  let d = NewStatusDialog(hFont: hFont, aoPublicar: aoPublicar, telaAtual: stMenu, telaOrigemPriv: stTexto)
  let m = iniciarModalNs(pai, t("Novo status", "New status", "Nuevo estado"), 560, 490,
    proc(id, code: int) =
      if d.ready: d.handleCommand(id, code),
    comDrag = true)
  if m.dlg == 0: return
  d.dlg = m.dlg
  openDialog = d.dlg
  d.ui = createNewStatusControls(d.dlg, hFont)
  d.btnOrigemPriv = d.ui.btnTxtPriv
  d.audience.contatosPrivTodos = filtrarContatosSalvos(newContacts)
  d.ready = true

  d.showFirstScreen(pai)
  d.runLoop()

  discard KillTimer(d.dlg, TIMER_PRIVACY_SEARCH)
  if not postPending: d.discardRecording()   # still posting: the file is being read
  openDialog = 0
  finalizarModalNs(d.dlg, pai, (if postOk: 0.HWND else: m.focoAntes), m.prevProc, m.prevCb, comDrag = true)
  if postOk:
    falar(t("Status publicado.", "Status posted.", "Estado publicado."))
