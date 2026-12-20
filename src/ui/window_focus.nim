## Keeps, restores and describes the focus of the main window.

import winim/lean
import accessibility, winutil, background, transcription_choices, i18n, chat_controls, chat_layout, chat_tab_info,
  chat_windows, message_rows
import message_buttons, main_screens, main_window_state
from status_controls import statusJanelaAberta

proc focusDescription(h: HWND): string =
  if h == hwndChatList:
    let idx = SendMessageW(hwndChatList, LB_GETCURSEL, 0, 0).int
    if idx >= 0: listaTexto(hwndChatList, idx)
    else: t("Conversas", "Chats", "Chats")
  elif h == hwndMessageList:
    let idx = SendMessageW(hwndMessageList, LB_GETCURSEL, 0, 0).int
    if idx >= 0: listaTexto(hwndMessageList, idx)
    else: t("Histórico de mensagens", "Message history", "Historial de mensajes")
  elif h == hwndPinnedList: pinnedDescription()
  elif h == hwndLinkList: t("Links da mensagem", "Links in the message", "Enlaces del mensaje") & ". " & selectedLink()
  elif h == hwndEditMessage: messageFieldLabel()
  elif h == hwndEditSearch: currentSearchLabel()
  elif h == hwndTabs: currentTabName()
  elif isFilterButton(h): currentFilterName()
  elif h == hwndEditPhone: t("Número de telefone", "Phone number", "Número de teléfono")
  elif h == hwndEditWelcome: getWinText(h)
  elif h == hwndEditNotice: t("Termo de aceite. ", "Acceptance notice. ", "Término de aceptación. ") & getWinText(h)
  elif h == hwndEditCode: t("Código: ", "Code: ", "Código: ") & soletrar(getWinText(h))
  else: getWinText(h)

proc belongsToMainWindow(h: HWND): bool =
  ## Controle da janela principal. A janela da chamada roda nesta mesma thread: o foco nela não pode ser
  ## lembrado aqui, senão voltar à janela principal devolveria o foco à chamada (e prenderia o usuário nela).
  h != 0 and h != hwndMain and IsChild(hwndMain, h) != 0

proc restoreGlobalFocus*() =
  var alvo = lastFocusedControl
  if not belongsToMainWindow(alvo) or IsWindowVisible(alvo) == 0 or IsWindowEnabled(alvo) == 0:
    alvo = defaultControlOfScreen()
  lastFocus = 0
  if alvo != 0:
    discard SetFocus(alvo)
    if not leitorDeTelaAtivo():
      let d = focusDescription(alvo)
      if d.len > 0:
        falar(d)
    lastFocus = alvo

proc handleActivation*(wParam: WPARAM) =
  let estado = (wParam and 0xFFFF).int
  if estado == WA_INACTIVE:
    let f = GetFocus()
    if belongsToMainWindow(f):
      lastFocusedControl = f
    lastFocus = 0
  elif mainMenuOpen:
    pendingFocusAfterMenu = true
  elif configJanelaAberta():
    focarConfig()
  else:
    restoreGlobalFocus()

proc leaveMenuLoop*() =
  mainMenuOpen = false
  if pendingFocusAfterMenu:
    pendingFocusAfterMenu = false
    if not configJanelaAberta() and not escondido:
      restoreGlobalFocus()

proc trackFocus*(foco: HWND) =
  ## Remembers the focused control and, without a screen reader, speaks it.
  if foco != 0 and foco != hwndMain and
     not configJanelaAberta() and not statusJanelaAberta() and IsWindowVisible(foco) != 0:
    if belongsToMainWindow(foco): lastFocusedControl = foco
    if foco != lastFocus:
      lastFocus = foco
      if not leitorDeTelaAtivo():
        let d = focusDescription(foco)
        if d.len > 0: falar(d)
