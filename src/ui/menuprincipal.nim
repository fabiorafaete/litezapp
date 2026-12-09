## Barra de menus nativa (tecla Alt) da janela principal do LiteZapp:
##   &Menu:           Nova conversa (Ctrl+N), Desconectar deste dispositivo, Fechar (Alt+F4)
##   &Configurações:  Configurações do aplicativo (F4), Configurações do WhatsApp (Ctrl+,)
##   A&juda:          Atalhos (F1), Verificar atualizações
import winim/lean
import chatview, configview, configuracoes, atalhos
import atualizadorapp

const
  ID_MENU_DESCONECTAR*            = 9001
  ID_MENU_FECHAR*                 = 9002
  ID_MENU_VERIFICAR_ATUALIZACOES* = 9003
  ID_MENU_CONFIGURACOES*          = 9004
  ID_MENU_TRANSCRICAO*            = 9005
  ID_MENU_NOVA_CONVERSA*          = 9006
  ID_MENU_ATALHOS*                = 9007

var
  fecharPausando* = false     ## true quando o fechamento veio do item Fechar: derruba o servidor
  hSubMenu, hSubConfig, hSubAjuda: HMENU
  hFonteMenu: HFONT = 0

proc criarMenuPrincipal*(hwnd: HWND, hFont: HFONT = 0) =
  hFonteMenu = hFont
  let barra = CreateMenu()

  hSubMenu = CreatePopupMenu()
  discard AppendMenuW(hSubMenu, MF_STRING, UINT_PTR(ID_MENU_NOVA_CONVERSA), "&Nova conversa\tCtrl+N")
  discard AppendMenuW(hSubMenu, MF_STRING, UINT_PTR(ID_MENU_DESCONECTAR), "&Desconectar deste dispositivo")
  discard AppendMenuW(hSubMenu, MF_STRING, UINT_PTR(ID_MENU_FECHAR), "&Fechar\tAlt+F4")
  discard AppendMenuW(barra, MF_POPUP, cast[UINT_PTR](hSubMenu), "&Menu")

  hSubConfig = CreatePopupMenu()
  discard AppendMenuW(hSubConfig, MF_STRING, UINT_PTR(ID_MENU_CONFIGURACOES), "Configurações do &aplicativo\tF4")
  discard AppendMenuW(hSubConfig, MF_STRING, UINT_PTR(ID_MENU_TRANSCRICAO), "Configurações do &WhatsApp\tCtrl+,")
  discard AppendMenuW(barra, MF_POPUP, cast[UINT_PTR](hSubConfig), "&Configurações")

  hSubAjuda = CreatePopupMenu()
  discard AppendMenuW(hSubAjuda, MF_STRING, UINT_PTR(ID_MENU_ATALHOS), "&Atalhos\tF1")
  discard AppendMenuW(hSubAjuda, MF_STRING, UINT_PTR(ID_MENU_VERIFICAR_ATUALIZACOES), "&Verificar atualizações")
  discard AppendMenuW(barra, MF_POPUP, cast[UINT_PTR](hSubAjuda), "A&juda")

  discard SetMenu(hwnd, barra)
  discard DrawMenuBar(hwnd)

proc habilitarDesconectar*(sim: bool) =
  ## Só faz sentido com a lista de conversas aberta; nas outras telas os itens de sessão ficam indisponíveis.
  if hSubMenu == 0: return
  let estado: UINT = if sim: MF_ENABLED else: MF_GRAYED
  discard EnableMenuItem(hSubMenu, UINT(ID_MENU_NOVA_CONVERSA), UINT(MF_BYCOMMAND) or estado)
  discard EnableMenuItem(hSubMenu, UINT(ID_MENU_DESCONECTAR), UINT(MF_BYCOMMAND) or estado)

proc tratarComandoMenu*(hwnd: HWND, id: int, hFont: HFONT = 0): bool =
  ## true se o comando era do menu (e já foi tratado).
  let fonte = if hFont != 0: hFont else: hFonteMenu
  if id == ID_MENU_NOVA_CONVERSA:
    abrirNovaConversa()
    return true
  if id == ID_MENU_DESCONECTAR:
    pedirDesconectar()
    return true
  if id == ID_MENU_CONFIGURACOES:
    configuracoes.abrirConfiguracoes(hwnd, fonte)
    return true
  if id == ID_MENU_TRANSCRICAO:
    configview.abrirConfiguracoes(hwnd, fonte)
    return true
  if id == ID_MENU_ATALHOS:
    mostrarAjudaAtalhos(hwnd)
    return true
  if id == ID_MENU_VERIFICAR_ATUALIZACOES:
    atualizadorapp.verificarAtualizacoes(hwnd, true)
    return true
  if id == ID_MENU_FECHAR:
    fecharPausando = true
    discard PostMessageW(hwnd, WM_CLOSE, 0, 0)   # passa pelo WM_CLOSE: o aviso de atualização continua valendo
    return true
  false
