## The Settings window, opened from the main menu: the tabs, OK and Cancel. Each page is a module (settings_*.nim)
## that creates its controls, answers its commands and knows how to undo what was changed.
##
## The window has its own class and message loop and a fixed size, so the layout is done once. Changes apply at once;
## Cancel and Esc put back what each page had when the window opened.

import winim/lean
import accessibility, i18n, settings_controls, theme, winutil
from transcription_choices import iniciarTranscricao
from sounds import pararPrevia
import settings_about, settings_devices, settings_general, settings_media, settings_shortcuts, settings_sounds,
  settings_transcription
from shortcut_rules import Shortcuts

const
  CLASSE = "LitZapConfiguracoesClass"
  FOOTER_HEIGHT = 44   ## strip at the end of the window with OK and Cancel, outside the tabs
  WINDOW_HEIGHT = 620 + FOOTER_HEIGHT
  FOOTER_BUTTON_WIDTH = 90
  ID_TAB = 1
  ID_BTN_OK = 700
  ID_BTN_CANCELAR = 701
  N_ABAS = 7
  ABA_GERAL = 0
  ABA_SONS = 1
  ABA_DISPOSITIVOS = 2
  ABA_MIDIA = 3
  ABA_ATALHOS = 4
  ABA_TRANSCRICAO = 5
  ABA_SOBRE = 6
  # Tab control (SysTabControl32): winim/lean has no commctrl.nim.
  TABM_INSERIR = 0x133E   # TCM_INSERTITEMW
  TABM_TEXTO   = 0x133F   # TCM_SETITEMW
  TABM_LER_SEL = 0x130B   # TCM_GETCURSEL
  TABM_DEF_SEL = 0x130C   # TCM_SETCURSEL
  TABN_MUDOU   = -551'i32 # TCN_SELCHANGE

type
  ItemAba = object   # TCITEMW
    mask: UINT
    dwState: DWORD
    dwStateMask: DWORD
    pszText: pointer
    cchTextMax: int32
    iImage: int32
    lParam: LPARAM

proc initCommonControls() {.stdcall, dynlib: "comctl32", importc: "InitCommonControls".}

var
  classeRegistrada = false
  hwndTabs, hwndBtnOk, hwndBtnCancelar: HWND
  paginas: array[N_ABAS, seq[HWND]]
  snapshot: tuple[general: GeneralSnapshot, sounds: SoundsSnapshot, devices: DevicesSnapshot, media: MediaSnapshot,
                  shortcuts: Shortcuts]

proc nomesAbas(): array[N_ABAS, string] =
  [t("Geral", "General", "General"),
   t("Sons do programa", "Program sounds", "Sonidos del programa"),
   t("Dispositivos de som", "Sound devices", "Dispositivos de sonido"),
   t("Mídia", "Media", "Multimedia"),
   t("Atalhos", "Shortcuts", "Atajos"),
   t("Transcrições", "Transcripts", "Transcripciones"),
   t("Sobre", "About", "Acerca de")]

proc aplicarTextosConfiguracoes() =
  if settingsWindow == 0: return
  setWinText(settingsWindow, t("Configurações", "Settings", "Ajustes"))
  setWinText(hwndTabs, t("Categorias de configuração", "Settings categories", "Categorías de ajustes"))
  for i, nome in nomesAbas():
    var w = utf8ToWchar(nome)
    var item: ItemAba
    item.mask = 0x0001   # TCIF_TEXT
    item.pszText = cast[pointer](w[0].addr)
    discard SendMessageW(hwndTabs, TABM_TEXTO, i.WPARAM, cast[LPARAM](item.addr))
  applyGroupTexts()
  settings_general.applyTexts()
  settings_sounds.applyTexts()
  settings_devices.applyTexts()
  settings_media.applyTexts()
  settings_shortcuts.applyTexts()
  settings_transcription.applyTexts()
  settings_about.applyTexts()
  setWinText(hwndBtnCancelar, t("Cancelar", "Cancel", "Cancelar"))
  darTeclas(settingsWindow)

proc centralizar(hwnd, hOwner: HWND, w, h: int) =
  var rc: RECT
  if hOwner != 0 and GetWindowRect(hOwner, rc.addr) != 0:
    let cx = (rc.left + rc.right) div 2
    let cy = (rc.top + rc.bottom) div 2
    discard SetWindowPos(hwnd, 0, (cx - w div 2).int32, (cy - h div 2).int32,
                          w.int32, h.int32, SWP_NOZORDER)
  else:
    discard SetWindowPos(hwnd, 0, 200, 200, w.int32, h.int32, SWP_NOZORDER)

