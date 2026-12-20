## "New status": keyboard. The handlers return true when the message is already handled.

import winim/lean
import std/strutils
import accessibility, i18n, new_status_media, new_status_posting, new_status_privacy, new_status_state,
  new_status_text, new_status_voice, new_status_controls, winutil

type
  KeyPress = object
    foco: HWND
    rep, shiftOn, ctrlOn, altOn: bool

proc handleExitKey(d: NewStatusDialog, msg: MSG, k: KeyPress): bool =
  ## Alt+F4 and Esc.
  if msg.message == WM_SYSKEYDOWN and msg.wParam == VK_F4:
    if d.confirmDiscard(): d.encerrarDlg = true
    return true

  if msg.wParam == VK_ESCAPE and not k.rep:
    if d.telaAtual == stPrivacidade:
      d.leavePrivacyScreen()
      return true
    if d.telaAtual == stVoz and d.vozEstado != evsOcioso:
      let estavaGravando = d.vozEstado == evsGravando
      d.discardRecording()
      d.updateScreen(d.ui.btnVozGravar)
      falar(if estavaGravando: t("Cancelado.", "Cancelled.", "Cancelado.")
            else: t("Gravação descartada.", "Recording discarded.", "Grabación descartada."))
      return true
    if d.confirmDiscard(): d.encerrarDlg = true
    return true

proc handleShortcut(d: NewStatusDialog, msg: MSG, k: KeyPress): bool =
  ## Shortcuts with Ctrl, and Shift+Insert.
  if k.ctrlOn and k.shiftOn and not k.altOn and msg.wParam == ord('R').WPARAM:
    if not k.rep and k.foco == d.ui.btnVozAudioPc and d.telaAtual == stVoz and d.vozEstado == evsOcioso:
      d.openAudioMenu()
    return true

  if k.ctrlOn and not k.altOn and not k.shiftOn and msg.wParam == ord('R').WPARAM:
    if not k.rep and d.telaAtual != stPrivacidade:
      d.recordingShortcut()
    return true

  if k.ctrlOn and k.shiftOn and not k.altOn and msg.wParam == ord('E').WPARAM and not k.rep:
    if d.telaAtual == stTexto:
      d.openEmojisFor(d.ui.edTexto)
      return true
    elif d.telaAtual == stMidiaPronta:
      d.openEmojisFor(d.ui.edLegenda)
      return true

  if not k.altOn and ((k.ctrlOn and msg.wParam == ord('V').WPARAM) or (k.shiftOn and not k.ctrlOn and msg.wParam == VK_INSERT)):
    if not k.rep and d.handlePaste(k.foco): return true

  if k.ctrlOn and not k.altOn and not k.shiftOn and msg.wParam == ord('A').WPARAM and
     k.foco in [d.ui.edTexto, d.ui.edLegenda, d.ui.edPrivBusca]:
    discard SendMessageW(k.foco, EM_SETSEL, 0, -1)
    return true

  if k.ctrlOn and not k.altOn and msg.wParam == VK_RETURN and not k.rep:
    if d.telaAtual in [stTexto, stMidiaPronta] or (d.telaAtual == stVoz and d.vozEstado == evsPronto):
      d.postNow()
    return true

proc moveTab(d: NewStatusDialog, k: KeyPress) =
  let ord = d.tabOrder()
  if ord.len > 0 and not k.rep:
    let ix = ord.find(k.foco)
    let prox = if ix < 0: 0 else: nextIndex(ix, (if k.shiftOn: -1 else: 1), ord.len)
    discard SetFocus(ord[prox])
    if not leitorDeTelaAtivo(): falar(d.ui.textoFocoAtual(ord[prox]))

