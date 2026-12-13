## Utilitários Win32 compartilhados (texto UTF-8 <-> UTF-16, listbox, leitor de tela)
import winim/lean


proc traduzirShiftF10*(msg: var MSG) =
  ## Shift+F10 é a tecla Aplicação do Windows. O F10 chega como tecla de sistema (WM_SYSKEYDOWN, a que ativa a
  ## barra de menus), e quem trata a tecla Aplicação olha WM_KEYDOWN com VK_APPS: com Shift (sem Ctrl e sem
  ## Alt) a mensagem vira exatamente a da tecla Aplicação. Chamar logo depois do GetMessage.
  if msg.wParam != VK_F10.WPARAM: return
  let desce = msg.message == WM_SYSKEYDOWN.UINT or msg.message == WM_KEYDOWN.UINT
  let sobe = msg.message == WM_SYSKEYUP.UINT or msg.message == WM_KEYUP.UINT
  if not (desce or sobe): return
  if GetKeyState(VK_SHIFT) >= 0 or GetKeyState(VK_CONTROL) < 0 or GetKeyState(VK_MENU) < 0: return
  msg.message = (if desce: WM_KEYDOWN else: WM_KEYUP).UINT
  msg.wParam = VK_APPS.WPARAM

proc utf8ToWchar*(s: string): seq[WCHAR] =
  if s.len == 0: return @[WCHAR(0)]
  let n = MultiByteToWideChar(CP_UTF8, 0, s[0].unsafeAddr, s.len.cint, nil, 0)
  result = newSeq[WCHAR](n + 1)
  discard MultiByteToWideChar(CP_UTF8, 0, s[0].unsafeAddr, s.len.cint, result[0].addr, n)

proc wcharToUtf8*(w: ptr WCHAR, n: int): string =
  if n <= 0: return ""
  let u = WideCharToMultiByte(CP_UTF8, 0, w, n.cint, nil, 0, nil, nil)
  if u <= 0: return ""
  result = newString(u)
  discard WideCharToMultiByte(CP_UTF8, 0, w, n.cint, result[0].addr, u, nil, nil)

proc getWinText*(hwnd: HWND): string =
  let n = GetWindowTextLengthW(hwnd) + 1
  if n <= 1: return ""
  var w = newSeq[WCHAR](n)
  discard GetWindowTextW(hwnd, w[0].addr, n)
  wcharToUtf8(w[0].addr, n - 1)

proc setWinText*(hwnd: HWND, s: string) =
  var w = utf8ToWchar(s)
  discard SetWindowTextW(hwnd, w[0].addr)

proc listaAdicionar*(hwnd: HWND, s: string) =
  var w = utf8ToWchar(s)
  discard SendMessageW(hwnd, LB_ADDSTRING, 0, cast[LPARAM](w[0].addr))

proc listaTexto*(hwnd: HWND, idx: int): string =
  let len = SendMessageW(hwnd, LB_GETTEXTLEN, idx, 0).int
  if len <= 0: return ""
  var buf = newSeq[WCHAR](len + 1)
  discard SendMessageW(hwnd, LB_GETTEXT, idx, cast[LPARAM](buf[0].addr))
  wcharToUtf8(buf[0].addr, len)

proc listaSubstituir*(hwnd: HWND, idx: int, s: string) =
  discard SendMessageW(hwnd, LB_DELETESTRING, idx.WPARAM, 0)
  var w = utf8ToWchar(s)
  discard SendMessageW(hwnd, LB_INSERTSTRING, idx.WPARAM, cast[LPARAM](w[0].addr))

proc setFont*(hwnd: HWND, hf: HFONT) =
  discard SendMessageW(hwnd, WM_SETFONT, cast[WPARAM](hf), TRUE)

proc apenasDigitos*(s: string): string =
  for c in s:
    if c in {'0'..'9'}: result.add c

proc leitorDeTelaAtivo*(): bool =
  ## NVDA, JAWS e outros avisam o Windows por este flag. Se estiver ligado,
  ## o app NÃO repete em voz própria o que o leitor já fala (evita fala dupla).
  var ativo: WINBOOL = 0
  discard SystemParametersInfoW(SPI_GETSCREENREADER, 0, ativo.addr, 0)
  ativo != 0

proc fontePadraoDialogo*(hFont: HFONT = 0): WPARAM =
  ## Fonte padrão do sistema usada em diálogos modais nativos (ou fallback fornecido).
  let sys = GetStockObject(DEFAULT_GUI_FONT)
  if sys != 0: cast[WPARAM](sys)
  else: cast[WPARAM](hFont)

proc criarDialogoModal*(pai: HWND, titulo: string, larg, alt: int): HWND =
  ## Cria diálogo nativo "#32770" centralizado sobre `pai`.
  var rp: RECT
  discard GetWindowRect(pai, rp.addr)
  let x = max(0, rp.left + ((rp.right - rp.left) - larg) div 2)
  let y = max(0, rp.top + ((rp.bottom - rp.top) - alt) div 2)
  CreateWindowExW(WS_EX_DLGMODALFRAME or WS_EX_TOPMOST or WS_EX_CONTROLPARENT, "#32770", titulo,
    WS_POPUP or WS_CAPTION or WS_SYSMENU or WS_VISIBLE,
    x.int32, y.int32, larg.int32, alt.int32, pai, 0, GetModuleHandle(nil), nil)

proc criarControleDlg*(dlg: HWND, cls, txt: string, estilo: DWORD,
                       x, y, w, h, id: int, font: WPARAM, ex: DWORD = 0): HWND =
  ## Cria controle filho em diálogo com ID único, hInstance válido e fonte aplicada.
  result = CreateWindowExW(ex, cls, txt, WS_CHILD or WS_VISIBLE or estilo,
    x.int32, y.int32, w.int32, h.int32, dlg, cast[HMENU](id), GetModuleHandle(nil), nil)
  if result != 0 and font != 0:
    discard SendMessageW(result, WM_SETFONT, font, TRUE)

proc isChecked*(h: HWND): bool =
  SendMessageW(h, BM_GETCHECK, 0, 0) == BST_CHECKED

proc setChecked*(h: HWND, marcado: bool) =
  discard SendMessageW(h, BM_SETCHECK, (if marcado: BST_CHECKED else: BST_UNCHECKED).WPARAM, 0)

proc mkCheck*(pai: HWND, texto: string, x, y, w, h, id: int, marcado: bool, font: WPARAM): HWND =
  ## Caixa de seleção nativa acessível: ID único, sem WS_GROUP e sem BS_OWNERDRAW.
  result = criarControleDlg(pai, "BUTTON", texto,
    WS_TABSTOP or BS_AUTOCHECKBOX, x, y, w, h, id, font)
  if result != 0:
    setChecked(result, marcado)