proc mostrarAba(indice: int) =
  for i, pagina in paginas:
    let visivel = i == indice
    for h in pagina:
      discard ShowWindow(h, if visivel: SW_SHOW else: SW_HIDE)
  showChoices(indice == ABA_TRANSCRICAO)
  if indice == ABA_DISPOSITIVOS: settings_devices.listOnce()
  if indice != ABA_ATALHOS: settings_shortcuts.stopCapture()
  if indice != ABA_SONS:
    pararPrevia()
    hideFilePicker()
  darTeclas(settingsWindow)   # Alt+letra de cada controle da aba

proc avancarAba(passo: int) =
  ## Ctrl+Tab (passo 1) e Ctrl+Shift+Tab (passo -1) trocam a categoria sem depender das setas.
  if hwndTabs == 0: return
  let atual = SendMessageW(hwndTabs, TABM_LER_SEL, 0, 0).int
  let prox = (atual + passo + N_ABAS) mod N_ABAS
  let jaNaFaixa = GetFocus() == hwndTabs
  discard SendMessageW(hwndTabs, TABM_DEF_SEL, prox.WPARAM, 0)
  mostrarAba(prox)
  # Com leitor, o foco na faixa faz o NVDA ou o JAWS dizerem o nome. A voz do app só entra se o foco já estava lá,
  # e não com o NVDA, que diz a guia também nesse caso.
  if not jaNaFaixa: discard SetFocus(hwndTabs)
  if not leitorDeTelaAtivo() or (jaNaFaixa and not nvdaAtivo()): falar(nomesAbas()[prox] & ".")

proc layout(hwnd: HWND) =
  var rc: RECT
  discard GetClientRect(hwnd, rc.addr)
  let w = (rc.right - rc.left).int
  let h = (rc.bottom - rc.top).int
  discard SetWindowPos(hwndTabs, 0, 8, 8, (w - 16).int32, TAB_STRIP_HEIGHT.int32, SWP_NOZORDER)
  # Rodapé: sempre no fim da janela, fora das abas (criado antes do primeiro WM_SIZE, ver criarControles).
  if hwndBtnOk != 0:
    let yBotoes = h - FOOTER_HEIGHT + 8
    discard SetWindowPos(hwndBtnCancelar, 0, (w - 16 - FOOTER_BUTTON_WIDTH).int32, yBotoes.int32,
      FOOTER_BUTTON_WIDTH.int32, 28, SWP_NOZORDER)
    discard SetWindowPos(hwndBtnOk, 0,
      (w - 16 - FOOTER_BUTTON_WIDTH * 2 - 12).int32, yBotoes.int32,
      FOOTER_BUTTON_WIDTH.int32, 28, SWP_NOZORDER)

proc cancelChanges() =
  settings_general.restore(snapshot.general)
  settings_sounds.restore(snapshot.sounds)
  settings_devices.restore(snapshot.devices)
  settings_media.restore(snapshot.media)
  settings_shortcuts.restore(snapshot.shortcuts)
  settings_transcription.undo()

proc tratarComandoRodape(id, code: int) =
  case id
  of ID_BTN_OK:
    if code == BN_CLICKED:
      downloadPendingQuality()
      discard PostMessageW(settingsWindow, WM_CLOSE, 0, 0)
  of ID_BTN_CANCELAR, IDCANCEL:   # IDCANCEL: o Esc, que o IsDialogMessage transforma nisto
    if code == BN_CLICKED:
      cancelChanges()
      discard PostMessageW(settingsWindow, WM_CLOSE, 0, 0)
  else: discard

