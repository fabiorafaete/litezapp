## Janela acessível de Configurações do WhatsApp (Conversas).
## Mantém a arquitetura de diálogos "#32770" nativos do LiteZapp (convmenu, msgacoes, msgmenu),
## garantindo ID único (HMENU), hInstance válido e estilo limpo (sem WS_GROUP/OWNERDRAW em caixas).
import winim/lean
import std/strutils
import acessibilidade, winutil, configregras, modelo_transcricao, transcricao, i18n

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
  ID_TRANS_BTN_QUALID = 9526

  ID_IDIOMA_LISTA     = 9531
  ID_IDIOMA_OK        = 9532
  ID_IDIOMA_CANCELAR  = 9533

var
  janelaTopoCfg: HWND = 0
  hwndRaizCfg: HWND = 0
  cfgAtual: ConfigLiteZapp
  procDlgOriginal: LONG_PTR = 0
  caixaClicada = 0   ## id da caixa que o Windows acabou de alternar (BN_CLICKED); 0 = nenhuma

proc configDlgWndProc(hwnd: HWND, uMsg: UINT, wParam: WPARAM, lParam: LPARAM): LRESULT {.stdcall.} =
  if uMsg == WM_CLOSE:
    discard SetWindowLongPtrW(hwnd, GWLP_USERDATA, 1)
    return 0
  if uMsg == WM_COMMAND and ((wParam.int shr 16) and 0xFFFF) == BN_CLICKED:
    # Vem de qualquer forma de marcar: Espaço, clique, ou o "ativar" do NVDA/JAWS (BM_CLICK).
    let id = wParam.int and 0xFFFF
    if id == ID_TRANS_CHK_MANUAL or id == ID_TRANS_CHK_NUNCA: caixaClicada = id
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
  falar(getWinText(h) & (if isChecked(h): t(", marcado", ", checked", ", marcado")
                        else: t(", desmarcado", ", unchecked", ", desmarcado")))

proc escolherDaLista(pai: HWND, font: WPARAM, titulo: string, nomes: openArray[string],
                     idxIni: int, altura = 420): int =
  ## Lista modal com Confirmar/Cancelar (idioma, qualidade). Devolve o índice escolhido ou -1.
  result = -1
  let dlg = criarDialogoModal(pai, titulo, 400, altura)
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
  for nome in nomes:
    listaAdicionar(lst, nome)

  let btnOk = criarControleDlg(dlg, "BUTTON", t("Confirmar", "Confirm", "Confirmar"),
    WS_TABSTOP or BS_DEFPUSHBUTTON, cw - 224, ch - 44, 100, 30, ID_IDIOMA_OK, font)
  let btnCancel = criarControleDlg(dlg, "BUTTON", t("Cancelar", "Cancel", "Cancelar"),
    WS_TABSTOP or BS_PUSHBUTTON, cw - 114, ch - 44, 100, 30, ID_IDIOMA_CANCELAR, font)

  discard SendMessageW(lst, LB_SETCURSEL, idxIni.WPARAM, 0)

  discard EnableWindow(pai, FALSE)
  discard SetForegroundWindow(dlg)
  discard SetFocus(lst)
  if not leitorDeTelaAtivo():
    falar(titulo & ". " & nomes[idxIni])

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
          if i >= 0 and i < nomes.len: falar(nomes[i])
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
      if i >= 0 and i < nomes.len:
        falar(nomes[i])

  if confirmado:
    let i = SendMessageW(lst, LB_GETCURSEL, 0, 0).int
    if i >= 0 and i < nomes.len: result = i

  janelaTopoCfg = anterior
  discard EnableWindow(pai, TRUE)
  if IsWindow(dlg) != 0: discard DestroyWindow(dlg)
  discard SetForegroundWindow(pai)

proc abrirIdiomaDialogo(pai: HWND, font: WPARAM) =
  var nomes: seq[string]
  for item in IDIOMAS_TRANSCRICAO: nomes.add item.nome
  let i = escolherDaLista(pai, font, t("Idioma da transcrição", "Transcription language", "Idioma de la transcripción"), nomes,
                          indiceIdiomaPorCodigo(cfgAtual.transcricaoIdioma))
  if i >= 0:
    cfgAtual.transcricaoIdioma = IDIOMAS_TRANSCRICAO[i].codigo
    discard salvarConfigApp(cfgAtual)

