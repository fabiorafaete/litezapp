## Diálogo modal "Compartilhar áudio da área de trabalho" (janela da ligação).
## Escolhe o aplicativo cujo áudio vai para a ligação, se o áudio do NVDA entra junto e o volume.
## Navegação 100% por teclado: Tab percorre os controles, setas escolhem, Enter confirma (OK), Esc cancela,
## F5 atualiza a lista. Cada controle tem rótulo próprio, lido pelo leitor de tela.
## Só a TELA fica aqui; quem captura e envia é o wppapi (CMD_CHAMADA_COMPARTILHAR).
import winim/lean
import winim/inc/tlhelp32
import std/[os, strutils]
import acessibilidade, winutil, registro, chamadas

const
  CLASSE = "LiteZappCompartilharAudio"
  ID_LISTA = 401
  ID_NVDA = 402
  ID_VOLUME = 403
  ID_ATUALIZAR = 404
  ID_NADA = 0

type
  FonteAudio* = object
    pid*: uint32
    nome*: string         ## o que é falado: título da janela (e programa)

  EscolhaCompartilhamento* = object
    ok*: bool
    pid*: uint32
    nome*: string
    pidLeitor*: uint32    ## 0 = sem o áudio do NVDA
    volume*: int          ## %

var
  hDlg, hLista, hNvda, hVolume: HWND
  fontes: seq[FonteAudio]
  fim, confirmou, registrada = false

proc exeDoProcesso(pid: uint32): string =
  let h = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, DWORD(pid))
  if h == 0: return ""
  defer: discard CloseHandle(h)
  var buf: array[MAX_PATH + 1, WCHAR]
  var n = DWORD(buf.len)
  if QueryFullProcessImageNameW(h, 0, cast[LPWSTR](addr buf[0]), addr n) == 0: return ""
  $cast[WideCString](addr buf[0])

proc pidPorNome*(nome: string): uint32 =
  ## Primeiro processo com esse executável (ex.: nvda.exe); 0 = não está aberto.
  let snap = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0)
  if snap == INVALID_HANDLE_VALUE: return 0
  defer: discard CloseHandle(snap)
  var pe: PROCESSENTRY32W
  pe.dwSize = DWORD(sizeof(pe))
  if Process32FirstW(snap, addr pe) == 0: return 0
  while true:
    if cmpIgnoreCase($cast[WideCString](addr pe.szExeFile[0]), nome) == 0: return uint32(pe.th32ProcessID)
    if Process32NextW(snap, addr pe) == 0: break

var coletadas: seq[FonteAudio]

proc aoJanela(hwnd: HWND, lp: LPARAM): WINBOOL {.stdcall.} =
  ## Janelas de aplicativo: visíveis, com título, sem dono e que não são de ferramenta.
  if IsWindowVisible(hwnd) == 0 or GetWindow(hwnd, GW_OWNER) != 0: return TRUE
  if (GetWindowLongPtrW(hwnd, GWL_EXSTYLE) and WS_EX_TOOLWINDOW) != 0: return TRUE
  let tam = GetWindowTextLengthW(hwnd)
  if tam <= 0: return TRUE
  var pid: DWORD
  discard GetWindowThreadProcessId(hwnd, addr pid)
  if pid == 0 or pid == GetCurrentProcessId(): return TRUE
  for f in coletadas:
    if f.pid == uint32(pid): return TRUE          # um item por programa: a captura já pega o processo inteiro
  let exe = exeDoProcesso(uint32(pid))
  let arq = extractFilename(exe).toLowerAscii()
  # Fora da lista: o leitor de tela (tem opção própria), o shell e o que é do próprio LiteZapp (Chrome e
  # Node do servidor): capturar o Chrome do servidor devolveria a ligação para ela mesma, com eco.
  if arq in ["nvda.exe", "explorer.exe", "textinputhost.exe", "applicationframehost.exe", "shellexperiencehost.exe",
             "searchhost.exe", "startmenuexperiencehost.exe", "lockapp.exe"]: return TRUE
  if exe.len > 0 and exe.toLowerAscii().startsWith(getAppDir().toLowerAscii()): return TRUE
  var buf = newSeq[WCHAR](tam + 1)
  discard GetWindowTextW(hwnd, cast[LPWSTR](addr buf[0]), tam + 1)
  var titulo = $cast[WideCString](addr buf[0])
  let programa = arq.changeFileExt("")
  if programa.len > 0 and programa notin titulo.toLowerAscii(): titulo.add " — " & programa
  coletadas.add FonteAudio(pid: uint32(pid), nome: titulo)
  TRUE

