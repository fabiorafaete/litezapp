## Utilitários Win32 compartilhados (texto UTF-8 <-> UTF-16, listbox, leitor de tela)
import winim/lean
import std/strutils
from winim/inc/commctrl import TTTOOLINFOW, TTS_ALWAYSTIP, TTS_NOPREFIX, TTF_IDISHWND, TTF_SUBCLASS, TTM_ADDTOOLW,
  TTM_UPDATETIPTEXTW, TTM_SETMAXTIPWIDTH
import access_keys
export access_keys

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

proc nextModalMessage*(msg: var MSG): bool =
  ## Next message for the loop of a modal window; false ends the loop. A quit request (WM_QUIT) is posted again:
  ## the main loop must also receive it, or the process keeps running with no window.
  let got = GetMessageW(msg.addr, 0, 0, 0)
  if got == 0: PostQuitMessage(msg.wParam.int32)
  got > 0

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

const PROP_TECLA = "LiteZappTecla"   ## letras de acesso do controle (até 4, em ordem de preferência)

proc classeDe*(hwnd: HWND): string =
  var b: array[64, WCHAR]
  let n = GetClassNameW(hwnd, b[0].addr, 64)
  wcharToUtf8(b[0].addr, n).toLowerAscii()

proc temRotulo(hwnd: HWND): bool =
  ## Botão (também caixa de seleção e opção) e texto estático: só neles o "&" é tecla de acesso.
  classeDe(hwnd) in ["button", "static"]

proc textoCruJanela(hwnd: HWND): string =
  let n = GetWindowTextLengthW(hwnd) + 1
  if n <= 1: return ""
  var w = newSeq[WCHAR](n)
  discard GetWindowTextW(hwnd, w[0].addr, n)
  wcharToUtf8(w[0].addr, n - 1)

proc getWinText*(hwnd: HWND): string =
  ## Texto do controle. Em botões e rótulos vem sem o "&" da tecla de acesso: é para falar e comparar.
  result = textoCruJanela(hwnd)
  if '&' in result and temRotulo(hwnd): result = semTecla(result)

proc teclasDoControle(hwnd: HWND): string =
  var v = cast[uint32](GetPropW(hwnd, PROP_TECLA))
  while v != 0:
    result.add char(v and 0xFF)
    v = v shr 8

proc setWinText*(hwnd: HWND, s: string) =
  ## Em botões e rótulos, a tecla de acesso do controle é mantida no texto novo.
  let texto = if hwnd != 0 and temRotulo(hwnd): comTecla(s, teclasDoControle(hwnd)) else: s
  var w = utf8ToWchar(texto)
  discard SetWindowTextW(hwnd, w[0].addr)

proc definirTecla*(hwnd: HWND, letras: string) =
  ## Letra de acesso do controle (Alt+letra). Com mais de uma, vale a primeira que existir no texto da hora.
  if hwnd == 0: return
  let texto = getWinText(hwnd)
  var v = 0'u32
  for i in 0 ..< min(letras.len, 4): v = v or (uint32(ord(letras[i].toUpperAscii)) shl (8 * i))
  discard SetPropW(hwnd, PROP_TECLA, cast[HANDLE](v.int))
  setWinText(hwnd, texto)

proc visivelNaTela(h: HWND): bool = (GetWindowLongPtrW(h, GWL_STYLE) and WS_VISIBLE.LONG_PTR) != 0
  ## Pelo estilo: IsWindowVisible diz "não" enquanto a janela que contém o controle ainda não foi mostrada.

proc campoDoRotulo(h: HWND): HWND =
  ## Controle que o texto estático nomeia: o seguinte, se recebe Tab e não tem rótulo próprio. 0 = é só texto.
  let campo = GetWindow(h, GW_HWNDNEXT)
  if campo != 0 and visivelNaTela(campo) and not temRotulo(campo) and
     (GetWindowLongPtrW(campo, GWL_STYLE) and WS_TABSTOP.LONG_PTR) != 0: campo
  else: 0

const PROP_NO_KEY = "LiteZappNoKey"

proc skipAccessKey*(hwnd: HWND) =
  ## The control gets no Alt+letter from darTeclas: it has a shortcut of its own, and a letter that changes with its
  ## text would only stop working.
  if hwnd != 0: discard SetPropW(hwnd, PROP_NO_KEY, cast[HANDLE](1))

