## Janela acessível de Configurações do WhatsApp (Conversas).
## Mantém a arquitetura de diálogos "#32770" nativos do LiteZapp (convmenu, msgacoes, msgmenu),
## garantindo ID único (HMENU), hInstance válido e estilo limpo (sem WS_GROUP/OWNERDRAW em caixas).
import winim/lean
import std/strutils
import acessibilidade, winutil, configregras, modelo_transcricao, transcricao, chavesapi, transcricao_online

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

  ID_TRANS_BTN_SERVICO = 9526

  ID_SERV_LBL_LISTA   = 9541
  ID_SERV_LISTA       = 9542
  ID_SERV_LBL_AJUDA   = 9543
  ID_SERV_LBL_CHAVE   = 9544
  ID_SERV_EDIT_CHAVE  = 9545
  ID_SERV_CHK_MOSTRAR = 9546
  ID_SERV_SALVAR      = 9547
  ID_SERV_CANCELAR    = 9548

  ID_NOTIF_LBL_MSG    = 9551
  ID_NOTIF_MSG_SOM    = 9552
  ID_NOTIF_MSG_ALERTA = 9553
  ID_NOTIF_MSG_PREVIA = 9554
  ID_NOTIF_LBL_GRUPO  = 9555
  ID_NOTIF_GRP_SOM    = 9556
  ID_NOTIF_GRP_ALERTA = 9557
  ID_NOTIF_GRP_PREVIA = 9558
  ID_NOTIF_LBL_AJUDA  = 9559
  ID_NOTIF_BTN_VOLTAR = 9560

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

const MOTORES_TRANSCRICAO = [moLocal, moGemini, moOpenAI, moGroq]

proc ajudaMotor(motor: MotorTranscricao): string =
  case motor
  of moLocal: "Transcreve no próprio computador, sem internet e sem chave. Baixa o modelo Whisper (cerca de 250 MB) na primeira vez."
  of moGemini: "O áudio vai para o Google. Crie a chave grátis em aistudio.google.com, opção Get API key."
  of moOpenAI: "O áudio vai para a OpenAI, cobrado por minuto. Crie a chave em platform.openai.com, opção API keys."
  of moGroq: "O áudio vai para a Groq, com cota grátis. Crie a chave em console.groq.com, opção API Keys."

