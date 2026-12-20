## LiteZapp — execução em segundo plano: ícone na bandeja, instância única, esconder/mostrar a janela,
## regra de quando avisar uma mensagem e o aviso (notificação do Windows).
## Não depende do wppapi: a main.nim liga os dois. Só a thread da interface usa este módulo.
import winim/lean
import std/strutils
import app_data, app_log, i18n
from winutil import darTeclasMenu

const
  WM_BANDEJA*         = WM_APP + 100   ## o ícone da bandeja manda esta mensagem para a janela principal
  WM_ABRIR_INSTANCIA* = WM_APP + 101   ## outra cópia do programa pede para esta reaparecer
  WM_ABRIR_LINK*      = WM_APP + 110   ## abrir o link do WhatsApp guardado (linha de comando ou outra cópia)
  WM_CLOSE_ACCOUNT*   = WM_APP + 112   ## another copy of the program asks this one to close; wParam is one of CLOSE_*
  CLOSE_ASK*          = WPARAM(0)      ## only whether it can: answers CLOSE_ACCEPTED or CLOSE_IN_CALL
  CLOSE_NOW*          = WPARAM(1)
  CLOSE_ALL*          = WPARAM(2)      ## from its own menu, with the question of always
  CLOSE_ACCEPTED*     = LRESULT(1)
  CLOSE_IN_CALL*      = LRESULT(2)
  COPIA_LINK*         = 0x4C5A4C4B     ## WM_COPYDATA.dwData: o texto é um link do WhatsApp (UTF-8)

  CLASSE_JANELA = "ZapAcessivelClass"  ## the first account; the others have their number after it
  NOME_MUTEX    = "Local\\LiteZapp.InstanciaUnica"
  ID_BANDEJA    = 1
  ID_MENU_ABRIR = 1
  ID_MENU_FECHAR = 2
  ID_ATALHO_MOSTRAR* = 9201        ## RegisterHotKey na janela principal (9100 fica com a janela de ligação)
  MOD_SEMREPETIR_MOSTRAR = 0x4000  ## MOD_NOREPEAT: segurar a tecla não dispara de novo

  # Valores do Shell_NotifyIcon (definidos aqui para não depender de módulo extra do winim)
  BAND_ADD = 0
  BAND_MODIFY = 1
  BAND_DELETE = 2
  BAND_F_MENSAGEM = 0x01
  BAND_F_ICONE = 0x02
  BAND_F_DICA = 0x04
  BAND_F_AVISO = 0x10
  BAND_AVISO_INFO = 0x01
  BAND_AVISO_SEM_SOM = 0x10            ## o som é do sounds.nim, o Windows não toca o dele
  BAND_CLIQUE_AVISO = 0x405            ## NIN_BALLOONUSERCLICK

type
  AcaoBandeja* = enum
    abNenhuma, abAbrir, abFechar

  DadosBandeja = object                ## NOTIFYICONDATAW (mesmo layout do Windows)
    cbSize: DWORD
    hWnd: HWND
    uID: UINT
    uFlags: UINT
    uCallbackMessage: UINT
    hIcon: HICON
    szTip: array[128, uint16]
    dwState: DWORD
    dwStateMask: DWORD
    szInfo: array[256, uint16]
    uTimeout: UINT
    szInfoTitle: array[64, uint16]
    dwInfoFlags: DWORD
    guidItem: array[16, byte]
    hBalloonIcon: HICON

  NotifyIconId = object                ## NOTIFYICONIDENTIFIER (para localizar o ícone via teclado/Aplicações)
    cbSize: DWORD
    hWnd: HWND
    uID: UINT
    guidItem: array[16, byte]

var
  escondido*: bool = false             ## janela escondida na bandeja
  bandejaOk = false                    ## o ícone existe (só então é seguro esconder a janela)
  hwndBandeja: HWND = 0
  dicaBandeja = "LiteZapp"              ## texto ao passar o mouse sobre o ícone (estado da conexão)
  msgBandejaRecriada: UINT = 0         ## "TaskbarCreated": o Explorer reiniciou e o ícone sumiu
  mutexInstancia: HANDLE = 0
  menuAberto = false