proc aceitaTecla(h: HWND): bool =
  if not visivelNaTela(h) or GetPropW(h, PROP_NO_KEY) != 0: return false
  case classeDe(h)
  of "button": (GetWindowLongPtrW(h, GWL_STYLE) and 0xF) != BS_GROUPBOX
  of "static":
    let t = textoCruJanela(h)
    t.len in 1 .. 60 and campoDoRotulo(h) != 0
  else: false

proc darTeclas*(pai: HWND, reservadas: set[char] = {}) =
  ## Dá uma tecla de acesso a cada botão e rótulo visível de `pai` que ainda não tem. Pode ser chamada de novo
  ## quando a tela muda: quem já tem a sua continua com ela, salvo se repetir a de outro visível.
  if pai == 0: return
  var usadas = reservadas
  var faltam: seq[HWND]
  var h = GetWindow(pai, GW_CHILD)
  while h != 0:
    if aceitaTecla(h):
      let c = teclaDoRotulo(textoCruJanela(h))
      if c == '\0' or c in usadas: faltam.add h
      else: usadas.incl c
    h = GetWindow(h, GW_HWNDNEXT)
  for h in faltam:
    let c = escolherLetra(getWinText(h), usadas)
    if c != '\0':
      usadas.incl c
      definirTecla(h, $c)
    elif teclaDoRotulo(textoCruJanela(h)) != '\0': definirTecla(h, "")