proc listarFontes*(): seq[FonteAudio] =
  coletadas.setLen(0)
  discard EnumWindows(aoJanela, 0)
  result = coletadas

proc preencherLista() =
  fontes = listarFontes()
  discard SendMessageW(hLista, LB_RESETCONTENT, 0, 0)
  if fontes.len == 0:
    listaAdicionar(hLista, "Nenhum aplicativo aberto com janela")
  for f in fontes: listaAdicionar(hLista, f.nome)
  discard SendMessageW(hLista, LB_SETCURSEL, 0, 0)

proc confirmar() =
  let i = SendMessageW(hLista, LB_GETCURSEL, 0, 0).int
  if fontes.len == 0 or i < 0 or i >= fontes.len:
    falar("Escolha um aplicativo na lista de fontes de áudio. Abra o aplicativo e pressione F5 para atualizar.")
    discard SetFocus(hLista)
    return
  confirmou = true
  fim = true

proc dlgProc(hwnd: HWND, msg: UINT, wp: WPARAM, lp: LPARAM): LRESULT {.stdcall.} =
  try:
    case msg
    of WM_COMMAND:
      let id = wp.int and 0xFFFF
      if id == IDOK: confirmar()
      elif id == IDCANCEL: fim = true
      elif id == ID_ATUALIZAR:
        preencherLista()
        falar("Lista atualizada. " & $fontes.len & (if fontes.len == 1: " aplicativo." else: " aplicativos."))
        discard SetFocus(hLista)
      return 0
    of WM_CLOSE:
      fim = true
      return 0
    else:
      return DefWindowProcW(hwnd, msg, wp, lp)
  except Exception:
    registrarExcecao("Erro no diálogo de compartilhar áudio")
    return DefWindowProcW(hwnd, msg, wp, lp)