proc abrirServicoDialogo(pai: HWND, font: WPARAM) =
  ## Escolhe onde transcrever (offline ou online) e guarda a chave de API do serviço online (DPAPI).
  let dlg = criarDialogoModal(pai, "Serviço de transcrição", 560, 400)
  if dlg == 0: return
  instalarFechamentoX(dlg)
  let anterior = janelaTopoCfg
  janelaTopoCfg = dlg

  var rc: RECT
  discard GetClientRect(dlg, rc.addr)
  let cw = rc.right.int
  let ch = rc.bottom.int
  discard criarControleDlg(dlg, "STATIC", "Serviço de transcrição", SS_LEFT,
    12, 10, cw - 24, 20, ID_SERV_LBL_LISTA, font)
  let lst = criarControleDlg(dlg, "LISTBOX", "",
    WS_TABSTOP or WS_VSCROLL or LBS_NOINTEGRALHEIGHT or LBS_NOTIFY,
    12, 32, cw - 24, 92, ID_SERV_LISTA, font, WS_EX_CLIENTEDGE)
  for m in MOTORES_TRANSCRICAO: listaAdicionar(lst, rotuloMotorTranscricao(m))
  let lblAjuda = criarControleDlg(dlg, "STATIC", "", SS_LEFT,
    12, 132, cw - 24, 58, ID_SERV_LBL_AJUDA, font)
  let lblChave = criarControleDlg(dlg, "STATIC", "Chave de API", SS_LEFT,
    12, 198, cw - 24, 20, ID_SERV_LBL_CHAVE, font)
  let edtChave = criarControleDlg(dlg, "EDIT", "",
    WS_TABSTOP or ES_AUTOHSCROLL or ES_PASSWORD,
    12, 220, cw - 24, 28, ID_SERV_EDIT_CHAVE, font, WS_EX_CLIENTEDGE)
  let chkMostrar = mkCheck(dlg, "Mostrar a chave", 12, 256, cw - 24, 26, ID_SERV_CHK_MOSTRAR, false, font)
  let btnSalvar = criarControleDlg(dlg, "BUTTON", "Salvar",
    WS_TABSTOP or BS_DEFPUSHBUTTON, cw - 224, ch - 44, 100, 30, ID_SERV_SALVAR, font)
  let btnCancel = criarControleDlg(dlg, "BUTTON", "Cancelar",
    WS_TABSTOP or BS_PUSHBUTTON, cw - 114, ch - 44, 100, 30, ID_SERV_CANCELAR, font)
  let charSenha = SendMessageW(edtChave, EM_GETPASSWORDCHAR, 0, 0)

  # Chaves já salvas de cada serviço: trocar de serviço na lista não perde o que foi digitado.
  var chaves: array[MotorTranscricao, string]
  for m in MOTORES_TRANSCRICAO: chaves[m] = chaveApi(m)
  var atual = cfgAtual.transcricaoMotor

  proc mostrarMotor(m: MotorTranscricao) =
    setWinText(lblAjuda, ajudaMotor(m))
    setWinText(lblChave, if motorOnline(m): "Chave de API do " & nomeServico(m) else: "Chave de API (não precisa no modo offline)")
    setWinText(edtChave, chaves[m])
    discard EnableWindow(edtChave, if motorOnline(m): TRUE else: FALSE)
    discard EnableWindow(chkMostrar, if motorOnline(m): TRUE else: FALSE)

  proc trocarSeMudou(falarAjuda: bool) =
    let i = SendMessageW(lst, LB_GETCURSEL, 0, 0).int
    if i < 0 or i >= MOTORES_TRANSCRICAO.len: return
    let m = MOTORES_TRANSCRICAO[i]
    if m == atual: return
    chaves[atual] = getWinText(edtChave).strip()
    atual = m
    mostrarMotor(m)
    if falarAjuda:
      # O leitor de tela já lê o item da lista: aqui só a explicação, sem interromper.
      if leitorDeTelaAtivo(): falar(ajudaMotor(m), false)
      else: falar(rotuloMotorTranscricao(m) & ". " & ajudaMotor(m))

  discard SendMessageW(lst, LB_SETCURSEL, MOTORES_TRANSCRICAO.find(atual).WPARAM, 0)
  mostrarMotor(atual)

  discard EnableWindow(pai, FALSE)
  discard SetForegroundWindow(dlg)
  discard SetFocus(lst)
  falar("Serviço de transcrição. " & rotuloMotorTranscricao(atual) & ". " & ajudaMotor(atual) &
        " Setas escolhem o serviço, Tab vai para a chave, Enter salva.", false)

  var confirmado = false
  var msg: MSG
  while true:
    confirmado = false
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
          if msg.wParam == VK_SPACE and foco == btnSalvar:
            confirmado = true
            break
          if msg.wParam == VK_SPACE and foco == btnCancel:
            break
      if msg.message == WM_LBUTTONUP:
        if msg.hwnd == btnSalvar:
          confirmado = true
          break
        if msg.hwnd == btnCancel:
          break
      if IsDialogMessage(dlg, msg.addr) == 0:
        discard TranslateMessage(msg.addr)
        discard DispatchMessage(msg.addr)
      if fechadoPeloX(dlg): break
      if foco == lst and (msg.message == WM_KEYUP or msg.message == WM_LBUTTONUP):
        trocarSeMudou(true)
      if (msg.message == WM_KEYUP and msg.wParam == VK_SPACE and foco == chkMostrar) or
         (msg.message == WM_LBUTTONUP and msg.hwnd == chkMostrar):
        let mostrar = isChecked(chkMostrar)
        discard SendMessageW(edtChave, EM_SETPASSWORDCHAR, (if mostrar: 0.WPARAM else: charSenha.WPARAM), 0)
        discard InvalidateRect(edtChave, nil, TRUE)
        falar(if mostrar: "Chave visível" else: "Chave escondida")
    if not confirmado: break
    chaves[atual] = getWinText(edtChave).strip()
    if motorOnline(atual) and chaves[atual].len == 0:
      # Serviço online sem chave: avisa e volta para o campo da chave, sem perder a escolha.
      let aviso = "Coloque a chave de API do " & nomeServico(atual) & " antes de salvar."
      if not leitorDeTelaAtivo(): falar(aviso, false)
      discard MessageBoxW(dlg, aviso, "Serviço de transcrição", (MB_OK or MB_ICONWARNING).UINT)
      discard SetFocus(edtChave)
      continue
    break

  if confirmado:
    var okChave = true
    if motorOnline(atual): okChave = salvarChaveApi(atual, chaves[atual])
    if okChave:
      cfgAtual.transcricaoMotor = atual
      discard salvarConfigApp(cfgAtual)
      liberarContextoTranscricao()
      var aviso = ""
      if not motorOnline(atual) and cfgAtual.transcricaoModo == mtManualmente:
        aviso = garantirModeloTranscricao(hwndRaizCfg)
      falar("Serviço de transcrição salvo: " & rotuloMotorTranscricao(atual) & ". " & aviso, false)
    else:
      let erro = "Não foi possível salvar a chave de API."
      if not leitorDeTelaAtivo(): falar(erro, false)
      discard MessageBoxW(dlg, erro, "Serviço de transcrição", (MB_OK or MB_ICONWARNING).UINT)

  janelaTopoCfg = anterior
  discard EnableWindow(pai, TRUE)
  if IsWindow(dlg) != 0: discard DestroyWindow(dlg)
  discard SetForegroundWindow(pai)

