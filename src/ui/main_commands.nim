## Buttons and menu of the main window (WM_COMMAND).

import winim/lean
import accessibility, qr_view, wppapi, main_menu, i18n, chat_commands
import login_screen, main_window_state, notice_screen, service_start, sync_progress

proc handleCommand*(hwnd: HWND, wParam: WPARAM) =
  let id = (wParam and 0xFFFF).int
  let code = ((wParam shr 16) and 0xFFFF).int
  if tratarComandoMenu(hwnd, id, hFontUI): return
  if currentScreen == tChat and handleChatCommand(id, code):
    return
  case id
  of ID_BTN_PHONE:
    enviarComando(CMD_CANCELAR)
    goToPhoneLogin()
  of ID_BTN_QR_TO_PHONE:
    enviarComando(CMD_CANCELAR)
    limparQr()
    goToPhoneLogin()
  of ID_BTN_QRCODE: startQrLogin(false)
  of ID_BTN_GENERATE: requestPairingCode()
  of ID_BTN_REPEAT:
    if currentCode.len > 0: falar(soletrar(currentCode))
  of ID_BTN_ACCEPT:
    try: writeFile(acceptanceFile(), "aceito")
    except Exception: discard
    applyWindowStage(ejSync)
    startServices(true)
  of ID_BTN_BACK:
    enviarComando(CMD_CANCELAR)
    backToLogin(t("Cancelado.", "Cancelled.", "Cancelado."))
  else: discard
