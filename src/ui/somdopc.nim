## LiteZapp — compartilhar o som do PC na ligação (botão "Compartilhar som do PC" da janela da ligação).
##
## Seletor: diálogo modal com a lista de fontes (setas, Enter compartilha, Esc cancela). A primeira é "Todo o som
##   do PC, exceto esta chamada"; depois, os aplicativos com janela ou tocando som (quem toca vem primeiro).
## Captura (utils/somdopc.c): WASAPI loopback por processo do miniaudio, já em 16 kHz mono, entregue direto à DLL
##   pela thread de áudio. A mistura com o microfone, o limiter e a regra do mudo ficam na DLL (litezapp_somdopc.go).
## Fim: pelo botão, ao fim da ligação, ao fechar o LiteZapp, ou sozinho quando o aplicativo escolhido fecha ou o
##   dispositivo para; quem usa (janelachamada.nim) consulta verificarSomPc() no timer da ligação.
import winim/lean
import std/strutils
import neonize_ffi, chamadas, acessibilidade, winutil, registro, i18n

{.compile: "../utils/somdopc.c".}
{.passL: "-lole32".}

const
  CLASSE = "LiteZappSomPc"
  ID_LISTA = 401
  MAX_FONTES = 128
  SOMPC_FALHOU = -1
  SOMPC_GERAL = 1

type
  SomPcFonteC {.bycopy.} = object
    pid: uint32
    tocando: cint
    titulo: array[160, Utf16Char]
    exe: array[64, Utf16Char]

  FimSomPc* = enum
    fspNada          ## continua (ou nem estava ligado)
    fspFonteFechou   ## o aplicativo escolhido foi fechado
    fspParou         ## o dispositivo de captura parou sozinho
    fspSemLigacao    ## a DLL recusou o som: a ligação acabou (o aviso de fim vem pelo evento da ligação)

proc sompcIniciar(pid: cuint, excluir: cint, enviar: FnSomPcEnviar, alca: cint): cint {.importc: "sompc_iniciar", cdecl.}
proc sompcParar() {.importc: "sompc_parar", cdecl.}
proc sompcEstado(): cint {.importc: "sompc_estado", cdecl.}
proc sompcListar(v: ptr SomPcFonteC, max: cint): cint {.importc: "sompc_listar", cdecl.}
proc sompcBuildWindows(): cint {.importc: "sompc_build_windows", cdecl.}

var
  alca: int32                 ## > 0 enquanto compartilha
  fonteAtual: FonteSomPc
  processoFonte: HANDLE       ## para saber quando o aplicativo escolhido fecha
  hDlg, hLista: HWND
  fontes: seq[FonteSomPc]
  separadoAtual = true        ## o seletor aberto lista aplicativos (Windows com loopback por processo)
  fim, confirmou, registrada = false

proc somPcAtivo*(): bool = alca > 0
proc somPcDisponivel*(): bool = neonizeSomPcDisponivel()
proc somPcSeparado*(): bool =
  ## O Windows captura por aplicativo (sem isto, só o som inteiro do alto-falante, com a própria ligação).
  sompcBuildWindows() >= BUILD_MINIMO_SOM_PC_SEPARADO
proc fonteSomPc*(): FonteSomPc = fonteAtual

proc textoC(a: openArray[Utf16Char]): string =
  if a.len == 0 or uint16(a[0]) == 0: "" else: $cast[WideCString](unsafeAddr a[0])

proc listarFontes(): seq[FonteSomPc] =
  ## Primeira: todo o som do PC. Depois os aplicativos (só se o Windows separa por aplicativo).
  result.add FonteSomPc(pid: 0)
  if not somPcSeparado(): return
  var buf = newSeq[SomPcFonteC](MAX_FONTES)
  let n = sompcListar(addr buf[0], cint(MAX_FONTES))
  var apps: seq[FonteSomPc]
  for i in 0 ..< int(n):
    apps.add FonteSomPc(pid: buf[i].pid, tocando: buf[i].tocando != 0,
                        titulo: textoC(buf[i].titulo).strip(), exe: textoC(buf[i].exe))
  ordenarFontesSomPc(apps)
  result.add apps