proc textoBtnServico(): string =
  "Serviço de transcrição: " & rotuloMotorTranscricao(cfgAtual.transcricaoMotor) & "  >"

proc textoBtnIdioma(): string =
  "Idioma da transcrição: " & nomeIdiomaPorCodigo(cfgAtual.transcricaoIdioma) &
    " — Idioma da maioria das mensagens que você recebe"

proc abrirTranscricoesDialogo(pai: HWND, font: WPARAM) =
  let dlg = criarDialogoModal(pai, "Transcrições de mensagens de voz", 540, 356)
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
  let btnServico = criarControleDlg(dlg, "BUTTON", textoBtnServico(),
    WS_TABSTOP or BS_PUSHBUTTON or BS_LEFT or BS_MULTILINE,
    16, 110, cw - 32, 54, ID_TRANS_BTN_SERVICO, font)
  let btnIdioma = criarControleDlg(dlg, "BUTTON", textoBtnIdioma(),
    WS_TABSTOP or BS_PUSHBUTTON or BS_LEFT or BS_MULTILINE,
    16, 174, cw - 32, 54, ID_TRANS_BTN_IDIOMA, font)
  let btnVoltar = criarControleDlg(dlg, "BUTTON", "Voltar para Conversas",
    WS_TABSTOP or BS_PUSHBUTTON, 16, 248, 200, 32, ID_TRANS_BTN_VOLTAR, font)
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
        let motor = cfgAtual.transcricaoMotor
        let aviso =
          if not motorOnline(motor): garantirModeloTranscricao(hwndRaizCfg)
          elif not temChaveApi(motor):
            "Falta a chave de API do " & nomeServico(motor) & ". Abra o botão Serviço de transcrição para colocar a chave."
          else: ""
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
      if msg.wParam == VK_RETURN or (msg.wParam == VK_SPACE and (foco == btnVoltar or foco == btnIdioma or foco == btnServico)):
        if (msg.lParam and (1 shl 30)) != 0: continue
        if foco == btnVoltar:
          break
        if foco == btnServico:
          abrirServicoDialogo(dlg, font)
          setWinText(btnServico, textoBtnServico())
          discard SetFocus(btnServico)
          if not leitorDeTelaAtivo(): falar(getWinText(btnServico))
          continue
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
      if msg.hwnd == btnServico:
        abrirServicoDialogo(dlg, font)
        setWinText(btnServico, textoBtnServico())
        discard SetFocus(btnServico)
        if not leitorDeTelaAtivo(): falar(getWinText(btnServico))
        continue
    if IsDialogMessage(dlg, msg.addr) != 0:
      if msg.message == WM_KEYDOWN and msg.wParam == VK_TAB and not leitorDeTelaAtivo():
        let nf = GetFocus()
        if nf == chkManual or nf == chkNunca: anunciarEstadoBotao(nf)
        elif nf in [btnServico, btnIdioma, btnVoltar]: falar(getWinText(nf))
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

