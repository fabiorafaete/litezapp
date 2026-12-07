## Janela "Enviar localização" (botão Anexar): coordenadas ou link do mapa, nome do lugar e endereço
## (opcionais) e "Usar minha localização atual" (serviço de localização do Windows).
## Padrão dos diálogos "#32770" do LiteZapp: laço próprio + IsDialogMessage; quem envia é o chatview.
import winim/lean
import std/[strutils, osproc, streams]
import acessibilidade, winutil, coordenadas

const
  ID_LOC_LBL_COORD   = 9701
  ID_LOC_EDIT_COORD  = 9702
  ID_LOC_LBL_NOME    = 9703
  ID_LOC_EDIT_NOME   = 9704
  ID_LOC_LBL_END     = 9705
  ID_LOC_EDIT_END    = 9706
  ID_LOC_BTN_ATUAL   = 9707
  ID_LOC_BTN_ENVIAR  = 9708
  ID_LOC_BTN_CANCEL  = 9709
  TIMER_LOC          = 9710

  ## GeoCoordinateWatcher do .NET (vem no Windows): usa o serviço de localização do sistema.
  ## Responde "lat;lng", NEGADO (localização desligada/negada) ou DESCONHECIDO (não achou a tempo).
  SCRIPT_LOCAL = "Add-Type -AssemblyName System.Device; " &
    "$w = New-Object System.Device.Location.GeoCoordinateWatcher('High'); $w.Start(); $t = 0; " &
    "while (($w.Status -ne 'Ready') -and ($w.Permission -ne 'Denied') -and ($t -lt 150)) " &
    "{ Start-Sleep -Milliseconds 100; $t++ }; " &
    "if ($w.Permission -eq 'Denied') { 'NEGADO'; exit }; $c = $w.Position.Location; " &
    "if ($c.IsUnknown) { 'DESCONHECIDO' } else { $ci = [Globalization.CultureInfo]::InvariantCulture; " &
    "$c.Latitude.ToString($ci) + ';' + $c.Longitude.ToString($ci) }"

