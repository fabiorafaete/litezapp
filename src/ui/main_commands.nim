## Buttons and menu of the main window (WM_COMMAND).

import winim/lean
import acessibilidade, qrview, wppapi, menuprincipal, i18n, chat_commands
import login_screen, main_window_state, notice_screen, service_start, sync_progress

proc handleCommand*(hwnd: HWND, wParam: WPARAM) =
  let id = (wParam and 0xFFFF).int
  let code = ((wParam shr 16) and 0xFFFF).int
  if tratarComandoMenu(hwnd, id, hFontUI): return
  if telaAtual == tChat and tratarComandoChat(id, code):
    return
  case id
  of ID_BTN_NUMERO:
    enviarComando(CMD_CANCELAR)
    irParaNumero()
  of ID_BTN_QR_NUM:
    enviarComando(CMD_CANCELAR)
    limparQr()
    irParaNumero()
  of ID_BTN_QRCODE: iniciarQr(false)
  of ID_BTN_GERAR: gerarCodigo()
  of ID_BTN_REPETIR:
    if codigoAtual.len > 0: falar(soletrar(codigoAtual))
  of ID_BTN_ACEITAR:
    try: writeFile(arquivoAceite(), "aceito")
    except Exception: discard
    aplicarEtapaJanela(ejSync)
    iniciarServicos(true)
  of ID_BTN_VOLTAR:
    enviarComando(CMD_CANCELAR)
    voltarParaLogin(t("Cancelado.", "Cancelled.", "Cancelado."))
  else: discard