proc WndProcConfiguracoes(hwnd: HWND, msg: UINT, wParam: WPARAM, lParam: LPARAM): LRESULT {.stdcall.} =
  case msg
  of WM_NOTIFY:
    let nm = cast[ptr NMHDR](lParam)
    if nm != nil and nm.hwndFrom == hwndTabs and cast[int32](nm.code) == TABN_MUDOU:
      mostrarAba(SendMessageW(hwndTabs, TABM_LER_SEL, 0, 0).int)
      return 0
    if settings_media.handleNotify(lParam): return 0
    return DefWindowProc(hwnd, msg, wParam, lParam)
  of WM_COMMAND:
    let id = (wParam and 0xFFFF).int
    let code = ((wParam shr 16) and 0xFFFF).int
    settings_general.handleCommand(id, code)
    settings_sounds.handleCommand(id, code)
    settings_devices.handleCommand(id, code)
    settings_media.handleCommand(id, code)
    settings_shortcuts.handleCommand(id, code)
    settings_transcription.handleCommand(id, code)
    settings_about.handleCommand(id, code)
    tratarComandoRodape(id, code)
    return 0
  of WM_HSCROLL:
    # SB_THUMBTRACK dispara a cada pixel arrastado — só grava em disco quando o arraste termina
    # (SB_ENDSCROLL) ou num clique/seta isolado, senão sounds.cfg seria regravado dezenas de vezes por
    # segundo durante o arraste.
    let codigo = (wParam and 0xFFFF).int
    if codigo != SB_THUMBTRACK: handleScroll(cast[HWND](lParam))
    return 0
  of WM_TIMER:
    handleTimer(wParam.int)
    return 0
  of WM_CTLCOLORSTATIC:
    return cast[LRESULT](theme.tratarCorControle(cast[HDC](wParam), deEdicao = false))
  of WM_CTLCOLOREDIT, WM_CTLCOLORLISTBOX:
    return cast[LRESULT](theme.tratarCorControle(cast[HDC](wParam), deEdicao = true))
  of WM_NEXTDLGCTL:
    focusNextControl(hwnd, wParam, lParam)
    return 0
  of WM_SIZE:
    layout(hwnd)
    return 0
  of WM_KEYDOWN:
    if wParam == VK_ESCAPE:
      # Esc equivale a Cancelar (convenção padrão de diálogo): desfaz o que foi mudado nesta sessão.
      cancelChanges()
      discard PostMessageW(hwnd, WM_CLOSE, 0, 0)
      return 0
    return DefWindowProc(hwnd, msg, wParam, lParam)
  of WM_ACTIVATE:
    if (wParam and 0xFFFF) == WA_INACTIVE: settings_shortcuts.stopCapture()
    return DefWindowProc(hwnd, msg, wParam, lParam)
  of WM_CLOSE:
    # The owner first: with it still disabled, Windows gives the focus to another program and LiteZapp goes behind it.
    let owner = GetWindow(hwnd, GW_OWNER)
    if owner != 0: discard EnableWindow(owner, TRUE)
    discard DestroyWindow(hwnd)
    return 0
  of WM_DESTROY:
    settings_shortcuts.stopCapture()
    pararPrevia()      # fechar a janela cala o som que estava sendo ouvido
    stopMicTest()   # não deixa o microfone aberto nem o timer rodando além da janela
    theme.removerJanela(hwnd)
    settingsWindow = 0   # o loop em abrirConfiguracoes já sai sozinho ao ver isto (if settingsWindow == 0: break).
                  # NUNCA chamar PostQuitMessage aqui: esse loop é aninhado dentro do loop do app
                  # principal (mesma thread) — um WM_QUIT postado e não consumido antes do break acima
                  # fica pendente na fila e é entregue ao loop principal na próxima vez que ele chamar
                  # GetMessageW, fechando o LiteZapp inteiro assim que as Configurações são fechadas.
    return 0
  else:
    return DefWindowProc(hwnd, msg, wParam, lParam)

proc registrarClasse(hInst: HINSTANCE) =
  if classeRegistrada: return
  var wc: WNDCLASSEX
  wc.cbSize = sizeof(wc).UINT
  wc.lpfnWndProc = WndProcConfiguracoes
  wc.hInstance = hInst
  wc.hCursor = LoadCursor(0, IDC_ARROW)
  wc.lpszClassName = CLASSE
  discard RegisterClassEx(wc.addr)
  classeRegistrada = true