proc escolherLocalizacao*(pai: HWND, nomeConversa: string, lat, lng: var float,
                          nome, endereco: var string): bool =
  ## true = o usuário confirmou uma localização válida (lat/lng preenchidos).
  let font = fontePadraoDialogo()
  let dlg = criarDialogoModal(pai, "Enviar localização para " & nomeConversa, 560, 400)
  if dlg == 0: return false
  var rc: RECT
  discard GetClientRect(dlg, rc.addr)
  let cw = rc.right.int
  let ch = rc.bottom.int
  discard criarControleDlg(dlg, "STATIC", "Coordenadas ou link do mapa (ex.: -23.55, -46.63)", SS_LEFT,
    12, 10, cw - 24, 20, ID_LOC_LBL_COORD, font)
  let edtCoord = criarControleDlg(dlg, "EDIT", "", WS_TABSTOP or ES_AUTOHSCROLL,
    12, 32, cw - 24, 28, ID_LOC_EDIT_COORD, font, WS_EX_CLIENTEDGE)
  let btnAtual = criarControleDlg(dlg, "BUTTON", "Usar minha localização atual", WS_TABSTOP or BS_PUSHBUTTON,
    12, 68, 260, 32, ID_LOC_BTN_ATUAL, font)
  discard criarControleDlg(dlg, "STATIC", "Nome do lugar (opcional)", SS_LEFT,
    12, 112, cw - 24, 20, ID_LOC_LBL_NOME, font)
  let edtNome = criarControleDlg(dlg, "EDIT", "", WS_TABSTOP or ES_AUTOHSCROLL,
    12, 134, cw - 24, 28, ID_LOC_EDIT_NOME, font, WS_EX_CLIENTEDGE)
  discard criarControleDlg(dlg, "STATIC", "Endereço (opcional)", SS_LEFT,
    12, 172, cw - 24, 20, ID_LOC_LBL_END, font)
  let edtEnd = criarControleDlg(dlg, "EDIT", "", WS_TABSTOP or ES_AUTOHSCROLL,
    12, 194, cw - 24, 28, ID_LOC_EDIT_END, font, WS_EX_CLIENTEDGE)
  let btnEnviar = criarControleDlg(dlg, "BUTTON", "Enviar", WS_TABSTOP or BS_PUSHBUTTON,
    cw - 244, ch - 46, 110, 34, ID_LOC_BTN_ENVIAR, font)
  let btnCancel = criarControleDlg(dlg, "BUTTON", "Cancelar", WS_TABSTOP or BS_PUSHBUTTON,
    cw - 122, ch - 46, 110, 34, ID_LOC_BTN_CANCEL, font)

  discard EnableWindow(pai, FALSE)
  discard SetForegroundWindow(dlg)
  discard SetFocus(edtCoord)
  falar("Enviar localização. Digite ou cole as coordenadas ou o link do mapa, " &
        "ou use o botão Usar minha localização atual. Enter envia, Esc cancela.", false)

  var processo: Process = nil
  var rLat, rLng: float              # parâmetros var não podem ser capturados pelos procs internos
  var rNome, rEnd: string

  proc buscarAtual() =
    if processo != nil:
      falar("Ainda procurando sua localização.")
      return
    try:
      processo = startProcess("powershell.exe",
        args = ["-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-Command", SCRIPT_LOCAL],
        options = {poUsePath, poDaemon, poStdErrToStdOut})
    except CatchableError:
      processo = nil
      falar("Não foi possível usar o serviço de localização do Windows.")
      return
    discard SetTimer(dlg, TIMER_LOC, 300, nil)
    falar("Procurando sua localização. Pode levar alguns segundos.")

  proc verificarAtual() =
    if processo == nil or processo.running: return
    discard KillTimer(dlg, TIMER_LOC)
    var saida = ""
    try: saida = processo.outputStream.readAll().strip()
    except CatchableError: discard
    processo.close()
    processo = nil
    var a, b: float
    let ultima = if saida.len > 0: saida.splitLines()[^1].strip() else: ""
    if ultima == "NEGADO":
      falar("O Windows não deixou usar a localização. Ligue em Configurações, Privacidade e segurança, " &
            "Localização, e permita aplicativos da área de trabalho.")
    elif lerCoordenadas(ultima.replace(';', ','), a, b):
      setWinText(edtCoord, textoCoordenadas(a, b))
      discard SetFocus(edtCoord)
      falar("Localização encontrada: " & textoCoordenadas(a, b) & ". Enter envia.")
    else:
      falar("Não consegui achar sua localização agora. Confira se a localização do Windows está ligada, " &
            "ou cole um link do mapa.")

  proc tentarConfirmar(): bool =
    var a, b: float
    let txt = getWinText(edtCoord)
    if not lerCoordenadas(txt, a, b):
      falar(if txt.strip().len == 0: "Digite as coordenadas ou cole o link do mapa."
            else: "Não entendi essas coordenadas. Use o formato -23.55, -46.63 ou cole um link do Google Maps.")
      discard SetFocus(edtCoord)
      return false
    rLat = a
    rLng = b
    rNome = getWinText(edtNome).strip()
    rEnd = getWinText(edtEnd).strip()
    true

  var ok = false
  var msg: MSG
  while IsWindow(dlg) != 0 and GetMessage(msg.addr, 0, 0, 0) > 0:
    if msg.message == WM_TIMER and msg.hwnd == dlg and msg.wParam == TIMER_LOC:
      verificarAtual()
      continue
    let foco = GetFocus()
    if msg.message == WM_KEYDOWN or msg.message == WM_SYSKEYDOWN:
      let repeticao = (msg.lParam and (1 shl 30)) != 0
      if (msg.wParam == VK_ESCAPE and not repeticao) or
         (msg.message == WM_SYSKEYDOWN and msg.wParam == VK_F4):
        break
      if msg.wParam == VK_RETURN or (msg.wParam == VK_SPACE and foco in [btnAtual, btnEnviar, btnCancel]):
        if repeticao: continue
        if foco == btnCancel: break
        if foco == btnAtual:
          buscarAtual()
          continue
        if tentarConfirmar():
          ok = true
          break
        continue
    if msg.message == WM_LBUTTONUP:
      if msg.hwnd == btnCancel: break
      if msg.hwnd == btnAtual:
        buscarAtual()
        continue
      if msg.hwnd == btnEnviar:
        if tentarConfirmar():
          ok = true
          break
        continue
    if msg.message == WM_SYSCOMMAND and msg.wParam == SC_CLOSE: break
    if IsDialogMessage(dlg, msg.addr) != 0:
      if msg.message == WM_KEYDOWN and msg.wParam == VK_TAB and not leitorDeTelaAtivo():
        let nf = GetFocus()
        if nf == edtCoord: falar("Coordenadas ou link do mapa")
        elif nf == edtNome: falar("Nome do lugar, opcional")
        elif nf == edtEnd: falar("Endereço, opcional")
        elif nf in [btnAtual, btnEnviar, btnCancel]: falar(getWinText(nf))
      continue
    discard TranslateMessage(msg.addr)
    discard DispatchMessage(msg.addr)

  if processo != nil:
    discard KillTimer(dlg, TIMER_LOC)
    try: processo.terminate()
    except CatchableError: discard
    processo.close()
  discard EnableWindow(pai, TRUE)
  if IsWindow(dlg) != 0: discard DestroyWindow(dlg)
  discard SetForegroundWindow(pai)
  if ok:
    lat = rLat
    lng = rLng
    nome = rNome
    endereco = rEnd
  ok
