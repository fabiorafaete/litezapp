## Diálogo modal "Encaminhar para": busca + lista acessível de contatos + resumo de segurança.
## Seta abaixo na pesquisa vai para os contatos disponíveis e sincronizados; Espaço seleciona/desmarca.
## Com `participantes` ("Adicionar participante" da ligação, padrão do WhatsApp): Espaço marca/desmarca
## ("Selecionado, Nome"); Enter ou o botão adicionam os marcados, ou, sem nenhum marcado, o contato da lista.
## `limite` (> 0) é o máximo de contatos marcados (vagas que sobram na chamada).
import winim/lean
import std/strutils
import acessibilidade, winutil, registro, i18n

const
  ID_ENC_LBL_BUSCA = 300
  ID_ENC_BUSCA     = 301
  ID_ENC_LISTA     = 302
  CLASSE           = "NimZapEncaminhar"

var
  hDlg, hBusca, hLista: HWND
  ids, nomes: seq[string]
  marc: seq[bool]          ## marcado por índice de conversa (sobrevive ao filtro)
  vis: seq[int]            ## linha da lista -> índice de conversa
  textoItens = ""
  fim, confirmou, registrada = false
  unicoAtual = false       ## modo participantes da ligação (marca vários, confirma sem revisão)
  limiteAtual = 0          ## máximo de marcados no modo participantes (0 = sem limite)

proc plural(n: int, um, varios: string): string =
  $n & (if n == 1: um else: varios)

proc contarMarcados(): int =
  for b in marc:
    if b: inc result

proc linhaDestinatario(idx: int): string =
  if marc[idx]: t("Selecionado, ", "Selected, ", "Seleccionado, ") & nomes[idx] else: nomes[idx]

proc preencher() =
  let filtro = getWinText(hBusca).strip().toLowerAscii()
  discard SendMessageW(hLista, WM_SETREDRAW, 0, 0)
  discard SendMessageW(hLista, LB_RESETCONTENT, 0, 0)
  vis.setLen(0)
  for i, n in nomes:
    if filtro.len == 0 or filtro in n.toLowerAscii():
      listaAdicionar(hLista, linhaDestinatario(i))
      vis.add i
  if vis.len > 0:
    discard SendMessageW(hLista, LB_SETCURSEL, 0, 0)
  discard SendMessageW(hLista, WM_SETREDRAW, 1, 0)
  discard InvalidateRect(hLista, nil, TRUE)

proc alternarSelecaoAtual() =
  let r = SendMessageW(hLista, LB_GETCURSEL, 0, 0).int
  if r < 0 or r >= vis.len: return
  let idx = vis[r]
  if unicoAtual and not marc[idx] and limiteAtual > 0 and contarMarcados() >= limiteAtual:
    falar((if limiteAtual == 1: t("Limite da ligação: só mais 1 contato pode ser adicionado.", "Call limit: only 1 more contact can be added.", "Límite de la llamada: solo se puede añadir 1 contacto más.")
           else: t("Limite da ligação: só mais ", "Call limit: only ", "Límite de la llamada: solo se pueden añadir ") & $limiteAtual &
                 t(" contatos podem ser adicionados.", " more contacts can be added.", " contactos más.")))
    return
  marc[idx] = not marc[idx]
  discard SendMessageW(hLista, WM_SETREDRAW, 0, 0)
  listaSubstituir(hLista, r, linhaDestinatario(idx))
  discard SendMessageW(hLista, LB_SETCURSEL, r.WPARAM, 0)
  discard SendMessageW(hLista, WM_SETREDRAW, 1, 0)
  discard InvalidateRect(hLista, nil, TRUE)
  falar((if marc[idx]: t("Selecionado, ", "Selected, ", "Seleccionado, ")
         else: t("Desmarcado, ", "Unselected, ", "Desmarcado, ")) & nomes[idx] & ". " &
        (if unicoAtual: plural(contarMarcados(), t(" selecionado", " selected", " seleccionado"),
                               t(" selecionados", " selected", " seleccionados"))
         else: plural(contarMarcados(), t(" destinatário", " recipient", " destinatario"),
                      t(" destinatários", " recipients", " destinatarios"))))