proc handlePrivacyArrow(d: NewStatusDialog, msg: MSG, foco: HWND, dirSeta: int): bool =
  if foco in d.ui.checksPriv:
    let prox = d.ui.checksPriv[nextIndex(d.ui.checksPriv.find(foco), dirSeta, d.ui.checksPriv.len)]
    discard SetFocus(prox)
    if not leitorDeTelaAtivo(): falar(d.ui.textoFocoAtual(prox))
    return true
  if foco == d.ui.edPrivBusca and msg.wParam == VK_DOWN:
    d.focusPrivacyList()
    return true
  if foco == d.ui.lstPrivCont and msg.wParam == VK_UP and SendMessageW(d.ui.lstPrivCont, LB_GETCURSEL, 0, 0).int <= 0:
    discard SetFocus(d.ui.edPrivBusca)
    if not leitorDeTelaAtivo(): falar(t("Pesquisar contatos", "Search contacts", "Buscar contactos"))
    return true

proc handleArrow(d: NewStatusDialog, msg: MSG, foco: HWND): bool =
  let dirSeta = if msg.wParam in [VK_UP.WPARAM, VK_LEFT.WPARAM]: -1 else: 1
  if d.telaAtual == stMenu:
    let ord = d.tabOrder()
    let prox = if ord.find(foco) < 0: 0 else: nextIndex(ord.find(foco), dirSeta, ord.len)
    discard SetFocus(ord[prox])
    if not leitorDeTelaAtivo(): falar(getWinText(ord[prox]))
    return true
  if d.telaAtual == stTexto and (foco == d.ui.btnTxtCor or foco == d.ui.btnTxtFonte):
    d.nextColorOrFont(foco == d.ui.btnTxtCor, dirSeta)
    return true
  if d.telaAtual == stPrivacidade:
    return d.handlePrivacyArrow(msg, foco, dirSeta)

proc handleEnter(d: NewStatusDialog, foco: HWND, shiftOn: bool): bool =
  if foco == d.ui.edTexto or foco == d.ui.edLegenda:
    if not shiftOn:
      if foco == d.ui.edTexto and getWinText(d.ui.edTexto).strip().len == 0:
        falar(t("Digite um texto antes de publicar.", "Type some text before posting.", "Escribe un texto antes de publicar."))
      else:
        d.postNow()
      return true
  elif foco == d.ui.edPrivBusca and d.telaAtual == stPrivacidade:
    d.focusPrivacyList()
    return true
  elif foco == d.ui.lstPrivCont and d.telaAtual == stPrivacidade:
    d.confirmPrivacy()
    return true
  elif foco != 0:
    discard SendMessageW(foco, BM_CLICK, 0, 0)
    return true

proc handleKeyDown*(d: NewStatusDialog, msg: MSG, foco: HWND): bool =
  let k = KeyPress(foco: foco,
                   rep: (msg.lParam and (1 shl 30)) != 0,
                   shiftOn: (GetKeyState(VK_SHIFT) and 0x8000) != 0,
                   ctrlOn: (GetKeyState(VK_CONTROL) and 0x8000) != 0,
                   altOn: (GetKeyState(VK_MENU) and 0x8000) != 0)

  if d.handleExitKey(msg, k): return true
  if d.handleShortcut(msg, k): return true

  if msg.wParam == VK_TAB and not k.ctrlOn and not k.altOn:
    d.moveTab(k)
    return true

  let ehSeta = msg.wParam in [VK_UP.WPARAM, VK_DOWN.WPARAM, VK_LEFT.WPARAM, VK_RIGHT.WPARAM]
  if ehSeta and not k.ctrlOn and not k.altOn and d.handleArrow(msg, foco): return true

  if d.telaAtual == stPrivacidade and foco == d.ui.lstPrivCont and msg.wParam == VK_SPACE and not k.rep:
    d.toggleSelectedContact()
    return true

  if msg.wParam == VK_RETURN and not k.rep and d.handleEnter(foco, k.shiftOn): return true

  if d.telaAtual == stVoz and d.vozEstado == evsGravando and not k.ctrlOn and not k.altOn and msg.wParam == VK_SPACE:
    if not k.rep: d.toggleRecordingPause()
    return true

  if msg.wParam == VK_SPACE and not k.rep and foco notin [d.ui.edTexto, d.ui.edLegenda, d.ui.edPrivBusca, d.ui.lstPrivCont] and foco != 0:
    discard SendMessageW(foco, BM_CLICK, 0, 0)
    return true
