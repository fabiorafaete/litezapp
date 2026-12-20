## Keeps, restores and describes the focus of the main window.

import winim/lean
import accessibility, winutil, background, transcription_choices, i18n, chat_controls, chat_layout, chat_tab_info,
  chat_windows, message_rows
import main_screens, main_window_state
from status_controls import statusJanelaAberta

proc descricaoFoco(h: HWND): string =
  if h == hwndListConv:
    let idx = SendMessageW(hwndListConv, LB_GETCURSEL, 0, 0).int
    if idx >= 0: listaTexto(hwndListConv, idx)
    else: t("Conversas", "Chats", "Chats")
  elif h == hwndListMsg:
    let idx = SendMessageW(hwndListMsg, LB_GETCURSEL, 0, 0).int
    if idx >= 0: listaTexto(hwndListMsg, idx)
    else: t("Histórico de mensagens", "Message history", "Historial de mensajes")
  elif h == hwndListFix: descricaoFixadas()
  elif h == hwndEditMsg: rotuloCampoMsg()
  elif h == hwndEditBusca: rotuloBuscaAtual()
  elif h == hwndTabs: nomeAbaAtual()
  elif ehBotaoFiltro(h): nomeFiltroAtual()
  elif h == hwndEditNum: t("Número de telefone", "Phone number", "Número de teléfono")
  elif h == hwndEditAviso: t("Termo de aceite. ", "Acceptance notice. ", "Término de aceptación. ") & getWinText(h)
  elif h == hwndEditCod: t("Código: ", "Code: ", "Código: ") & soletrar(getWinText(h))
  else: getWinText(h)

proc daJanelaPrincipal(h: HWND): bool =
  ## Controle da janela principal. A janela da chamada roda nesta mesma thread: o foco nela não pode ser
  ## lembrado aqui, senão voltar à janela principal devolveria o foco à chamada (e prenderia o usuário nela).
  h != 0 and h != hwndMain and IsChild(hwndMain, h) != 0

proc restaurarFocoGlobal*() =
  var alvo = ultimoControleFocado
  if not daJanelaPrincipal(alvo) or IsWindowVisible(alvo) == 0 or IsWindowEnabled(alvo) == 0:
    alvo = controlePadraoDaTela()
  ultimoFoco = 0
  if alvo != 0:
    discard SetFocus(alvo)
    if not leitorDeTelaAtivo():
      let d = descricaoFoco(alvo)
      if d.len > 0:
        falar(d)
    ultimoFoco = alvo

proc handleActivation*(wParam: WPARAM) =
  let estado = (wParam and 0xFFFF).int
  if estado == WA_INACTIVE:
    let f = GetFocus()
    if daJanelaPrincipal(f):
      ultimoControleFocado = f
    ultimoFoco = 0
  elif menuPrincipalAberto:
    focoPendenteAposMenu = true
  elif configJanelaAberta():
    focarConfig()
  else:
    restaurarFocoGlobal()

proc leaveMenuLoop*() =
  menuPrincipalAberto = false
  if focoPendenteAposMenu:
    focoPendenteAposMenu = false
    if not configJanelaAberta() and not escondido:
      restaurarFocoGlobal()

proc trackFocus*(foco: HWND) =
  ## Remembers the focused control and, without a screen reader, speaks it.
  if foco != 0 and foco != hwndMain and
     not configJanelaAberta() and not statusJanelaAberta() and IsWindowVisible(foco) != 0:
    if daJanelaPrincipal(foco): ultimoControleFocado = foco
    if foco != ultimoFoco:
      ultimoFoco = foco
      if not leitorDeTelaAtivo():
        let d = descricaoFoco(foco)
        if d.len > 0: falar(d)
