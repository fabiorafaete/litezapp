## Diálogos acessíveis para criar Novo status (Texto, Foto ou vídeo, Voz, Privacidade) e Ver quem viu.
import winim/lean
import winim/inc/shellapi
import std/[os, strutils, json, sets]
import acessibilidade, winutil, anexos, emojiview, audio, contatos, statusregras, tema, msgmenu, i18n
from wppapi import enviarComando, CMD_PUBLICAR_STATUS

const
  ID_NS_MENU_TEXTO   = 9701
  ID_NS_MENU_MIDIA   = 9702
  ID_NS_MENU_VOZ     = 9703
  ID_NS_MENU_FECHAR  = 9704

  ID_NS_LBL_TEXTO    = 9710
  ID_NS_ED_TEXTO     = 9711
  ID_NS_BTN_EMOJIS_T = 9712
  ID_NS_BTN_COR      = 9713
  ID_NS_BTN_FONTE    = 9714
  ID_NS_BTN_PRIV_T   = 9715
  ID_NS_BTN_PUB_T    = 9716
  ID_NS_BTN_CANC_T   = 9717

  ID_NS_LBL_MIDIA    = 9719
  ID_NS_BTN_ESCOLHER = 9720
  ID_NS_BTN_CANC_M0  = 9721

  ID_NS_BTN_DETALHES = 9730
  ID_NS_LBL_LEGENDA  = 9731
  ID_NS_ED_LEGENDA   = 9732
  ID_NS_BTN_EMOJIS_L = 9733
  ID_NS_BTN_TROCAR   = 9734
  ID_NS_BTN_REMOVER  = 9735
  ID_NS_BTN_PRIV_M   = 9736
  ID_NS_BTN_PUB_M    = 9737
  ID_NS_BTN_CANC_M1  = 9738

  ID_NS_BTN_VOZ_REC  = 9740
  ID_NS_BTN_VOZ_PC   = 9749
  ID_NS_BTN_VOZ_PAU  = 9741
  ID_NS_BTN_VOZ_PAR  = 9742
  ID_NS_BTN_VOZ_OUV  = 9743
  ID_NS_BTN_VOZ_REG  = 9744
  ID_NS_BTN_VOZ_DESC = 9745
  ID_NS_BTN_PRIV_V   = 9746
  ID_NS_BTN_PUB_V    = 9747
  ID_NS_BTN_CANC_V   = 9748

  ID_NS_PRIV_TIT     = 9750
  ID_NS_PRIV_CONT    = 9751
  ID_NS_PRIV_EXC     = 9752
  ID_NS_PRIV_APENAS  = 9753
  ID_NS_PRIV_LBL_BSC = 9754
  ID_NS_PRIV_BUSCA   = 9755
  ID_NS_PRIV_CONTAG  = 9756
  ID_NS_PRIV_LISTA   = 9757
  ID_NS_PRIV_OK      = 9758

  ID_NS_MENU_AUDIO_SISTEMA = 9761
  ID_NS_MENU_AUDIO_APPS    = 9762
  ID_NS_MENU_AUDIO_VOZ     = 9763
  ID_NS_DLG_AUDIO_LISTA    = 9764
  ID_NS_DLG_AUDIO_GRAVAR   = 9765
  ID_NS_DLG_AUDIO_CANCELAR = 9766

  ID_VW_LBL          = 9780
  ID_VW_LISTA        = 9781
  ID_VW_FECHAR       = 9782
  ID_CF_LBL          = 9785
  ID_CF_NAO          = 9786
  ID_CF_SIM          = 9787

  EN_CHANGE_NS       = 0x0300
  LBN_SELCHANGE_NS   = 1
  TIMER_VOZ_NS       = 11.UINT_PTR
  TIMER_PREVIA_NS    = 12.UINT_PTR
  TIMER_BUSCA_PRIV   = 13.UINT_PTR
  MSG_WM_DROPFILES   = 0x0233.UINT

type
  SubTelaNovoStatus = enum
    stMenu, stTexto, stMidiaEscolher, stMidiaPronta, stVoz, stPrivacidade

  ModoPrivacidadeStatus = enum
    mpsContatos, mpsExceto, mpsApenas

  EstadoVozStatus = enum
    evsOcioso, evsGravando, evsPronto

  CbStatusPublicado* = proc(tipo: string) {.closure.}
  CbComandoModal = proc(id, code: int) {.closure.}

  VisualizadorStatus* = object
    jid*, nome*, horario*, reacao*: string
    t*: int64

var
  dlgNovoStatus: HWND = 0
  procDlgAntAtual: LONG_PTR = 0
  cbCmdModal: CbComandoModal = nil
  fechouDlgX = false
  pubPendente, pubFinalizada, pubOk = false
  pubKind, pubErro, arquivoDropPendente = ""
  contatosNsAtualizados: seq[ItemContatoUi]
  precisaRecarregarContatosNs = false

var
  nsIncluirMinhaVozAudio = true
  nsAppsJanelaAudio: seq[tuple[pid: DWORD, titulo: string]]
  nsDlgAudioProcAntigo: WNDPROC
  nsDlgAudioPediuOk = false
  nsDlgAudioPediuCancela = false

proc visitarJanelaAudioStatus(h: HWND, lp: LPARAM): WINBOOL {.stdcall.} =
  result = true
  if IsWindowVisible(h) == 0: return
  if GetWindow(h, 4) != 0: return
  let n = GetWindowTextLengthW(h)
  if n <= 0: return
  var w = newSeq[uint16](n.int + 1)
  if GetWindowTextW(h, cast[ptr uint16](w[0].addr), n.int32 + 1) <= 0: return
  let titulo = $cast[WideCString](w[0].addr)
  if titulo.len == 0: return
  var pid: DWORD = 0
  discard GetWindowThreadProcessId(h, pid.addr)
  if pid == 0 or pid == GetCurrentProcessId(): return
  for a in nsAppsJanelaAudio:
    if a.pid == pid: return
  nsAppsJanelaAudio.add((pid: pid, titulo: titulo))

proc listarAplicativosAudioStatus(): seq[tuple[pid: DWORD, titulo: string]] =
  nsAppsJanelaAudio.setLen(0)
  discard EnumWindows(visitarJanelaAudioStatus, 0)
  nsAppsJanelaAudio

proc procDlgAudioStatus(hwnd: HWND, msg: UINT, wParam: WPARAM, lParam: LPARAM): LRESULT {.stdcall.} =
  if msg == WM_COMMAND:
    let id = (wParam and 0xFFFF).int
    if id == ID_NS_DLG_AUDIO_GRAVAR:
      nsDlgAudioPediuOk = true
      discard PostMessageW(hwnd, WM_NULL, 0, 0)
      return 0
    if id == ID_NS_DLG_AUDIO_CANCELAR:
      nsDlgAudioPediuCancela = true
      discard PostMessageW(hwnd, WM_NULL, 0, 0)
      return 0
  if nsDlgAudioProcAntigo != nil:
    return CallWindowProcW(nsDlgAudioProcAntigo, hwnd, msg, wParam, lParam)
  DefWindowProcW(hwnd, msg, wParam, lParam)

proc atualizarContatosNovoStatus*(novos: seq[ItemContatoUi]) =
  ## Mantém a lista de privacidade sincronizada caso `/all-contacts` termine com o diálogo aberto.
  if dlgNovoStatus == 0 or IsWindow(dlgNovoStatus) == 0: return
  contatosNsAtualizados = novos
  precisaRecarregarContatosNs = true

