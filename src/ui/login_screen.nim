## Sign-in screens: QR code and phone number with pairing code.

import winim/lean
import std/[strutils, times]
import accessibility, winutil, qr_view, wppapi, app_updater, config, i18n, phone_pairing
import main_screens, main_window_state, sync_progress

template WELCOME_TEXT*: string =
  t("Boas-vindas ao LiteZapp!\r\n\r\n" &
    "O LiteZapp é um aplicativo acessível para usar o WhatsApp no computador, com leitor de tela e teclado.\r\n\r\n" &
    "Para começar, conecte a sua conta do WhatsApp. Pressione Tab e escolha uma das opções:\r\n" &
    "Conectar por número de telefone: o LiteZapp gera um código para você digitar no celular.\r\n" &
    "Conectar por QR Code: você aponta a câmera do celular para a tela.\r\n\r\n" &
    "No celular, abra o WhatsApp e procure por Dispositivos conectados.\r\n\r\n" &
    "Depois de conectar, pressione F1 para conhecer os atalhos de teclado.",
    "Welcome to LiteZapp!\r\n\r\n" &
    "LiteZapp is an accessible app for using WhatsApp on your computer, with a screen reader and the keyboard.\r\n\r\n" &
    "To start, connect your WhatsApp account. Press Tab and choose one of the options:\r\n" &
    "Connect with a phone number: LiteZapp generates a code for you to type on your phone.\r\n" &
    "Connect with QR code: you point your phone camera at the screen.\r\n\r\n" &
    "On your phone, open WhatsApp and look for Linked devices.\r\n\r\n" &
    "After connecting, press F1 to learn the keyboard shortcuts.",
    "¡Te damos la bienvenida a LiteZapp!\r\n\r\n" &
    "LiteZapp es una aplicación accesible para usar WhatsApp en la computadora, con lector de pantalla y teclado.\r\n\r\n" &
    "Para empezar, conecta tu cuenta de WhatsApp. Pulsa Tab y elige una de las opciones:\r\n" &
    "Conectar con número de teléfono: LiteZapp genera un código para que lo escribas en el teléfono.\r\n" &
    "Conectar con código QR: apuntas la cámara del teléfono a la pantalla.\r\n\r\n" &
    "En el teléfono, abre WhatsApp y busca Dispositivos vinculados.\r\n\r\n" &
    "Después de conectarte, pulsa F1 para conocer los atajos de teclado.")

proc backToLogin*(fala: string, welcome = false) =
  ## `welcome`: the focus starts on the welcome text instead of the first button.
  stopWindowStage()
  loadingSoundPlayed = false       # a próxima conta toca de novo os sons de carregar e de conversas prontas
  chatsSoundPlayed = false
  bootLastSpeech = 0
  bootLastPercent = 0
  progressLastMilestone = 0
  progressLastPercent = 0
  awaitingPairingCode = false
  offlineCache = false
  awaitingChats = false
  qrAlreadyShown = false
  limparQr()
  setWinText(hwndLblStatus, t("Escolha como conectar ao WhatsApp.",
    "Choose how to connect to WhatsApp.",
    "Elige cómo conectarte a WhatsApp."))
  if welcome: discard SendMessageW(hwndEditWelcome, EM_SETSEL, 0, 0)
  showScreen(tLogin, if welcome: hwndEditWelcome else: hwndBtnPhone, fala)

proc startQrLogin*(forcar: bool) =
  qrAlreadyShown = false
  awaitingPairingCode = false
  limparQr()
  setWinText(hwndLblStatus, t("Solicitando o QR Code ao servidor. Aguarde.",
    "Requesting the QR code from the server. Please wait.",
    "Pidiendo el código QR al servidor. Espera."))
  showScreen(tQr, hwndBtnBack, t("Aguarde, gerando QR Code.", "Please wait, generating the QR code.", "Espera, generando el código QR."))
  enviarComando(CMD_QR, if forcar: "1" else: "")

proc goToPhoneLogin*() =
  awaitingPairingCode = false
  setWinText(hwndLblStatus, t("Conectar por número", "Connect with a number", "Conectar con número"))
  showScreen(tNumero, hwndEditPhone, t("Digite seu telefone com DDD. Número de outro país: comece com + e o código do país.",
    "Enter your phone number with the area code. A number from another country: start with + and the country code.",
    "Escribe tu teléfono con el código de área. Número de otro país: empieza con + y el código del país."))

var pairingAskedAt: float   ## Enter and the button together asked twice: each request counts in WhatsApp's limit

proc requestPairingCode*() =
  if epochTime() - pairingAskedAt < 3.0: return
  # With +, 00 or the country code, with or without the 0 before the area code: the form WhatsApp wants. Without the
  # country, the one of Windows. More than one form when the number may be registered in another (ninth digit).
  let numbers = pairingNumbers(getWinText(hwndEditPhone), windowsCallingCode())
  if numbers.len == 0:
    falar(t("Número incompleto.", "Incomplete number.", "Número incompleto."))
    discard SetFocus(hwndEditPhone)
    return
  pairingAskedAt = epochTime()
  awaitingPairingCode = true
  currentCode = ""
  setWinText(hwndEditCode, "")
  setWinText(hwndLblStatus, t("Gerando código...", "Generating code...", "Generando código..."))
  enviarComando(CMD_FONE, numbers.join(","))

