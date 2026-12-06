## Janela acessível de Configurações do WhatsApp (Conversas).
## Mantém a arquitetura de diálogos "#32770" nativos do LiteZapp (convmenu, msgacoes, msgmenu),
## garantindo ID único (HMENU), hInstance válido e estilo limpo (sem WS_GROUP/OWNERDRAW em caixas).
import winim/lean
import std/strutils
import acessibilidade, winutil, configregras, modelo_transcricao, transcricao

const
  ID_CFG_LISTA_SECOES = 9502
  ID_CFG_BTN_FECHAR   = 9505

  ID_CONV_BTN_TRANS   = 9511
  ID_CONV_BTN_VOLTAR  = 9512

  ID_TRANS_LBL_MODO   = 9521
  ID_TRANS_CHK_MANUAL = 9522
  ID_TRANS_CHK_NUNCA  = 9523
  ID_TRANS_BTN_IDIOMA = 9524
  ID_TRANS_BTN_VOLTAR = 9525

  ID_IDIOMA_LISTA     = 9531
  ID_IDIOMA_OK        = 9532
  ID_IDIOMA_CANCELAR  = 9533

var
  janelaTopoCfg: HWND = 0
  hwndRaizCfg: HWND = 0
  cfgAtual: ConfigLiteZapp
  procDlgOriginal: LONG_PTR = 0

proc configDlgWndProc(hwnd: HWND, uMsg: UINT, wParam: WPARAM, lParam: LPARAM): LRESULT {.stdcall.} =
  if uMsg == WM_CLOSE:
    discard SetWindowLongPtrW(hwnd, GWLP_USERDATA, 1)
    return 0
  CallWindowProcW(cast[WNDPROC](procDlgOriginal), hwnd, uMsg, wParam, lParam)

proc instalarFechamentoX(dlg: HWND) =
  discard SetWindowLongPtrW(dlg, GWLP_USERDATA, 0)
  let ant = SetWindowLongPtrW(dlg, GWLP_WNDPROC, cast[LONG_PTR](configDlgWndProc))
  if procDlgOriginal == 0: procDlgOriginal = ant

proc fechadoPeloX(dlg: HWND): bool {.inline.} =
  GetWindowLongPtrW(dlg, GWLP_USERDATA) != 0

proc configJanelaAberta*(): bool =
  janelaTopoCfg != 0 and IsWindow(janelaTopoCfg) != 0 and IsWindowVisible(janelaTopoCfg) != 0

proc focarConfig*() =
  let dlg = janelaTopoCfg
  if dlg == 0 or IsWindow(dlg) == 0 or IsWindowVisible(dlg) == 0: return
  if IsIconic(dlg) != 0: discard ShowWindow(dlg, SW_RESTORE)
  discard SetForegroundWindow(dlg)

proc anunciarEstadoBotao(h: HWND) =
  if leitorDeTelaAtivo() or h == 0: return
  falar(getWinText(h) & (if isChecked(h): ", marcado" else: ", desmarcado"))