proc wndProcModalStatus(hwnd: HWND, msg: UINT, wp: WPARAM, lp: LPARAM): LRESULT {.stdcall.} =
  case msg
  of WM_COMMAND:
    if cbCmdModal != nil:
      cbCmdModal(int(wp.int and 0xFFFF), int((wp.int shr 16) and 0xFFFF))
    return 0
  of WM_CLOSE:
    fechouDlgX = true
    return 0
  of WM_CTLCOLORSTATIC:
    return cast[LRESULT](tratarCorControle(cast[HDC](wp), deEdicao = false))
  of WM_CTLCOLOREDIT, WM_CTLCOLORLISTBOX:
    return cast[LRESULT](tratarCorControle(cast[HDC](wp), deEdicao = true))
  of MSG_WM_DROPFILES:
    let hd = cast[HDROP](wp)
    if hd != 0:
      if DragQueryFileW(hd, -1'i32, nil, 0) > 0:
        let tam = DragQueryFileW(hd, 0'i32, nil, 0)
        if tam > 0:
          var buf = newSeq[WCHAR](tam.int + 2)
          let lido = DragQueryFileW(hd, 0'i32, cast[LPWSTR](buf[0].addr), (tam + 1).int32)
          if lido > 0: arquivoDropPendente = wcharToUtf8(buf[0].addr, lido.int)
      DragFinish(hd)
    return 0
  else: discard
  CallWindowProcW(cast[WNDPROC](procDlgAntAtual), hwnd, msg, wp, lp)

proc notificarPublicacaoStatus*(ok: bool, kind, erroMsg: string) =
  ## Chamado pelo laço de eventos da janela principal ao chegar EV_STATUS_PUBLICADO.
  if dlgNovoStatus == 0 or not pubPendente: return
  pubPendente = false
  pubFinalizada = true
  pubOk = ok
  pubKind = kind
  pubErro = erroMsg

proc criarBotaoNs(dlg: HWND, txt: string, x, y, w, h, id: int, font: WPARAM, padrao = false): HWND =
  let st = WS_TABSTOP or (if padrao: BS_DEFPUSHBUTTON else: BS_PUSHBUTTON)
  criarControleDlg(dlg, "BUTTON", txt, st.DWORD, x, y, w, h, id, font)

proc ciclarIndice(atual, delta, total: int): int {.inline.} =
  if total <= 0: 0 else: (atual + delta + total) mod total

proc iniciarModalNs(pai: HWND, titulo: string, larg, alt: int, cb: CbComandoModal,
                    comDrag = false): tuple[dlg: HWND, prevProc: LONG_PTR, prevCb: CbComandoModal, focoAntes: HWND] =
  result.focoAntes = GetFocus()
  result.prevProc = procDlgAntAtual
  result.prevCb = cbCmdModal
  fechouDlgX = false
  let dlg = criarDialogoModal(pai, titulo, larg, alt)
  if dlg == 0: return
  aplicarFundoJanela(dlg)
  if comDrag: DragAcceptFiles(dlg, TRUE)
  procDlgAntAtual = SetWindowLongPtrW(dlg, GWLP_WNDPROC, cast[LONG_PTR](wndProcModalStatus))
  cbCmdModal = cb
  result.dlg = dlg

proc finalizarModalNs(dlg, pai, focoRetorno: HWND, prevProc: LONG_PTR, prevCb: CbComandoModal, comDrag = false) =
  cbCmdModal = prevCb
  procDlgAntAtual = prevProc
  fechouDlgX = false
  if IsWindow(dlg) != 0:
    if comDrag: DragAcceptFiles(dlg, FALSE)
    removerJanela(dlg)
    discard EnableWindow(pai, TRUE)
    discard DestroyWindow(dlg)
  else:
    discard EnableWindow(pai, TRUE)
  discard SetForegroundWindow(pai)
  if focoRetorno != 0 and IsWindow(focoRetorno) != 0 and
     IsWindowVisible(focoRetorno) != 0 and IsWindowEnabled(focoRetorno) != 0:
    discard SetFocus(focoRetorno)

proc confirmarSimNaoAcessivel*(pai: HWND, hFont: HFONT, titulo, texto, rotNao, rotSim: string): bool =
  ## Diálogo modal acessível com rótulos exatos e foco inicial no botão Não/Manter.
  if pai == 0: return false
  var confirmado, fechou = false
  var m = iniciarModalNs(pai, titulo, 430, 175, proc(id, code: int) =
    if id == ID_CF_NAO: fechou = true
    elif id == ID_CF_SIM:
      confirmado = true
      fechou = true
  )
  if m.dlg == 0: return false
  var rc: RECT
  discard GetClientRect(m.dlg, rc.addr)
  let cw = rc.right.int
  let font = fontePadraoDialogo(hFont)
  discard criarControleDlg(m.dlg, "STATIC", texto, SS_LEFT, 16, 16, cw - 32, 54, ID_CF_LBL, font)
  let btnNao = criarBotaoNs(m.dlg, rotNao, 16, 86, (cw - 44) div 2, 34, ID_CF_NAO, font, padrao = true)
  let btnSim = criarBotaoNs(m.dlg, rotSim, 28 + (cw - 44) div 2, 86, (cw - 44) div 2, 34, ID_CF_SIM, font)

  discard EnableWindow(pai, FALSE)
  discard SetForegroundWindow(m.dlg)
  discard SetFocus(btnNao)
  falar(texto & " " & rotNao, not leitorDeTelaAtivo())

  var msg: MSG
  darTeclas(m.dlg)
  while not fechou and not fechouDlgX and IsWindow(m.dlg) != 0 and GetMessage(msg.addr, 0, 0, 0) > 0:
    traduzirTeclaAcesso(m.dlg, msg)
    if msg.message in [WM_KEYDOWN.UINT, WM_SYSKEYDOWN.UINT]:
      let rep = (msg.lParam and (1 shl 30)) != 0
      if (msg.wParam == VK_ESCAPE and not rep) or (msg.message == WM_SYSKEYDOWN and msg.wParam == VK_F4):
        break
      let f = GetFocus()
      if msg.wParam in [VK_TAB.WPARAM, VK_LEFT.WPARAM, VK_RIGHT.WPARAM] and not rep:
        discard SetFocus(if f == btnNao: btnSim else: btnNao)
        if not leitorDeTelaAtivo(): falar(getWinText(GetFocus()))
        continue
      if msg.wParam in [VK_RETURN.WPARAM, VK_SPACE.WPARAM] and not rep:
        cbCmdModal(GetDlgCtrlID(f).int, 0)
        continue
    if IsDialogMessage(m.dlg, msg.addr) != 0: continue
    discard TranslateMessage(msg.addr)
    discard DispatchMessage(msg.addr)

  finalizarModalNs(m.dlg, pai, m.focoAntes, m.prevProc, m.prevCb)
  confirmado

proc contarCurtidasViewers(lista: seq[VisualizadorStatus]): int =
  for v in lista:
    if v.reacao.len > 0: inc result

proc tituloCabecalhoVistos(lista: seq[VisualizadorStatus], total: int): string =
  let base =
    if total == 0: t("Nenhuma visualização registrada até agora.", "No views recorded yet.", "Ninguna visualización registrada hasta ahora.")
    elif total == 1: t("Visualizado por 1 pessoa", "Viewed by 1 person", "Visto por 1 persona")
    else: t("Visualizado por ", "Viewed by ", "Visto por ") & $total & t(" pessoas", " people", " personas")
  if total == 0: return base
  let curt = contarCurtidasViewers(lista)
  if curt == 1: base & t(" — ❤️ 1 curtida.", " — ❤️ 1 like.", " — ❤️ 1 me gusta.")
  elif curt > 1: base & " — ❤️ " & $curt & t(" curtidas.", " likes.", " me gusta.")
  else: base & "."

proc formatarLinhaVisualizador(v: VisualizadorStatus): string =
  ## Lista enxuta, como no app oficial: só o nome, e o coração ao lado de quem também curtiu ("Geovana ❤️").
  result = v.nome
  if v.reacao.len > 0: result &= " ❤️"

var
  dlgVistosAberto: HWND = 0
  lstVistosAberto: HWND = 0
  lblVistosAberto: HWND = 0
  statusIdVistosAberto = ""
  viewersAbertos: seq[VisualizadorStatus]

proc atualizarReacaoViewerAberto*(statusId, jid, nome, emoji, horario: string, t: int64) =
  ## Atualiza a lista de quem viu ao vivo quando chega reação em tempo real no Meu Status.
  if dlgVistosAberto == 0 or IsWindow(dlgVistosAberto) == 0 or lstVistosAberto == 0: return
  if statusId != statusIdVistosAberto: return
  let jidLow = jid.strip().toLowerAscii()
  var idx = -1
  for i, v in viewersAbertos:
    if v.jid.strip().toLowerAscii() == jidLow or (v.jid.split('@')[0] == jidLow.split('@')[0] and jidLow.len > 0):
      idx = i
      break
  let sel = SendMessageW(lstVistosAberto, LB_GETCURSEL, 0, 0).int
  if idx >= 0:
    viewersAbertos[idx].reacao = emoji
    listaSubstituir(lstVistosAberto, idx, formatarLinhaVisualizador(viewersAbertos[idx]))
    if sel >= 0: discard SendMessageW(lstVistosAberto, LB_SETCURSEL, sel.WPARAM, 0)
  elif emoji.len > 0:
    if viewersAbertos.len == 0:
      discard SendMessageW(lstVistosAberto, LB_RESETCONTENT, 0, 0)
    viewersAbertos.add VisualizadorStatus(jid: jid, nome: nome, horario: horario, reacao: emoji, t: t)
    listaAdicionar(lstVistosAberto, formatarLinhaVisualizador(viewersAbertos[^1]))
    if lblVistosAberto != 0:
      setWinText(lblVistosAberto, tituloCabecalhoVistos(viewersAbertos, viewersAbertos.len))

proc abrirVisualizadoresStatusDialogo*(pai: HWND, hFont: HFONT,
                                       viewers: seq[VisualizadorStatus],
                                       total: int, supported: bool, msgIndisp: string,
                                       statusId: string = "") =
  ## Abre a lista acessível de quem visualizou um status meu (navegável por setas).
  if pai == 0: return
  if not supported:
    falar(if msgIndisp.len > 0: msgIndisp else: t("Lista de quem viu indisponível nesta versão.", "The viewer list is unavailable in this version.", "La lista de quién vio no está disponible en esta versión."))
    return

  var fechou = false
  var lst: HWND = 0
  var m = iniciarModalNs(pai, t("Quem viu este status", "Who viewed this status", "Quién vio este estado"), 460, 380, proc(id, code: int) =
    if id == ID_VW_FECHAR: fechou = true
    elif id == ID_VW_LISTA and code == LBN_SELCHANGE_NS and not leitorDeTelaAtivo() and lst != 0:
      let sel = SendMessageW(lst, LB_GETCURSEL, 0, 0).int
      if sel >= 0: falar(listaTexto(lst, sel))
  )
  if m.dlg == 0: return

  var rc: RECT
  discard GetClientRect(m.dlg, rc.addr)
  let cw = rc.right.int
  let ch = rc.bottom.int
  let font = fontePadraoDialogo(hFont)
  let txtCab = tituloCabecalhoVistos(viewers, total)
  let lbl = criarControleDlg(m.dlg, "STATIC", txtCab, SS_LEFT, 14, 12, cw - 28, 22, ID_VW_LBL, font)
  lst = criarControleDlg(m.dlg, "LISTBOX", "",
    WS_TABSTOP or WS_VSCROLL or LBS_NOTIFY or LBS_NOINTEGRALHEIGHT,
    14, 40, cw - 28, ch - 96, ID_VW_LISTA, font, WS_EX_CLIENTEDGE)
  let btnFechar = criarBotaoNs(m.dlg, t("Fechar", "Close", "Cerrar"), cw - 134, ch - 44, 120, 32, ID_VW_FECHAR, font, padrao = true)

  if viewers.len == 0: listaAdicionar(lst, txtCab)
  else:
    for v in viewers:
      listaAdicionar(lst, formatarLinhaVisualizador(v))
  discard SendMessageW(lst, LB_SETCURSEL, 0, 0)

  dlgVistosAberto = m.dlg
  lstVistosAberto = lst
  lblVistosAberto = lbl
  statusIdVistosAberto = statusId
  viewersAbertos = viewers

  discard EnableWindow(pai, FALSE)
  discard SetForegroundWindow(m.dlg)
  discard SetFocus(lst)
  falar(txtCab, not leitorDeTelaAtivo())

  var msg: MSG
  darTeclas(m.dlg)
  while not fechou and not fechouDlgX and IsWindow(m.dlg) != 0 and GetMessage(msg.addr, 0, 0, 0) > 0:
    traduzirTeclaAcesso(m.dlg, msg)
    let f = GetFocus()
    if msg.message in [WM_KEYDOWN.UINT, WM_SYSKEYDOWN.UINT]:
      let rep = (msg.lParam and (1 shl 30)) != 0
      if (msg.wParam == VK_ESCAPE and not rep) or (msg.message == WM_SYSKEYDOWN and msg.wParam == VK_F4):
        break
      if msg.wParam == VK_TAB and not rep:
        discard SetFocus(if f == lst: btnFechar else: lst)
        continue
      if msg.wParam in [VK_RETURN.WPARAM, VK_SPACE.WPARAM] and f == btnFechar and not rep:
        fechou = true
        break
    if IsDialogMessage(m.dlg, msg.addr) != 0: continue
    discard TranslateMessage(msg.addr)
    discard DispatchMessage(msg.addr)

  dlgVistosAberto = 0
  lstVistosAberto = 0
  lblVistosAberto = 0
  statusIdVistosAberto = ""
  viewersAbertos.setLen(0)
  finalizarModalNs(m.dlg, pai, m.focoAntes, m.prevProc, m.prevCb)

proc abrirNovoStatusDialogo*(pai: HWND, hFont: HFONT,
                             contatosSalvos: seq[ItemContatoUi],
                             aoPublicar: CbStatusPublicado) =
  ## Abre o diálogo modal acessível "Novo status" (Texto, Foto ou vídeo, Voz, Privacidade).
  if pai == 0: return
  if dlgNovoStatus != 0 and IsWindow(dlgNovoStatus) != 0:
    discard SetForegroundWindow(dlgNovoStatus)
    return

  pubPendente = false
  pubFinalizada = false
  pubOk = false
  pubKind = ""
  pubErro = ""
  arquivoDropPendente = ""
  precisaRecarregarContatosNs = false
  contatosNsAtualizados = contatosSalvos

  var tratarComando: CbComandoModal
  var m = iniciarModalNs(pai, t("Novo status", "New status", "Nuevo estado"), 560, 490,
    proc(id, code: int) =
      if tratarComando != nil: tratarComando(id, code),
    comDrag = true)
  let dlg = m.dlg
  if dlg == 0: return
  dlgNovoStatus = dlg

  var rc: RECT
  discard GetClientRect(dlg, rc.addr)
  let cw = rc.right.int
  let ch = rc.bottom.int
  let font = fontePadraoDialogo(hFont)

  let btnMenuTexto  = criarBotaoNs(dlg, t("Texto", "Text", "Texto"), 18, 22, cw - 36, 40, ID_NS_MENU_TEXTO, font)
  let btnMenuMidia  = criarBotaoNs(dlg, t("Foto ou vídeo", "Photo or video", "Foto o video"), 18, 72, cw - 36, 40, ID_NS_MENU_MIDIA, font)
  let btnMenuVoz    = criarBotaoNs(dlg, t("Voz", "Voice", "Voz"), 18, 122, cw - 36, 40, ID_NS_MENU_VOZ, font)
  let btnMenuFechar = criarBotaoNs(dlg, t("Fechar", "Close", "Cerrar"), 18, 182, 160, 36, ID_NS_MENU_FECHAR, font)

  let lblTexto     = criarControleDlg(dlg, "STATIC", t("Texto do status, limite de 700 caracteres", "Status text, 700 character limit", "Texto del estado, límite de 700 caracteres"), SS_LEFT,
    18, 14, cw - 36, 22, ID_NS_LBL_TEXTO, font)
  let edTexto      = criarControleDlg(dlg, "EDIT", "",
    WS_TABSTOP or ES_MULTILINE or ES_AUTOVSCROLL or ES_WANTRETURN or WS_VSCROLL,
    18, 38, cw - 36, 156, ID_NS_ED_TEXTO, font, WS_EX_CLIENTEDGE)
  discard SendMessageW(edTexto, EM_LIMITTEXT, MAX_TEXTO_STATUS.WPARAM, 0)
  let btnTxtEmojis = criarBotaoNs(dlg, t("Emojis", "Emoji", "Emojis"), 18, 204, cw - 36, 32, ID_NS_BTN_EMOJIS_T, font)
  let btnTxtCor    = criarBotaoNs(dlg, t("Cor de fundo, verde-escuro", "Background color, dark green", "Color de fondo, verde oscuro"), 18, 244, cw - 36, 32, ID_NS_BTN_COR, font)
  let btnTxtFonte  = criarBotaoNs(dlg, t("Fonte, padrão", "Font, default", "Fuente, predeterminada"), 18, 284, cw - 36, 32, ID_NS_BTN_FONTE, font)
  let btnTxtPriv   = criarBotaoNs(dlg, t("Quem pode ver, meus contatos", "Who can view, my contacts", "Quién puede ver, mis contactos"), 18, 324, cw - 36, 32, ID_NS_BTN_PRIV_T, font)
  let btnTxtPub    = criarBotaoNs(dlg, t("Publicar", "Post", "Publicar"), 18, 366, 160, 36, ID_NS_BTN_PUB_T, font)
  let btnTxtCanc   = criarBotaoNs(dlg, t("Cancelar", "Cancel", "Cancelar"), 190, 366, 160, 36, ID_NS_BTN_CANC_T, font)

  let lblMidiaDica     = criarControleDlg(dlg, "STATIC",
    t("Escolha um arquivo do computador, arraste e solte aqui ou cole com Ctrl+V (JPG, PNG, WebP, MP4 ou 3GP).",
      "Choose a file from the computer, drag and drop it here, or paste with Ctrl+V (JPG, PNG, WebP, MP4, or 3GP).",
      "Elige un archivo del computador, arrástralo aquí o pégalo con Ctrl+V (JPG, PNG, WebP, MP4 o 3GP)."),
    SS_LEFT, 18, 16, cw - 36, 38, ID_NS_LBL_MIDIA, font)
  let btnMidiaEscolher = criarBotaoNs(dlg, t("Escolher arquivo do computador", "Choose a file from the computer", "Elegir archivo del computador"), 18, 62, cw - 36, 44, ID_NS_BTN_ESCOLHER, font)
  let btnMidiaCanc0    = criarBotaoNs(dlg, t("Cancelar", "Cancel", "Cancelar"), 18, 118, 160, 36, ID_NS_BTN_CANC_M0, font)

  let btnMidiaDet    = criarBotaoNs(dlg, t("Detalhes da mídia", "Media details", "Detalles del archivo"), 18, 14, cw - 36, 36, ID_NS_BTN_DETALHES, font)
  let lblLegenda     = criarControleDlg(dlg, "STATIC", t("Legenda opcional, limite de 1.024 caracteres", "Optional caption, 1,024 character limit", "Leyenda opcional, límite de 1.024 caracteres"), SS_LEFT,
    18, 58, cw - 36, 22, ID_NS_LBL_LEGENDA, font)
  let edLegenda      = criarControleDlg(dlg, "EDIT", "",
    WS_TABSTOP or ES_MULTILINE or ES_AUTOVSCROLL or ES_WANTRETURN or WS_VSCROLL,
    18, 82, cw - 36, 108, ID_NS_ED_LEGENDA, font, WS_EX_CLIENTEDGE)
  discard SendMessageW(edLegenda, EM_LIMITTEXT, MAX_LEGENDA_STATUS.WPARAM, 0)
  let btnLegEmojis   = criarBotaoNs(dlg, t("Emojis", "Emoji", "Emojis"), 18, 198, cw - 36, 30, ID_NS_BTN_EMOJIS_L, font)
  let btnMidiaTrocar = criarBotaoNs(dlg, t("Trocar arquivo", "Change file", "Cambiar archivo"), 18, 234, (cw - 44) div 2, 32, ID_NS_BTN_TROCAR, font)
  let btnMidiaRem    = criarBotaoNs(dlg, t("Remover mídia", "Remove media", "Quitar archivo"), 26 + (cw - 44) div 2, 234, (cw - 44) div 2, 32, ID_NS_BTN_REMOVER, font)
  let btnMidiaPriv   = criarBotaoNs(dlg, t("Quem pode ver, meus contatos", "Who can view, my contacts", "Quién puede ver, mis contactos"), 18, 274, cw - 36, 32, ID_NS_BTN_PRIV_M, font)
  let btnMidiaPub    = criarBotaoNs(dlg, t("Publicar", "Post", "Publicar"), 18, 316, 160, 36, ID_NS_BTN_PUB_M, font)
  let btnMidiaCanc1  = criarBotaoNs(dlg, t("Cancelar", "Cancel", "Cancelar"), 190, 316, 160, 36, ID_NS_BTN_CANC_M1, font)

  let btnVozGravar   = criarBotaoNs(dlg, t("Mensagem de voz", "Voice message", "Mensaje de voz"), 18, 16, cw - 36, 40, ID_NS_BTN_VOZ_REC, font)
  let btnVozAudioPc  = criarBotaoNs(dlg, t("Gravar áudio do sistema", "Record system audio", "Grabar audio del sistema"), 18, 62, cw - 36, 40, ID_NS_BTN_VOZ_PC, font)
  definirNomeAcessivel(btnVozAudioPc, rotuloAudioSistema(false))
  let btnVozPausar   = criarBotaoNs(dlg, t("Pausar", "Pause", "Pausar"), 18, 24, (cw - 44) div 2, 40, ID_NS_BTN_VOZ_PAU, font)
  let btnVozParar    = criarBotaoNs(dlg, t("Parar", "Stop", "Detener"), 26 + (cw - 44) div 2, 24, (cw - 44) div 2, 40, ID_NS_BTN_VOZ_PAR, font)
  let btnVozOuvir    = criarBotaoNs(dlg, t("Ouvir", "Play", "Escuchar"), 18, 24, (cw - 44) div 2, 38, ID_NS_BTN_VOZ_OUV, font)
  let btnVozRegravar = criarBotaoNs(dlg, t("Regravar", "Record again", "Grabar de nuevo"), 26 + (cw - 44) div 2, 24, (cw - 44) div 2, 38, ID_NS_BTN_VOZ_REG, font)
  let btnVozDesc     = criarBotaoNs(dlg, t("Descartar", "Discard", "Descartar"), 18, 74, cw - 36, 34, ID_NS_BTN_VOZ_DESC, font)
  let btnVozPriv     = criarBotaoNs(dlg, t("Quem pode ver, meus contatos", "Who can view, my contacts", "Quién puede ver, mis contactos"), 18, 114, cw - 36, 34, ID_NS_BTN_PRIV_V, font)
  let btnVozPub      = criarBotaoNs(dlg, t("Publicar", "Post", "Publicar"), 18, 160, 160, 36, ID_NS_BTN_PUB_V, font)
  let btnVozCanc     = criarBotaoNs(dlg, t("Cancelar", "Cancel", "Cancelar"), 190, 160, 160, 36, ID_NS_BTN_CANC_V, font)

  # Quadro das três caixas: o leitor de tela diz "Quem pode ver" ao entrar nelas.
  let lblPrivTit     = criarControleDlg(dlg, "BUTTON", t("Quem pode ver", "Who can view", "Quién puede ver"), BS_GROUPBOX, 10, 12, cw - 20, 114, ID_NS_PRIV_TIT, font)
  let chkPrivCont    = mkCheck(dlg, t("Meus contatos", "My contacts", "Mis contactos"), 18, 36, cw - 36, 26, ID_NS_PRIV_CONT, true, font)
  let chkPrivExc     = mkCheck(dlg, t("Meus contatos, exceto...", "My contacts, except...", "Mis contactos, excepto..."), 18, 66, cw - 36, 26, ID_NS_PRIV_EXC, false, font)
  let chkPrivApenas  = mkCheck(dlg, t("Compartilhar apenas com...", "Share only with...", "Compartir solo con..."), 18, 96, cw - 36, 26, ID_NS_PRIV_APENAS, false, font)
  let lblPrivBusca   = criarControleDlg(dlg, "STATIC", t("Pesquisar contatos", "Search contacts", "Buscar contactos"), SS_LEFT, 18, 128, cw - 36, 20, ID_NS_PRIV_LBL_BSC, font)
  let edPrivBusca    = criarControleDlg(dlg, "EDIT", "", WS_TABSTOP or ES_AUTOHSCROLL, 18, 150, cw - 36, 26, ID_NS_PRIV_BUSCA, font, WS_EX_CLIENTEDGE)
  let lblPrivContag  = criarControleDlg(dlg, "STATIC", "", SS_LEFT, 18, 180, cw - 36, 18, ID_NS_PRIV_CONTAG, font)
  let lstPrivCont    = criarControleDlg(dlg, "LISTBOX", "", WS_TABSTOP or WS_VSCROLL or LBS_NOTIFY or LBS_NOINTEGRALHEIGHT,
    18, 200, cw - 36, ch - 256, ID_NS_PRIV_LISTA, font, WS_EX_CLIENTEDGE)
  definirNomeAcessivel(lstPrivCont, t("Contatos", "Contacts", "Contactos"))
  let btnPrivOk      = criarBotaoNs(dlg, t("Concluído", "Done", "Listo"), 18, ch - 46, 160, 34, ID_NS_PRIV_OK, font)
  let checksPriv     = [chkPrivCont, chkPrivExc, chkPrivApenas]

  let todosControles = [
    btnMenuTexto, btnMenuMidia, btnMenuVoz, btnMenuFechar,
    lblTexto, edTexto, btnTxtEmojis, btnTxtCor, btnTxtFonte, btnTxtPriv, btnTxtPub, btnTxtCanc,
    lblMidiaDica, btnMidiaEscolher, btnMidiaCanc0,
    btnMidiaDet, lblLegenda, edLegenda, btnLegEmojis, btnMidiaTrocar, btnMidiaRem, btnMidiaPriv, btnMidiaPub, btnMidiaCanc1,
    btnVozGravar, btnVozAudioPc, btnVozPausar, btnVozParar, btnVozOuvir, btnVozRegravar, btnVozDesc, btnVozPriv, btnVozPub, btnVozCanc,
    lblPrivTit, chkPrivCont, chkPrivExc, chkPrivApenas, lblPrivBusca, edPrivBusca, lblPrivContag, lstPrivCont, btnPrivOk
  ]

  var telaAtual = stMenu
  var telaOrigemPriv = stTexto
  var btnOrigemPriv = btnTxtPriv
  var corIdx, fonteIdx = 0
  var midiaCaminho, textoAnterior, vozArq = ""
  var midiaVal: ValidacaoMidiaStatus
  var vozEstado = evsOcioso
  var vozPausada, vozPreviaTocando, avisou650, avisou700, encerrarDlg = false
  var vozSegundos = 0
  var modoPriv = mpsContatos
  var jidsMarcados = initHashSet[string]()
  var chavesMarcadas = initHashSet[string]()
  var contatosPrivTodos = filtrarContatosSalvos(contatosNsAtualizados)
  var contatosPrivVisiveis: seq[ItemContatoUi]

  proc contatoMarcado(c: ItemContatoUi): bool =
    if c.jid in jidsMarcados: return true
    let ch = chaveCanonicaContato(c.jid)
    ch.len > 0 and ch in chavesMarcadas

  proc definirContatoMarcado(c: ItemContatoUi, ativo: bool) =
    let ch = chaveCanonicaContato(c.jid)
    if ativo:
      jidsMarcados.incl c.jid
      if ch.len > 0: chavesMarcadas.incl ch
    else:
      jidsMarcados.excl c.jid
      if ch.len > 0: chavesMarcadas.excl ch

  proc jidParaPrivacidade(c: ItemContatoUi): string =
    let j = c.jid.strip()
    if j.len == 0: return ""
    let jLow = j.toLowerAscii()
    if jLow.endsWith("@c.us") or jLow.endsWith("@lid"): return j
    if c.digitos.len >= 8: return c.digitos & "@c.us"
    j

  proc mostrarCtrl(h: HWND, ativo: bool) =
    if h == 0: return
    discard EnableWindow(h, if ativo: TRUE else: FALSE)
    discard ShowWindow(h, if ativo: SW_SHOW else: SW_HIDE)

  proc algumModoPrivMarcado(): bool =
    isChecked(chkPrivCont) or isChecked(chkPrivExc) or isChecked(chkPrivApenas)

  proc anunciarCheckboxPriv(h: HWND, sempre: bool = true) =
    if h == 0 or (not sempre and leitorDeTelaAtivo()): return
    falar(getWinText(h) & (if isChecked(h): t(", marcado", ", checked", ", marcado") else: t(", desmarcado", ", unchecked", ", desmarcado")))

  proc textoFocoAtual(h: HWND): string =
    if h == edTexto: getWinText(lblTexto) & ". " & getWinText(edTexto)
    elif h == edLegenda: getWinText(lblLegenda) & ". " & getWinText(edLegenda)
    elif h == edPrivBusca: t("Pesquisar contatos", "Search contacts", "Buscar contactos")
    elif h == lstPrivCont:
      let s = SendMessageW(lstPrivCont, LB_GETCURSEL, 0, 0).int
      if s >= 0: listaTexto(lstPrivCont, s) else: t("Contatos", "Contacts", "Contactos")
    elif h == btnVozAudioPc: rotuloAudioSistema(false)
    elif h in checksPriv: getWinText(h) & (if isChecked(h): t(", marcado", ", checked", ", marcado") else: t(", desmarcado", ", unchecked", ", desmarcado"))
    else: getWinText(h)

  proc rotuloPrivacidade(): string =
    case modoPriv
    of mpsContatos: t("meus contatos", "my contacts", "mis contactos")
    of mpsExceto:
      if jidsMarcados.len == 0: t("meus contatos, sem exceções", "my contacts, with no exceptions", "mis contactos, sin excepciones")
      elif jidsMarcados.len == 1: t("meus contatos, exceto 1 contato", "my contacts, except 1 contact", "mis contactos, excepto 1 contacto")
      else: t("meus contatos, exceto ", "my contacts, except ", "mis contactos, excepto ") & $jidsMarcados.len & t(" contatos", " contacts", " contactos")
    of mpsApenas:
      if jidsMarcados.len == 0: t("compartilhar apenas com (nenhum selecionado)", "share only with (none selected)", "compartir solo con (ninguno seleccionado)")
      elif jidsMarcados.len == 1: t("compartilhar apenas com 1 contato", "share only with 1 contact", "compartir solo con 1 contacto")
      else: t("compartilhar apenas com ", "share only with ", "compartir solo con ") & $jidsMarcados.len & t(" contatos", " contacts", " contactos")

  proc preencherListaPrivacidade(jidFocar: string = "") =
    let q = getWinText(edPrivBusca)
    let selAntes = SendMessageW(lstPrivCont, LB_GETCURSEL, 0, 0).int
    let jidAlvo = if jidFocar.len > 0: jidFocar
                  elif selAntes >= 0 and selAntes < contatosPrivVisiveis.len: contatosPrivVisiveis[selAntes].jid
                  else: ""
    let chAlvo = chaveCanonicaContato(jidAlvo)
    contatosPrivVisiveis = filtrarContatosSalvos(contatosPrivTodos, q)
    discard SendMessageW(lstPrivCont, WM_SETREDRAW, 0, 0)
    discard SendMessageW(lstPrivCont, LB_RESETCONTENT, 0, 0)
    var selNova = 0
    for i, c in contatosPrivVisiveis:
      if chAlvo.len > 0 and chaveCanonicaContato(c.jid) == chAlvo: selNova = i
      listaAdicionar(lstPrivCont, (if contatoMarcado(c): t("Marcado, ", "Checked, ", "Marcado, ") else: "") & c.nomeCompleto)
    if contatosPrivVisiveis.len > 0:
      discard SendMessageW(lstPrivCont, LB_SETCURSEL, selNova.WPARAM, 0)
    setWinText(lblPrivContag, textoContagemContatos(contatosPrivVisiveis.len))
    discard SendMessageW(lstPrivCont, WM_SETREDRAW, 1, 0)
    discard InvalidateRect(lstPrivCont, nil, TRUE)

  proc controlesVisiveisAtual(): seq[HWND] =
    case telaAtual
    of stMenu: result = @[btnMenuTexto, btnMenuMidia, btnMenuVoz, btnMenuFechar]
    of stTexto: result = @[lblTexto, edTexto, btnTxtEmojis, btnTxtCor, btnTxtFonte, btnTxtPriv, btnTxtPub, btnTxtCanc]
    of stMidiaEscolher: result = @[lblMidiaDica, btnMidiaEscolher, btnMidiaCanc0]
    of stMidiaPronta: result = @[btnMidiaDet, lblLegenda, edLegenda, btnLegEmojis, btnMidiaTrocar, btnMidiaRem, btnMidiaPriv, btnMidiaPub, btnMidiaCanc1]
    of stVoz:
      case vozEstado
      of evsOcioso: result = @[btnVozGravar, btnVozAudioPc, btnVozPriv, btnVozCanc]
      of evsGravando: result = @[btnVozPausar, btnVozParar, btnVozDesc]
      of evsPronto: result = @[btnVozOuvir, btnVozRegravar, btnVozDesc, btnVozPriv, btnVozPub, btnVozCanc]
    of stPrivacidade:
      result = @[lblPrivTit, chkPrivCont, chkPrivExc, chkPrivApenas]
      if modoPriv != mpsContatos and (isChecked(chkPrivExc) or isChecked(chkPrivApenas)):
        result.add [lblPrivBusca, edPrivBusca, lblPrivContag]
        if contatosPrivVisiveis.len > 0: result.add lstPrivCont
      result.add btnPrivOk

  proc ordemTabAtual(): seq[HWND] =
    for h in controlesVisiveisAtual():
      if h notin [lblTexto, lblMidiaDica, lblLegenda, lblPrivTit, lblPrivBusca, lblPrivContag] and
         IsWindowEnabled(h) != 0:
        result.add h

  proc atualizarControlesTela(focar: HWND = 0, anuncio: string = "") =
    let vis = controlesVisiveisAtual()
    let rPriv = t("Quem pode ver, ", "Who can view, ", "Quién puede ver, ") & rotuloPrivacidade()
    for b in [btnTxtPriv, btnMidiaPriv, btnVozPriv]: setWinText(b, rPriv)
    for h in vis: mostrarCtrl(h, true)
    if telaAtual == stTexto:
      discard EnableWindow(btnTxtPub, if getWinText(edTexto).strip().len > 0: TRUE else: FALSE)
    if focar != 0 and IsWindowEnabled(focar) != 0:
      if GetFocus() != focar: discard SetFocus(focar)
      if focar == edTexto or focar == edLegenda or focar == edPrivBusca:
        let n = GetWindowTextLengthW(focar)
        discard SendMessageW(focar, EM_SETSEL, n.WPARAM, n.LPARAM)
    for h in todosControles:
      if h notin vis: mostrarCtrl(h, false)
    darTeclas(dlg)
    if anuncio.len > 0:
      falar(anuncio, not leitorDeTelaAtivo())

  proc detalhesMidiaTexto(): string =
    let nome = extractFilename(midiaCaminho)
    let tamTxt = formatFileSize(midiaVal.tamanho)
    if midiaVal.tipo == tmsVideo:
      t("Detalhes da mídia: ", "Media details: ", "Detalles del archivo: ") & nome & t(", vídeo ", ", video ", ", video ") & midiaVal.formato & ", " &
        formatarDuracaoFalada(midiaVal.duracaoSeg) & ", " & tamTxt
    else:
      t("Detalhes da mídia: ", "Media details: ", "Detalles del archivo: ") & nome & t(", foto ", ", photo ", ", foto ") & midiaVal.formato & ", " & tamTxt

  proc limparAudioVozTemp() =
    if vozPreviaTocando:
      pararReproducao()
      vozPreviaTocando = false
    if gravando: discard pararGravacao(false)
    if vozArq.len > 0 and fileExists(vozArq):
      try: removeFile(vozArq)
      except CatchableError: discard
    vozArq = ""
    vozEstado = evsOcioso
    vozPausada = false
    vozSegundos = 0
    discard KillTimer(dlg, TIMER_VOZ_NS)
    discard KillTimer(dlg, TIMER_PREVIA_NS)

  proc temConteudoNaoPublicado(): bool =
    (telaAtual == stTexto and getWinText(edTexto).strip().len > 0) or
      midiaCaminho.len > 0 or getWinText(edLegenda).strip().len > 0 or
      vozEstado != evsOcioso or vozArq.len > 0

  proc confirmarDescarte(): bool =
    if not temConteudoNaoPublicado(): return true
    confirmarSimNaoAcessivel(dlg, hFont, t("Novo status", "New status", "Nuevo estado"),
      t("Descartar o conteúdo deste status?", "Discard this status?", "¿Descartar el contenido de este estado?"),
      t("Não", "No", "No"), t("Sim", "Yes", "Sí"))

  proc validarEAplicarMidia(caminho: string, deClipboard: bool, focoErro: HWND) =
    if caminho.len == 0: return
    let val = validarArquivoStatus(caminho)
    if not val.ok:
      falar(val.erro)
      if focoErro != 0 and IsWindowEnabled(focoErro) != 0: discard SetFocus(focoErro)
      return

    if telaAtual == stTexto:
      if not confirmarSimNaoAcessivel(dlg, hFont, t("Novo status", "New status", "Nuevo estado"),
          t("Colar essa mídia muda o status para foto ou vídeo. Continuar?", "Pasting this media changes the status to photo or video. Continue?", "Pegar este archivo cambia el estado a foto o video. ¿Seguir?"),
          t("Não", "No", "No"), t("Sim", "Yes", "Sí")):
        discard SetFocus(edTexto)
        return
      let txtAtual = getWinText(edTexto)
      if txtAtual.len > 0:
        if textoCabeNoLimite(txtAtual, MAX_LEGENDA_STATUS):
          setWinText(edLegenda, txtAtual)
        else:
          falar(t("A legenda foi limitada a 1.024 caracteres.", "The caption was limited to 1,024 characters.", "La leyenda se limitó a 1.024 caracteres."))
          setWinText(edLegenda, txtAtual[0 ..< min(txtAtual.len, MAX_LEGENDA_STATUS)])
    elif midiaCaminho.len > 0 and telaAtual == stMidiaPronta:
      if not confirmarSimNaoAcessivel(dlg, hFont, t("Novo status", "New status", "Nuevo estado"),
          t("Substituir a mídia atual?", "Replace the current media?", "¿Reemplazar el archivo actual?"),
          t("Não", "No", "No"), t("Sim", "Yes", "Sí")):
        if focoErro != 0: discard SetFocus(focoErro)
        return

    if telaAtual == stVoz: limparAudioVozTemp()
    elif telaAtual == stPrivacidade: discard KillTimer(dlg, TIMER_BUSCA_PRIV)
    midiaCaminho = caminho
    midiaVal = val
    setWinText(btnMidiaDet, detalhesMidiaTexto())
    let nome = extractFilename(caminho)
    let msgFala =
      if deClipboard:
        (if val.tipo == tmsVideo: t("Vídeo colado, ", "Pasted video, ", "Video pegado, ") & nome & t(", adicionado ao status.", ", added to the status.", ", añadido al estado.")
         else: t("Imagem colada, ", "Pasted image, ", "Imagen pegada, ") & nome & t(", adicionada ao status.", ", added to the status.", ", añadida al estado."))
      else:
        (if val.tipo == tmsVideo: t("Vídeo adicionado, ", "Video added, ", "Video añadido, ") & nome & ", " & formatarDuracaoFalada(val.duracaoSeg) & "."
         else: t("Foto adicionada, ", "Photo added, ", "Foto añadida, ") & nome & ".")
    telaAtual = stMidiaPronta
    atualizarControlesTela(btnMidiaDet, msgFala)

  proc tratarColarNoDialogo(focoAtual: HWND): bool =
    let emCampoTexto = (focoAtual == edTexto) or (focoAtual == edLegenda) or (focoAtual == edPrivBusca)
    var arqs = arquivosDaAreaDeTransferencia()
    if arqs.len == 0 and pastasIgnoradas > 0:
      falar(t("Pastas não são compatíveis com o status do WhatsApp. Use fotos em JPG, PNG ou WebP, ou vídeos em MP4 ou 3GP.",
        "Folders are not supported in WhatsApp status. Use JPG, PNG, or WebP photos, or MP4 or 3GP videos.",
        "Las carpetas no sirven para el estado de WhatsApp. Usa fotos JPG, PNG o WebP, o videos MP4 o 3GP."))
      return true
    var arqEscolhido = if arqs.len > 0: arqs[0] else: ""
    if arqEscolhido.len == 0:
      let temTxt = textoDaAreaDeTransferencia().len > 0
      if not temTxt: arqEscolhido = imagemClipboardParaTemp()
      if arqEscolhido.len == 0:
        if not emCampoTexto:
          falar(t("Nenhuma foto ou vídeo encontrado na área de transferência. Copie um arquivo, arraste ou pressione Enter para procurar no computador.",
            "No photo or video found on the clipboard. Copy a file, drag it, or press Enter to browse the computer.",
            "No hay foto ni video en el portapapeles. Copia un archivo, arrástralo o pulsa Enter para buscar en el computador."))
          return true
        return false
    validarEAplicarMidia(arqEscolhido, deClipboard = true,
                         focoErro = (if focoAtual == edLegenda: edLegenda elif midiaCaminho.len > 0: btnMidiaTrocar else: focoAtual))
    true

  proc preencherPrivacidadePayload(payload: JsonNode, okOut: var bool, erroOut: var string) =
    okOut = true
    erroOut = ""
    if modoPriv == mpsContatos:
      # "Meus contatos": todos os contatos da agenda recebem (sem lista carregada, vale a do servidor).
      if not payload.isNil:
        var todos: seq[string]
        for c in contatosPrivTodos:
          let jPriv = jidParaPrivacidade(c)
          if jPriv.len > 0 and not jPriv.toLowerAscii().endsWith("@lid") and c.digitos.len >= 8:
            todos.add jPriv
        payload["privacyMode"] = %"contacts"
        if todos.len > 0: payload["contacts"] = %todos
      return

    var todosValidados, selecionados, excluidos, nomesSel, nomesExc: seq[string]
    for c in contatosPrivTodos:
      let jPriv = jidParaPrivacidade(c)
      if jPriv.len == 0: continue
      let marcado = contatoMarcado(c)
      if modoPriv == mpsApenas:
        if marcado:
          selecionados.add jPriv
          if c.nomeCompleto.len > 0: nomesSel.add c.nomeCompleto
          if not jPriv.toLowerAscii().endsWith("@lid") and c.digitos.len >= 8:
            todosValidados.add jPriv
      else:
        if marcado:
          excluidos.add jPriv
          if c.nomeCompleto.len > 0: nomesExc.add c.nomeCompleto
        elif not jPriv.toLowerAscii().endsWith("@lid") and c.digitos.len >= 8:
          todosValidados.add jPriv

    if modoPriv == mpsApenas:
      if selecionados.len == 0:
        okOut = false
        erroOut = t("Selecione ao menos um contato para compartilhar.", "Select at least one contact to share with.", "Selecciona al menos un contacto para compartir.")
        return
      if not payload.isNil:
        payload["privacyMode"] = %"only"
        payload["selectedContacts"] = %selecionados
        if nomesSel.len > 0:
          payload["selectedNames"] = %nomesSel
        if todosValidados.len > 0:
          payload["contacts"] = %todosValidados
    else:
      if excluidos.len == 0:   # ninguém excluído = "Meus contatos"
        if not payload.isNil:
          payload["privacyMode"] = %"contacts"
          if todosValidados.len > 0: payload["contacts"] = %todosValidados
        return
      if todosValidados.len == 0 and contatosPrivTodos.len > 0:
        okOut = false
        erroOut = t("Pelo menos um contato precisa poder ver o status.", "At least one contact must be able to view the status.", "Al menos un contacto tiene que poder ver el estado.")
        return
      if not payload.isNil:
        payload["privacyMode"] = %"except"
        payload["excludeContacts"] = %excluidos
        if nomesExc.len > 0:
          payload["excludeNames"] = %nomesExc
        if todosValidados.len > 0:
          payload["contacts"] = %todosValidados

  proc sincronizarEstadoTexto() =
    if telaAtual != stTexto: return
    let t = getWinText(edTexto)
    if t == textoAnterior: return
    textoAnterior = t
    let n = contarCaracteresStatus(t)
    discard EnableWindow(btnTxtPub, if t.strip().len > 0: TRUE else: FALSE)
    if n < AVISO_CONTADOR_TEXTO_STATUS:
      avisou650 = false
      avisou700 = false
    elif n >= MAX_TEXTO_STATUS:
      if not avisou700:
        avisou700 = true
        avisou650 = true
        falar(i18n.t("700 de 700 caracteres. Limite atingido.", "700 of 700 characters. Limit reached.", "700 de 700 caracteres. Límite alcanzado."), false)
    elif not avisou650:
      avisou700 = false
      avisou650 = true
      falar(i18n.t("650 de 700 caracteres.", "650 of 700 characters.", "650 de 700 caracteres."), false)

  proc abrirEmojisPara(edAlvo: HWND) =
    if edAlvo == 0: return
    abrirSeletorEmojisParaEdit(dlg, hFont, edAlvo)
    sincronizarEstadoTexto()

  proc publicarAgora() =
    var audOk = true
    var audErr = ""
    var payload = newJObject()
    preencherPrivacidadePayload(payload, audOk, audErr)
    if not audOk:
      falar(audErr)
      return

    if telaAtual == stTexto:
      let txt = getWinText(edTexto)
      if txt.strip().len == 0:
        falar(t("Digite um texto antes de publicar.", "Type some text before posting.", "Escribe un texto antes de publicar."))
        discard SetFocus(edTexto)
        return
      if not textoCabeNoLimite(txt, MAX_TEXTO_STATUS):
        falar(t("O texto excede 700 caracteres.", "The text is over 700 characters.", "El texto pasa de 700 caracteres."))
        discard SetFocus(edTexto)
        return
      payload["tipo"] = %"text"
      payload["text"] = %txt
      payload["backgroundColor"] = %CORES_FUNDO_STATUS[corIdx].hex
      payload["font"] = %FONTES_STATUS[fonteIdx].id
    elif telaAtual == stMidiaPronta and midiaCaminho.len > 0:
      let val = validarArquivoStatus(midiaCaminho)
      if not val.ok:
        falar(val.erro)
        discard SetFocus(btnMidiaTrocar)
        return
      let leg = getWinText(edLegenda)
      if not textoCabeNoLimite(leg, MAX_LEGENDA_STATUS):
        falar(t("A legenda ultrapassa 1.024 caracteres.", "The caption is over 1,024 characters.", "La leyenda pasa de 1.024 caracteres."))
        discard SetFocus(edLegenda)
        return
      payload["tipo"] = %(if val.tipo == tmsVideo: "video" else: "image")
      payload["path"] = %midiaCaminho
      payload["caption"] = %leg
    elif telaAtual == stVoz and vozEstado == evsPronto and vozArq.len > 0:
      if vozPreviaTocando:
        pararReproducao()
        vozPreviaTocando = false
      payload["tipo"] = %"voice"
      payload["path"] = %vozArq
    else:
      falar(t("Escolha ou grave um conteúdo antes de publicar.", "Choose or record something before posting.", "Elige o graba un contenido antes de publicar."))
      return

    while true:
      pubPendente = true
      pubFinalizada = false
      pubOk = false
      pubKind = ""
      pubErro = ""
      falar(t("Publicando...", "Posting...", "Publicando..."))
      for h in todosControles:
        if IsWindowVisible(h) != 0: discard EnableWindow(h, FALSE)
      enviarComando(CMD_PUBLICAR_STATUS, $payload)

      var mWait: MSG
      while not pubFinalizada and not fechouDlgX and IsWindow(dlg) != 0 and GetMessage(mWait.addr, 0, 0, 0) > 0:
        discard TranslateMessage(mWait.addr)
        discard DispatchMessage(mWait.addr)

      if pubFinalizada and pubOk:
        if aoPublicar != nil: aoPublicar(pubKind)
        encerrarDlg = true
        return

      for h in todosControles:
        if IsWindowVisible(h) != 0: discard EnableWindow(h, TRUE)
      if telaAtual == stTexto:
        discard EnableWindow(btnTxtPub, if getWinText(edTexto).strip().len > 0: TRUE else: FALSE)
      if fechouDlgX or IsWindow(dlg) == 0: return

      let detalhe = if pubErro.len > 0: "\n" & pubErro else: ""
      falar(t("Não foi possível publicar. Seu conteúdo continua aqui.", "Could not post. Your content is still here.", "No se pudo publicar. Tu contenido sigue aquí."))
      let tentar = confirmarSimNaoAcessivel(dlg, hFont, t("Erro ao publicar", "Could not post", "Error al publicar"),
        t("Não foi possível publicar.", "Could not post.", "No se pudo publicar.") & detalhe &
        t("\n\nSeu conteúdo continua aqui.", "\n\nYour content is still here.", "\n\nTu contenido sigue aquí."),
        t("Cancelar", "Cancel", "Cancelar"), t("Tentar novamente", "Try again", "Intentar de nuevo"))
      if not tentar:
        discard SetFocus(if telaAtual == stTexto: btnTxtPub elif telaAtual == stMidiaPronta: btnMidiaPub else: btnVozPub)
        return

  proc nomeBotaoAudioStatus(expandido: bool) =
    definirNomeAcessivel(btnVozAudioPc, rotuloAudioSistema(expandido))

  proc entrarGravandoStatus() =
    vozEstado = evsGravando
    vozPausada = false
    vozSegundos = 0
    setWinText(btnVozPausar, t("Pausar", "Pause", "Pausar"))
    discard SetTimer(dlg, TIMER_VOZ_NS, 1000, nil)
    atualizarControlesTela(btnVozPausar)

  proc iniciarGravacaoVozStatus(): bool =
    if vozEstado != evsOcioso or gravando:
      falar(t("Já existe uma gravação em andamento.", "A recording is already in progress.", "Ya hay una grabación en curso."))
      return false
    if iniciarGravacao():
      entrarGravandoStatus()
      return true
    false

  proc gravacaoStatusLivre(): bool =
    if vozEstado != evsOcioso or gravando:
      falar(t("Já existe uma gravação em andamento.", "A recording is already in progress.", "Ya hay una grabación en curso."))
      discard SetFocus(btnVozAudioPc)
      return false
    true

  proc comecarGravacaoComputadorStatus() =
    if not gravacaoStatusLivre(): return
    if iniciarGravacaoComputador(nsIncluirMinhaVozAudio):
      entrarGravandoStatus()
    else:
      discard SetFocus(btnVozAudioPc)

  proc escolherAplicativosAudioStatus() =
    let apps = listarAplicativosAudioStatus()
    if apps.len == 0:
      falar(t("Nenhum aplicativo aberto para gravar.", "No open app to record.", "Ninguna aplicación abierta para grabar."))
      discard SetFocus(btnVozAudioPc)
      return
    let dlgApps = criarDialogoModal(dlg, t("Selecionar aplicativos para gravar", "Select apps to record", "Seleccionar aplicaciones para grabar"), 480, 420)
    if dlgApps == 0: return
    let fonteApps = fontePadraoDialogo(hFont)
    let lst = criarControleDlg(dlgApps, "LISTBOX", "",
      WS_TABSTOP or WS_VSCROLL or LBS_MULTIPLESEL or LBS_NOTIFY or LBS_NOINTEGRALHEIGHT,
      12, 12, 440, 300, ID_NS_DLG_AUDIO_LISTA, fonteApps, WS_EX_CLIENTEDGE)
    discard criarControleDlg(dlgApps, "BUTTON", t("Gravar selecionados", "Record selected", "Grabar seleccionados"),
      WS_TABSTOP or BS_DEFPUSHBUTTON, 12, 328, 200, 36, ID_NS_DLG_AUDIO_GRAVAR, fonteApps)
    discard criarControleDlg(dlgApps, "BUTTON", t("Cancelar", "Cancel", "Cancelar"),
      WS_TABSTOP or BS_PUSHBUTTON, 224, 328, 140, 36, ID_NS_DLG_AUDIO_CANCELAR, fonteApps)
    definirNomeAcessivel(lst, t("Aplicativos abertos. Espaço marca ou desmarca.", "Open apps. Space checks or unchecks.", "Aplicaciones abiertas. Espacio marca o desmarca."))
    for a in apps: listaAdicionar(lst, a.titulo)
    discard SendMessageW(lst, 0x019E, 0, 0)
    nsDlgAudioPediuOk = false
    nsDlgAudioPediuCancela = false
    nsDlgAudioProcAntigo = cast[WNDPROC](SetWindowLongPtrW(dlgApps, GWLP_WNDPROC, cast[LONG_PTR](procDlgAudioStatus)))
    discard EnableWindow(dlg, FALSE)
    discard SetForegroundWindow(dlgApps)
    discard SetFocus(lst)
    falar(t("Selecionar aplicativos para gravar. ", "Select apps to record. ", "Seleccionar aplicaciones para grabar. ") & apps[0].titulo)

    var pids: seq[uint32]
    var confirmou = false
    var msgApps: MSG
    darTeclas(dlgApps)
    while IsWindow(dlgApps) != 0 and GetMessage(msgApps.addr, 0, 0, 0) > 0:
      traduzirTeclaAcesso(dlgApps, msgApps)
      if nsDlgAudioPediuCancela: break
      if nsDlgAudioPediuOk:
        confirmou = true
        break
      if msgApps.message == WM_KEYDOWN or msgApps.message == WM_SYSKEYDOWN:
        if msgApps.wParam == VK_ESCAPE or (msgApps.message == WM_SYSKEYDOWN and msgApps.wParam == VK_F4): break
        let idf = GetDlgCtrlID(GetFocus())
        if msgApps.wParam == VK_RETURN and (msgApps.lParam and (1 shl 30)) == 0 and idf != ID_NS_DLG_AUDIO_CANCELAR:
          confirmou = true
          break
      if IsDialogMessageW(dlgApps, msgApps.addr) != 0:
        if msgApps.message == WM_KEYDOWN and msgApps.wParam == VK_SPACE and not leitorDeTelaAtivo():
          let i = SendMessageW(lst, 0x019F, 0, 0).int
          if i >= 0 and i < apps.len:
            let marcado = SendMessageW(lst, 0x0187, i.WPARAM, 0) > 0
            falar(apps[i].titulo & (if marcado: t(", marcado", ", checked", ", marcado") else: t(", desmarcado", ", unchecked", ", desmarcado")))
        continue
      discard TranslateMessage(msgApps.addr)
      discard DispatchMessage(msgApps.addr)

    if confirmou:
      for i in 0 ..< apps.len:
        if SendMessageW(lst, 0x0187, i.WPARAM, 0) > 0:
          pids.add(uint32(apps[i].pid))
      if pids.len == 0:
        let i = SendMessageW(lst, 0x019F, 0, 0).int
        if i >= 0 and i < apps.len: pids.add(uint32(apps[i].pid))
    if nsDlgAudioProcAntigo != nil and IsWindow(dlgApps) != 0:
      discard SetWindowLongPtrW(dlgApps, GWLP_WNDPROC, cast[LONG_PTR](nsDlgAudioProcAntigo))
      nsDlgAudioProcAntigo = nil
    discard EnableWindow(dlg, TRUE)
    if IsWindow(dlgApps) != 0: discard DestroyWindow(dlgApps)
    discard SetForegroundWindow(dlg)
    nomeBotaoAudioStatus(false)
    if not confirmou:
      discard SetFocus(btnVozAudioPc)
      falar(t("Recolhido.", "Collapsed.", "Contraído."))
      return
    if pids.len == 0:
      discard SetFocus(btnVozAudioPc)
      falar(t("Nenhum aplicativo marcado. Recolhido.", "No app checked. Collapsed.", "Ninguna aplicación marcada. Contraído."))
      return
    if not gravacaoStatusLivre(): return
    if iniciarGravacaoAplicativos(pids, nsIncluirMinhaVozAudio):
      entrarGravandoStatus()
    else:
      discard SetFocus(btnVozAudioPc)

  proc abrirMenuAudioStatus() =
    ## Enter, Espaço ou Ctrl+Shift+R: abre o menu. Não inicia a gravação.
    if not gravacaoStatusLivre(): return
    nomeBotaoAudioStatus(true)
    falar(t("Expandido.", "Expanded.", "Expandido."))
    let hMenu = CreatePopupMenu()
    discard AppendMenuW(hMenu, MF_STRING, ID_NS_MENU_AUDIO_SISTEMA.UINT_PTR, t("Gravar todo o áudio do sistema", "Record all system audio", "Grabar todo el audio del sistema"))
    discard AppendMenuW(hMenu, MF_STRING, ID_NS_MENU_AUDIO_APPS.UINT_PTR, t("Selecionar aplicativos para gravar", "Select apps to record", "Seleccionar aplicaciones para grabar"))
    discard AppendMenuW(hMenu, MF_SEPARATOR, 0, "")
    let marcaVoz = UINT(MF_STRING) or UINT(if nsIncluirMinhaVozAudio: MF_CHECKED else: MF_UNCHECKED)
    discard AppendMenuW(hMenu, marcaVoz, ID_NS_MENU_AUDIO_VOZ.UINT_PTR, t("Incluir minha voz", "Include my voice", "Incluir mi voz"))
    let cmd = mostrarPopup(dlg, hMenu, btnVozAudioPc, semVolta = true)
    nomeBotaoAudioStatus(false)
    case cmd
    of ID_NS_MENU_AUDIO_VOZ:
      nsIncluirMinhaVozAudio = not nsIncluirMinhaVozAudio
      falar(if nsIncluirMinhaVozAudio: t("Minha voz incluída.", "My voice is included.", "Mi voz está incluida.")
            else: t("Só o áudio do computador, sem a sua voz.", "Only the computer audio, without your voice.", "Solo el audio del computador, sin tu voz."))
      discard SetFocus(btnVozAudioPc)
    of ID_NS_MENU_AUDIO_SISTEMA:
      comecarGravacaoComputadorStatus()
    of ID_NS_MENU_AUDIO_APPS:
      escolherAplicativosAudioStatus()
    else:
      falar(t("Recolhido.", "Collapsed.", "Contraído."))
      discard SetFocus(btnVozAudioPc)

  proc finalizarGravacaoParaPronto(): bool =
    discard KillTimer(dlg, TIMER_VOZ_NS)
    let arq = pararGravacao(true)
    vozPausada = false
    if arq.len > 0:
      vozArq = arq
      vozEstado = evsPronto
      setWinText(btnVozOuvir, t("Ouvir", "Play", "Escuchar"))
      return true
    vozEstado = evsOcioso
    atualizarControlesTela(btnVozGravar, t("Gravação muito curta. Descartada.", "Recording too short. Discarded.", "Grabación demasiado corta. Descartada."))
    false

  proc alternarPausaVozStatus() =
    if vozEstado == evsGravando and alternarPausaGravacao():
      vozPausada = gravacaoPausada
      setWinText(btnVozPausar, if vozPausada: t("Retomar", "Resume", "Reanudar") else: t("Pausar", "Pause", "Pausar"))

  proc alternarGravarVoz() =
    if vozEstado == evsOcioso:
      discard iniciarGravacaoVozStatus()
    elif vozEstado == evsGravando and finalizarGravacaoParaPronto():
      atualizarControlesTela(btnVozOuvir, t("Gravação pronta, ", "Recording ready, ", "Grabación lista, ") & formatarDuracaoFalada(vozSegundos) & ".")

  proc atalhoGravacaoVoz() =
    ## Ctrl+R igual à conversa: inicia gravação; se gravando, termina e envia já; se pronta, envia.
    case vozEstado
    of evsOcioso:
      if telaAtual notin [stMenu, stVoz] and temConteudoNaoPublicado():
        if not confirmarDescarte(): return
      midiaCaminho = ""
      midiaVal = ValidacaoMidiaStatus()
      if telaAtual == stTexto: setWinText(edTexto, "")
      elif telaAtual == stMidiaPronta: setWinText(edLegenda, "")
      telaAtual = stVoz
      discard iniciarGravacaoVozStatus()
    of evsGravando:
      if finalizarGravacaoParaPronto():
        atualizarControlesTela(btnVozPub)
        publicarAgora()
    of evsPronto:
      if telaAtual == stVoz:
        publicarAgora()

  proc ciclarCorOuFonte(ehCor: bool, delta: int) =
    if ehCor:
      corIdx = ciclarIndice(corIdx, delta, CORES_FUNDO_STATUS.len)
      let r = t("Cor de fundo, ", "Background color, ", "Color de fondo, ") & CORES_FUNDO_STATUS[corIdx].nome
      setWinText(btnTxtCor, r)
      falar(r & ".")
    else:
      fonteIdx = ciclarIndice(fonteIdx, delta, FONTES_STATUS.len)
      let r = t("Fonte, ", "Font, ", "Fuente, ") & FONTES_STATUS[fonteIdx].nome
      setWinText(btnTxtFonte, r)
      falar(r & ".")

  proc selecionarModoPriv(alvo: HWND, manterMarcado: bool = true) =
    let mudouFoco = GetFocus() != alvo
    if manterMarcado:
      for c in checksPriv: setChecked(c, c == alvo)
    elif isChecked(alvo):
      for c in checksPriv:
        if c != alvo: setChecked(c, false)
    modoPriv =
      if isChecked(chkPrivExc): mpsExceto
      elif isChecked(chkPrivApenas): mpsApenas
      else: mpsContatos
    preencherListaPrivacidade()
    atualizarControlesTela(alvo)
    anunciarCheckboxPriv(alvo, sempre = not mudouFoco)

  proc focarListaPrivContatos() =
    if contatosPrivVisiveis.len > 0 and IsWindowEnabled(lstPrivCont) != 0:
      discard SetFocus(lstPrivCont)
      discard SendMessageW(lstPrivCont, LB_SETCURSEL, 0, 0)
      if not leitorDeTelaAtivo(): falar(listaTexto(lstPrivCont, 0))
    else:
      falar(t("Nenhum contato encontrado.", "No contact found.", "Ningún contacto encontrado."))

  proc alternarContatoPrivSelecionado() =
    let sel = SendMessageW(lstPrivCont, LB_GETCURSEL, 0, 0).int
    if sel < 0 or sel >= contatosPrivVisiveis.len: return
    let c = contatosPrivVisiveis[sel]
    let marcado = not contatoMarcado(c)
    definirContatoMarcado(c, marcado)
    discard SendMessageW(lstPrivCont, WM_SETREDRAW, 0, 0)
    listaSubstituir(lstPrivCont, sel, (if marcado: t("Marcado, ", "Checked, ", "Marcado, ") else: "") & c.nomeCompleto)
    discard SendMessageW(lstPrivCont, LB_SETCURSEL, sel.WPARAM, 0)
    discard SendMessageW(lstPrivCont, WM_SETREDRAW, 1, 0)
    discard InvalidateRect(lstPrivCont, nil, TRUE)
    falar((if marcado: t("Marcado, ", "Checked, ", "Marcado, ") else: t("Desmarcado, ", "Unchecked, ", "Desmarcado, ")) & c.nomeCompleto)

  proc confirmarPrivacidade() =
    if not algumModoPrivMarcado():
      falar(t("Marque uma opção com a barra de espaço ou Enter.", "Check an option with Space or Enter.", "Marca una opción con la barra espaciadora o Enter."))
      discard SetFocus(chkPrivCont)
      return
    var audOk = true
    var audErr = ""
    preencherPrivacidadePayload(nil, audOk, audErr)
    if not audOk:
      falar(audErr & t(" Use a barra de espaço na lista para marcar.", " Use Space in the list to check.", " Usa la barra espaciadora en la lista para marcar."))
      if IsWindowEnabled(lstPrivCont) != 0: discard SetFocus(lstPrivCont)
      elif IsWindowEnabled(edPrivBusca) != 0: discard SetFocus(edPrivBusca)
    else:
      discard KillTimer(dlg, TIMER_BUSCA_PRIV)
      telaAtual = telaOrigemPriv
      atualizarControlesTela(btnOrigemPriv, t("Quem pode ver, ", "Who can view, ", "Quién puede ver, ") & rotuloPrivacidade() & ".")

  tratarComando = proc(id, code: int) =
    case id
    of ID_NS_ED_TEXTO:
      if code == EN_CHANGE_NS: sincronizarEstadoTexto()
    of ID_NS_PRIV_BUSCA:
      if code == EN_CHANGE_NS and telaAtual == stPrivacidade:
        preencherListaPrivacidade()
        mostrarCtrl(lstPrivCont, modoPriv != mpsContatos and contatosPrivVisiveis.len > 0)
        discard SetTimer(dlg, TIMER_BUSCA_PRIV, 450, nil)
    of ID_NS_PRIV_LISTA:
      if code == LBN_SELCHANGE_NS and not leitorDeTelaAtivo():
        let sel = SendMessageW(lstPrivCont, LB_GETCURSEL, 0, 0).int
        if sel >= 0: falar(listaTexto(lstPrivCont, sel))
      elif code == 2: # LBN_DBLCLK
        alternarContatoPrivSelecionado()
    of ID_NS_MENU_TEXTO:
      telaAtual = stTexto
      atualizarControlesTela(edTexto, t("Texto do status, limite de 700 caracteres.", "Status text, 700 character limit.", "Texto del estado, límite de 700 caracteres."))
    of ID_NS_MENU_MIDIA:
      telaAtual = if midiaCaminho.len > 0: stMidiaPronta else: stMidiaEscolher
      let alvo = if telaAtual == stMidiaPronta: btnMidiaDet else: btnMidiaEscolher
      let falaEnt = if telaAtual == stMidiaPronta: detalhesMidiaTexto()
                    else: t("Escolha um arquivo ou arraste para cá. Pressione Enter para procurar ou Ctrl+V para colar.",
                      "Choose a file or drag it here. Press Enter to browse or Ctrl+V to paste.",
                      "Elige un archivo o arrástralo aquí. Pulsa Enter para buscar o Ctrl+V para pegar.")
      atualizarControlesTela(alvo, falaEnt)
    of ID_NS_MENU_VOZ:
      telaAtual = stVoz
      atualizarControlesTela(btnVozGravar, t("Status de voz. Mensagem de voz.", "Voice status. Voice message.", "Estado de voz. Mensaje de voz."))
    of ID_NS_MENU_FECHAR, ID_NS_BTN_CANC_T, ID_NS_BTN_CANC_M0, ID_NS_BTN_CANC_M1, ID_NS_BTN_CANC_V:
      if confirmarDescarte(): encerrarDlg = true
    of ID_NS_BTN_EMOJIS_T: abrirEmojisPara(edTexto)
    of ID_NS_BTN_EMOJIS_L: abrirEmojisPara(edLegenda)
    of ID_NS_BTN_COR:   ciclarCorOuFonte(true, 1)
    of ID_NS_BTN_FONTE: ciclarCorOuFonte(false, 1)
    of ID_NS_BTN_PRIV_T, ID_NS_BTN_PRIV_M, ID_NS_BTN_PRIV_V:
      telaOrigemPriv = telaAtual
      btnOrigemPriv = if id == ID_NS_BTN_PRIV_T: btnTxtPriv elif id == ID_NS_BTN_PRIV_M: btnMidiaPriv else: btnVozPriv
      telaAtual = stPrivacidade
      setChecked(chkPrivCont, modoPriv == mpsContatos)
      setChecked(chkPrivExc, modoPriv == mpsExceto)
      setChecked(chkPrivApenas, modoPriv == mpsApenas)
      setWinText(edPrivBusca, "")
      preencherListaPrivacidade()
      let fIni = if modoPriv == mpsExceto: chkPrivExc elif modoPriv == mpsApenas: chkPrivApenas else: chkPrivCont
      atualizarControlesTela(fIni, t("Quem pode ver. ", "Who can view. ", "Quién puede ver. ") & getWinText(fIni) & t(", marcado.", ", checked.", ", marcado."))
    of ID_NS_PRIV_CONT: selecionarModoPriv(chkPrivCont, manterMarcado = false)
    of ID_NS_PRIV_EXC:  selecionarModoPriv(chkPrivExc, manterMarcado = false)
    of ID_NS_PRIV_APENAS: selecionarModoPriv(chkPrivApenas, manterMarcado = false)
    of ID_NS_PRIV_OK:   confirmarPrivacidade()
    of ID_NS_BTN_ESCOLHER, ID_NS_BTN_TROCAR:
      let alvoFoco = if id == ID_NS_BTN_TROCAR: btnMidiaTrocar else: btnMidiaEscolher
      let esc = escolherArquivoUnico(dlg, "StatusMidia")
      if esc.len > 0: validarEAplicarMidia(esc, deClipboard = false, focoErro = alvoFoco)
      else: discard SetFocus(alvoFoco)
    of ID_NS_BTN_REMOVER:
      midiaCaminho = ""
      midiaVal = ValidacaoMidiaStatus()
      telaAtual = stMidiaEscolher
      atualizarControlesTela(btnMidiaEscolher,
        t("Mídia removida. Escolha um arquivo ou arraste para cá. Pressione Enter para procurar ou Ctrl+V para colar.",
          "Media removed. Choose a file or drag it here. Press Enter to browse or Ctrl+V to paste.",
          "Archivo quitado. Elige un archivo o arrástralo aquí. Pulsa Enter para buscar o Ctrl+V para pegar."))
    of ID_NS_BTN_DETALHES:
      falar(detalhesMidiaTexto())
    of ID_NS_BTN_VOZ_REC, ID_NS_BTN_VOZ_PAR:
      alternarGravarVoz()
    of ID_NS_BTN_VOZ_PC:
      abrirMenuAudioStatus()
    of ID_NS_BTN_VOZ_PAU:
      alternarPausaVozStatus()
    of ID_NS_BTN_VOZ_OUV:
      if vozEstado == evsPronto and vozArq.len > 0:
        if vozPreviaTocando:
          pararReproducao()
          vozPreviaTocando = false
          discard KillTimer(dlg, TIMER_PREVIA_NS)
          setWinText(btnVozOuvir, t("Ouvir", "Play", "Escuchar"))
          falar(t("Parado.", "Stopped.", "Detenido."))
        else:
          var err = ""
          if tocarArquivoLocal(vozArq, "status_voz_previa", err):
            vozPreviaTocando = true
            setWinText(btnVozOuvir, t("Parar prévia", "Stop preview", "Detener vista previa"))
            discard SetTimer(dlg, TIMER_PREVIA_NS, 200, nil)
          else:
            falar(t("Não foi possível reproduzir o áudio: ", "Could not play the audio: ", "No se pudo reproducir el audio: ") & err)
    of ID_NS_BTN_VOZ_REG:
      limparAudioVozTemp()
      alternarGravarVoz()
    of ID_NS_BTN_VOZ_DESC:
      limparAudioVozTemp()
      atualizarControlesTela(btnVozGravar, t("Gravação descartada.", "Recording discarded.", "Grabación descartada."))
    of ID_NS_BTN_PUB_T, ID_NS_BTN_PUB_M, ID_NS_BTN_PUB_V:
      publicarAgora()
    else: discard

  atualizarControlesTela(btnMenuTexto)
  discard EnableWindow(pai, FALSE)
  discard SetForegroundWindow(dlg)
  discard SetFocus(btnMenuTexto)
  falar(t("Novo status, diálogo.", "New status, dialog.", "Nuevo estado, diálogo."), not leitorDeTelaAtivo())

  var msg: MSG
  darTeclas(dlg)
  while not encerrarDlg and not fechouDlgX and IsWindow(dlg) != 0 and GetMessage(msg.addr, 0, 0, 0) > 0:
    traduzirTeclaAcesso(dlg, msg)
    if precisaRecarregarContatosNs:
      precisaRecarregarContatosNs = false
      contatosPrivTodos = filtrarContatosSalvos(contatosNsAtualizados)
      if telaAtual == stPrivacidade:
        preencherListaPrivacidade()
        if modoPriv != mpsContatos:
          atualizarControlesTela(GetFocus())

    if arquivoDropPendente.len > 0:
      let arqDrop = arquivoDropPendente
      arquivoDropPendente = ""
      if telaAtual in [stVoz, stPrivacidade, stMenu]: telaAtual = stMidiaEscolher
      validarEAplicarMidia(arqDrop, deClipboard = false,
                           focoErro = (if midiaCaminho.len > 0: btnMidiaTrocar else: btnMidiaEscolher))

    if msg.message == WM_TIMER and msg.hwnd == dlg:
      if msg.wParam == TIMER_VOZ_NS and vozEstado == evsGravando and not vozPausada:
        inc vozSegundos
        if vozSegundos mod 10 == 0: falar($vozSegundos & t(" segundos.", " seconds.", " segundos."), false)
        if vozSegundos >= MAX_DURACAO_VIDEO_STATUS_SEG: alternarGravarVoz()
      elif msg.wParam == TIMER_PREVIA_NS and vozPreviaTocando and not tocando:
        vozPreviaTocando = false
        discard KillTimer(dlg, TIMER_PREVIA_NS)
        setWinText(btnVozOuvir, t("Ouvir", "Play", "Escuchar"))
      elif msg.wParam == TIMER_BUSCA_PRIV:
        discard KillTimer(dlg, TIMER_BUSCA_PRIV)
        if telaAtual == stPrivacidade and IsWindowVisible(lstPrivCont) != 0:
          falar(textoContagemContatos(contatosPrivVisiveis.len))
      continue

    let foco = GetFocus()
    if msg.message in [WM_KEYDOWN.UINT, WM_SYSKEYDOWN.UINT]:
      let rep     = (msg.lParam and (1 shl 30)) != 0
      let shiftOn = (GetKeyState(VK_SHIFT) and 0x8000) != 0
      let ctrlOn  = (GetKeyState(VK_CONTROL) and 0x8000) != 0
      let altOn   = (GetKeyState(VK_MENU) and 0x8000) != 0

      if msg.message == WM_SYSKEYDOWN and msg.wParam == VK_F4:
        if confirmarDescarte(): break
        continue

      if msg.wParam == VK_ESCAPE and not rep:
        if telaAtual == stPrivacidade:
          discard KillTimer(dlg, TIMER_BUSCA_PRIV)
          telaAtual = telaOrigemPriv
          atualizarControlesTela(btnOrigemPriv, t("Quem pode ver, ", "Who can view, ", "Quién puede ver, ") & rotuloPrivacidade() & ".")
          continue
        if telaAtual == stVoz and vozEstado != evsOcioso:
          let estavaGravando = vozEstado == evsGravando
          limparAudioVozTemp()
          atualizarControlesTela(btnVozGravar)
          falar(if estavaGravando: t("Cancelado.", "Cancelled.", "Cancelado.")
                else: t("Gravação descartada.", "Recording discarded.", "Grabación descartada."))
          continue
        if confirmarDescarte(): break
        continue

      if ctrlOn and shiftOn and not altOn and msg.wParam == ord('R').WPARAM:
        if not rep and foco == btnVozAudioPc and telaAtual == stVoz and vozEstado == evsOcioso:
          abrirMenuAudioStatus()
        continue

      if ctrlOn and not altOn and not shiftOn and msg.wParam == ord('R').WPARAM:
        if not rep and telaAtual != stPrivacidade:
          atalhoGravacaoVoz()
          if encerrarDlg: break
        continue

      if ctrlOn and shiftOn and not altOn and msg.wParam == ord('E').WPARAM and not rep:
        if telaAtual == stTexto: abrirEmojisPara(edTexto); continue
        elif telaAtual == stMidiaPronta: abrirEmojisPara(edLegenda); continue

      if not altOn and ((ctrlOn and msg.wParam == ord('V').WPARAM) or (shiftOn and not ctrlOn and msg.wParam == VK_INSERT)):
        if not rep and tratarColarNoDialogo(foco): continue

      if ctrlOn and not altOn and not shiftOn and msg.wParam == ord('A').WPARAM and
         foco in [edTexto, edLegenda, edPrivBusca]:
        discard SendMessageW(foco, EM_SETSEL, 0, -1)
        continue

      if ctrlOn and not altOn and msg.wParam == VK_RETURN and not rep:
        if telaAtual in [stTexto, stMidiaPronta] or (telaAtual == stVoz and vozEstado == evsPronto):
          publicarAgora()
          if encerrarDlg: break
        continue

      if msg.wParam == VK_TAB and not ctrlOn and not altOn:
        let ord = ordemTabAtual()
        if ord.len > 0 and not rep:
          let ix = ord.find(foco)
          let prox = if ix < 0: 0 else: ciclarIndice(ix, (if shiftOn: -1 else: 1), ord.len)
          discard SetFocus(ord[prox])
          if not leitorDeTelaAtivo(): falar(textoFocoAtual(ord[prox]))
        continue

      let ehSeta = msg.wParam in [VK_UP.WPARAM, VK_DOWN.WPARAM, VK_LEFT.WPARAM, VK_RIGHT.WPARAM]
      let dirSeta = if msg.wParam in [VK_UP.WPARAM, VK_LEFT.WPARAM]: -1 else: 1
      if ehSeta and not ctrlOn and not altOn:
        if telaAtual == stMenu:
          let ord = ordemTabAtual()
          let prox = if ord.find(foco) < 0: 0 else: ciclarIndice(ord.find(foco), dirSeta, ord.len)
          discard SetFocus(ord[prox])
          if not leitorDeTelaAtivo(): falar(getWinText(ord[prox]))
          continue
        if telaAtual == stTexto and (foco == btnTxtCor or foco == btnTxtFonte):
          ciclarCorOuFonte(foco == btnTxtCor, dirSeta)
          continue
        if telaAtual == stPrivacidade:
          if foco in checksPriv:
            let prox = checksPriv[ciclarIndice(checksPriv.find(foco), dirSeta, checksPriv.len)]
            discard SetFocus(prox)
            if not leitorDeTelaAtivo(): falar(textoFocoAtual(prox))
            continue
          if foco == edPrivBusca and msg.wParam == VK_DOWN:
            focarListaPrivContatos()
            continue
          if foco == lstPrivCont and msg.wParam == VK_UP and SendMessageW(lstPrivCont, LB_GETCURSEL, 0, 0).int <= 0:
            discard SetFocus(edPrivBusca)
            if not leitorDeTelaAtivo(): falar(t("Pesquisar contatos", "Search contacts", "Buscar contactos"))
            continue

      if telaAtual == stPrivacidade and foco == lstPrivCont and msg.wParam == VK_SPACE and not rep:
        alternarContatoPrivSelecionado()
        continue

      if msg.wParam == VK_RETURN and not rep:
        if foco == edTexto or foco == edLegenda:
          if not shiftOn:
            if foco == edTexto and getWinText(edTexto).strip().len == 0:
              falar(t("Digite um texto antes de publicar.", "Type some text before posting.", "Escribe un texto antes de publicar."))
            else:
              publicarAgora()
              if encerrarDlg: break
            continue
        elif foco == edPrivBusca and telaAtual == stPrivacidade:
          focarListaPrivContatos()
          continue
        elif foco == lstPrivCont and telaAtual == stPrivacidade:
          confirmarPrivacidade()
          continue
        elif foco != 0:
          discard SendMessageW(foco, BM_CLICK, 0, 0)
          continue

      if telaAtual == stVoz and vozEstado == evsGravando and not ctrlOn and not altOn and msg.wParam == VK_SPACE:
        if not rep: alternarPausaVozStatus()
        continue

      if msg.wParam == VK_SPACE and not rep and foco notin [edTexto, edLegenda, edPrivBusca, lstPrivCont] and foco != 0:
        discard SendMessageW(foco, BM_CLICK, 0, 0)
        continue

    if msg.message == WM_CHAR and msg.wParam == VK_RETURN.WPARAM and (foco == edTexto or foco == edLegenda):
      if (GetKeyState(VK_SHIFT) and 0x8000) == 0: continue

    if IsDialogMessage(dlg, msg.addr) == 0:
      discard TranslateMessage(msg.addr)
      discard DispatchMessage(msg.addr)
    sincronizarEstadoTexto()

  discard KillTimer(dlg, TIMER_BUSCA_PRIV)
  limparAudioVozTemp()
  dlgNovoStatus = 0
  finalizarModalNs(dlg, pai, (if pubOk: 0.HWND else: m.focoAntes), m.prevProc, m.prevCb, comDrag = true)
  if pubOk:
    falar(t("Status publicado.", "Status posted.", "Estado publicado."))