proc showQrCode*(s: string) =
  if currentScreen == tNumero and not awaitingPairingCode: return
  if definirQrPng(s):
    let primeira = not qrAlreadyShown
    if currentScreen != tQr: showScreen(tQr, hwndBtnBack)
    setWinText(hwndLblStatus, t("Aponte a câmera para a tela.", "Point the camera at the screen.", "Apunta la cámara a la pantalla."))
    qrAlreadyShown = true
    if primeira:
      bringToFront()
      falar(t("Aponte a câmera para a tela.", "Point the camera at the screen.", "Apunta la cámara a la pantalla."))   # renovação automática é silenciosa

proc showPairingCode*(s: string) =
  if currentScreen == tNumero:
    currentCode = s
    setWinText(hwndEditCode, s)
    setWinText(hwndLblStatus, t("Código: ", "Code: ", "Código: ") & s)
    discard SetFocus(hwndEditCode)
    discard SendMessageW(hwndEditCode, EM_SETSEL, 0, 0)   # setas começam no 1º caractere
    falar(t("Código: ", "Code: ", "Código: ") & soletrar(s))

proc applyLoginTexts*() =
  if hwndBtnPhone == 0: return
  if currentScreen == tLogin:
    setWinText(hwndLblStatus, t("Escolha como conectar ao WhatsApp.",
      "Choose how to connect to WhatsApp.",
      "Elige cómo conectarte a WhatsApp."))
  setWinText(hwndLblWelcome, t("Boas-vindas", "Welcome", "Bienvenida"))
  setWinText(hwndEditWelcome, WELCOME_TEXT)
  setWinText(hwndBtnPhone, t("Conectar por número de telefone", "Connect with a phone number", "Conectar con número de teléfono"))
  setWinText(hwndBtnQr, t("Conectar por QR Code", "Connect with QR code", "Conectar con código QR"))
  setWinText(hwndBtnQrToPhone, t("Conectar por número", "Connect with a number", "Conectar con número"))
  setWinText(hwndLblPhone, t("Número de telefone", "Phone number", "Número de teléfono"))
  setWinText(hwndBtnGenerate, t("Gerar código", "Generate code", "Generar código"))
  setWinText(hwndLblCode, t("Código de pareamento", "Pairing code", "Código de vinculación"))
  setWinText(hwndBtnRepeat, t("Repetir código", "Repeat code", "Repetir código"))
  setWinText(hwndBtnBack, t("Voltar", "Back", "Volver"))
  setWinText(hwndLblNotice, t("Termo de aceite", "Acceptance notice", "Término de aceptación"))
  setWinText(hwndBtnAccept, t("Aceitar", "Accept", "Aceptar"))
  giveLoginAccessKeys()
  if hwndProgress != 0:
    setWinText(hwndProgress, t("Progresso da sincronização", "Sync progress", "Progreso de la sincronización"))

proc handleLoginKey*(msg: MSG, foco: HWND): bool =
  if msg.message == WM_KEYDOWN:
    if msg.wParam == VK_ESCAPE and app_updater.atualizacaoEmAndamento():
      app_updater.cancelarDownloadAtualizacao()
    if foco == hwndEditWelcome:
      # A multiline text does not leave with Tab by itself, and Esc in it would close the main window.
      if msg.wParam == VK_TAB:
        discard SetFocus(nextTabStop([hwndEditWelcome, hwndBtnPhone, hwndBtnQr], foco,
                                     backwards = GetKeyState(VK_SHIFT) < 0))
        return true
      if msg.wParam == VK_ESCAPE or msg.wParam == VK_RETURN: return true
    if msg.wParam == VK_ESCAPE and (currentScreen == tQr or currentScreen == tNumero):
      enviarComando(CMD_CANCELAR)
      backToLogin(t("Cancelado.", "Cancelled.", "Cancelado."))
      return true
    elif msg.wParam == VK_SPACE and foco == hwndEditPhone and
         apenasDigitos(getWinText(hwndEditPhone)).len >= 10:
      requestPairingCode()
      return true
    elif msg.wParam == VK_RETURN:
      for b in [hwndBtnPhone, hwndBtnQr, hwndBtnBack, hwndBtnQrToPhone, hwndBtnGenerate, hwndBtnRepeat, hwndBtnAccept]:
        if foco == b:
          discard SendMessageW(foco, BM_CLICK, 0, 0)
          break
      if foco == hwndEditPhone:
        requestPairingCode()
        return true

proc readPairingCodeKey*(msg: var MSG, foco: HWND): bool =
  ## Arrows in the code field read one character at a time.
  if foco == hwndEditCode and msg.message == WM_KEYDOWN and
     msg.wParam in [VK_LEFT.WPARAM, VK_RIGHT.WPARAM, VK_HOME.WPARAM, VK_END.WPARAM]:
    if IsDialogMessage(hwndMain, msg.addr) == 0:
      translateAndDispatch(msg)
    if not leitorDeTelaAtivo():     # com leitor, a seta já é lida por ele
      var ini, fim: DWORD
      discard SendMessageW(hwndEditCode, EM_GETSEL, cast[WPARAM](ini.addr), cast[LPARAM](fim.addr))
      let t = getWinText(hwndEditCode)
      if ini.int < t.len: falar(soletrar($t[ini.int]))
    return true

aoMudarIdioma(applyLoginTexts)