proc abrirNotificacoesDialogo(pai: HWND, font: WPARAM) =
  ## Sons, alertas do Windows e prévia do texto, separados para conversas e grupos. Salva a cada mudança.
  let dlg = criarDialogoModal(pai, "Notificações", 560, 400)
  if dlg == 0: return
  instalarFechamentoX(dlg)
  let anterior = janelaTopoCfg
  janelaTopoCfg = dlg

  var rc: RECT
  discard GetClientRect(dlg, rc.addr)
  let cw = rc.right.int
  discard criarControleDlg(dlg, "STATIC", "Mensagens de conversas", SS_LEFT,
    16, 12, cw - 32, 22, ID_NOTIF_LBL_MSG, font)
  let chkMsgSom = mkCheck(dlg, "Tocar som nas mensagens de conversas", 28, 38, cw - 56, 26,
    ID_NOTIF_MSG_SOM, cfgAtual.notifMensagens.sons, font)
  let chkMsgAlerta = mkCheck(dlg, "Mostrar notificação do Windows nas mensagens de conversas", 28, 66, cw - 56, 26,
    ID_NOTIF_MSG_ALERTA, cfgAtual.notifMensagens.alertas, font)
  let chkMsgPrevia = mkCheck(dlg, "Mostrar o texto da mensagem de conversas no aviso", 28, 94, cw - 56, 26,
    ID_NOTIF_MSG_PREVIA, cfgAtual.notifMensagens.previas, font)
  discard criarControleDlg(dlg, "STATIC", "Mensagens de grupos", SS_LEFT,
    16, 134, cw - 32, 22, ID_NOTIF_LBL_GRUPO, font)
  let chkGrpSom = mkCheck(dlg, "Tocar som nas mensagens de grupos", 28, 160, cw - 56, 26,
    ID_NOTIF_GRP_SOM, cfgAtual.notifGrupos.sons, font)
  let chkGrpAlerta = mkCheck(dlg, "Mostrar notificação do Windows nas mensagens de grupos", 28, 188, cw - 56, 26,
    ID_NOTIF_GRP_ALERTA, cfgAtual.notifGrupos.alertas, font)
  let chkGrpPrevia = mkCheck(dlg, "Mostrar o texto da mensagem de grupos no aviso", 28, 216, cw - 56, 26,
    ID_NOTIF_GRP_PREVIA, cfgAtual.notifGrupos.previas, font)
  discard criarControleDlg(dlg, "STATIC",
    "Com a notificação do Windows desligada, o LiteZapp continua falando o aviso. " &
    "Sem o texto da mensagem, o aviso diz só Nova mensagem.", SS_LEFT,
    16, 252, cw - 32, 44, ID_NOTIF_LBL_AJUDA, font)
  let btnVoltar = criarControleDlg(dlg, "BUTTON", "Voltar",
    WS_TABSTOP or BS_PUSHBUTTON, 16, 310, 140, 32, ID_NOTIF_BTN_VOLTAR, font)
  let caixas = [chkMsgSom, chkMsgAlerta, chkMsgPrevia, chkGrpSom, chkGrpAlerta, chkGrpPrevia]

  proc gravarCaixas() =
    cfgAtual.notifMensagens.sons = isChecked(chkMsgSom)
    cfgAtual.notifMensagens.alertas = isChecked(chkMsgAlerta)
    cfgAtual.notifMensagens.previas = isChecked(chkMsgPrevia)
    cfgAtual.notifGrupos.sons = isChecked(chkGrpSom)
    cfgAtual.notifGrupos.alertas = isChecked(chkGrpAlerta)
    cfgAtual.notifGrupos.previas = isChecked(chkGrpPrevia)
    if not salvarConfigApp(cfgAtual):
      falar("Não foi possível salvar as notificações.", false)

  discard EnableWindow(pai, FALSE)
  discard SetForegroundWindow(dlg)
  discard SetFocus(chkMsgSom)
  if not leitorDeTelaAtivo():
    falar("Notificações. ")
    anunciarEstadoBotao(chkMsgSom)

  var msg: MSG
  while IsWindow(dlg) != 0 and not fechadoPeloX(dlg) and GetMessage(msg.addr, 0, 0, 0) > 0:
    let foco = GetFocus()
    if msg.message == WM_KEYDOWN or msg.message == WM_SYSKEYDOWN:
      if (msg.wParam == VK_ESCAPE and (msg.lParam and (1 shl 30)) == 0) or
         (msg.message == WM_SYSKEYDOWN and msg.wParam == VK_F4):
        break
      if (msg.wParam == VK_RETURN or msg.wParam == VK_SPACE) and foco == btnVoltar:
        if (msg.lParam and (1 shl 30)) == 0: break
        continue
      if msg.wParam == VK_RETURN and foco in caixas:
        continue                                # Enter não fecha por engano: Espaço marca, Voltar sai
      if msg.wParam in [VK_UP.WPARAM, VK_DOWN.WPARAM] and foco in caixas:
        let i = caixas.find(foco)
        let j = if msg.wParam == VK_DOWN: min(i + 1, caixas.high) else: max(i - 1, 0)
        if j != i:
          discard SetFocus(caixas[j])
          if not leitorDeTelaAtivo(): anunciarEstadoBotao(caixas[j])
        continue
    if msg.message == WM_LBUTTONUP and msg.hwnd == btnVoltar:
      break
    if IsDialogMessage(dlg, msg.addr) != 0:
      if msg.message == WM_KEYDOWN and msg.wParam == VK_TAB and not leitorDeTelaAtivo():
        let nf = GetFocus()
        if nf in caixas: anunciarEstadoBotao(nf)
        elif nf == btnVoltar: falar("Voltar")
      elif msg.message == WM_KEYUP and msg.wParam == VK_SPACE and foco in caixas:
        gravarCaixas()
        anunciarEstadoBotao(foco)
      continue
    discard TranslateMessage(msg.addr)
    discard DispatchMessage(msg.addr)
    if fechadoPeloX(dlg): break
    if msg.message == WM_LBUTTONUP and msg.hwnd in caixas:
      gravarCaixas()
      anunciarEstadoBotao(msg.hwnd)

  janelaTopoCfg = anterior
  discard EnableWindow(pai, TRUE)
  if IsWindow(dlg) != 0: discard DestroyWindow(dlg)
  discard SetForegroundWindow(pai)

