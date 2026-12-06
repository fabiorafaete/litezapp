## Menu principal da janela. Alt (soltar) abre a barra de menu e seta para baixo abre as opções:
##   Desconectar desse dispositivo  (pergunta se tem certeza)
##   Configurações / Transcrição    (opções do aplicativo e do Whisper)
##   Fechar                         (fecha o programa E pausa tudo: o servidor do WhatsApp é encerrado)
## Alt+F4 e o X da janela também fecham o programa, mas o servidor continua ativo (ver wppapi.nim).
import winim/lean
import chatview, configview, configuracoes
import atualizadorapp

const
  ID_MENU_DESCONECTAR* = 9001
  ID_MENU_FECHAR*      = 9002
  ID_MENU_VERIFICAR_ATUALIZACOES* = 9003
  ID_MENU_CONFIGURACOES* = 9004
  ID_MENU_TRANSCRICAO*   = 9005

var
  fecharPausando* = false     ## true quando o fechamento veio do item Fechar: derruba o servidor
  hSubMenu: HMENU = 0
  hFonteMenu: HFONT = 0

proc criarMenuPrincipal*(hwnd: HWND, hFont: HFONT = 0) =
  hFonteMenu = hFont
  let barra = CreateMenu()
  hSubMenu = CreatePopupMenu()
  discard AppendMenuW(hSubMenu, MF_STRING, UINT_PTR(ID_MENU_DESCONECTAR), "&Desconectar desse dispositivo")
  discard AppendMenuW(hSubMenu, MF_STRING, UINT_PTR(ID_MENU_VERIFICAR_ATUALIZACOES), "&Verificar atualizações")
  discard AppendMenuW(hSubMenu, MF_STRING, UINT_PTR(ID_MENU_CONFIGURACOES), "&Configurações")
  discard AppendMenuW(hSubMenu, MF_STRING, UINT_PTR(ID_MENU_TRANSCRICAO), "Configurações do &WhatsApp")
  discard AppendMenuW(hSubMenu, MF_STRING, UINT_PTR(ID_MENU_FECHAR), "&Fechar")
  discard AppendMenuW(barra, MF_POPUP, cast[UINT_PTR](hSubMenu), "&Menu principal")
  discard SetMenu(hwnd, barra)
  discard DrawMenuBar(hwnd)

proc habilitarDesconectar*(sim: bool) =
  ## Só faz sentido com a lista de conversas aberta; nas outras telas o item fica indisponível.
  if hSubMenu == 0: return
  let estado: UINT = if sim: MF_ENABLED else: MF_GRAYED
  discard EnableMenuItem(hSubMenu, UINT(ID_MENU_DESCONECTAR), UINT(MF_BYCOMMAND) or estado)

proc tratarComandoMenu*(hwnd: HWND, id: int, hFont: HFONT = 0): bool =
  ## true se o comando era do menu (e já foi tratado).
  let fonte = if hFont != 0: hFont else: hFonteMenu
  if id == ID_MENU_DESCONECTAR:
    pedirDesconectar()
    return true
  if id == ID_MENU_VERIFICAR_ATUALIZACOES:
    atualizadorapp.verificarAtualizacoes(hwnd, true)
    return true
  if id == ID_MENU_CONFIGURACOES:
    configuracoes.abrirConfiguracoes(hwnd, fonte)
    return true
  if id == ID_MENU_TRANSCRICAO:
    configview.abrirConfiguracoes(hwnd, fonte)
    return true
  if id == ID_MENU_FECHAR:
    fecharPausando = true
    discard PostMessageW(hwnd, WM_CLOSE, 0, 0)   # passa pelo WM_CLOSE: o aviso de atualização continua valendo
    return true
  false