proc shellNotify(acao: DWORD, d: ptr DadosBandeja): WINBOOL
  {.stdcall, dynlib: "shell32", importc: "Shell_NotifyIconW".}

proc shellNotifyRect(id: ptr NotifyIconId, rc: ptr RECT): HRESULT
  {.stdcall, dynlib: "shell32", importc: "Shell_NotifyIconGetRect".}

# ---- Texto seguro para dentro dos arrays do Windows ---------------------------------------------

proc copiarTexto(destino: pointer, capacidade: int, s: string) =
  ## Copia `s` (UTF-8) para um array de WCHAR com `capacidade` posições, sempre terminado em zero.
  ## Corta antes de estourar (sem partir um caractere ao meio): nunca escreve fora do array.
  let dst = cast[ptr UncheckedArray[uint16]](destino)
  dst[0] = 0
  if s.len == 0 or capacidade < 2: return
  var n = min(s.len, capacidade - 1)
  while n > 0 and n < s.len and (s[n].ord and 0xC0) == 0x80: dec n
  if n == 0: return
  let r = MultiByteToWideChar(CP_UTF8, 0, s.cstring, n.int32, cast[LPWSTR](destino), (capacidade - 1).int32).int
  dst[if r > 0 and r < capacidade: r else: 0] = 0

proc limpa(s: string): string =
  ## Sem quebras de linha nem caracteres de controle (o aviso é uma linha só).
  result = newStringOfCap(s.len)
  for c in s:
    result.add(if c.ord < 32: ' ' else: c)
  result = result.strip()

# ---- Ícone da bandeja ---------------------------------------------------------------------------

proc dadosBase(hwnd: HWND): DadosBandeja =
  result.cbSize = sizeof(DadosBandeja).DWORD
  result.hWnd = hwnd
  result.uID = ID_BANDEJA.UINT

proc adicionarBandeja(hwnd: HWND): bool =
  try:
    var d = dadosBase(hwnd)
    d.uFlags = (BAND_F_MENSAGEM or BAND_F_ICONE or BAND_F_DICA).UINT
    d.uCallbackMessage = WM_BANDEJA.UINT
    d.hIcon = LoadIcon(0, IDI_APPLICATION)
    copiarTexto(addr d.szTip, 128, dicaBandeja)
    result = shellNotify(BAND_ADD.DWORD, addr d) != 0
  except Exception:
    registrarExcecao("Erro ao criar o ícone da bandeja")
    result = false

proc registrarBandeja*(hwnd: HWND): bool =
  ## Cria o ícone. Chamar depois de criar a janela principal. false = sem ícone: o programa então
  ## continua fechando normalmente (nunca esconde a janela sem ter por onde reabri-la).
  hwndBandeja = hwnd
  msgBandejaRecriada = RegisterWindowMessageW("TaskbarCreated")
  bandejaOk = adicionarBandeja(hwnd)
  if not bandejaOk: escreverLog("BANDEJA: não foi possível criar o ícone")
  bandejaOk

proc definirDicaBandeja*(texto: string) =
  ## Troca o texto do ícone da bandeja (ex.: "liteZapp Conectado"); vale também se o ícone for recriado.
  if texto == dicaBandeja: return
  dicaBandeja = texto
  if not bandejaOk: return
  try:
    var d = dadosBase(hwndBandeja)
    d.uFlags = BAND_F_DICA.UINT
    copiarTexto(addr d.szTip, 128, texto)
    discard shellNotify(BAND_MODIFY.DWORD, addr d)
  except Exception:
    registrarExcecao("Erro ao atualizar o texto da bandeja")

proc ehTaskbarCriada*(msg: UINT): bool =
  msgBandejaRecriada != 0 and msg == msgBandejaRecriada

proc recriarBandeja*(hwnd: HWND) =
  ## O Explorer reiniciou (ou ainda não estava pronto na abertura): o ícone precisa ser posto de novo.
  bandejaOk = adicionarBandeja(hwnd)

proc removerBandeja*(hwnd: HWND) =
  if not bandejaOk: return
  try:
    var d = dadosBase(hwnd)
    discard shellNotify(BAND_DELETE.DWORD, addr d)
  except Exception:
    registrarExcecao("Erro ao remover o ícone da bandeja")
  bandejaOk = false