proc criarControles(hwnd: HWND, hInst: HINSTANCE, hFont: HFONT) =
  initCommonControls()
  hwndTabs = CreateWindowExW(0, "SysTabControl32", "", WS_CHILD or WS_VISIBLE or WS_TABSTOP,
    0, 0, 0, 0, hwnd, cast[HMENU](ID_TAB), hInst, nil)
  for i, nomeAba in nomesAbas():
    var w = utf8ToWchar(nomeAba)
    var item: ItemAba
    item.mask = 0x0001   # TCIF_TEXT
    item.pszText = cast[pointer](w[0].addr)
    discard SendMessageW(hwndTabs, TABM_INSERIR, i.WPARAM, cast[LPARAM](item.addr))

  paginas[ABA_GERAL] = settings_general.createPage(hInst, hwnd)
  paginas[ABA_SONS] = settings_sounds.createPage(hInst, hwnd)
  paginas[ABA_DISPOSITIVOS] = settings_devices.createPage(hInst, hwnd)
  paginas[ABA_MIDIA] = createMediaPage(hInst, hwnd)
  paginas[ABA_ATALHOS] = settings_shortcuts.createPage(hInst, hwnd)
  paginas[ABA_TRANSCRICAO] = settings_transcription.createPage(hInst, hwnd)
  paginas[ABA_SOBRE] = settings_about.createPage(hInst, hwnd)

  # Rodapé: fora de `paginas`, então fica visível em qualquer aba (mostrarAba não os esconde).
  hwndBtnOk = CreateWindowW("BUTTON", "OK", WS_CHILD or WS_VISIBLE or WS_TABSTOP or WS_GROUP or BS_DEFPUSHBUTTON,
    0, 0, FOOTER_BUTTON_WIDTH.int32, 28, hwnd, cast[HMENU](ID_BTN_OK), hInst, nil)
  hwndBtnCancelar = CreateWindowW("BUTTON", t("Cancelar", "Cancel", "Cancelar"), WS_CHILD or WS_VISIBLE or WS_TABSTOP or BS_PUSHBUTTON,
    0, 0, FOOTER_BUTTON_WIDTH.int32, 28, hwnd, cast[HMENU](ID_BTN_CANCELAR), hInst, nil)

  mostrarAba(ABA_GERAL)
  setFont(hwndTabs, hFont)
  for pagina in paginas:
    for h in pagina: setFont(h, hFont)
  setFont(hwndBtnOk, hFont)
  setFont(hwndBtnCancelar, hFont)
  for h in settings_sounds.extraControls() & settings_transcription.extraControls(): setFont(h, hFont)
  settings_general.loadValues()
  settings_sounds.loadValues()
  settings_media.loadValues()
  aplicarTextosConfiguracoes()   # also loads the values of the Transcripts page

proc refreshAfterDefaults() {.nimcall.} =
  useSystemDevices()
  settings_media.loadValues()

afterDefaults = refreshAfterDefaults

proc abrirConfiguracoes*(hwndOwner: HWND, hFont: HFONT) =
  if settingsWindow != 0:
    discard SetForegroundWindow(settingsWindow)
    return
  let hInst = cast[HINSTANCE](GetModuleHandle(nil))
  registrarClasse(hInst)
  iniciarTranscricao(hwndOwner)   # lê a transcrição salva e guarda a cópia para o Cancelar
  settingsWindow = CreateWindowExW(WS_EX_DLGMODALFRAME, CLASSE, t("Configurações", "Settings", "Ajustes"),
    WS_POPUP or WS_CAPTION or WS_SYSMENU,
    0, 0, WINDOW_WIDTH, WINDOW_HEIGHT, hwndOwner, 0, hInst, nil)
  if settingsWindow == 0: return
  criarControles(settingsWindow, hInst, hFont)
  layout(settingsWindow)   # WM_SIZE já disparou antes dos controles existirem (durante o CreateWindowExW)
  theme.aplicarFundoJanela(settingsWindow)
  centralizar(settingsWindow, hwndOwner, WINDOW_WIDTH, WINDOW_HEIGHT)
  # Taken after criarControles loaded everything from the disk.
  snapshot = (settings_general.takeSnapshot(), settings_sounds.takeSnapshot(), settings_devices.takeSnapshot(),
              settings_media.takeSnapshot(), settings_shortcuts.takeSnapshot())
  if hwndOwner != 0: discard EnableWindow(hwndOwner, FALSE)
  discard ShowWindow(settingsWindow, SW_SHOW)
  discard SetFocus(hwndTabs)

  var msg: MSG
  while nextModalMessage(msg):
    if settings_shortcuts.handleKey(msg): continue
    if msg.message == WM_KEYDOWN and msg.wParam == VK_TAB and
       (GetKeyState(VK_CONTROL) and 0x8000) != 0 and (GetKeyState(VK_MENU) and 0x8000) == 0 and
       (msg.lParam and (1 shl 30)) == 0:
      let passo = if (GetKeyState(VK_SHIFT) and 0x8000) != 0: -1 else: 1
      avancarAba(passo)
      continue
    if settingsWindow == 0 or IsDialogMessage(settingsWindow, msg.addr) == 0:
      discard TranslateMessage(msg.addr)
      discard DispatchMessageW(msg.addr)
    if settingsWindow == 0: break

  if hwndOwner != 0:
    discard EnableWindow(hwndOwner, TRUE)
    discard SetForegroundWindow(hwndOwner)
    discard SetFocus(hwndOwner)

aoMudarIdioma(aplicarTextosConfiguracoes)
