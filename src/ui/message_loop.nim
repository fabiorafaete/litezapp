## Message loop and keyboard of the main window.

import winim/lean
import winutil, wppapi, shortcuts, settings, app_log, status_window, chat_keyboard, chat_list_open
import account_menu, key_press, login_screen, main_screens, main_window_state, notice_screen, shortcut_rules, window_focus
from call_screen_window import ehJanelaDaChamada, traduzirTeclaChamada
from status_controls import statusJanelaAberta

proc handleProgramShortcut(msg: MSG): bool =
  ## Commands that work on every screen of the main window.
  if msg.message notin [WM_KEYDOWN.UINT, WM_SYSKEYDOWN.UINT]: return false
  let key = KeyPress(
    wParam: msg.wParam,
    ctrl: (GetKeyState(VK_CONTROL) and 0x8000) != 0,
    alt: (GetKeyState(VK_MENU) and 0x8000) != 0,
    shift: (GetKeyState(VK_SHIFT) and 0x8000) != 0,
    repeated: (msg.lParam and (1 shl 30)) != 0)
  if key.asks(saHelp):
    if not key.repeated: mostrarAjudaAtalhos(hwndMain)
    return true
  if key.repeated or GetActiveWindow() != hwndMain: return false
  if key.asks(saSettings):
    settings.abrirConfiguracoes(hwndMain, hFontUI)
    return true
  for a in saAccount1 .. saAccount9:
    if key.asks(a):
      openAccount(a.ord - saAccount1.ord + 1)
      return true
  if key.asks(saNewChat) and currentScreen == tChat:
    openNewChat()
    return true

proc routeToOtherWindow(msg: var MSG): bool =
  ## Windows that run on this same thread and treat their own keys.
  if ajudaAtalhosAberta():
    # A janela de atalhos é uma janela própria, independente da tela de chat: sem este
    # desvio, Esc era tratado pelos atalhos do chat (ex.: limpar pesquisa) e tirava o foco/
    # ativação da janela de atalhos sem fechá-la, deixando-a "morta" atrás da principal.
    if msg.message == WM_KEYDOWN and msg.wParam == VK_ESCAPE:
      fecharAjudaAtalhos()
    elif not tratarTeclaAjuda(msg.addr) and IsDialogMessage(hwndMain, msg.addr) == 0:
      translateAndDispatch(msg)
    return true

  if statusJanelaAberta():
    if not processarMensagemStatus(msg.addr):
      translateAndDispatch(msg)
    return true

  if ehJanelaDaChamada(msg.hwnd):          # a janela da chamada trata as próprias teclas
    traduzirTeclaChamada(msg)
    translateAndDispatch(msg)
    return true

proc processMessage(msg: var MSG) =
  traduzirShiftF10(msg)          # Shift+F10 = tecla Aplicação em todo o programa
  let foco = GetFocus()
  trackFocus(foco)
  if handleProgramShortcut(msg) or routeToOtherWindow(msg): return
  if currentScreen == tChat and handleChatKey(msg, foco): return
  if handleNoticeKey(msg, foco) or handleLoginKey(msg, foco) or readPairingCodeKey(msg, foco): return
  if IsDialogMessage(hwndMain, msg.addr) == 0:
    translateAndDispatch(msg)

proc runMessageLoop*() =
  var msg: MSG
  while GetMessage(msg.addr, 0, 0, 0) > 0:
    try:
      processMessage(msg)
    except Exception:
      registrarExcecao("Erro no laço de mensagens")
