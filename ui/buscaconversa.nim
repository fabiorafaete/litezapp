## Janela "Buscar na conversa" (Ctrl+Shift+F com uma conversa aberta): digita, Enter procura, a lista mostra
## as mensagens encontradas (mais nova primeiro) e Enter num resultado leva até a mensagem na conversa.
## Depois, F3 / Shift+F3 na conversa passam pelos outros resultados (chatview guarda a lista).
## Padrão dos diálogos "#32770" do LiteZapp: laço próprio + IsDialogMessage.
import winim/lean
import std/strutils
import acessibilidade, winutil, wppapi

const
  ID_BUSCA_LBL_TERMO = 9901
  ID_BUSCA_EDIT      = 9902
  ID_BUSCA_LBL_RES   = 9903
  ID_BUSCA_LISTA     = 9904
  ID_BUSCA_BTN_IR    = 9905
  ID_BUSCA_BTN_FECHAR = 9906

type
  ResultadoBusca* = object
    termo*: string
    ids*: seq[string]
    linhas*: seq[string]
    escolha*: int          ## -1 = fechou sem escolher

proc linhaResultado(remetente, texto, hora: string, eu: bool): string =
  var t = texto.replace("\r", " ").replace("\n", " ")
  if t.len > 160: t = t[0 ..< 160] & "..."
  (if eu: "Você" elif remetente.len > 0: remetente else: "Contato") & ": " & t & (if hora.len > 0: ", " & hora else: "")

proc buscarNaConversa*(pai: HWND, chatId, nomeConversa, termoInicial: string): ResultadoBusca =
  result.escolha = -1
  let font = fontePadraoDialogo()
  let dlg = criarDialogoModal(pai, "Buscar na conversa com " & nomeConversa, 600, 480)
  if dlg == 0: return
  var rc: RECT
  discard GetClientRect(dlg, rc.addr)
  let cw = rc.right.int
  let ch = rc.bottom.int
  discard criarControleDlg(dlg, "STATIC", "Procurar", SS_LEFT, 12, 10, cw - 24, 20, ID_BUSCA_LBL_TERMO, font)
  let edt = criarControleDlg(dlg, "EDIT", termoInicial, WS_TABSTOP or ES_AUTOHSCROLL,
    12, 32, cw - 24, 28, ID_BUSCA_EDIT, font, WS_EX_CLIENTEDGE)
  let lblRes = criarControleDlg(dlg, "STATIC", "Resultados", SS_LEFT, 12, 70, cw - 24, 20, ID_BUSCA_LBL_RES, font)
  let lst = criarControleDlg(dlg, "LISTBOX", "", WS_TABSTOP or WS_VSCROLL or LBS_NOINTEGRALHEIGHT or LBS_NOTIFY,
    12, 92, cw - 24, ch - 150, ID_BUSCA_LISTA, font, WS_EX_CLIENTEDGE)
  let btnIr = criarControleDlg(dlg, "BUTTON", "Ir para a mensagem", WS_TABSTOP or BS_PUSHBUTTON,
    cw - 324, ch - 46, 190, 34, ID_BUSCA_BTN_IR, font)
  let btnFechar = criarControleDlg(dlg, "BUTTON", "Fechar", WS_TABSTOP or BS_PUSHBUTTON,
    cw - 122, ch - 46, 110, 34, ID_BUSCA_BTN_FECHAR, font)

  discard EnableWindow(pai, FALSE)
  discard SetForegroundWindow(dlg)
  discard SetFocus(edt)
  if termoInicial.len > 0: discard SendMessageW(edt, EM_SETSEL, 0, -1)
  falar("Buscar na conversa. Digite o que procura e aperte Enter. Depois, setas nos resultados e Enter vai até a mensagem.", false)

  var res = result
  proc procurar() =
    let termo = getWinText(edt).strip()
    if termo.len < 2:
      falar("Digite pelo menos 2 letras.")
      return
    res.termo = termo
    res.ids.setLen(0)
    res.linhas.setLen(0)
    discard SendMessageW(lst, LB_RESETCONTENT, 0, 0)
    for m in buscarNaConversaLocal(chatId, termo):
      res.ids.add m.id
      res.linhas.add linhaResultado(m.remetente, m.texto, m.hora, m.eu)
      listaAdicionar(lst, res.linhas[^1])
    let n = res.ids.len
    let resumo = if n == 0: "Nenhuma mensagem encontrada com " & termo & "."
                 elif n == 1: "1 mensagem encontrada."
                 else: $n & " mensagens encontradas" & (if n >= 500: ", mostrando as 500 mais novas." else: ".")
    setWinText(lblRes, "Resultados: " & resumo)
    if n > 0:
      discard SendMessageW(lst, LB_SETCURSEL, 0, 0)
      discard SetFocus(lst)
      falar(resumo & " " & res.linhas[0], false)
    else:
      falar(resumo)

  proc escolher(): bool =
    let i = SendMessageW(lst, LB_GETCURSEL, 0, 0).int
    if i < 0 or i >= res.ids.len:
      falar(if res.ids.len == 0: "Procure primeiro: digite e aperte Enter." else: "Escolha um resultado.")
      return false
    res.escolha = i
    true

  if termoInicial.strip().len >= 2: procurar()

  var msg: MSG
  while IsWindow(dlg) != 0 and GetMessage(msg.addr, 0, 0, 0) > 0:
    let foco = GetFocus()
    if msg.message == WM_KEYDOWN or msg.message == WM_SYSKEYDOWN:
      let repeticao = (msg.lParam and (1 shl 30)) != 0
      if (msg.wParam == VK_ESCAPE and not repeticao) or
         (msg.message == WM_SYSKEYDOWN and msg.wParam == VK_F4):
        break
      if msg.wParam == VK_RETURN or (msg.wParam == VK_SPACE and foco in [btnIr, btnFechar]):
        if repeticao: continue
        if foco == btnFechar: break
        if foco == edt:
          procurar()
          continue
        if escolher(): break
        continue
    if msg.message == WM_LBUTTONUP:
      if msg.hwnd == btnFechar: break
      if msg.hwnd == btnIr:
        if escolher(): break
        continue
    if msg.message == WM_LBUTTONDBLCLK and msg.hwnd == lst:
      if escolher(): break
      continue
    if msg.message == WM_SYSCOMMAND and msg.wParam == SC_CLOSE: break
    if IsDialogMessage(dlg, msg.addr) != 0:
      if msg.message == WM_KEYDOWN and msg.wParam == VK_TAB and not leitorDeTelaAtivo():
        let nf = GetFocus()
        if nf == edt: falar("Procurar")
        elif nf == lst:
          let i = SendMessageW(lst, LB_GETCURSEL, 0, 0).int
          falar(if i >= 0: listaTexto(lst, i) else: getWinText(lblRes))
        elif nf in [btnIr, btnFechar]: falar(getWinText(nf))
      elif msg.message == WM_KEYDOWN and foco == lst and not leitorDeTelaAtivo() and
           msg.wParam in [VK_UP.WPARAM, VK_DOWN.WPARAM, VK_HOME.WPARAM, VK_END.WPARAM, VK_PRIOR.WPARAM, VK_NEXT.WPARAM]:
        let i = SendMessageW(lst, LB_GETCURSEL, 0, 0).int
        if i >= 0: falar(listaTexto(lst, i))
      continue
    discard TranslateMessage(msg.addr)
    discard DispatchMessage(msg.addr)

  discard EnableWindow(pai, TRUE)
  if IsWindow(dlg) != 0: discard DestroyWindow(dlg)
  discard SetForegroundWindow(pai)
  res
