## Sign-in screens: QR code and phone number with pairing code.

import winim/lean
import std/strutils
import acessibilidade, winutil, qrview, wppapi, atualizadorapp, config, i18n
import main_screens, main_window_state, sync_progress

proc voltarParaLogin*(fala: string) =
  interromperEtapaJanela()
  somCarregandoTocado = false       # a próxima conta toca de novo os sons de carregar e de conversas prontas
  somConversasTocado = false
  bootUltimaFala = 0
  bootUltimoPct = 0
  progUltimoMarco = 0
  progUltimoPct = 0
  aguardandoFone = false
  offlineCache = false
  aguardandoConversas = false
  qrJaMostrado = false
  limparQr()
  setWinText(hwndLblStatus, t("Escolha como conectar ao WhatsApp.",
    "Choose how to connect to WhatsApp.",
    "Elige cómo conectarte a WhatsApp."))
  mostrarTela(tLogin, hwndBtnNum, fala)

proc iniciarQr*(forcar: bool) =
  qrJaMostrado = false
  aguardandoFone = false
  limparQr()
  setWinText(hwndLblStatus, t("Solicitando o QR Code ao servidor. Aguarde.",
    "Requesting the QR code from the server. Please wait.",
    "Pidiendo el código QR al servidor. Espera."))
  mostrarTela(tQr, hwndBtnVoltar, t("Aguarde, gerando QR Code.", "Please wait, generating the QR code.", "Espera, generando el código QR."))
  enviarComando(CMD_QR, if forcar: "1" else: "")

proc irParaNumero*() =
  aguardandoFone = false
  setWinText(hwndLblStatus, t("Conectar por número", "Connect with a number", "Conectar con número"))
  mostrarTela(tNumero, hwndEditNum, t("Digite seu telefone com código do país e DDD. Fora do Brasil, comece com +.",
    "Enter your phone number with country code and area code, starting with +.",
    "Escribe tu teléfono con código de país y área, empezando con +."))

proc gerarCodigo*() =
  let digitado = getWinText(hwndEditNum).strip()
  var fone = apenasDigitos(digitado)
  if fone.len < 10:
    falar(t("Número incompleto.", "Incomplete number.", "Número incompleto."))
    discard SetFocus(hwndEditNum)
    return
  # Com "+" o número já vem com o código do país. Sem "+":
  # - 11 dígitos: celular brasileiro sem o 55 tem o 3º dígito 9 (DDD + 9); EUA/Canadá (1 + 10 dígitos)
  #   nunca têm 9 ali, porque nenhum código de área de lá tem 9 no meio.
  # - 10 dígitos: fixo brasileiro ou EUA sem o 1; decide pelo país do Windows.
  if not digitado.startsWith("+"):
    if fone.len == 11 and fone[2] == '9': fone = "55" & fone
    elif fone.len == 10 and windowsDoBrasil(): fone = "55" & fone
  aguardandoFone = true
  codigoAtual = ""
  setWinText(hwndEditCod, "")
  setWinText(hwndLblStatus, t("Gerando código...", "Generating code...", "Generando código..."))
  enviarComando(CMD_FONE, fone)

proc showQrCode*(s: string) =
  if telaAtual == tNumero and not aguardandoFone: return
  if definirQrPng(s):
    let primeira = not qrJaMostrado
    if telaAtual != tQr: mostrarTela(tQr, hwndBtnVoltar)
    setWinText(hwndLblStatus, t("Aponte a câmera para a tela.", "Point the camera at the screen.", "Apunta la cámara a la pantalla."))
    qrJaMostrado = true
    if primeira:
      trazerParaFrente()
      falar(t("Aponte a câmera para a tela.", "Point the camera at the screen.", "Apunta la cámara a la pantalla."))   # renovação automática é silenciosa

