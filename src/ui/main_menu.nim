## Barra de menus nativa (tecla Alt) da janela principal do LiteZapp:
##   &Menu:           Nova conversa (Ctrl+N), Contas (account_menu.nim), Desconectar deste dispositivo, Fechar (Alt+F4)
##   &Configurações:  Configurações do aplicativo (Ctrl+,)
##   A&juda:          Manual, Atalhos (F1), Histórico de mudanças, Pasta de logs, Verificar atualizações
import winim/lean
import winim/inc/shellapi
import accessibility, app_log, winutil
import account_menu, chat_commands, chat_list_open, settings, shortcuts
import app_updater, topic_dialog
import config, i18n, shortcut_names, shortcut_rules

const
  ID_MENU_DESCONECTAR*            = 9001
  ID_MENU_FECHAR*                 = 9002
  ID_MENU_VERIFICAR_ATUALIZACOES* = 9003
  ID_MENU_CONFIGURACOES*          = 9004
  ID_MENU_NOVA_CONVERSA*          = 9006
  ID_MENU_ATALHOS*                = 9007
  ID_MENU_HISTORY                 = 9008
  ID_MENU_LOGS                    = 9009
  ID_MENU_MANUAL                  = 9010
  ACCOUNTS_POSITION               = 1      ## inside Menu: on the bar, no letter is free in the chat screen

var
  fecharPausando* = false     ## true quando o fechamento veio do item Fechar: derruba o servidor
  hSubMenu, hSubConfig, hSubAjuda: HMENU
  hFonteMenu: HFONT = 0

var hwndDonoMenu: HWND = 0

proc textoMenu(s: string): seq[WCHAR] = utf8ToWchar(s)