proc abrirIdiomaDialogo(pai: HWND, font: WPARAM) =
  let dlg = criarDialogoModal(pai, "Idioma da transcrição", 400, 420)
  if dlg == 0: return
  instalarFechamentoX(dlg)
  let anterior = janelaTopoCfg
  janelaTopoCfg = dlg

  var rc: RECT
  discard GetClientRect(dlg, rc.addr)
  let cw = rc.right.int
  let ch = rc.bottom.int
  let lst = criarControleDlg(dlg, "LISTBOX", "",
    WS_TABSTOP or WS_VSCROLL or LBS_NOINTEGRALHEIGHT,
    12, 12, cw - 24, ch - 68, ID_IDIOMA_LISTA, font, WS_EX_CLIENTEDGE)
  for item in IDIOMAS_TRANSCRICAO:
    listaAdicionar(lst, item.nome)

  let btnOk = criarControleDlg(dlg, "BUTTON", "Confirmar",
    WS_TABSTOP or BS_DEFPUSHBUTTON, cw - 224, ch - 44, 100, 30, ID_IDIOMA_OK, font)
  let btnCancel = criarControleDlg(dlg, "BUTTON", "Cancelar",
    WS_TABSTOP or BS_PUSHBUTTON, cw - 114, ch - 44, 100, 30, ID_IDIOMA_CANCELAR, font)

  let idxIni = indiceIdiomaPorCodigo(cfgAtual.transcricaoIdioma)
  discard SendMessageW(lst, LB_SETCURSEL, idxIni.WPARAM, 0)

  discard EnableWindow(pai, FALSE)
  discard SetForegroundWindow(dlg)
  discard SetFocus(lst)
  if not leitorDeTelaAtivo():
    falar("Idioma da transcrição. " & IDIOMAS_TRANSCRICAO[idxIni].nome)

  var confirmado = false
  var msg: MSG
  while IsWindow(dlg) != 0 and not fechadoPeloX(dlg) and GetMessage(msg.addr, 0, 0, 0) > 0:
    let foco = GetFocus()
    if msg.message == WM_KEYDOWN or msg.message == WM_SYSKEYDOWN:
      if (msg.wParam == VK_ESCAPE and (msg.lParam and (1 shl 30)) == 0) or
         (msg.message == WM_SYSKEYDOWN and msg.wParam == VK_F4):
        break
      if (msg.lParam and (1 shl 30)) == 0:
        if msg.wParam == VK_RETURN:
          if foco == btnCancel: break
          confirmado = true
          break
        if msg.wParam == VK_SPACE and foco == btnOk:
          confirmado = true
          break
        if msg.wParam == VK_SPACE and foco == btnCancel:
          break
    if msg.message == WM_LBUTTONUP:
      if msg.hwnd == btnOk:
        confirmado = true
        break
      if msg.hwnd == btnCancel:
        break
    if msg.message == WM_LBUTTONDBLCLK and msg.hwnd == lst:
      confirmado = true
      break
    if IsDialogMessage(dlg, msg.addr) != 0:
      if msg.message == WM_KEYDOWN and msg.wParam == VK_TAB and not leitorDeTelaAtivo():
        let nf = GetFocus()
        if nf == lst:
          let i = SendMessageW(lst, LB_GETCURSEL, 0, 0).int
          if i >= 0 and i < IDIOMAS_TRANSCRICAO.len: falar(IDIOMAS_TRANSCRICAO[i].nome)
        elif nf in [btnOk, btnCancel]:
          falar(getWinText(nf))
      continue
    discard TranslateMessage(msg.addr)
    discard DispatchMessage(msg.addr)
    if fechadoPeloX(dlg): break
    if msg.message == WM_KEYDOWN and
       msg.wParam in [VK_UP.WPARAM, VK_DOWN.WPARAM, VK_HOME.WPARAM, VK_END.WPARAM] and
       foco == lst and not leitorDeTelaAtivo():
      let i = SendMessageW(lst, LB_GETCURSEL, 0, 0).int
      if i >= 0 and i < IDIOMAS_TRANSCRICAO.len:
        falar(IDIOMAS_TRANSCRICAO[i].nome)

  if confirmado:
    let i = SendMessageW(lst, LB_GETCURSEL, 0, 0).int
    if i >= 0 and i < IDIOMAS_TRANSCRICAO.len:
      cfgAtual.transcricaoIdioma = IDIOMAS_TRANSCRICAO[i].codigo
      discard salvarConfigApp(cfgAtual)

  janelaTopoCfg = anterior
  discard EnableWindow(pai, TRUE)
  if IsWindow(dlg) != 0: discard DestroyWindow(dlg)
  discard SetForegroundWindow(pai)

proc textoBtnIdioma(): string =
  "Idioma da transcrição: " & nomeIdiomaPorCodigo(cfgAtual.transcricaoIdioma) &
    " — Idioma da maioria das mensagens que você recebe"

