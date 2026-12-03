## Diálogo modal "Encaminhar para": busca + lista de múltipla escolha + resumo de segurança.
## Navegação 100% por teclado: digitar filtra, Espaço marca, Enter / Ctrl+Enter revisa, Esc cancela.
import winim/lean
import std/strutils
import acessibilidade, winutil, registro

const
  ID_BUSCA = 301
  ID_LISTA = 302
  CLASSE   = "NimZapEncaminhar"

var
  hDlg, hBusca, hLista: HWND
  ids, nomes: seq[string]
  marc: seq[bool]          ## marcado por índice de conversa (sobrevive ao filtro)
  vis: seq[int]            ## linha da lista -> índice de conversa
  textoItens = ""
  fim, confirmou, registrada = false

proc plural(n: int, um, varios: string): string =
  $n & (if n == 1: um else: varios)

proc preencher() =
  let filtro = getWinText(hBusca).strip().toLowerAscii()
  discard SendMessageW(hLista, WM_SETREDRAW, 0, 0)
  discard SendMessageW(hLista, LB_RESETCONTENT, 0, 0)
  vis.setLen(0)
  for i, n in nomes:
    if filtro.len == 0 or filtro in n.toLowerAscii():
      listaAdicionar(hLista, n)
      if marc[i]: discard SendMessageW(hLista, LB_SETSEL, 1, vis.len.LPARAM)
      vis.add i
  discard SendMessageW(hLista, WM_SETREDRAW, 1, 0)
  discard InvalidateRect(hLista, nil, TRUE)

proc sincronizar() =
  ## Copia o estado da lista nativa para `marc` e anuncia o item atual.
  var n = 0
  for r, i in vis:
    marc[i] = SendMessageW(hLista, LB_GETSEL, r.WPARAM, 0) > 0
  for b in marc:
    if b: inc n
  let c = SendMessageW(hLista, LB_GETCARETINDEX, 0, 0).int
  if c >= 0 and c < vis.len:
    falar(nomes[vis[c]] & (if marc[vis[c]]: " selecionado. " else: " desmarcado. ") &
          plural(n, " destinatário", " destinatários") & " na lista de envio")

proc revisar() =
  var sel: seq[string]
  for i, b in marc:
    if b: sel.add nomes[i]
  if sel.len == 0:
    falar("Nenhum destinatário selecionado. Use Espaço para marcar.")
    return
  let txt = "Enviar " & textoItens & " para " & plural(sel.len, " destinatário", " destinatários") & ": " &
            sel.join(", ") & ". Pressione Enter para enviar ou Esc para voltar e alterar."
  falar(txt)
  if MessageBoxW(hDlg, txt, "Enviar", MB_OKCANCEL or MB_ICONQUESTION) == IDOK:
    confirmou = true
    fim = true
  else:
    discard SetFocus(hLista)

proc dlgProc(hwnd: HWND, msg: UINT, wp: WPARAM, lp: LPARAM): LRESULT {.stdcall.} =
  try:
    case msg
    of WM_COMMAND:
      let id = wp.int and 0xFFFF
      let code = (wp.int shr 16) and 0xFFFF
      if id == ID_LISTA and code == LBN_SELCHANGE: sincronizar()
      elif id == ID_BUSCA and code == EN_CHANGE: preencher()
      elif id == IDOK: revisar()
      elif id == IDCANCEL: fim = true
      return 0
    of WM_CLOSE:
      fim = true
      return 0
    else:
      return DefWindowProcW(hwnd, msg, wp, lp)
  except Exception:
    registrarExcecao("Erro no diálogo de encaminhar")
    return DefWindowProcW(hwnd, msg, wp, lp)