proc aplicarTextosMenu() =
  if hSubMenu == 0 or hwndDonoMenu == 0: return
  let barra = GetMenu(hwndDonoMenu)
  if barra == 0: return
  var w1 = textoMenu(t("&Nova conversa", "&New chat", "&Nueva conversación") & menuKeys(saNewChat))
  var w2 = textoMenu(t("&Desconectar deste dispositivo", "&Disconnect this device", "&Desconectar este dispositivo"))
  var w3 = textoMenu(t("&Fechar\tAlt+F4", "&Close\tAlt+F4", "&Cerrar\tAlt+F4"))
  discard ModifyMenuW(hSubMenu, UINT(ID_MENU_NOVA_CONVERSA), MF_BYCOMMAND or MF_STRING, UINT_PTR(ID_MENU_NOVA_CONVERSA), w1[0].addr)
  discard ModifyMenuW(hSubMenu, UINT(ID_MENU_DESCONECTAR), MF_BYCOMMAND or MF_STRING, UINT_PTR(ID_MENU_DESCONECTAR), w2[0].addr)
  discard ModifyMenuW(hSubMenu, UINT(ID_MENU_FECHAR), MF_BYCOMMAND or MF_STRING, UINT_PTR(ID_MENU_FECHAR), w3[0].addr)
  let accountsMenu = GetSubMenu(hSubMenu, ACCOUNTS_POSITION)
  var w5 = textoMenu(accountsMenuTitle())
  discard ModifyMenuW(hSubMenu, ACCOUNTS_POSITION, MF_BYPOSITION or MF_POPUP or MF_STRING, cast[UINT_PTR](accountsMenu), w5[0].addr)
  var w4 = textoMenu(t("Configurações do &aplicativo", "App &settings", "Ajustes de la &aplicación") & menuKeys(saSettings))
  discard ModifyMenuW(hSubConfig, UINT(ID_MENU_CONFIGURACOES), MF_BYCOMMAND or MF_STRING, UINT_PTR(ID_MENU_CONFIGURACOES), w4[0].addr)
  var w6 = textoMenu(t("&Atalhos", "&Shortcuts", "&Atajos") & menuKeys(saHelp))
  var w7 = textoMenu(t("&Verificar atualizações", "&Check for updates", "&Buscar actualizaciones"))
  discard ModifyMenuW(hSubAjuda, UINT(ID_MENU_ATALHOS), MF_BYCOMMAND or MF_STRING, UINT_PTR(ID_MENU_ATALHOS), w6[0].addr)
  discard ModifyMenuW(hSubAjuda, UINT(ID_MENU_VERIFICAR_ATUALIZACOES), MF_BYCOMMAND or MF_STRING, UINT_PTR(ID_MENU_VERIFICAR_ATUALIZACOES), w7[0].addr)
  var w8 = textoMenu(t("&Histórico de mudanças", "Change &history", "&Historial de cambios"))
  discard ModifyMenuW(hSubAjuda, UINT(ID_MENU_HISTORY), MF_BYCOMMAND or MF_STRING, UINT_PTR(ID_MENU_HISTORY), w8[0].addr)
  var w9 = textoMenu(t("Abrir a &pasta de logs", "Open the &log folder", "Abrir la carpeta de &registros"))
  discard ModifyMenuW(hSubAjuda, UINT(ID_MENU_LOGS), MF_BYCOMMAND or MF_STRING, UINT_PTR(ID_MENU_LOGS), w9[0].addr)
  var w10 = textoMenu(t("&Manual", "&Manual", "&Manual"))
  discard ModifyMenuW(hSubAjuda, UINT(ID_MENU_MANUAL), MF_BYCOMMAND or MF_STRING, UINT_PTR(ID_MENU_MANUAL), w10[0].addr)
  var m0 = textoMenu(t("&Menu", "&Menu", "&Menú"))
  var m1 = textoMenu(t("&Configurações", "&Settings", "&Ajustes"))
  var m2 = textoMenu(t("A&juda", "&Help", "A&yuda"))
  discard ModifyMenuW(barra, 0, MF_BYPOSITION or MF_POPUP or MF_STRING, cast[UINT_PTR](hSubMenu), m0[0].addr)
  discard ModifyMenuW(barra, 1, MF_BYPOSITION or MF_POPUP or MF_STRING, cast[UINT_PTR](hSubConfig), m1[0].addr)
  discard ModifyMenuW(barra, 2, MF_BYPOSITION or MF_POPUP or MF_STRING, cast[UINT_PTR](hSubAjuda), m2[0].addr)
  discard DrawMenuBar(hwndDonoMenu)