proc abrirQualidadeDialogo(pai, avisoDlg: HWND, font: WPARAM) =
  var nomes: seq[string]
  for item in QUALIDADES_TRANSCRICAO: nomes.add item.nome
  let atual = indiceQualidadePorCodigo(cfgAtual.transcricaoQualidade)
  let i = escolherDaLista(pai, font, t("Qualidade da transcrição", "Transcription quality", "Calidad de la transcripción"), nomes, atual, 200)
  if i < 0: return
  if i != atual:
    cfgAtual.transcricaoQualidade = QUALIDADES_TRANSCRICAO[i].codigo
    discard salvarConfigApp(cfgAtual)
    liberarContextoTranscricao()        # a próxima transcrição já carrega o modelo escolhido
  sincronizarQualidadeComConfig()       # "Nenhuma" = sem modelo
  if i == 0: return
  # O download começa aqui, ao confirmar a qualidade (também ao confirmar de novo a mesma, se faltar o arquivo).
  var aviso = garantirModeloTranscricao(hwndRaizCfg)
  if aviso.len == 0: aviso = AVISO_PRONTO
  block:
    if not leitorDeTelaAtivo(): falar(aviso, false)
    let icone = if aviso.startsWith("Não foi possível"): MB_ICONWARNING else: MB_ICONINFORMATION
    discard MessageBoxW(avisoDlg, aviso, t("Transcrições de mensagens de voz", "Voice message transcripts", "Transcripciones de mensajes de voz"), (MB_OK or icone).UINT)

proc textoBtnIdioma(): string =
  t("Idioma da transcrição: ", "Transcription language: ", "Idioma de la transcripción: ") &
    nomeIdiomaPorCodigo(cfgAtual.transcricaoIdioma) &
    t(" — Idioma da maioria das mensagens que você recebe",
      " — Language of most messages you receive",
      " — Idioma de la mayoría de los mensajes que recibes")

proc textoBtnQualidade(): string =
  t("Qualidade da transcrição: ", "Transcription quality: ", "Calidad de la transcripción: ") &
    QUALIDADES_TRANSCRICAO[indiceQualidadePorCodigo(cfgAtual.transcricaoQualidade)].nome

proc abrirTranscricoesDialogo(pai: HWND, font: WPARAM) =
  let dlg = criarDialogoModal(pai, t("Transcrições de mensagens de voz", "Voice message transcripts", "Transcripciones de mensajes de voz"), 540, 352)
  if dlg == 0: return
  instalarFechamentoX(dlg)
  let anterior = janelaTopoCfg
  janelaTopoCfg = dlg

  var rc: RECT
  discard GetClientRect(dlg, rc.addr)
  let cw = rc.right.int
  let lblModo = criarControleDlg(dlg, "STATIC", t("Receber transcrições", "Receive transcripts", "Recibir transcripciones"), SS_LEFT,
    16, 14, cw - 32, 22, ID_TRANS_LBL_MODO, font)
  let chkManual = mkCheck(dlg, t("Manualmente", "Manually", "Manualmente"), 28, 42, cw - 56, 26,
    ID_TRANS_CHK_MANUAL, cfgAtual.transcricaoModo == mtManualmente, font)
  let chkNunca = mkCheck(dlg, t("Nunca", "Never", "Nunca"), 28, 72, cw - 56, 26,
    ID_TRANS_CHK_NUNCA, cfgAtual.transcricaoModo == mtNunca, font)
  let btnIdioma = criarControleDlg(dlg, "BUTTON", textoBtnIdioma(),
    WS_TABSTOP or BS_PUSHBUTTON or BS_LEFT or BS_MULTILINE,
    16, 114, cw - 32, 54, ID_TRANS_BTN_IDIOMA, font)
  let btnQualidade = criarControleDlg(dlg, "BUTTON", textoBtnQualidade(),
    WS_TABSTOP or BS_PUSHBUTTON or BS_LEFT or BS_MULTILINE,
    16, 176, cw - 32, 54, ID_TRANS_BTN_QUALID, font)
  let btnVoltar = criarControleDlg(dlg, "BUTTON", t("Voltar para Conversas", "Back to Chats", "Volver a Chats"),
    WS_TABSTOP or BS_PUSHBUTTON, 16, 248, 200, 32, ID_TRANS_BTN_VOLTAR, font)
  discard lblModo

  discard EnableWindow(pai, FALSE)
  discard SetForegroundWindow(dlg)
  discard SetFocus(chkManual)
  if not leitorDeTelaAtivo():
    falar(t("Transcrições de mensagens de voz. ", "Voice message transcripts. ", "Transcripciones de mensajes de voz. "))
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
        # Não baixa aqui: o modelo é baixado ao confirmar a qualidade da transcrição.
        if falarAlteracao: anunciarEstadoBotao(alvo)
      else:
        if falarAlteracao: anunciarEstadoBotao(alvo)
        liberarContextoTranscricao()

  template tratarCaixaClicada() =
    if caixaClicada != 0:
      let alvo = if caixaClicada == ID_TRANS_CHK_MANUAL: chkManual else: chkNunca
      caixaClicada = 0
      sincronizarModoPorControle(alvo, true)

  caixaClicada = 0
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
      if msg.wParam == VK_RETURN or (msg.wParam == VK_SPACE and (foco == btnVoltar or foco == btnIdioma or foco == btnQualidade)):
        if (msg.lParam and (1 shl 30)) != 0: continue
        if foco == btnVoltar:
          break
        if foco == btnQualidade:
          abrirQualidadeDialogo(dlg, dlg, font)
          setWinText(btnQualidade, textoBtnQualidade())
          discard SetFocus(btnQualidade)
          if not leitorDeTelaAtivo(): falar(getWinText(btnQualidade))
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
      if msg.hwnd == btnQualidade:
        abrirQualidadeDialogo(dlg, dlg, font)
        setWinText(btnQualidade, textoBtnQualidade())
        discard SetFocus(btnQualidade)
        if not leitorDeTelaAtivo(): falar(getWinText(btnQualidade))
        continue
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
        elif nf in [btnIdioma, btnQualidade, btnVoltar]: falar(getWinText(nf))
      tratarCaixaClicada()
      continue
    discard TranslateMessage(msg.addr)
    discard DispatchMessage(msg.addr)
    if fechadoPeloX(dlg): break
    tratarCaixaClicada()

  janelaTopoCfg = anterior
  discard EnableWindow(pai, TRUE)
  if IsWindow(dlg) != 0: discard DestroyWindow(dlg)
  discard SetForegroundWindow(pai)

