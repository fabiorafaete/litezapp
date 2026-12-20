## Settings, Sound devices page: output, microphone and the microphone test.

import winim/lean
import accessibility, audio, config, i18n, settings_controls, winutil

const
  ID_CB_SAIDA           = 400
  ID_CB_ENTRADA         = 401
  ID_BTN_ATUALIZAR_DISP = 402
  ID_BTN_TESTAR_MIC     = 403

const TIMER_FALA_MIC_ID = 9102   ## says the microphone level from time to time

var
  hwndCbSaida, hwndCbEntrada, hwndBtnAtualizarDisp, hwndBtnTestarMic: HWND
  hwndLblSaida, hwndLblEntrada: HWND
  dispositivosSaidaCombo, dispositivosEntradaCombo: seq[string]   ## index 0 = "" (default)
  testandoMic = false
  listed = false   ## asking Windows for the devices is slow, so it waits until the page is shown

type DevicesSnapshot* = object
  output, input: string

proc textoDispPadrao(): string =
  t("(padrão do sistema)", "(system default)", "(predeterminado del sistema)")

proc nomesComTextoPadrao(nomes: seq[string]): seq[string] =
  @[textoDispPadrao()] & nomes

proc indiceDoNome(combo: seq[string], nome: string): int =
  for i, n in combo:
    if i > 0 and n == nome: return i
  0   # "" ou não encontrado (pode ter sido desconectado): mostra "(padrão do sistema)"

proc loadValues*() =
  listed = true
  let saidas = audio.listarDispositivosSaida()
  let entradas = audio.listarDispositivosEntrada()
  dispositivosSaidaCombo = @[""] & saidas
  dispositivosEntradaCombo = @[""] & entradas
  fillCombo(hwndCbSaida, nomesComTextoPadrao(saidas),
    indiceDoNome(dispositivosSaidaCombo, config.dispositivoSaidaId()))
  fillCombo(hwndCbEntrada, nomesComTextoPadrao(entradas),
    indiceDoNome(dispositivosEntradaCombo, config.dispositivoEntradaId()))

proc listOnce*() =
  ## The page is being shown: fills the lists, the first time.
  if not listed: loadValues()

proc micTestText(): string =
  if testandoMic: t("Parar teste", "Stop test", "Detener prueba")
  else: t("Testar microfone", "Test microphone", "Probar micrófono")

proc applyTexts*() =
  if hwndCbSaida == 0: return
  if hwndLblSaida != 0: setWinText(hwndLblSaida, t("Dispositivo de saída", "Output device", "Dispositivo de salida"))
  if hwndLblEntrada != 0: setWinText(hwndLblEntrada, t("Dispositivo de entrada (microfone)", "Input device (microphone)", "Dispositivo de entrada (micrófono)"))
  if hwndBtnAtualizarDisp != 0: setWinText(hwndBtnAtualizarDisp, t("Atualizar dispositivos", "Refresh devices", "Actualizar dispositivos"))
  if hwndBtnTestarMic != 0: setWinText(hwndBtnTestarMic, micTestText())
  definirDica(hwndBtnAtualizarDisp, t("Use depois de ligar ou desligar um fone ou microfone.",
    "Use it after plugging or unplugging headphones or a microphone.",
    "Úsalo después de conectar o desconectar unos auriculares o un micrófono."))
  definirDica(hwndBtnTestarMic, t("Você ouve a própria voz. Use fone de ouvido para não dar eco.",
    "You hear your own voice. Use headphones to avoid echo.",
    "Oyes tu propia voz. Usa auriculares para evitar eco."))
  if listed: loadValues()   # "(system default)" is in the lists

proc categoriaNivelMic(nivel: int): string =
  if nivel <= 2: t("sem som", "no sound", "sin sonido")
  elif nivel < 20: t("som baixo", "low sound", "sonido bajo")
  elif nivel < 60: t("som médio", "medium sound", "sonido medio")
  else: t("som alto", "loud sound", "sonido alto")

proc stopMicTest*() =
  if not testandoMic: return
  discard KillTimer(settingsWindow, TIMER_FALA_MIC_ID)
  audio.pararTesteMicrofone()
  testandoMic = false
  setWinText(hwndBtnTestarMic, micTestText())

proc handleTimer*(id: int) =
  ## The level of the microphone is spoken: a bar on the screen says nothing to who cannot see it.
  if id == TIMER_FALA_MIC_ID: falar(categoriaNivelMic((audio.nivelCapturaAtual() * 100.0).int), false)