proc abrirTranscricoesPelaMensagem*(pai: HWND, hFont: HFONT = 0) =
  ## Atalho da mensagem de voz (Ctrl+T sem transcrição pronta): vai direto ao que falta.
  ## Ligada, online e sem chave: abre o Serviço de transcrição; senão, a tela de Transcrições.
  if pai == 0: return
  if configJanelaAberta():
    focarConfig()
    return
  cfgAtual = carregarConfigApp(forcarDisco = true)
  hwndRaizCfg = pai
  let font = fontePadraoDialogo(hFont)
  let motor = cfgAtual.transcricaoMotor
  if cfgAtual.transcricaoModo == mtManualmente and motorOnline(motor) and not temChaveApi(motor):
    abrirServicoDialogo(pai, font)
  else:
    abrirTranscricoesDialogo(pai, font)
  janelaTopoCfg = 0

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
  listaAdicionar(lstSec, "Notificações")
  discard SendMessageW(lstSec, LB_SETCURSEL, 0, 0)

  let btnFechar = criarControleDlg(dlg, "BUTTON", "Fechar",
    WS_TABSTOP or BS_PUSHBUTTON, cw - 136, ch - 46, 120, 32, ID_CFG_BTN_FECHAR, font)

  proc abrirSecaoSelecionada() =
    let idx = SendMessageW(lstSec, LB_GETCURSEL, 0, 0).int
    if idx == 0:
      abrirConversasDialogo(dlg, font)
    elif idx == 1:
      abrirNotificacoesDialogo(dlg, font)
    discard SetFocus(lstSec)

  discard EnableWindow(pai, FALSE)
  discard SetForegroundWindow(dlg)
  discard SetFocus(lstSec)
  if not leitorDeTelaAtivo():
    falar("Configurações do WhatsApp. Conversas. Setas para Notificações, Enter abre.")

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
        if nf == lstSec: falar(listaTexto(lstSec, max(0, SendMessageW(lstSec, LB_GETCURSEL, 0, 0).int)))
        elif nf == btnFechar: falar("Fechar")
      continue
    discard TranslateMessage(msg.addr)
    discard DispatchMessage(msg.addr)
    if fechadoPeloX(dlg): break
    if msg.message == WM_KEYDOWN and msg.wParam in [VK_UP.WPARAM, VK_DOWN.WPARAM] and
       foco == lstSec and not leitorDeTelaAtivo():
      falar(listaTexto(lstSec, max(0, SendMessageW(lstSec, LB_GETCURSEL, 0, 0).int)))

  janelaTopoCfg = 0
  discard EnableWindow(pai, TRUE)
  if IsWindow(dlg) != 0: discard DestroyWindow(dlg)
  if IsWindow(pai) != 0 and IsWindowVisible(pai) != 0:
    discard SetForegroundWindow(pai)