proc textoBtnTranscricoes(): string =
  t("Transcrições de mensagens de voz — ", "Voice message transcripts — ", "Transcripciones de mensajes de voz — ") &
    resumoTranscricao(cfgAtual) & "  >"

proc abrirConversasDialogo(pai: HWND, font: WPARAM) =
  let dlg = criarDialogoModal(pai, t("Conversas", "Chats", "Chats"), 520, 200)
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
  let btnVoltar = criarControleDlg(dlg, "BUTTON", t("Voltar", "Back", "Volver"),
    WS_TABSTOP or BS_PUSHBUTTON, 16, 94, 140, 32, ID_CONV_BTN_VOLTAR, font)

  discard EnableWindow(pai, FALSE)
  discard SetForegroundWindow(dlg)
  discard SetFocus(btnTrans)
  if not leitorDeTelaAtivo():
    falar(t("Conversas. ", "Chats. ", "Chats. ") & textoBtnTranscricoes())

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
  let dlg = criarDialogoModal(pai, t("Configurações do WhatsApp", "WhatsApp settings", "Ajustes de WhatsApp"), 380, 220)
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
  listaAdicionar(lstSec, t("Conversas", "Chats", "Chats"))
  discard SendMessageW(lstSec, LB_SETCURSEL, 0, 0)

  let btnFechar = criarControleDlg(dlg, "BUTTON", t("Fechar", "Close", "Cerrar"),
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
    falar(t("Configurações do WhatsApp. Conversas.", "WhatsApp settings. Chats.", "Ajustes de WhatsApp. Chats."))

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
        if nf == lstSec: falar(t("Conversas", "Chats", "Chats"))
        elif nf == btnFechar: falar(t("Fechar", "Close", "Cerrar"))
      continue
    discard TranslateMessage(msg.addr)
    discard DispatchMessage(msg.addr)
    if fechadoPeloX(dlg): break

  janelaTopoCfg = 0
  discard EnableWindow(pai, TRUE)
  if IsWindow(dlg) != 0: discard DestroyWindow(dlg)
  if IsWindow(pai) != 0 and IsWindowVisible(pai) != 0:
    discard SetForegroundWindow(pai)