# ------------------------------------------------------------------------------------------------
# Captura
# ------------------------------------------------------------------------------------------------
proc pararSomPc*() =
  ## Para na hora (sem fala): a thread de áudio termina antes de a DLL soltar a alça.
  sompcParar()
  if alca > 0: neonizeSomPcParar(alca)
  alca = 0
  if processoFonte != 0:
    discard CloseHandle(processoFonte)
    processoFonte = 0

proc iniciarSomPc(callId: string, f: FonteSomPc): string =
  ## Liga a mistura na DLL e abre a captura. Devolve o texto a falar (sucesso ou motivo da falha).
  pararSomPc()
  let h = neonizeSomPcIniciar(callId)
  if h <= 0: return TEXTO_SOM_PC_SEM_AUDIO
  # Todo o som: exclui a árvore do LiteZapp (sem eco da ligação). Aplicativo: inclui só a árvore dele.
  let excluir = f.pid == 0
  let pid = if excluir: GetCurrentProcessId().uint32 else: f.pid
  let modo = sompcIniciar(cuint(pid), cint(ord(excluir)), neonizeSomPcEnvio(), cint(h))
  if modo == SOMPC_FALHOU:
    neonizeSomPcParar(h)
    escreverLog("SOMPC falhou ao capturar (pid " & $pid & ", excluir " & $excluir & ")")
    return TEXTO_SOM_PC_FALHOU
  if modo == SOMPC_GERAL:
    escreverLog("SOMPC loopback por processo indisponível (build " & $sompcBuildWindows() &
                "): usando o loopback comum do alto-falante, que inclui a ligação")
  alca = h
  fonteAtual = f
  if f.pid != 0 and modo != SOMPC_GERAL:
    processoFonte = OpenProcess(SYNCHRONIZE, FALSE, DWORD(f.pid))
  textoSomPcIniciado(f, modo == SOMPC_GERAL)

proc verificarSomPc*(): FimSomPc =
  ## Chamado no timer da ligação. Se a fonte acabou, para tudo e diz o motivo (quem chama fala e atualiza a tela).
  if alca <= 0: return fspNada
  if processoFonte != 0 and WaitForSingleObject(processoFonte, 0) == WAIT_OBJECT_0:
    pararSomPc()
    return fspFonteFechou
  case sompcEstado()
  of 0: fspNada
  of 1:
    pararSomPc()
    fspSemLigacao
  else:
    pararSomPc()
    fspParou

# ------------------------------------------------------------------------------------------------
# Seletor (diálogo modal)
# ------------------------------------------------------------------------------------------------
proc dlgProc(hwnd: HWND, msg: UINT, wp: WPARAM, lp: LPARAM): LRESULT {.stdcall.} =
  try:
    case msg
    of WM_COMMAND:
      let id = int(wp and 0xFFFF)
      let codigo = int((wp shr 16) and 0xFFFF)
      if (id == ID_LISTA and codigo == LBN_DBLCLK) or id == IDOK:
        confirmou = true
        fim = true
      elif id == IDCANCEL: fim = true
      elif id == ID_LISTA and codigo == LBN_SELCHANGE and not leitorDeTelaAtivo():   # sem leitor, o app fala
        let i = int(SendMessageW(hLista, LB_GETCURSEL, 0, 0))
        if i >= 0 and i < fontes.len: falar(rotuloFonteSomPc(fontes[i], separadoAtual, false))
      return 0
    of WM_CLOSE:
      fim = true
      return 0
    else: discard
  except Exception:
    registrarExcecao("Erro no seletor do som do PC")
  DefWindowProcW(hwnd, msg, wp, lp)

proc cancelarSeletorSomPc*() =
  ## A ligação acabou com o seletor aberto: fecha sem compartilhar.
  if hDlg != 0:
    confirmou = false
    fim = true

