## "Who viewed this status": accessible list of the people who saw one of my statuses.
import winim/lean
import std/strutils
import accessibility, winutil, i18n, status_modal

const
  ID_VW_LBL          = 9780
  ID_VW_LISTA        = 9781
  ID_VW_FECHAR       = 9782

  LBN_SELCHANGE_NS   = 1

type
  VisualizadorStatus* = object
    jid*, nome*, horario*, reacao*: string
    t*: int64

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
  openTotal = 0   ## how many people viewed it; the server may send fewer names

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
    if lblVistosAberto != 0:   # the header counts the likes
      setWinText(lblVistosAberto, tituloCabecalhoVistos(viewersAbertos, openTotal))
  elif emoji.len > 0:
    if viewersAbertos.len == 0:
      discard SendMessageW(lstVistosAberto, LB_RESETCONTENT, 0, 0)
    viewersAbertos.add VisualizadorStatus(jid: jid, nome: nome, horario: horario, reacao: emoji, t: t)
    listaAdicionar(lstVistosAberto, formatarLinhaVisualizador(viewersAbertos[^1]))
    openTotal = max(openTotal, viewersAbertos.len)
    if lblVistosAberto != 0:
      setWinText(lblVistosAberto, tituloCabecalhoVistos(viewersAbertos, openTotal))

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
  openTotal = total

  discard EnableWindow(pai, FALSE)
  discard SetForegroundWindow(m.dlg)
  discard SetFocus(lst)
  falar(txtCab, not leitorDeTelaAtivo())

  var msg: MSG
  darTeclas(m.dlg)
  while not fechou and not modalClosedByX() and IsWindow(m.dlg) != 0 and nextModalMessage(msg):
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