proc posicaoMenuBandeja(hwnd: HWND): POINT =
  var nii = NotifyIconId(cbSize: sizeof(NotifyIconId).DWORD, hWnd: hwnd, uID: ID_BANDEJA.UINT)
  var rc: RECT
  if shellNotifyRect(addr nii, addr rc) == 0:
    result.x = (rc.left + rc.right) div 2
    result.y = (rc.top + rc.bottom) div 2
  else:
    discard GetCursorPos(addr result)

proc trazerParaFrente(alvo: HWND) =
  ## O menu da bandeja só abre (e só fecha ao clicar fora) se a janela dona estiver em primeiro plano. Com a
  ## janela escondida na bandeja o Windows às vezes nega o SetForegroundWindow: ligando-se por um instante à
  ## thread da janela que está em primeiro plano, o pedido é aceito.
  let fg = GetForegroundWindow()
  if fg == alvo: return
  let tEu = GetCurrentThreadId()
  let tFg = if fg != 0: GetWindowThreadProcessId(fg, nil) else: 0.DWORD
  if tFg != 0 and tFg != tEu and AttachThreadInput(tEu, tFg, TRUE) != 0:
    discard SetForegroundWindow(alvo)
    discard AttachThreadInput(tEu, tFg, FALSE)
  else:
    discard SetForegroundWindow(alvo)

proc menuBandeja(hwnd: HWND): AcaoBandeja =
  ## Menu do ícone (botão direito ou tecla Aplicativo): Abrir / Fechar aplicativo.
  result = abNenhuma
  if menuAberto:
    # Um menu anterior ficou aberto sem aparecer (foco negado): fecha-o, senão todo pedido seguinte seria
    # ignorado até reiniciar o programa. O próximo clique abre o menu normalmente.
    discard EndMenu()
    return
  let m = CreatePopupMenu()
  if m == 0: return
  menuAberto = true
  try:
    discard AppendMenuW(m, MF_STRING, ID_MENU_ABRIR, t("Abrir", "Open", "Abrir"))
    discard AppendMenuW(m, MF_STRING, ID_MENU_FECHAR, t("Fechar aplicativo", "Close app", "Cerrar aplicación"))
    darTeclasMenu(m)
    let p = posicaoMenuBandeja(hwnd)
    var alvo = if IsWindowEnabled(hwnd) != 0: hwnd else: GetLastActivePopup(hwnd)
    if alvo == 0 or IsWindowEnabled(alvo) == 0: alvo = hwnd
    trazerParaFrente(alvo)                # sem isto o menu pode não aparecer nem fechar ao clicar fora
    let cmd = TrackPopupMenu(m, TPM_RETURNCMD or TPM_RIGHTBUTTON, p.x, p.y, 0, alvo, nil).int
    discard PostMessageW(alvo, WM_NULL, 0, 0)
    if cmd == ID_MENU_ABRIR: result = abAbrir
    elif cmd == ID_MENU_FECHAR: result = abFechar
  except Exception:
    registrarExcecao("Erro no menu da bandeja")
  menuAberto = false
  discard DestroyMenu(m)

proc tratarBandeja*(hwnd: HWND, lParam: LPARAM): AcaoBandeja =
  ## Chamar no WM_BANDEJA. Devolve o que a janela principal deve fazer.
  case (lParam and 0xFFFF).int
  of WM_LBUTTONUP, WM_LBUTTONDBLCLK, BAND_CLIQUE_AVISO: abAbrir
  of WM_RBUTTONUP, WM_CONTEXTMENU: menuBandeja(hwnd)
  else: abNenhuma

# ---- Esconder / mostrar a janela ----------------------------------------------------------------

proc ocultarJanela*(hwnd: HWND): bool =
  ## Esconde a janela (o programa segue rodando). true se escondeu; false se não há ícone na bandeja.
  if not bandejaOk: return false
  discard ShowWindow(hwnd, SW_HIDE)
  escondido = true
  true