proc traduzirTeclaAcesso*(dlg: HWND, msg: var MSG) =
  ## Alt+letra nos diálogos com laço próprio. Rótulo: o foco vai para o campo dele. Botão: recebe o foco e a
  ## mensagem vira a barra de espaço nele, que todos os laços já tratam. Chamar logo depois do GetMessage.
  if msg.message != WM_SYSCHAR.UINT or GetKeyState(VK_CONTROL) < 0: return
  if msg.hwnd != dlg and IsChild(dlg, msg.hwnd) == 0: return
  if msg.wParam > 127: return
  let letra = chr(msg.wParam.int).toUpperAscii
  if letra notin {'A'..'Z', '0'..'9'}: return
  var h = GetWindow(dlg, GW_CHILD)
  while h != 0:
    if aceitaTecla(h) and teclaDoRotulo(textoCruJanela(h)) == letra:
      let alvo = if classeDe(h) == "static": campoDoRotulo(h) else: h
      if IsWindowEnabled(alvo) != 0:
        discard SetFocus(alvo)
        if alvo != h:
          msg.message = WM_NULL
          return
        msg.hwnd = alvo
        msg.message = WM_KEYDOWN
        msg.wParam = VK_SPACE
        msg.lParam = 1
        discard PostMessageW(alvo, WM_KEYUP, VK_SPACE, cast[LPARAM](0xC0000001'i64))
        return
    h = GetWindow(h, GW_HWNDNEXT)

proc darTeclasMenu*(menu: HMENU) =
  ## Dá uma letra a cada item do menu (e dos submenus). Item com "&" explícito fica como está.
  if menu == 0: return
  var textos: seq[string]
  var itens: seq[int]
  for i in 0 ..< GetMenuItemCount(menu).int:
    let sub = GetSubMenu(menu, i.int32)
    if sub != 0: darTeclasMenu(sub)
    let estado = GetMenuState(menu, i.UINT, MF_BYPOSITION)
    if (estado and (MF_GRAYED or MF_DISABLED)) != 0: continue   # linha só informativa
    let n = GetMenuStringW(menu, i.UINT, nil, 0, MF_BYPOSITION)
    if n <= 0: continue
    var b = newSeq[WCHAR](n + 1)
    discard GetMenuStringW(menu, i.UINT, b[0].addr, n + 1, MF_BYPOSITION)
    itens.add i
    textos.add wcharToUtf8(b[0].addr, n)
  let novos = distribuirTeclas(textos)
  for k, i in itens:
    if novos[k] == textos[k]: continue
    var w = utf8ToWchar(novos[k])
    var info: MENUITEMINFOW
    info.cbSize = sizeof(info).UINT
    info.fMask = MIIM_STRING
    info.dwTypeData = w[0].addr
    discard SetMenuItemInfoW(menu, i.UINT, TRUE, info.addr)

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

proc mover*(h: HWND, x, y, w, hh: int) =
  discard MoveWindow(h, x.int32, y.int32, max(w, 1).int32, max(hh, 1).int32, TRUE)

proc replaceListRows*(list: HWND, rows: openArray[string], selected: int) =
  ## Replaces every row of a list that may have the focus. The new rows go in at the top, the final row is selected
  ## and only then the old ones leave from the end: the list is never empty and the selected index never becomes
  ## invalid. Any other order makes screen readers say "unknown". `rows` must not be empty.
  let oldCount = max(0, SendMessageW(list, LB_GETCOUNT, 0, 0).int)
  for i, row in rows:
    var w = utf8ToWchar(row)
    discard SendMessageW(list, LB_INSERTSTRING, i.WPARAM, cast[LPARAM](w[0].addr))
  discard SendMessageW(list, LB_SETCURSEL, selected.WPARAM, 0)
  for _ in 0 ..< oldCount:
    discard SendMessageW(list, LB_DELETESTRING, rows.len.WPARAM, 0)

proc nextTabIndex*(count, current: int, backwards: bool): int =
  ## Position Tab (or Shift+Tab) goes to among `count` controls. It goes around: after the last comes the first.
  ## An unknown `current` (-1) starts at the first one, or at the last going backwards. -1 when there is none.
  if count <= 0: -1
  elif current < 0: (if backwards: count - 1 else: 0)
  elif backwards: (current + count - 1) mod count
  else: (current + 1) mod count

proc nextTabStop*(order: openArray[HWND], focus: HWND, backwards: bool): HWND =
  ## Control that gets the focus on Tab, among those in `order` that are visible and enabled. 0 when there is none.
  var stops: seq[HWND]
  for h in order:
    if h == focus or (h != 0 and IsWindowVisible(h) != 0 and IsWindowEnabled(h) != 0): stops.add h
  let i = nextTabIndex(stops.len, stops.find(focus), backwards)
  if i >= 0: stops[i] else: 0

proc focusNextControl*(window: HWND, wParam: WPARAM, lParam: LPARAM) =
  ## Answers WM_NEXTDLGCTL: a multiline text does not leave with Tab by itself, it asks its window to move the focus.
  ## Dialogs (#32770) already do this. A window with its own class must call it, or the keyboard gets stuck in the text.
  let target = if LOWORD(lParam.DWORD) != 0: cast[HWND](wParam)
               else: GetNextDlgTabItem(window, GetFocus(), if wParam != 0: TRUE else: FALSE)
  if target != 0: discard SetFocus(target)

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

proc CoCreateInstance(clsid, outer: pointer, ctx: DWORD, iid, outObj: pointer): int32 {.importc, dynlib: "ole32", stdcall.}
proc CoInitializeEx(reserved: pointer, coinit: DWORD): int32 {.importc, dynlib: "ole32", stdcall.}

proc definirPropAcessivel(hwnd: HWND, propriedade: GUID, texto: string) =
  ## Anota no controle um texto que o leitor de tela lê (nome ou descrição), sem mudar o que aparece na tela.
  if hwnd == 0 or texto.len == 0: return
  discard CoInitializeEx(nil, 2)   # COINIT_APARTMENTTHREADED; S_FALSE se já iniciado
  var clsid = GUID(Data1: 0xB5F8350B'i32, Data2: 0x0548'u16, Data3: 0x48B1'u16,
                   Data4: [0xA6'u8, 0xEE, 0x88, 0xBD, 0x00, 0xB4, 0xA5, 0xE7])
  var iid = GUID(Data1: 0x6E26E776'i32, Data2: 0x04F0'u16, Data3: 0x495D'u16,
                 Data4: [0x80'u8, 0xE4, 0x33, 0x30, 0x35, 0x2E, 0x31, 0x69])
  var obj: pointer = nil
  if CoCreateInstance(clsid.addr, nil, 1, iid.addr, obj.addr) != 0 or obj == nil: return
  type FnStr = proc(this: pointer, hwnd: HWND, idObject, idChild: DWORD, idProp: ptr GUID, str: ptr WCHAR): int32 {.stdcall.}
  type FnRel = proc(this: pointer): uint32 {.stdcall.}
  let vtbl = cast[ptr UncheckedArray[pointer]](cast[ptr pointer](obj)[])
  var prop = propriedade
  var w = utf8ToWchar(texto)
  discard cast[FnStr](vtbl[7])(obj, hwnd, DWORD(-4), DWORD(0), prop.addr, w[0].addr)
  discard cast[FnRel](vtbl[2])(obj)

proc definirNomeAcessivel*(hwnd: HWND, nome: string) =
  ## Nome lido pelo NVDA e pelo JAWS no próprio controle (não só no rótulo ao lado).
  definirPropAcessivel(hwnd, GUID(Data1: 0x608D3DF8'i32, Data2: 0x8128'u16, Data3: 0x4AA7'u16,
                                  Data4: [0xA4'u8, 0x28, 0xF5, 0x5E, 0x49, 0x26, 0x72, 0x91]), nome)

proc definirDescricaoAcessivel(hwnd: HWND, descricao: string) =
  ## Descrição: o leitor de tela lê depois do nome e do tipo do controle.
  definirPropAcessivel(hwnd, GUID(Data1: 0x4D48DFE4'i32, Data2: 0xBD3F'u16, Data3: 0x491F'u16,
                                  Data4: [0xA6'u8, 0x48, 0x49, 0x2D, 0x6F, 0x20, 0xC5, 0x88]), descricao)

const PROP_DICA = "LiteZappDica"   ## janela da dica de cada controle

proc definirDica*(hwnd: HWND, texto: string) =
  ## Dica (tooltip) do controle: aparece com o mouse parado em cima, e o leitor de tela lê o mesmo texto como
  ## descrição quando o foco chega. Pode ser chamada de novo para trocar o texto.
  if hwnd == 0 or texto.len == 0: return
  var w = utf8ToWchar(texto)
  var info: TTTOOLINFOW
  info.cbSize = sizeof(info).UINT
  info.uFlags = TTF_IDISHWND or TTF_SUBCLASS
  info.hwnd = GetParent(hwnd)
  info.uId = cast[UINT_PTR](hwnd)
  info.lpszText = w[0].addr
  var dica = cast[HWND](GetPropW(hwnd, PROP_DICA))
  if dica == 0:
    dica = CreateWindowExW(WS_EX_TOPMOST, "tooltips_class32", "", WS_POPUP or TTS_ALWAYSTIP or TTS_NOPREFIX,
      CW_USEDEFAULT, CW_USEDEFAULT, CW_USEDEFAULT, CW_USEDEFAULT, GetParent(hwnd), 0, GetModuleHandle(nil), nil)
    if dica != 0:
      discard SetPropW(hwnd, PROP_DICA, cast[HANDLE](dica))
      discard SendMessageW(dica, TTM_SETMAXTIPWIDTH, 0, 400)   # texto longo quebra em linhas
      discard SendMessageW(dica, TTM_ADDTOOLW, 0, cast[LPARAM](info.addr))
  else:
    discard SendMessageW(dica, TTM_UPDATETIPTEXTW, 0, cast[LPARAM](info.addr))
  definirDescricaoAcessivel(hwnd, texto)

proc fontePadraoDialogo*(hFont: HFONT = 0): WPARAM =
  ## Fonte padrão do sistema usada em diálogos modais nativos (ou fallback fornecido).
  let sys = GetStockObject(DEFAULT_GUI_FONT)
  if sys != 0: cast[WPARAM](sys)
  else: cast[WPARAM](hFont)

proc comQuebras*(texto: string): string =
  ## Quebras de linha como o campo de texto do Windows espera (CR LF).
  texto.replace("\r\n", "\n").replace('\r', '\n').replace("\n", "\r\n")

proc plainBreaks*(text: string): string =
  ## The line breaks of a text field (CR LF) as WhatsApp uses them (LF).
  text.replace("\r\n", "\n").replace('\r', '\n')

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

proc criarCampoLeitura*(dlg: HWND, rotulo, texto: string, x, y, w, h: int, font: WPARAM,
                        variasLinhas = false): tuple[rotulo, campo: HWND] =
  ## Informação num campo só de leitura: recebe o foco e pode ser lida por letra, palavra ou linha, selecionada e
  ## copiada. O rótulo (20 de altura) vem logo antes do campo: é o nome que o leitor de tela dá a ele. `h` é a
  ## altura do campo, que fica em y + 20.
  ## Sempre ES_MULTILINE, mesmo com uma linha só: ao abrir um diálogo, o NVDA lê de uma vez todos os campos só de
  ## leitura de uma linha, como se fossem o texto da janela. Assim ele diz só o título e o campo em foco.
  ## The text never wraps by the width (ES_AUTOHSCROLL): each arrow reads a whole line of the original text.
  result.rotulo = criarControleDlg(dlg, "STATIC", rotulo, 0, x, y + 2, w, 18, 0, font)
  let estilo = ES_AUTOHSCROLL.DWORD or (if variasLinhas: ES_AUTOVSCROLL.DWORD or WS_VSCROLL or WS_HSCROLL else: 0)
  result.campo = criarControleDlg(dlg, "EDIT", comQuebras(texto), WS_TABSTOP or (ES_MULTILINE or ES_READONLY).DWORD or estilo,
                                  x, y + 20, w, h, 0, font, WS_EX_CLIENTEDGE)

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