proc showPairingCode*(s: string) =
  if telaAtual == tNumero:
    codigoAtual = s
    setWinText(hwndEditCod, s)
    setWinText(hwndLblStatus, t("Código: ", "Code: ", "Código: ") & s)
    discard SetFocus(hwndEditCod)
    discard SendMessageW(hwndEditCod, EM_SETSEL, 0, 0)   # setas começam no 1º caractere
    falar(t("Código: ", "Code: ", "Código: ") & soletrar(s))

proc aplicarTextosLogin*() =
  if hwndBtnNum == 0: return
  if telaAtual == tLogin:
    setWinText(hwndLblStatus, t("Escolha como conectar ao WhatsApp.",
      "Choose how to connect to WhatsApp.",
      "Elige cómo conectarte a WhatsApp."))
  setWinText(hwndBtnNum, t("Conectar por número de telefone", "Connect with a phone number", "Conectar con número de teléfono"))
  setWinText(hwndBtnQr, t("Conectar por QR Code", "Connect with QR code", "Conectar con código QR"))
  setWinText(hwndBtnQrNum, t("Conectar por número", "Connect with a number", "Conectar con número"))
  setWinText(hwndLblNum, t("Número de telefone", "Phone number", "Número de teléfono"))
  setWinText(hwndBtnGerar, t("Gerar código", "Generate code", "Generar código"))
  setWinText(hwndLblCod, t("Código de pareamento", "Pairing code", "Código de vinculación"))
  setWinText(hwndBtnRepetir, t("Repetir código", "Repeat code", "Repetir código"))
  setWinText(hwndBtnVoltar, t("Voltar", "Back", "Volver"))
  setWinText(hwndLblAviso, t("Termo de aceite", "Acceptance notice", "Término de aceptación"))
  setWinText(hwndBtnAceitar, t("Aceitar", "Accept", "Aceptar"))
  darTeclasLogin()
  if hwndProg != 0:
    setWinText(hwndProg, t("Progresso da sincronização", "Sync progress", "Progreso de la sincronización"))

proc handleLoginKey*(msg: MSG, foco: HWND): bool =
  if msg.message == WM_KEYDOWN:
    if msg.wParam == VK_ESCAPE and atualizadorapp.atualizacaoEmAndamento():
      atualizadorapp.cancelarDownloadAtualizacao()
    if msg.wParam == VK_ESCAPE and (telaAtual == tQr or telaAtual == tNumero):
      enviarComando(CMD_CANCELAR)
      voltarParaLogin(t("Cancelado.", "Cancelled.", "Cancelado."))
      return true
    elif msg.wParam == VK_SPACE and foco == hwndEditNum and
         apenasDigitos(getWinText(hwndEditNum)).len >= 10:
      gerarCodigo()
      return true
    elif msg.wParam == VK_RETURN:
      for b in [hwndBtnNum, hwndBtnQr, hwndBtnVoltar, hwndBtnQrNum, hwndBtnGerar, hwndBtnRepetir, hwndBtnAceitar]:
        if foco == b:
          discard SendMessageW(foco, BM_CLICK, 0, 0)
          break
      if foco == hwndEditNum:
        gerarCodigo()
        return true

proc readPairingCodeKey*(msg: var MSG, foco: HWND): bool =
  ## Arrows in the code field read one character at a time.
  if foco == hwndEditCod and msg.message == WM_KEYDOWN and
     msg.wParam in [VK_LEFT.WPARAM, VK_RIGHT.WPARAM, VK_HOME.WPARAM, VK_END.WPARAM]:
    if IsDialogMessage(hwndMain, msg.addr) == 0:
      translateAndDispatch(msg)
    if not leitorDeTelaAtivo():     # com leitor, a seta já é lida por ele
      var ini, fim: DWORD
      discard SendMessageW(hwndEditCod, EM_GETSEL, cast[WPARAM](ini.addr), cast[LPARAM](fim.addr))
      let t = getWinText(hwndEditCod)
      if ini.int < t.len: falar(soletrar($t[ini.int]))
    return true

aoMudarIdioma(aplicarTextosLogin)