proc abrirTranscricoesDialogo(pai: HWND, font: WPARAM) =
  let dlg = criarDialogoModal(pai, "Transcrições de mensagens de voz", 540, 290)
  if dlg == 0: return
  instalarFechamentoX(dlg)
  let anterior = janelaTopoCfg
  janelaTopoCfg = dlg

  var rc: RECT
  discard GetClientRect(dlg, rc.addr)
  let cw = rc.right.int
  let lblModo = criarControleDlg(dlg, "STATIC", "Receber transcrições", SS_LEFT,
    16, 14, cw - 32, 22, ID_TRANS_LBL_MODO, font)
  let chkManual = mkCheck(dlg, "Manualmente", 28, 42, cw - 56, 26,
    ID_TRANS_CHK_MANUAL, cfgAtual.transcricaoModo == mtManualmente, font)
  let chkNunca = mkCheck(dlg, "Nunca", 28, 72, cw - 56, 26,
    ID_TRANS_CHK_NUNCA, cfgAtual.transcricaoModo == mtNunca, font)
  let btnIdioma = criarControleDlg(dlg, "BUTTON", textoBtnIdioma(),
    WS_TABSTOP or BS_PUSHBUTTON or BS_LEFT or BS_MULTILINE,
    16, 114, cw - 32, 54, ID_TRANS_BTN_IDIOMA, font)
  let btnVoltar = criarControleDlg(dlg, "BUTTON", "Voltar para Conversas",
    WS_TABSTOP or BS_PUSHBUTTON, 16, 186, 200, 32, ID_TRANS_BTN_VOLTAR, font)
  discard lblModo

  discard EnableWindow(pai, FALSE)
  discard SetForegroundWindow(dlg)
  discard SetFocus(chkManual)
  if not leitorDeTelaAtivo():
    falar("Transcrições de mensagens de voz. ")
    anunciarEstadoBotao(chkManual)

  proc sincronizarModoPorControle(alvo: HWND, falarAlteracao: bool) =
    if not isChecked(alvo):
      setChecked(alvo, true)
      if falarAlteracao: anunciarEstadoBotao(alvo)
      return
    var novo = cfgAtual.transcricaoModo
    if alvo == chkManual:
      setChecked(chkNunca, false)
      novo = mtManualmente
    elif alvo == chkNunca:
      setChecked(chkManual, false)
      novo = mtNunca
    if novo != cfgAtual.transcricaoModo:
      cfgAtual.transcricaoModo = novo
      discard salvarConfigApp(cfgAtual)
      if novo == mtManualmente:
        let aviso = garantirModeloTranscricao(hwndRaizCfg)
        if aviso.len > 0:
          if not leitorDeTelaAtivo(): falar(aviso, false)
          let icone = if aviso.startsWith("Não foi possível"): MB_ICONWARNING else: MB_ICONINFORMATION
          discard MessageBoxW(dlg, aviso, "Transcrições de mensagens de voz", (MB_OK or icone).UINT)
          discard SetFocus(alvo)
        elif falarAlteracao:
          anunciarEstadoBotao(alvo)
      else:
        if falarAlteracao: anunciarEstadoBotao(alvo)
        liberarContextoTranscricao()

  var msg: MSG
  while IsWindow(dlg) != 0 and not fechadoPeloX(dlg) and GetMessage(msg.addr, 0, 0, 0) > 0:
    let foco = GetFocus()
    if msg.message == WM_KEYDOWN or msg.message == WM_SYSKEYDOWN:
      if (msg.wParam == VK_ESCAPE and (msg.lParam and (1 shl 30)) == 0) or
         (msg.message == WM_SYSKEYDOWN and msg.wParam == VK_F4):
        break
      if msg.wParam == VK_DOWN and foco == chkManual:
        discard SetFocus(chkNunca)
        if not leitorDeTelaAtivo(): anunciarEstadoBotao(chkNunca)
        continue
      if msg.wParam == VK_UP and foco == chkNunca:
        discard SetFocus(chkManual)
        if not leitorDeTelaAtivo(): anunciarEstadoBotao(chkManual)
        continue
      if msg.wParam == VK_RETURN or (msg.wParam == VK_SPACE and (foco == btnVoltar or foco == btnIdioma)):
        if (msg.lParam and (1 shl 30)) != 0: continue
        if foco == btnVoltar:
          break
        if foco == btnIdioma:
          abrirIdiomaDialogo(dlg, font)
          setWinText(btnIdioma, textoBtnIdioma())
          discard SetFocus(btnIdioma)
          if not leitorDeTelaAtivo(): falar(getWinText(btnIdioma))
          continue
        if msg.wParam == VK_RETURN:
          continue
    if msg.message == WM_LBUTTONUP:
      if msg.hwnd == btnVoltar:
        break
      if msg.hwnd == btnIdioma:
        abrirIdiomaDialogo(dlg, font)
        setWinText(btnIdioma, textoBtnIdioma())
        discard SetFocus(btnIdioma)
        if not leitorDeTelaAtivo(): falar(getWinText(btnIdioma))
        continue
    if IsDialogMessage(dlg, msg.addr) != 0:
      if msg.message == WM_KEYDOWN and msg.wParam == VK_TAB and not leitorDeTelaAtivo():
        let nf = GetFocus()
        if nf == chkManual or nf == chkNunca: anunciarEstadoBotao(nf)
        elif nf in [btnIdioma, btnVoltar]: falar(getWinText(nf))
      elif msg.message == WM_KEYUP and msg.wParam == VK_SPACE and
           (foco == chkManual or foco == chkNunca):
        sincronizarModoPorControle(foco, true)
      continue
    discard TranslateMessage(msg.addr)
    discard DispatchMessage(msg.addr)
    if fechadoPeloX(dlg): break
    if msg.message == WM_LBUTTONUP and (msg.hwnd == chkManual or msg.hwnd == chkNunca):
      sincronizarModoPorControle(msg.hwnd, true)

  janelaTopoCfg = anterior
  discard EnableWindow(pai, TRUE)
  if IsWindow(dlg) != 0: discard DestroyWindow(dlg)
  discard SetForegroundWindow(pai)