proc aplicarAtalhoMostrar*(mods, tecla: int): bool =
  ## Registra (ou tira) o atalho global que pede para a janela principal voltar.
  ## true se ficou como pedido. false se o Windows recusou a combinação (já usada por outro programa).
  ## Sem janela ainda, não grava nada e devolve true: a main registra de novo depois de criar a bandeja.
  if hwndBandeja == 0: return true
  discard UnregisterHotKey(hwndBandeja, ID_ATALHO_MOSTRAR.int32)
  if tecla <= 0: return true
  RegisterHotKey(hwndBandeja, ID_ATALHO_MOSTRAR.int32,
    (mods or MOD_SEMREPETIR_MOSTRAR).UINT, tecla.UINT) != 0

proc atalhoMostrarDisparado*(id: int): bool =
  id == ID_ATALHO_MOSTRAR

proc mostrarJanela*(hwnd: HWND) =
  ## Traz a janela de volta, em primeiro plano (sem fixá-la acima das outras).
  escondido = false
  if IsIconic(hwnd) != 0: discard ShowWindow(hwnd, SW_RESTORE)
  else: discard ShowWindow(hwnd, SW_SHOW)
  let fg = GetForegroundWindow()
  let tFg = if fg != 0: GetWindowThreadProcessId(fg, nil) else: 0
  let tMeu = GetCurrentThreadId()
  let anexou = tFg != 0 and tFg != tMeu and AttachThreadInput(tFg, tMeu, TRUE) != 0
  discard BringWindowToTop(hwnd)
  discard SetForegroundWindow(hwnd)
  if anexou: discard AttachThreadInput(tFg, tMeu, FALSE)

# ---- Instância única ----------------------------------------------------------------------------

proc windowClass*(number = accountNumber): string =
  ## Each account has its own, so that one copy of the program finds the window of another.
  if number <= 1: CLASSE_JANELA else: CLASSE_JANELA & "." & $number

proc accountWindow*(number: int): HWND =
  ## Main window of an open account, also when it is in the tray. 0 = not open.
  let name = newWideCString(windowClass(number))
  FindWindowW(cast[LPCWSTR](name[0].addr), nil)

proc showAccountWindow*(number: int): bool =
  ## False = that account is not open.
  let window = accountWindow(number)
  if window == 0: return false
  discard AllowSetForegroundWindow(ASFW_ANY)
  PostMessageW(window, WM_ABRIR_INSTANCIA, 0, 0) != 0

type EstadoEstrangulamento = object
  versao, mascara, estado: uint32

proc semEstrangulamentoEmSegundoPlano*() =
  ## Windows 10/11 (EcoQoS) reduz a CPU e atrasa os timers de programas em segundo plano: na bandeja, as
  ## mensagens e o toque da ligação chegariam atrasados. Pede ao Windows para não fazer isso com o LiteZapp.
  ## SetProcessInformation é procurada em tempo de execução: em Windows antigos simplesmente não faz nada.
  type FnSetInfo = proc(h: HANDLE, classe: int32, info: pointer, tam: DWORD): WINBOOL {.stdcall.}
  let k = GetModuleHandleW("kernel32.dll")
  if k == 0: return
  let f = cast[FnSetInfo](GetProcAddress(k, "SetProcessInformation"))
  if f == nil: return
  const
    PROCESS_POWER_THROTTLING = 4'i32
    VELOCIDADE = 0x1'u32                  ## PROCESS_POWER_THROTTLING_EXECUTION_SPEED
    RESOLUCAO_TIMER = 0x4'u32             ## PROCESS_POWER_THROTTLING_IGNORE_TIMER_RESOLUTION
  var st = EstadoEstrangulamento(versao: 1, mascara: VELOCIDADE or RESOLUCAO_TIMER, estado: 0)   # 0 = desligado
  discard f(GetCurrentProcess(), PROCESS_POWER_THROTTLING, addr st, DWORD(sizeof(st)))

proc entregarLinkAOutraCopia(h: HWND, link: string): bool =
  ## Manda o link à cópia que já roda (WM_COPYDATA, até 3 s). Ela reaparece e abre o link.
  var cds = COPYDATASTRUCT(dwData: ULONG_PTR(COPIA_LINK), cbData: DWORD(link.len),
                           lpData: (if link.len > 0: cast[PVOID](link[0].unsafeAddr) else: nil))
  var res: DWORD_PTR
  discard AllowSetForegroundWindow(ASFW_ANY)   # deixa a outra cópia vir para a frente
  SendMessageTimeoutW(h, WM_COPYDATA, 0, cast[LPARAM](addr cds), SMTO_ABORTIFHUNG, 3000, addr res) != 0 and res == 1