proc escolherDestinos*(pai: HWND, hFont: HFONT, chatIds, chatNomes: seq[string],
                       itens: string): seq[string] =
  ## Devolve os ids das conversas escolhidas ([] se o usuário cancelou).
  if chatIds.len == 0 or chatIds.len != chatNomes.len: return
  ids = chatIds
  nomes = chatNomes
  textoItens = itens
  marc = newSeq[bool](ids.len)
  fim = false
  confirmou = false

  let hInst = GetModuleHandle(nil)
  if not registrada:
    var wc = WNDCLASSW(lpfnWndProc: dlgProc, hInstance: hInst, lpszClassName: CLASSE,
      hCursor: LoadCursor(0, IDC_ARROW), hbrBackground: cast[HBRUSH](COLOR_WINDOW + 1))
    discard RegisterClassW(wc.addr)
    registrada = true

  var r: RECT
  discard GetWindowRect(pai, r.addr)
  hDlg = CreateWindowExW(WS_EX_DLGMODALFRAME, CLASSE, "Encaminhar para",
    WS_POPUP or WS_CAPTION or WS_SYSMENU, r.left + 60, r.top + 60, 560, 520, pai, 0, hInst, nil)
  if hDlg == 0: return      # janela não foi criada: nada a fechar nem a reabilitar

  template ctl(cls, txt: string, estilo: DWORD, id: int, ex: DWORD, x, y, w, h: int): HWND =
    CreateWindowExW(ex, cls, txt, WS_CHILD or WS_VISIBLE or estilo, x.int32, y.int32,
      w.int32, h.int32, hDlg, cast[HMENU](id), hInst, nil)

  let lbl1 = ctl("STATIC", "Pesquisar destinatário", SS_LEFT, 0, 0, 10, 10, 520, 22)
  hBusca = ctl("EDIT", "", WS_TABSTOP or ES_AUTOHSCROLL, ID_BUSCA, WS_EX_CLIENTEDGE, 10, 34, 520, 30)
  let lbl2 = ctl("STATIC", "Destinatários, Espaço marca e Enter envia", SS_LEFT, 0, 0, 10, 70, 520, 22)
  hLista = ctl("LISTBOX", "", WS_TABSTOP or WS_VSCROLL or LBS_NOTIFY or LBS_MULTIPLESEL or
               LBS_NOINTEGRALHEIGHT, ID_LISTA, WS_EX_CLIENTEDGE, 10, 94, 520, 320)
  let bOk = ctl("BUTTON", "Enviar", WS_TABSTOP or BS_DEFPUSHBUTTON, IDOK, 0, 10, 424, 255, 48)
  let bCancel = ctl("BUTTON", "Cancelar", WS_TABSTOP or BS_PUSHBUTTON, IDCANCEL, 0, 275, 424, 255, 48)
  for h in [lbl1, hBusca, lbl2, hLista, bOk, bCancel]:
    setFont(h, hFont)

  preencher()
  discard EnableWindow(pai, FALSE)
  discard ShowWindow(hDlg, SW_SHOW)
  discard SetFocus(hBusca)
  falar("Encaminhar. Pesquisar destinatário, digite para filtrar.")

  var m: MSG
  try:
    while not fim:
      let got = GetMessage(m.addr, 0, 0, 0)
      if got <= 0:
        if got == 0: PostQuitMessage(m.wParam.int32)
        break
      if m.message == WM_KEYDOWN and m.wParam == VK_RETURN and (GetKeyState(VK_CONTROL) and 0x8000) != 0:
        revisar()
        continue
      if IsDialogMessage(hDlg, m.addr) == 0:
        discard TranslateMessage(m.addr)
        discard DispatchMessage(m.addr)
  except Exception:
    registrarExcecao("Erro no laço do diálogo de encaminhar")
    confirmou = false

  # sempre reabilita a janela principal, mesmo depois de um erro
  discard EnableWindow(pai, TRUE)
  discard DestroyWindow(hDlg)
  discard SetForegroundWindow(pai)
  if confirmou:
    for i, b in marc:
      if b and i < ids.len: result.add ids[i]