proc textoBtnTranscricoes(): string =
  "Transcrições de mensagens de voz — " & resumoTranscricao(cfgAtual) & "  >"

proc abrirConversasDialogo(pai: HWND, font: WPARAM) =
  let dlg = criarDialogoModal(pai, "Conversas", 520, 200)
  if dlg == 0: return
  instalarFechamentoX(dlg)
  let anterior = janelaTopoCfg
  janelaTopoCfg = dlg

  var rc: RECT
  discard GetClientRect(dlg, rc.addr)
  let cw = rc.right.int
  let btnTrans = criarControleDlg(dlg, "BUTTON", textoBtnTranscricoes(),
    WS_TABSTOP or BS_PUSHBUTTON or BS_LEFT or BS_MULTILINE,
    16, 18, cw - 32, 56, ID_CONV_BTN_TRANS, font)
  let btnVoltar = criarControleDlg(dlg, "BUTTON", "Voltar",
    WS_TABSTOP or BS_PUSHBUTTON, 16, 94, 140, 32, ID_CONV_BTN_VOLTAR, font)

  discard EnableWindow(pai, FALSE)
  discard SetForegroundWindow(dlg)
  discard SetFocus(btnTrans)
  if not leitorDeTelaAtivo():
    falar("Conversas. " & textoBtnTranscricoes())

  var msg: MSG
  while IsWindow(dlg) != 0 and not fechadoPeloX(dlg) and GetMessage(msg.addr, 0, 0, 0) > 0:
    let foco = GetFocus()
    if msg.message == WM_KEYDOWN or msg.message == WM_SYSKEYDOWN:
      if (msg.wParam == VK_ESCAPE and (msg.lParam and (1 shl 30)) == 0) or
         (msg.message == WM_SYSKEYDOWN and msg.wParam == VK_F4):
        break
      if msg.wParam == VK_RETURN or msg.wParam == VK_SPACE:
        if (msg.lParam and (1 shl 30)) != 0: continue
        if foco == btnVoltar:
          break
        if foco == btnTrans:
          abrirTranscricoesDialogo(dlg, font)
          setWinText(btnTrans, textoBtnTranscricoes())
          discard SetFocus(btnTrans)
          if not leitorDeTelaAtivo(): falar(getWinText(btnTrans))
          continue
    if msg.message == WM_LBUTTONUP:
      if msg.hwnd == btnVoltar:
        break
      if msg.hwnd == btnTrans:
        abrirTranscricoesDialogo(dlg, font)
        setWinText(btnTrans, textoBtnTranscricoes())
        discard SetFocus(btnTrans)
        if not leitorDeTelaAtivo(): falar(getWinText(btnTrans))
        continue
    if IsDialogMessage(dlg, msg.addr) != 0: continue
    discard TranslateMessage(msg.addr)
    discard DispatchMessage(msg.addr)
    if fechadoPeloX(dlg): break

  janelaTopoCfg = anterior
  discard EnableWindow(pai, TRUE)
  if IsWindow(dlg) != 0: discard DestroyWindow(dlg)
  discard SetForegroundWindow(pai)