proc handleCommand*(id, code: int) =
  case id
  of ID_CB_SAIDA:
    if code == CBN_SELCHANGE:
      let i = SendMessageW(hwndCbSaida, CB_GETCURSEL, 0, 0).int
      let nome = dispositivosSaidaCombo[i]
      if audio.definirDispositivoSaida(nome):
        config.definirDispositivoSaidaId(nome)
      else:
        discard SendMessageW(hwndCbSaida, CB_SETCURSEL,
          indiceDoNome(dispositivosSaidaCombo, config.dispositivoSaidaId()).WPARAM, 0)
        falar(t("Não foi possível trocar o dispositivo de saída agora.", "Couldn't change the output device right now.", "No se pudo cambiar el dispositivo de salida ahora."))
  of ID_CB_ENTRADA:
    if code == CBN_SELCHANGE:
      let i = SendMessageW(hwndCbEntrada, CB_GETCURSEL, 0, 0).int
      let nome = dispositivosEntradaCombo[i]
      audio.definirDispositivoEntrada(nome)
      config.definirDispositivoEntradaId(nome)
  of ID_BTN_ATUALIZAR_DISP:
    if code == BN_CLICKED:
      loadValues()
      falar(t("Lista de dispositivos atualizada.", "Device list updated.", "Lista de dispositivos actualizada."))
  of ID_BTN_TESTAR_MIC:
    if code == BN_CLICKED:
      if testandoMic:
        stopMicTest()
      elif audio.iniciarTesteMicrofone():
        discard SetTimer(settingsWindow, TIMER_FALA_MIC_ID, 900, nil)
        testandoMic = true
        setWinText(hwndBtnTestarMic, micTestText())
        falar(t("Testando microfone. Você ouve a sua voz na hora; use fone de ouvido para não dar eco.", "Testing microphone. You hear your voice live; use headphones to avoid echo.", "Probando el micrófono. Oyes tu voz al momento; usa auriculares para evitar eco."))
      else:
        falar(t("Não foi possível abrir o microfone para teste.", "Couldn't open the microphone for testing.", "No se pudo abrir el micrófono para la prueba."))
  else: discard

proc createPage*(hInst: HINSTANCE, pai: HWND): seq[HWND] =
  listed = false
  let y0 = CONTENT_TOP
  let quadro = newGroup(hInst, pai, gcDispositivos, 8, y0, GROUP_WIDTH, 172)
  hwndLblSaida = newLabel(hInst, pai, 16, y0 + 20, 260, 20)
  hwndCbSaida = newCombo(hInst, pai, ID_CB_SAIDA, 16, y0 + 42, 300, @[textoDispPadrao()])
  hwndLblEntrada = newLabel(hInst, pai, 16, y0 + 76, 260, 20)
  hwndCbEntrada = newCombo(hInst, pai, ID_CB_ENTRADA, 16, y0 + 98, 300, @[textoDispPadrao()])
  hwndBtnAtualizarDisp = newButton(hInst, pai, ID_BTN_ATUALIZAR_DISP, 16, y0 + 134, 190)
  let quadroMic = newGroup(hInst, pai, gcTesteMic, 8, y0 + 182, GROUP_WIDTH, 62)
  hwndBtnTestarMic = newButton(hInst, pai, ID_BTN_TESTAR_MIC, 16, y0 + 204, 160, WS_GROUP)
  startGroup(hwndLblSaida)
  result = @[quadro, hwndLblSaida, hwndCbSaida, hwndLblEntrada, hwndCbEntrada, hwndBtnAtualizarDisp,
             quadroMic, hwndBtnTestarMic]

proc useSystemDevices*() =
  ## "Restore defaults" already cleared both in config.cfg: puts it to work and shows it.
  discard audio.definirDispositivoSaida("")
  audio.definirDispositivoEntrada("")
  if listed: loadValues()

proc takeSnapshot*(): DevicesSnapshot =
  DevicesSnapshot(output: config.dispositivoSaidaId(), input: config.dispositivoEntradaId())

proc restore*(s: DevicesSnapshot) =
  ## Only what changed: opening a sound device again takes time and would stop what is ready to play.
  let now = takeSnapshot()
  if now.output != s.output and audio.definirDispositivoSaida(s.output): config.definirDispositivoSaidaId(s.output)
  if now.input != s.input:
    audio.definirDispositivoEntrada(s.input)
    config.definirDispositivoEntradaId(s.input)
