## LiteZapp — Seletor de emojis nativo Win32 (SysListView32 virtual, 100% teclado e leitor de tela).
import winim/[lean, inc/commctrl]
import std/strutils
import acessibilidade, winutil, registro, emojis, i18n

const
  CLASSE_EMOJIS = "LiteZappEmojis"
  ID_BUSCA = 401
  ID_CATS  = 402
  ID_LISTA = 403
  EN_MUDOU = 0x0300

var
  hDlg, hBusca, hCats, hLista, hLblLista: HWND
  visuais: seq[int]
  catAtual = 0
  aoInserirAtual: proc(simbolo: string)
  fim, registrada, ignorarMudancaBusca, commCtrlIniciado = false
  ultimoAnunciadoIdx = -1
  dispBuf: array[260, WCHAR]

proc garantirCommCtrl() =
  if commCtrlIniciado: return
  commCtrlIniciado = true
  var icc = TINITCOMMONCONTROLSEX(
    dwSize: sizeof(TINITCOMMONCONTROLSEX).DWORD,
    dwICC: ICC_LISTVIEW_CLASSES
  )
  discard InitCommonControlsEx(icc.addr)

proc trE(pt, en, es: string): string {.inline.} =
  t(pt, en, es)

proc rotuloEmoji(eIdx: int): string =
  EMOJIS[eIdx].simbolo

proc nomeFaladoEmoji(eIdx: int): string =
  let n = nomeEmoji(eIdx)
  if n.len > 0: n else: EMOJIS[eIdx].simbolo

proc indiceSelecionadoLista(): int =
  if hLista == 0: return -1
  var idx = SendMessageW(hLista, LVM_GETNEXTITEM, cast[WPARAM](-1), LVNI_FOCUSED.LPARAM).int
  if idx < 0:
    idx = SendMessageW(hLista, LVM_GETNEXTITEM, cast[WPARAM](-1), LVNI_SELECTED.LPARAM).int
  idx