proc revisar() =
  if unicoAtual:
    if contarMarcados() > 0:   # os marcados com Espaço
      confirmou = true
      fim = true
      return
    # nenhum marcado: o contato da lista (com o foco na pesquisa, o 1º do filtro)
    let r = max(0, SendMessageW(hLista, LB_GETCURSEL, 0, 0).int)
    if r >= vis.len:
      falar(t("Nenhum contato selecionado.", "No contact selected.", "Ningún contacto seleccionado."))
      return
    for i in 0 ..< marc.len: marc[i] = false
    marc[vis[r]] = true
    confirmou = true
    fim = true
    return
  var sel: seq[string]
  for i, b in marc:
    if b: sel.add nomes[i]
  if sel.len == 0:
    falar(t("Nenhum destinatário selecionado.", "No recipient selected.", "Ningún destinatario seleccionado."))
    return
  let txt = t("Enviar ", "Send ", "Enviar ") & textoItens & t(" para ", " to ", " a ") &
            plural(sel.len,
              t(" destinatário", " recipient", " destinatario"),
              t(" destinatários", " recipients", " destinatarios")) & ": " &
            sel.join(", ") & t(". Pressione Enter para enviar ou Esc para voltar e alterar.",
              ". Press Enter to send or Esc to go back and change.",
              ". Pulsa Enter para enviar o Esc para volver y cambiar.")
  falar(txt)
  if MessageBoxW(hDlg, txt, t("Enviar", "Send", "Enviar"), MB_OKCANCEL or MB_ICONQUESTION) == IDOK:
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
      if id == ID_ENC_BUSCA and code == EN_CHANGE: preencher()
      elif id == ID_ENC_LISTA and code == LBN_SELCHANGE:
        if not leitorDeTelaAtivo():
          let r = SendMessageW(hLista, LB_GETCURSEL, 0, 0).int
          if r >= 0 and r < vis.len: falar(linhaDestinatario(vis[r]))
      elif id == ID_ENC_LISTA and code == LBN_DBLCLK: alternarSelecaoAtual()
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
                       itens: string, titulo = t("Encaminhar para", "Forward to", "Reenviar a"),
                       rotuloOk = t("Enviar", "Send", "Enviar"),
                       participantes = false, limite = 0): seq[string] =
  ## Devolve os ids das conversas escolhidas ([] se o usuário cancelou).
  if chatIds.len == 0 or chatIds.len != chatNomes.len: return
  unicoAtual = participantes
  limiteAtual = max(0, limite)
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
  hDlg = CreateWindowExW(WS_EX_DLGMODALFRAME or WS_EX_TOPMOST or WS_EX_CONTROLPARENT, CLASSE, titulo,
    WS_POPUP or WS_CAPTION or WS_SYSMENU or WS_VISIBLE,
    max(0, r.left + 60).int32, max(0, r.top + 60).int32, 560, 490, pai, 0, hInst, nil)
  if hDlg == 0: return      # janela não foi criada: nada a fechar nem a reabilitar

  let font = fontePadraoDialogo(hFont)
  let lbl1 = criarControleDlg(hDlg, "STATIC", t("Pesquisar", "Search", "Buscar"), SS_LEFT,
    10, 10, 520, 22, ID_ENC_LBL_BUSCA, font)
  hBusca = criarControleDlg(hDlg, "EDIT", "", WS_TABSTOP or ES_AUTOHSCROLL,
    10, 34, 520, 30, ID_ENC_BUSCA, font, WS_EX_CLIENTEDGE)
  hLista = criarControleDlg(hDlg, "LISTBOX", "",
    WS_TABSTOP or WS_VSCROLL or LBS_NOTIFY or LBS_NOINTEGRALHEIGHT,
    10, 74, 520, 316, ID_ENC_LISTA, font, WS_EX_CLIENTEDGE)
  let bOk = criarControleDlg(hDlg, "BUTTON", rotuloOk, WS_TABSTOP or BS_DEFPUSHBUTTON,
    10, 400, 255, 40, IDOK, font)
  let bCancel = criarControleDlg(hDlg, "BUTTON", t("Cancelar", "Cancel", "Cancelar"), WS_TABSTOP or BS_PUSHBUTTON,
    275, 400, 255, 40, IDCANCEL, font)
  discard lbl1
  definirNomeAcessivel(hLista, t("Destinatários", "Recipients", "Destinatarios"))
  discard bOk

  preencher()
  discard EnableWindow(pai, FALSE)
  discard SetForegroundWindow(hDlg)
  discard SetFocus(hBusca)
  if not leitorDeTelaAtivo():
    falar(titulo & t(". Pesquisar.", ". Search.", ". Buscar."))

  darTeclas(hDlg)
  var m: MSG
  try:
    while not fim and IsWindow(hDlg) != 0:
      let got = GetMessage(m.addr, 0, 0, 0)
      if got <= 0:
        if got == 0: PostQuitMessage(m.wParam.int32)
        break
      traduzirTeclaAcesso(hDlg, m)
      let foco = GetFocus()
      let ctrlOn = (GetKeyState(VK_CONTROL) and 0x8000) != 0
      let altOn = (GetKeyState(VK_MENU) and 0x8000) != 0
      let shiftOn = (GetKeyState(VK_SHIFT) and 0x8000) != 0
      if m.message == WM_CHAR and foco == hLista and m.wParam == VK_SPACE.WPARAM:
        continue
      if m.message == WM_KEYDOWN:
        if m.wParam == VK_RETURN and (m.lParam and (1 shl 30)) != 0: continue
        if m.wParam == VK_RETURN and ctrlOn:
          revisar()
          continue
        if foco == hLista and m.wParam == VK_SPACE:
          if (m.lParam and (1 shl 30)) == 0: alternarSelecaoAtual()
          continue
        if foco == hBusca and m.wParam == VK_DOWN and not ctrlOn and not altOn:
          if vis.len > 0:
            discard SetFocus(hLista)
            var cur = SendMessageW(hLista, LB_GETCURSEL, 0, 0).int
            if cur < 0:
              cur = 0
              discard SendMessageW(hLista, LB_SETCURSEL, 0, 0)
            if not leitorDeTelaAtivo() and cur < vis.len:
              falar(linhaDestinatario(vis[cur]))
          else:
            falar(t("Nenhum destinatário disponível.", "No recipient available.", "Ningún destinatario disponible."))
          continue
        if foco == hLista and m.wParam == VK_UP and not ctrlOn and not altOn and not shiftOn:
          if SendMessageW(hLista, LB_GETCURSEL, 0, 0).int <= 0:
            discard SetFocus(hBusca)
            if not leitorDeTelaAtivo(): falar(t("Pesquisar.", "Search.", "Buscar."))
            continue
        if unicoAtual and m.wParam == VK_RETURN and (foco == hLista or foco == hBusca):
          revisar()
          continue
        if m.wParam == VK_RETURN and foco == bCancel:
          fim = true
          continue
      if IsDialogMessage(hDlg, m.addr) == 0:
        discard TranslateMessage(m.addr)
        discard DispatchMessage(m.addr)
  except Exception:
    registrarExcecao("Erro no laço do diálogo de encaminhar")
    confirmou = false

  # sempre reabilita a janela principal, mesmo depois de um erro
  discard EnableWindow(pai, TRUE)
  if IsWindow(hDlg) != 0: discard DestroyWindow(hDlg)
  discard SetForegroundWindow(pai)
  if confirmou:
    for i, b in marc:
      if b and i < ids.len: result.add ids[i]