proc instanciaUnica*(link = "", quiet = false): bool =
  ## Chamar no começo do programa. false = já existe outra cópia rodando (talvez escondida na bandeja):
  ## ela foi chamada para reaparecer e esta deve encerrar.
  ## `link`: link do WhatsApp recebido na linha de comando (protocolo "whatsapp:"); vai para a cópia que já roda.
  ## `quiet`: this copy was opened in the background, so the other one does not come to the front.
  let mutexName = newWideCString(if accountNumber <= 1: NOME_MUTEX else: NOME_MUTEX & "." & $accountNumber)
  mutexInstancia = CreateMutexW(nil, TRUE, cast[LPCWSTR](mutexName[0].addr))
  if mutexInstancia == 0: return true                        # sem mutex não dá para saber: segue
  if GetLastError() != ERROR_ALREADY_EXISTS: return true
  # Without a window, the other copy is still opening or closing. Two of them must never use the same session.
  for attempt in 1 .. 60:
    let h = accountWindow(accountNumber)
    if h != 0:
      if quiet: return false
      if link.len == 0 or not entregarLinkAOutraCopia(h, link):
        discard PostMessageW(h, WM_ABRIR_INSTANCIA, 0, 0)
      return false
    if WaitForSingleObject(mutexInstancia, 500) in [WAIT_OBJECT_0.DWORD, WAIT_ABANDONED.DWORD]: return true
  false

# ---- Avisos de mensagem -------------------------------------------------------------------------

proc deveNotificar*(chatDaMsg, chatAberto: string, janelaEmUso: bool): bool =
  ## Regra única de "avisa ou não" (igual ao WhatsApp): só fica em silêncio a mensagem da conversa que
  ## está aberta com a janela em uso. Qualquer outra conversa, ou a janela em outro programa / na
  ## bandeja, avisa.
  not (janelaEmUso and chatAberto.len > 0 and chatDaMsg == chatAberto)

proc comecaComAcao(nome, texto: string): bool =
  ## "Fulano respondeu/mencionou/reagiu ..." no idioma da interface (as frases vêm de mentions.nim).
  for acao in [t(" respondeu ", " replied ", " respondió "), t(" mencionou ", " mentioned ", " mencionó "),
               t(" reagiu ", " reacted ", " reaccionó ")]:
    if texto.startsWith(nome & acao): return true
  false

proc corpoDoAviso*(nome, texto: string, grupo: bool): string =
  ## Corpo como no WhatsApp: em grupo "Fulano: texto" / "Fulano mencionou ..."; em conversa individual sem repetir `nome`.
  result = texto
  if not grupo and nome.len > 0:
    if texto.startsWith(nome & ": "):
      return texto[nome.len + 2 .. ^1]
    if comecaComAcao(nome, texto):
      return texto[nome.len + 1 .. ^1]

proc textoFalaAviso*(nome, texto: string, grupo: bool): string =
  ## Texto falado para nova mensagem em outra conversa, sem duplicar o nome em chats individuais.
  if grupo:
    return (if nome.len > 0: nome & ": " & texto else: texto)
  if nome.len > 0 and (texto.startsWith(nome & ": ") or comecaComAcao(nome, texto)):
    return texto
  if nome.len > 0: nome & ": " & texto else: texto

proc mostrarAviso*(titulo, corpo: string): bool =
  ## Notificação do Windows: título = conversa, corpo = mensagem. false se não foi possível mostrar
  ## (quem chamou pode então falar o aviso).
  if not bandejaOk: return false
  try:
    var d = dadosBase(hwndBandeja)
    d.uFlags = BAND_F_AVISO.UINT
    copiarTexto(addr d.szInfoTitle, 64, limpa(titulo))
    copiarTexto(addr d.szInfo, 256, limpa(corpo))
    d.dwInfoFlags = (BAND_AVISO_INFO or BAND_AVISO_SEM_SOM).DWORD
    result = shellNotify(BAND_MODIFY.DWORD, addr d) != 0
    if not result: escreverLog("BANDEJA: aviso não exibido")
  except Exception:
    registrarExcecao("Erro ao mostrar o aviso")
    result = false