proc criarMenuPrincipal*(hwnd: HWND, hFont: HFONT = 0) =
  hFonteMenu = hFont
  hwndDonoMenu = hwnd
  let barra = CreateMenu()

  hSubMenu = CreatePopupMenu()
  discard AppendMenuW(hSubMenu, MF_STRING, UINT_PTR(ID_MENU_NOVA_CONVERSA), t("&Nova conversa", "&New chat", "&Nueva conversación") & menuKeys(saNewChat))
  discard AppendMenuW(hSubMenu, MF_POPUP, cast[UINT_PTR](createAccountsMenu()), accountsMenuTitle())
  discard AppendMenuW(hSubMenu, MF_STRING, UINT_PTR(ID_MENU_DESCONECTAR), t("&Desconectar deste dispositivo", "&Disconnect this device", "&Desconectar este dispositivo"))
  discard AppendMenuW(hSubMenu, MF_STRING, UINT_PTR(ID_MENU_FECHAR), t("&Fechar\tAlt+F4", "&Close\tAlt+F4", "&Cerrar\tAlt+F4"))
  discard AppendMenuW(barra, MF_POPUP, cast[UINT_PTR](hSubMenu), t("&Menu", "&Menu", "&Menú"))

  hSubConfig = CreatePopupMenu()
  discard AppendMenuW(hSubConfig, MF_STRING, UINT_PTR(ID_MENU_CONFIGURACOES), t("Configurações do &aplicativo", "App &settings", "Ajustes de la &aplicación") & menuKeys(saSettings))
  discard AppendMenuW(barra, MF_POPUP, cast[UINT_PTR](hSubConfig), t("&Configurações", "&Settings", "&Ajustes"))

  hSubAjuda = CreatePopupMenu()
  discard AppendMenuW(hSubAjuda, MF_STRING, UINT_PTR(ID_MENU_MANUAL), t("&Manual", "&Manual", "&Manual"))
  discard AppendMenuW(hSubAjuda, MF_STRING, UINT_PTR(ID_MENU_ATALHOS), t("&Atalhos", "&Shortcuts", "&Atajos") & menuKeys(saHelp))
  discard AppendMenuW(hSubAjuda, MF_STRING, UINT_PTR(ID_MENU_HISTORY), t("&Histórico de mudanças", "Change &history", "&Historial de cambios"))
  discard AppendMenuW(hSubAjuda, MF_STRING, UINT_PTR(ID_MENU_LOGS), t("Abrir a &pasta de logs", "Open the &log folder", "Abrir la carpeta de &registros"))
  discard AppendMenuW(hSubAjuda, MF_STRING, UINT_PTR(ID_MENU_VERIFICAR_ATUALIZACOES), t("&Verificar atualizações", "&Check for updates", "&Buscar actualizaciones"))
  discard AppendMenuW(barra, MF_POPUP, cast[UINT_PTR](hSubAjuda), t("A&juda", "&Help", "A&yuda"))

  discard SetMenu(hwnd, barra)
  aplicarTextosMenu()

aoMudarIdioma(aplicarTextosMenu)
onShortcutsChanged(aplicarTextosMenu)

proc habilitarDesconectar*(sim: bool) =
  ## Só faz sentido com a lista de conversas aberta; nas outras telas os itens de sessão ficam indisponíveis.
  if hSubMenu == 0: return
  let estado: UINT = if sim: MF_ENABLED else: MF_GRAYED
  discard EnableMenuItem(hSubMenu, UINT(ID_MENU_NOVA_CONVERSA), UINT(MF_BYCOMMAND) or estado)
  discard EnableMenuItem(hSubMenu, UINT(ID_MENU_DESCONECTAR), UINT(MF_BYCOMMAND) or estado)

proc tratarComandoMenu*(hwnd: HWND, id: int, hFont: HFONT = 0): bool =
  ## true se o comando era do menu (e já foi tratado).
  let fonte = if hFont != 0: hFont else: hFonteMenu
  if handleAccountCommand(hwnd, id): return true
  if id == ID_MENU_NOVA_CONVERSA:
    openNewChat()
    return true
  if id == ID_MENU_DESCONECTAR:
    askToDisconnect()
    return true
  if id == ID_MENU_CONFIGURACOES:
    settings.abrirConfiguracoes(hwnd, fonte)
    return true
  if id == ID_MENU_ATALHOS:
    mostrarAjudaAtalhos(hwnd)
    return true
  if id == ID_MENU_MANUAL:
    showManual(hwnd)
    return true
  if id == ID_MENU_HISTORY:
    showHistory(hwnd)
    return true
  if id == ID_MENU_LOGS:
    if ShellExecuteW(hwnd, "open", logFolder(), nil, nil, SW_SHOWNORMAL) <= 32:
      falar(t("Não foi possível abrir a pasta de logs.", "Couldn't open the log folder.", "No se pudo abrir la carpeta de registros."))
    return true
  if id == ID_MENU_VERIFICAR_ATUALIZACOES:
    app_updater.verificarAtualizacoes(hwnd, true)
    return true
  if id == ID_MENU_FECHAR:
    fecharPausando = true
    discard PostMessageW(hwnd, WM_CLOSE, 0, 0)   # passa pelo WM_CLOSE: o aviso de atualização continua valendo
    return true
  false