proc selecionarItemLista(idx: int, falarItem: bool = false) =
  if hLista == 0 or idx < 0 or idx >= visuais.len: return
  ListView_SetItemState(hLista, -1'i32, 0.UINT, (LVIS_SELECTED or LVIS_FOCUSED).UINT)
  ListView_SetItemState(hLista, idx.int32, (LVIS_SELECTED or LVIS_FOCUSED).UINT,
                        (LVIS_SELECTED or LVIS_FOCUSED).UINT)
  discard SendMessageW(hLista, LVM_ENSUREVISIBLE, idx.WPARAM, FALSE)
  if falarItem and not leitorDeTelaAtivo():
    ultimoAnunciadoIdx = idx
    falar(rotuloEmoji(visuais[idx]))

proc tituloListaAtual(pesquisando: bool): string =
  let n = visuais.len
  if pesquisando:
    trE("Resultados (", "Results (", "Resultados (") & $n & ")"
  elif catAtual == 0:
    trE("Mais recentes (", "Recent (", "Recientes (") & $n & ")"
  elif catAtual - 1 < CATEGORIAS.len:
    nomeCategoria(catAtual - 1) & " (" & $n & ")"
  else:
    "Emojis (" & $n & ")"

proc focarBusca() =
  if hBusca == 0: return
  discard SetFocus(hBusca)
  let nTxt = GetWindowTextLengthW(hBusca)
  discard SendMessageW(hBusca, EM_SETSEL, nTxt.WPARAM, nTxt.LPARAM)
  if not leitorDeTelaAtivo():
    falar(trE("Pesquisar", "Search", "Buscar"))

proc focarCategorias() =
  if hCats == 0: return
  discard SetFocus(hCats)
  if not leitorDeTelaAtivo():
    let sel = SendMessageW(hCats, LB_GETCURSEL, 0, 0).int
    if sel >= 0: falar(trE("Categorias. ", "Categories. ", "Categorías. ") & listaTexto(hCats, sel))

proc focarListaEmojis(msgVazio: string = "", focarVazio: bool = true) =
  if visuais.len == 0:
    if focarVazio: discard SetFocus(hLista)
    let aviso = if msgVazio.len > 0: msgVazio
                else: trE("Lista de emojis vazia.", "Emoji list is empty.", "La lista de emojis está vacía.")
    falar(aviso)
    return
  discard SetFocus(hLista)
  let selL = indiceSelecionadoLista()
  if selL < 0:
    selecionarItemLista(0, true)
  else:
    discard SendMessageW(hLista, LVM_ENSUREVISIBLE, selL.WPARAM, FALSE)
    if not leitorDeTelaAtivo():
      falar(rotuloEmoji(visuais[selL]))

proc atualizarListaEmojis(pesquisando: bool) =
  if hLista == 0: return
  discard SendMessageW(hLista, WM_SETREDRAW, 0, 0)
  try:
    discard SendMessageW(hLista, LVM_SETITEMCOUNT, visuais.len.WPARAM, 0)
    ultimoAnunciadoIdx = -1
    if visuais.len > 0:
      selecionarItemLista(0, false)
  finally:
    discard SendMessageW(hLista, WM_SETREDRAW, 1, 0)
    discard InvalidateRect(hLista, nil, TRUE)
  if hLblLista != 0:
    setWinText(hLblLista, tituloListaAtual(pesquisando))

proc carregarCategoria(catMenuIdx: int) =
  catAtual = catMenuIdx
  if catMenuIdx == 0:
    let rec = recentesEmojis()
    visuais.setLen(0)
    if visuais.capacity < rec.len: visuais = newSeqOfCap[int](max(rec.len, MAX_RECENTES))
    for idx in rec: visuais.add idx
  else:
    preencherIndicesCategoria(catMenuIdx - 1, visuais)
  atualizarListaEmojis(false)

proc carregarRecentesNaLista() =
  if hCats != 0:
    discard SendMessageW(hCats, LB_SETCURSEL, 0, 0)
  carregarCategoria(0)

proc aoMudarBusca() =
  if ignorarMudancaBusca: return
  let q = getWinText(hBusca).strip()
  if q.len == 0:
    carregarRecentesNaLista()
  else:
    filtrarEmojis(q, visuais)
    atualizarListaEmojis(true)

proc inserirSelecionado(fecharDepois: bool) =
  let idx = indiceSelecionadoLista()
  if idx < 0 or idx >= visuais.len:
    falar(trE("Nenhum emoji selecionado.", "No emoji selected.", "Ningún emoji seleccionado."))
    return
  let eIdx = visuais[idx]
  if aoInserirAtual != nil:
    aoInserirAtual(EMOJIS[eIdx].simbolo)
  registrarUsoEmoji(eIdx)
  if fecharDepois:
    falar(nomeFaladoEmoji(eIdx) & trE(" inserido.", " inserted.", " insertado."))
    fim = true
  else:
    falar(EMOJIS[eIdx].simbolo & trE(" inserido.", " inserted.", " insertado."))

proc ativarCategoriaSelecionada() =
  if hCats == 0: return
  let sel = SendMessageW(hCats, LB_GETCURSEL, 0, 0).int
  if sel < 0: return
  ignorarMudancaBusca = true
  setWinText(hBusca, "")
  ignorarMudancaBusca = false
  carregarCategoria(sel)
  if visuais.len > 0:
    discard SetFocus(hLista)
    selecionarItemLista(0, true)
  else:
    falar(trE("Nenhum emoji nesta categoria.", "No emojis in this category.", "No hay emojis en esta categoría."))

proc escreverTextoDisp(di: LPNMLVDISPINFOW, txt: string) =
  ## Copia o texto UTF-16 para o buffer do chamador (oleacc/MSAA/UIA exige preenchimento in-place em cchTextMax).
  if di.item.pszText != nil and di.item.cchTextMax > 1:
    let maxC = di.item.cchTextMax - 1
    var n = MultiByteToWideChar(CP_UTF8, 0, txt.cstring, txt.len.cint, di.item.pszText, maxC.cint)
    if n <= 0 and txt.len > 0:
      let nTmp = MultiByteToWideChar(CP_UTF8, 0, txt.cstring, txt.len.cint,
                                     dispBuf[0].addr, (dispBuf.len - 1).cint)
      if nTmp > 0:
        n = min(nTmp, maxC)
        copyMem(di.item.pszText, dispBuf[0].addr, n * sizeof(WCHAR))
    let fimW = if n > 0 and n <= maxC: n else: 0
    cast[ptr UncheckedArray[WCHAR]](di.item.pszText)[fimW] = WCHAR(0)
  else:
    let n = MultiByteToWideChar(CP_UTF8, 0, txt.cstring, txt.len.cint,
                                dispBuf[0].addr, (dispBuf.len - 1).cint)
    let fimW = if n > 0 and n < dispBuf.len: n else: 0
    dispBuf[fimW] = WCHAR(0)
    di.item.pszText = dispBuf[0].addr

proc dlgProc(hwnd: HWND, msg: UINT, wp: WPARAM, lp: LPARAM): LRESULT {.stdcall.} =
  try:
    case msg
    of WM_NOTIFY:
      let nm = cast[LPNMHDR](lp)
      if nm != nil and nm.hwndFrom == hLista:
        case cast[int32](nm.code)
        of LVN_GETDISPINFOW:
          let di = cast[LPNMLVDISPINFOW](lp)
          if (di.item.mask and LVIF_TEXT) != 0 and di.item.iSubItem == 0:
            let i = di.item.iItem.int
            if i >= 0 and i < visuais.len:
              escreverTextoDisp(di, rotuloEmoji(visuais[i]))
        of LVN_ITEMCHANGED:
          let nmlv = cast[LPNMLISTVIEW](lp)
          if nmlv != nil and (nmlv.uNewState and LVIS_FOCUSED) != 0 and
             (nmlv.uOldState and LVIS_FOCUSED) == 0:
            let idx = if nmlv.iItem >= 0: nmlv.iItem.int else: indiceSelecionadoLista()
            if idx >= 0 and idx < visuais.len and idx != ultimoAnunciadoIdx:
              ultimoAnunciadoIdx = idx
              if not leitorDeTelaAtivo():
                falar(rotuloEmoji(visuais[idx]))
        of NM_DBLCLK:
          inserirSelecionado(true)
        else: discard
      return 0
    of WM_COMMAND:
      let id = wp.int and 0xFFFF
      let code = (wp.int shr 16) and 0xFFFF
      if id == ID_BUSCA and code == EN_MUDOU:
        aoMudarBusca()
      elif id == ID_CATS and code == LBN_SELCHANGE:
        if not leitorDeTelaAtivo():
          let sel = SendMessageW(hCats, LB_GETCURSEL, 0, 0).int
          if sel >= 0: falar(listaTexto(hCats, sel))
      elif id == ID_CATS and code == LBN_DBLCLK:
        ativarCategoriaSelecionada()
      return 0
    of WM_CLOSE:
      fim = true
      return 0
    else:
      return DefWindowProcW(hwnd, msg, wp, lp)
  except Exception:
    registrarExcecao("Erro na janela de emojis")
    return DefWindowProcW(hwnd, msg, wp, lp)

proc abrirSeletorEmojis*(pai: HWND, hFont: HFONT, aoInserir: proc(simbolo: string)) =
  ## Abre a janela de seleção de emojis mantendo o fluxo de teclado:
  ## Pesquisar (foco inicial) <-> Categorias <-> Tabela de emojis.
  if pai == 0: return
  garantirCommCtrl()
  aoInserirAtual = aoInserir
  fim = false
  ignorarMudancaBusca = false
  ultimoAnunciadoIdx = -1

  let hInst = GetModuleHandle(nil)
  if not registrada:
    var wc = WNDCLASSW(
      lpfnWndProc: dlgProc,
      hInstance: hInst,
      lpszClassName: CLASSE_EMOJIS,
      hCursor: LoadCursor(0, IDC_ARROW),
      hbrBackground: cast[HBRUSH](COLOR_WINDOW + 1)
    )
    discard RegisterClassW(wc.addr)
    registrada = true

  var r: RECT
  discard GetWindowRect(pai, r.addr)
  const
    larg = 660
    alt = 520
  let x = r.left + max(0, ((r.right - r.left) - larg) div 2)
  let y = r.top + max(0, ((r.bottom - r.top) - alt) div 2)

  hDlg = CreateWindowExW(WS_EX_DLGMODALFRAME, CLASSE_EMOJIS, "Emojis",
    WS_POPUP or WS_CAPTION or WS_SYSMENU, x.int32, y.int32, larg.int32, alt.int32, pai, 0, hInst, nil)
  if hDlg == 0:
    aoInserirAtual = nil
    return

  template ctl(cls, txt: string, estilo: DWORD, id: int, ex: DWORD, cx, cy, cw, ch: int): HWND =
    CreateWindowExW(ex, cls, txt, WS_CHILD or WS_VISIBLE or estilo,
      cx.int32, cy.int32, cw.int32, ch.int32, hDlg, cast[HMENU](id), hInst, nil)

  var rc: RECT
  discard GetClientRect(hDlg, rc.addr)
  let cw = rc.right - rc.left
  let ch = rc.bottom - rc.top
  let catW = 210
  let listX = 12 + catW + 10
  let listW = cw - listX - 12

  let hLblBusca = ctl("STATIC", trE("Pesquisar", "Search", "Buscar"), SS_LEFT, 0, 0, 12, 10, cw - 24, 22)
  hBusca = ctl("EDIT", "", WS_TABSTOP or ES_AUTOHSCROLL, ID_BUSCA, WS_EX_CLIENTEDGE, 12, 34, cw - 24, 30)
  let hLblCats = ctl("STATIC", trE("Categorias", "Categories", "Categorías"), SS_LEFT, 0, 0, 12, 72, catW, 22)
  hCats = ctl("LISTBOX", "", WS_TABSTOP or WS_VSCROLL or LBS_NOTIFY or LBS_NOINTEGRALHEIGHT,
              ID_CATS, WS_EX_CLIENTEDGE, 12, 96, catW, ch - 108)
  hLblLista = ctl("STATIC", trE("Mais recentes", "Recent", "Recientes"), SS_LEFT, 0, 0, listX, 72, listW, 22)
  hLista = ctl("SysListView32", "",
               WS_TABSTOP or WS_VSCROLL or LVS_REPORT or LVS_NOCOLUMNHEADER or
               LVS_SINGLESEL or LVS_SHOWSELALWAYS or LVS_OWNERDATA,
               ID_LISTA, WS_EX_CLIENTEDGE, listX, 96, listW, ch - 108)

  var col = LVCOLUMNW(mask: LVCF_WIDTH, cx: (listW - 28).int32)
  discard ListView_InsertColumn(hLista, 0'i32, col.addr)
  ListView_SetExtendedListViewStyleEx(hLista, LVS_EX_DOUBLEBUFFER or LVS_EX_FULLROWSELECT,
                                      LVS_EX_DOUBLEBUFFER or LVS_EX_FULLROWSELECT)

  for h in [hLblBusca, hBusca, hLblCats, hCats, hLblLista, hLista]:
    if h != 0: setFont(h, hFont)

  discard SendMessageW(hCats, WM_SETREDRAW, 0, 0)
  listaAdicionar(hCats, trE("Mais recentes", "Recent", "Recientes"))
  for c in CATEGORIAS:
    listaAdicionar(hCats, nomeCategoria(c))
  discard SendMessageW(hCats, WM_SETREDRAW, 1, 0)

  carregarRecentesNaLista()

  discard EnableWindow(pai, FALSE)
  discard ShowWindow(hDlg, SW_SHOW)
  discard SetFocus(hBusca)
  if not leitorDeTelaAtivo():
    falar(trE("Emojis. Pesquisar, digite para filtrar ou seta para baixo para recentes.",
              "Emojis. Search, type to filter or press Down Arrow for recent.",
              "Emojis. Buscar, escribe para filtrar o flecha abajo para recientes."))

  darTeclas(hDlg)
  var m: MSG
  try:
    while not fim:
      if not nextModalMessage(m): break
      traduzirTeclaAcesso(hDlg, m)
      let foco = GetFocus()
      if m.message == WM_CHAR:
        if (foco == hBusca or foco == hCats or foco == hLista) and
           (m.wParam == VK_RETURN.WPARAM or m.wParam == VK_ESCAPE.WPARAM or m.wParam == VK_TAB.WPARAM):
          continue
        if (foco == hCats or foco == hLista) and m.wParam == VK_SPACE.WPARAM:
          continue
      elif m.message == WM_KEYDOWN:
        let repetida = (m.lParam and (1 shl 30)) != 0
        if m.wParam == VK_ESCAPE:
          fim = true
          continue
        if m.wParam == VK_TAB:
          let shift = (GetKeyState(VK_SHIFT) and 0x8000) != 0
          if shift:
            if foco == hLista: focarCategorias()
            elif foco == hBusca:
              if visuais.len > 0: focarListaEmojis() else: focarCategorias()
            else: focarBusca()
          else:
            if foco == hBusca: focarCategorias()
            elif foco == hCats:
              ativarCategoriaSelecionada()
              if visuais.len == 0: focarBusca()   # empty category: the list is skipped
            else: focarBusca()
          continue
        if foco == hBusca and (m.wParam == VK_DOWN or m.wParam == VK_RETURN):
          if not (m.wParam == VK_RETURN and repetida):
            focarListaEmojis(trE("Nenhum emoji encontrado. Pressione Tab para categorias.",
                                 "No emojis found. Press Tab for categories.",
                                 "No se encontró ningún emoji. Pulsa Tab para las categorías."),
                             focarVazio = false)
          continue
        if foco == hCats and m.wParam == VK_RETURN:
          if not repetida: ativarCategoriaSelecionada()
          continue
        if foco == hLista:
          if m.wParam == VK_UP and not repetida and indiceSelecionadoLista() <= 0:
            focarBusca()
            continue
          if m.wParam == VK_RETURN or m.wParam == VK_SPACE:
            if not repetida:
              let fechar = (m.wParam == VK_RETURN) and ((GetKeyState(VK_CONTROL) and 0x8000) != 0)
              inserirSelecionado(fechar)
            continue
          if m.wParam == VK_LEFT or m.wParam == VK_RIGHT:
            let atual = indiceSelecionadoLista()
            if visuais.len > 0:
              let alvo = if m.wParam == VK_RIGHT: min(visuais.len - 1, max(0, atual + 1))
                         else: max(0, atual - 1)
              selecionarItemLista(alvo, true)
            continue
      if IsDialogMessage(hDlg, m.addr) == 0:
        discard TranslateMessage(m.addr)
        discard DispatchMessage(m.addr)
  except Exception:
    registrarExcecao("Erro no laço da janela de emojis")
  finally:
    discard EnableWindow(pai, TRUE)
    if hDlg != 0 and IsWindow(hDlg) != 0:
      discard DestroyWindow(hDlg)
    hDlg = 0
    hBusca = 0
    hCats = 0
    hLista = 0
    hLblLista = 0
    aoInserirAtual = nil
    visuais.setLen(0)
    discard SetForegroundWindow(pai)

proc abrirSeletorEmojisParaEdit*(pai: HWND, hFont: HFONT, edAlvo: HWND) =
  ## Reutiliza o seletor de emojis para qualquer EDIT preservando cursor/seleção (Enter insere, Ctrl+Enter insere e fecha).
  if pai == 0 or edAlvo == 0: return
  var selIni, selFim: DWORD
  discard SendMessageW(edAlvo, EM_GETSEL, cast[WPARAM](selIni.addr), cast[LPARAM](selFim.addr))
  abrirSeletorEmojis(pai, hFont, proc(simbolo: string) =
    var w = utf8ToWchar(simbolo)
    let u16Len = max(0, w.len - 1).DWORD
    discard SendMessageW(edAlvo, EM_SETSEL, selIni.WPARAM, selFim.LPARAM)
    discard SendMessageW(edAlvo, EM_REPLACESEL, 1, cast[LPARAM](w[0].addr))
    selIni += u16Len
    selFim = selIni
  )
  discard SetFocus(edAlvo)
  discard SendMessageW(edAlvo, EM_SETSEL, selIni.WPARAM, selFim.LPARAM)