proc escolherCompartilhamento*(pai: HWND, hFont: HFONT): EscolhaCompartilhamento =
  ## Modal. result.ok = false se o usuário cancelou.
  fim = false
  confirmou = false
  let hInst = GetModuleHandle(nil)
  if not registrada:
    var wc = WNDCLASSW(lpfnWndProc: dlgProc, hInstance: hInst, lpszClassName: CLASSE,
      hCursor: LoadCursor(0, IDC_ARROW), hbrBackground: cast[HBRUSH](COLOR_BTNFACE + 1))
    discard RegisterClassW(wc.addr)
    registrada = true

  var r: RECT
  discard GetWindowRect(pai, r.addr)
  hDlg = CreateWindowExW(WS_EX_DLGMODALFRAME or WS_EX_TOPMOST, CLASSE, "Compartilhar áudio da área de trabalho",
    WS_POPUP or WS_CAPTION or WS_SYSMENU, r.left + 20, r.top + 20, 560, 470, pai, 0, hInst, nil)
  if hDlg == 0: return

  template ctl(cls, txt: string, estilo: DWORD, id: int, ex: DWORD, x, y, w, h: int): HWND =
    CreateWindowExW(ex, cls, txt, WS_CHILD or WS_VISIBLE or estilo, x.int32, y.int32,
      w.int32, h.int32, hDlg, cast[HMENU](id), hInst, nil)

  # Cada rótulo vem logo antes do seu controle: é assim que o leitor de tela dá nome à lista e à caixa.
  let pidNvda = pidPorNome("nvda.exe")
  let lblLista = ctl("STATIC", "&Fonte de áudio (aplicativo):", SS_LEFT, ID_NADA, 0, 12, 10, 520, 24)
  hLista = ctl("LISTBOX", "", WS_TABSTOP or WS_VSCROLL or LBS_NOTIFY or LBS_NOINTEGRALHEIGHT, ID_LISTA,
               WS_EX_CLIENTEDGE, 12, 36, 520, 190)
  let bAtualizar = ctl("BUTTON", "&Atualizar lista (F5)", WS_TABSTOP or BS_PUSHBUTTON, ID_ATUALIZAR, 0, 12, 232, 250, 36)
  hNvda = ctl("BUTTON", (if pidNvda != 0: "Incluir áudio do &NVDA" else: "Incluir áudio do &NVDA (o NVDA não está aberto)"),
              WS_TABSTOP or BS_AUTOCHECKBOX, ID_NVDA, 0, 12, 278, 520, 30)
  if pidNvda == 0: discard EnableWindow(hNvda, FALSE)
  let lblVol = ctl("STATIC", "&Volume do compartilhamento:", SS_LEFT, ID_NADA, 0, 12, 318, 520, 24)
  hVolume = ctl("COMBOBOX", "", WS_TABSTOP or CBS_DROPDOWNLIST or WS_VSCROLL, ID_VOLUME, 0, 12, 344, 200, 300)
  let bOk = ctl("BUTTON", "OK", WS_TABSTOP or BS_DEFPUSHBUTTON, IDOK, 0, 12, 388, 255, 40)
  let bCancel = ctl("BUTTON", "Cancelar", WS_TABSTOP or BS_PUSHBUTTON, IDCANCEL, 0, 277, 388, 255, 40)
  for h in [lblLista, hLista, bAtualizar, hNvda, lblVol, hVolume, bOk, bCancel]: setFont(h, hFont)
  var idxPadrao = 0
  for i, v in VOLUMES_COMPARTILHAR:
    var w = utf8ToWchar($v & "%")
    discard SendMessageW(hVolume, CB_ADDSTRING, 0, cast[LPARAM](w[0].addr))
    if v == VOLUME_COMPARTILHAR_PADRAO: idxPadrao = i
  discard SendMessageW(hVolume, CB_SETCURSEL, idxPadrao.WPARAM, 0)
  preencherLista()   # NVDA desmarcado por padrão

  discard EnableWindow(pai, FALSE)
  discard ShowWindow(hDlg, SW_SHOW)
  discard SetForegroundWindow(hDlg)
  discard SetFocus(hLista)
  falar("Compartilhar áudio da área de trabalho. Escolha o aplicativo e confirme com Enter. " &
        $fontes.len & (if fontes.len == 1: " aplicativo na lista." else: " aplicativos na lista."), false)

  var m: MSG
  try:
    while not fim:
      let got = GetMessage(m.addr, 0, 0, 0)
      if got <= 0:
        if got == 0: PostQuitMessage(m.wParam.int32)
        break
      if m.message == WM_KEYDOWN and m.wParam == VK_F5 and (m.hwnd == hDlg or IsChild(hDlg, m.hwnd) != 0):
        discard SendMessageW(hDlg, WM_COMMAND, ID_ATUALIZAR, 0)
        continue
      if IsDialogMessage(hDlg, m.addr) == 0:
        discard TranslateMessage(m.addr)
        discard DispatchMessage(m.addr)
  except Exception:
    registrarExcecao("Erro no laço do diálogo de compartilhar áudio")
    confirmou = false

  if confirmou:
    let i = SendMessageW(hLista, LB_GETCURSEL, 0, 0).int
    let iv = SendMessageW(hVolume, CB_GETCURSEL, 0, 0).int
    result = EscolhaCompartilhamento(ok: true, pid: fontes[i].pid, nome: fontes[i].nome,
      pidLeitor: (if pidNvda != 0 and SendMessageW(hNvda, BM_GETCHECK, 0, 0) == BST_CHECKED: pidNvda else: 0),
      volume: (if iv >= 0 and iv < VOLUMES_COMPARTILHAR.len: VOLUMES_COMPARTILHAR[iv] else: VOLUME_COMPARTILHAR_PADRAO))
  # sempre reabilita a janela da ligação, mesmo depois de um erro
  discard EnableWindow(pai, TRUE)
  discard DestroyWindow(hDlg)
  hDlg = 0
  discard SetForegroundWindow(pai)

proc fecharCompartilhamentoAberto*() =
  ## A ligação acabou com o diálogo aberto: fecha como cancelado.
  if hDlg != 0: fim = true