proc escolherFonte(pai: HWND): tuple[ok: bool, fonte: FonteSomPc] =
  fontes = listarFontes()
  fim = false
  confirmou = false
  let hInst = GetModuleHandleW(nil)
  if not registrada:
    var wc = WNDCLASSW(lpfnWndProc: dlgProc, hInstance: hInst, lpszClassName: CLASSE,
                       hCursor: LoadCursorW(0, IDC_ARROW), hbrBackground: cast[HBRUSH](COLOR_BTNFACE + 1))
    discard RegisterClassW(addr wc)
    registrada = true
  var r: RECT
  discard GetWindowRect(pai, addr r)
  let larg = 560'i32
  let alt = 420'i32
  var trab: RECT
  discard SystemParametersInfoW(SPI_GETWORKAREA, 0, addr trab, 0)
  let x = max(trab.left, min(r.left + (r.right - r.left - larg) div 2, trab.right - larg))
  let y = max(trab.top, min(r.top + (r.bottom - r.top - alt) div 2, trab.bottom - alt))
  hDlg = CreateWindowExW(WS_EX_DLGMODALFRAME or WS_EX_TOPMOST or WS_EX_CONTROLPARENT, CLASSE, TITULO_SELETOR_SOM_PC,
                         WS_POPUP or WS_CAPTION or WS_SYSMENU or WS_VISIBLE, x, y, larg, alt, pai, 0, hInst, nil)
  if hDlg == 0: return
  let fonte = fontePadraoDialogo()
  discard criarControleDlg(hDlg, "STATIC", ROTULO_LISTA_SOM_PC, SS_LEFT, 12, 10, 520, 22, 0, fonte)
  hLista = criarControleDlg(hDlg, "LISTBOX", "", WS_TABSTOP or WS_VSCROLL or LBS_NOTIFY or LBS_NOINTEGRALHEIGHT,
                            12, 34, 520, 270, ID_LISTA, fonte, WS_EX_CLIENTEDGE)
  let bOk = criarControleDlg(hDlg, "BUTTON", t("Compartilhar", "Share", "Compartir"), WS_TABSTOP or BS_DEFPUSHBUTTON, 12, 316, 254, 40, IDOK, fonte)
  let bCancel = criarControleDlg(hDlg, "BUTTON", t("Cancelar", "Cancel", "Cancelar"), WS_TABSTOP or BS_PUSHBUTTON, 278, 316, 254, 40,
                                 IDCANCEL, fonte)
  discard bOk
  separadoAtual = somPcSeparado()
  let comLeitor = leitorDeTelaAtivo()
  for f in fontes: listaAdicionar(hLista, rotuloFonteSomPc(f, separadoAtual, comLeitor))
  discard SendMessageW(hLista, LB_SETCURSEL, 0, 0)

  discard EnableWindow(pai, FALSE)
  discard SetForegroundWindow(hDlg)
  discard SetFocus(hLista)
  if not comLeitor: falar(TITULO_SELETOR_SOM_PC & ". " & rotuloFonteSomPc(fontes[0], separadoAtual, false))
  darTeclas(hDlg)
  var m: MSG
  try:
    while not fim and IsWindow(hDlg) != 0:
      let got = GetMessageW(addr m, 0, 0, 0)
      if got <= 0:
        if got == 0: PostQuitMessage(int32(m.wParam))
        break
      traduzirTeclaAcesso(hDlg, m)
      # Enter compartilha (no Cancelar, cancela) e Esc cancela, de qualquer controle. Tecla segurada não repete.
      if m.message == WM_KEYDOWN and m.wParam in [VK_RETURN.WPARAM, VK_ESCAPE.WPARAM]:
        if (m.lParam and (1 shl 30)) == 0:
          confirmou = m.wParam == VK_RETURN.WPARAM and GetFocus() != bCancel
          fim = true
        continue
      if IsDialogMessageW(hDlg, addr m) == 0:
        discard TranslateMessage(addr m)
        discard DispatchMessageW(addr m)
  except Exception:
    registrarExcecao("Erro no laço do seletor do som do PC")
    confirmou = false
  let i = if confirmou and IsWindow(hLista) != 0: int(SendMessageW(hLista, LB_GETCURSEL, 0, 0)) else: -1
  discard EnableWindow(pai, TRUE)   # sempre, mesmo depois de um erro
  if IsWindow(hDlg) != 0: discard DestroyWindow(hDlg)
  hDlg = 0
  hLista = 0
  discard SetForegroundWindow(pai)
  if i >= 0 and i < fontes.len: result = (true, fontes[i])

proc compartilharSomPc*(pai: HWND, callId: proc(): string {.nimcall.}): string =
  ## Abre o seletor e começa a compartilhar a fonte escolhida. `callId` é lido DEPOIS do seletor: a ligação pode ter
  ## acabado com ele aberto (vazio = acabou). Devolve o texto a falar ("" = cancelado).
  let (ok, f) = escolherFonte(pai)
  if not ok: return ""
  let id = callId()
  if id.len == 0: return ""
  iniciarSomPc(id, f)