proc abrirConfiguracoes*(pai: HWND, hFont: HFONT = 0) =
  ## Abre a janela de Configurações do WhatsApp como janela filha (owned) da principal.
  if pai == 0: return
  if configJanelaAberta():
    focarConfig()
    return

  cfgAtual = carregarConfigApp(forcarDisco = true)
  hwndRaizCfg = pai
  let font = fontePadraoDialogo(hFont)
  let dlg = criarDialogoModal(pai, "Configurações do WhatsApp", 380, 220)
  if dlg == 0: return
  instalarFechamentoX(dlg)
  janelaTopoCfg = dlg

  var rc: RECT
  discard GetClientRect(dlg, rc.addr)
  let cw = rc.right.int
  let ch = rc.bottom.int
  let lstSec = criarControleDlg(dlg, "LISTBOX", "",
    WS_TABSTOP or WS_VSCROLL or LBS_NOINTEGRALHEIGHT,
    16, 16, cw - 32, ch - 76, ID_CFG_LISTA_SECOES, font, WS_EX_CLIENTEDGE)
  listaAdicionar(lstSec, "Conversas")
  discard SendMessageW(lstSec, LB_SETCURSEL, 0, 0)

  let btnFechar = criarControleDlg(dlg, "BUTTON", "Fechar",
    WS_TABSTOP or BS_PUSHBUTTON, cw - 136, ch - 46, 120, 32, ID_CFG_BTN_FECHAR, font)

  proc abrirSecaoSelecionada() =
    let idx = SendMessageW(lstSec, LB_GETCURSEL, 0, 0).int
    if idx == 0:
      abrirConversasDialogo(dlg, font)
    discard SetFocus(lstSec)

  discard EnableWindow(pai, FALSE)
  discard SetForegroundWindow(dlg)
  discard SetFocus(lstSec)
  if not leitorDeTelaAtivo():
    falar("Configurações do WhatsApp. Conversas.")

  var msg: MSG
  while IsWindow(dlg) != 0 and not fechadoPeloX(dlg) and GetMessage(msg.addr, 0, 0, 0) > 0:
    let foco = GetFocus()
    if msg.message == WM_KEYDOWN or msg.message == WM_SYSKEYDOWN:
      if (msg.wParam == VK_ESCAPE and (msg.lParam and (1 shl 30)) == 0) or
         (msg.message == WM_SYSKEYDOWN and msg.wParam == VK_F4):
        break
      if (msg.wParam == VK_RETURN or msg.wParam == VK_SPACE) and foco == btnFechar:
        if (msg.lParam and (1 shl 30)) == 0: break
        continue
      if foco == lstSec and msg.wParam == VK_RETURN:
        if (msg.lParam and (1 shl 30)) == 0:
          abrirSecaoSelecionada()
        continue
    if msg.message == WM_LBUTTONUP and msg.hwnd == btnFechar:
      break
    if msg.message == WM_LBUTTONDBLCLK and msg.hwnd == lstSec:
      abrirSecaoSelecionada()
      continue
    if IsDialogMessage(dlg, msg.addr) != 0:
      if msg.message == WM_KEYDOWN and msg.wParam == VK_TAB and not leitorDeTelaAtivo():
        let nf = GetFocus()
        if nf == lstSec: falar("Conversas")
        elif nf == btnFechar: falar("Fechar")
      continue
    discard TranslateMessage(msg.addr)
    discard DispatchMessage(msg.addr)
    if fechadoPeloX(dlg): break

  janelaTopoCfg = 0
  discard EnableWindow(pai, TRUE)
  if IsWindow(dlg) != 0: discard DestroyWindow(dlg)
  if IsWindow(pai) != 0 and IsWindowVisible(pai) != 0:
    discard SetForegroundWindow(pai)
