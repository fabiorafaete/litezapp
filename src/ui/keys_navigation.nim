## Keys of the tabs, the search field and the chat list, and the Tab order.

import winim/lean
import std/strutils
import accessibility, winutil, wppapi, attachments, status_data, status_sync, chat_list, calls_tab,
  call_log, whatsapp_link_dialog, i18n
import channels_tab, chat_access, chat_controls, chat_layout, chat_list_menu, chat_list_state, chat_list_view,
  chat_search, chat_tab_info, chat_tabs, chat_windows, community_groups_list, group_state, key_press,
  open_chat_state, pinned_messages

proc handleTabSwitch*(key: KeyPress): KeyOutcome =
  ## Ctrl+Tab / Ctrl+Shift+Tab only in the tabs, the filters or the list. In the message field they do not switch tabs.
  if key.wParam == VK_TAB and key.ctrl and not key.alt and
     (key.focus == hwndTabs or key.focus == hwndListConv or ehBotaoFiltro(key.focus)):
    if not key.repeated:
      let n = TAB_TOTAL
      let prox = if key.shift: (indiceGuia() + n - 1) mod n else: (indiceGuia() + 1) mod n
      selecionarAbaPorIndice(prox, key.focus)
    return keyHandled
  keyNotMine

proc handleTabsDownArrow*(key: KeyPress): KeyOutcome =
  ## Tabs: Down goes to the next block (filters, tab button or list).
  if key.focus == hwndTabs and not key.ctrl and not key.alt and not key.shift and key.wParam == VK_DOWN:
    if naGuiaConversas() and IsWindowEnabled(hwndRadTodas) != 0:
      focarFiltroMarcado()
      if not leitorDeTelaAtivo(): falar(nomeFiltroAtual() & ".")
    elif botaoDaAba() != 0:
      discard SetFocus(botaoDaAba())
      falarBotaoDaAba()
    else:
      discard SetFocus(hwndListConv)
    return keyHandled
  keyNotMine

proc handleSearchField*(key: KeyPress): KeyOutcome =
  ## Search field: arrows, Enter and Esc.
  if key.focus == hwndEditBusca and not key.alt and not key.ctrl:
    if key.wParam == VK_DOWN:          # go straight down to the results
      if botaoDaAba() != 0:
        discard SetFocus(botaoDaAba())
        falarBotaoDaAba()
        return keyHandled
      if listaConvIds.len > 0 or statusGruposVisiveis.len > 0 or abaCanaisAtiva():
        discard SetFocus(hwndListConv)
        if SendMessageW(hwndListConv, LB_GETCURSEL, 0, 0).int < 0:
          discard SendMessageW(hwndListConv, LB_SETCURSEL, 0, 0)
      else:
        falar(textoContagemConversas())
      return keyHandled
    if key.wParam == VK_UP:
      return keyHandled                      # it is the top: do not let Windows jump to another control
    if key.wParam == VK_RETURN:
      dispararBuscaConteudo(true)
      return keyHandled
    if key.wParam == VK_ESCAPE:
      if getWinText(hwndEditBusca).len > 0:
        setWinText(hwndEditBusca, "")
        falar(t("Pesquisa limpa.", "Search cleared.", "Búsqueda limpia."))
      else:
        discard SetFocus(hwndListConv)
      return keyHandled
  keyNotMine

proc handleTabActionButton*(key: KeyPress): KeyOutcome =
  ## Tab button: New status (Status) or Create call link (Calls).
  if key.focus != 0 and key.focus == botaoDaAba() and not key.ctrl and not key.alt and not key.shift:
    if key.wParam == VK_UP:
      discard SetFocus(hwndEditBusca)
      falar(rotuloBuscaAtual() & ".")
      return keyHandled
    if key.wParam == VK_DOWN:
      discard SetFocus(hwndListConv)
      if SendMessageW(hwndListConv, LB_GETCOUNT, 0, 0).int > 0 and
         SendMessageW(hwndListConv, LB_GETCURSEL, 0, 0).int < 0:
        discard SendMessageW(hwndListConv, LB_SETCURSEL, 0, 0)
      return keyHandled
    if key.wParam == VK_RETURN or key.wParam == VK_SPACE:
      if not key.repeated:
        if key.focus == hwndBtnCriarLink: abrirCriarLink() else: abrirNovoStatus()
      return keyHandled
  keyNotMine

proc handleChatList*(key: KeyPress): KeyOutcome =
  ## Chat list and its options button (Enter, Space or Down); the Applications key opens the chat menu.
  if key.focus == hwndBtnOpcoesLista and not key.ctrl and not key.alt and not key.shift and
     (key.wParam == VK_RETURN or key.wParam == VK_SPACE or key.wParam == VK_DOWN):
    if not key.repeated: abrirMenuLista()
    return keyHandled
  if key.focus == hwndListConv and key.wParam == VK_APPS and not key.ctrl and not key.alt:
    if not key.repeated: abrirMenuConversa()
    return keyHandled
  # Ctrl+C on a call link in the Calls tab: copy the link (same as "Copy link" in the menu).
  if key.focus == hwndListConv and key.wParam == ord('C') and key.ctrl and not key.alt and not key.shift and abaLigacoesAtiva():
    let linha = SendMessageW(hwndListConv, LB_GETCURSEL, 0, 0).int
    var r: RegistroLigacao
    if linha >= 0 and linha < listaConvIds.len and findCall(listaConvIds[linha], r) and ehLink(r):
      if not key.repeated: copiarLink(hwndPai, r.link)
      return keyHandled
  # Up on the first row -> search (or the tab button). Holding the key stops at the top.
  if key.focus == hwndListConv and key.wParam == VK_UP and not key.ctrl and not key.alt and not key.shift and
     SendMessageW(hwndListConv, LB_GETCURSEL, 0, 0).int <= 0:
    if key.repeated: return keyHandled
    if botaoDaAba() != 0:
      discard SetFocus(botaoDaAba())
      falarBotaoDaAba()
    else:
      discard SetFocus(hwndEditBusca)
      falar(rotuloBuscaAtual() & ".")
    return keyHandled
  keyNotMine

proc handleSearchAndTabNumbers*(key: KeyPress): KeyOutcome =
  ## Ctrl+F goes to the search field; Ctrl+number (also on the numeric keypad) chooses the tab.
  if key.ctrl and not key.alt and key.wParam == ord('F').WPARAM and key.focus != hwndEditMsg:
    discard SetFocus(hwndEditBusca)
    falar(rotuloBuscaAtual() & ".")
    return keyHandled

  if key.ctrl and not key.alt and not key.shift:
    let k = key.wParam.int
    let abaIdx =
      if k >= ord('1') and k <= ord('9'): k - ord('1')
      elif k >= VK_NUMPAD1 and k <= VK_NUMPAD9: k - VK_NUMPAD1
      else: -1
    if abaIdx >= 0 and abaIdx < TAB_TOTAL:
      if not key.repeated:
        selecionarAbaPorIndice(abaIdx, key.focus, irParaLista = true)
      return keyHandled
  keyNotMine

proc conversationTabOrder(): seq[HWND] =
  ## Every Tab stop of the open conversation, from the top to the attachments.
  result = @[hwndBtnMaisOpcoes, hwndBtnLigar, hwndBtnDados]
  if fixadasVisiveis(): result.add hwndListFix
  if comAvisos: result.add hwndListCom
  result.add hwndListMsg
  if chatAbertoId.endsWith("@newsletter"): return   # channels are read-only: nothing below the messages
  if somenteLeituraCom():
    result.add hwndAvisoSoAdmin
    return
  result.add hwndEditMsg
  result.add botoesBarra()
  for i in 0 ..< min(ctlItens.len, ctlRemover.len):
    result.add ctlItens[i]
    result.add ctlRemover[i]

proc focusConversationControl(h: HWND) =
  ## The lists choose their row before they get the focus.
  if h == hwndListFix: focarListaFixadas()
  elif h == hwndListCom: focarListaCom()
  elif h == hwndListMsg: focarMensagens()
  else: discard SetFocus(h)

proc handleTabOrder*(key: KeyPress): KeyOutcome =
  ## Tab and Shift+Tab inside the open conversation. They go around: after the last control comes the first.
  if key.wParam != VK_TAB or key.ctrl or key.alt: return keyNotMine
  let order = conversationTabOrder()
  if key.focus notin order: return keyNotMine
  let target = nextTabStop(order, key.focus, backwards = key.shift)
  if target != key.focus: focusConversationControl(target)
  keyHandled

proc handleRefresh*(key: KeyPress): KeyOutcome =
  ## F5: refreshes the list of the current tab.
  if key.wParam == VK_F5:
    if hwndTabs != 0 and SendMessageW(hwndTabs, TABM_LER_SEL, 0, 0).int == TAB_STATUS:
      requestStatusList()
      falar(t("Atualizando status.", "Updating status.", "Actualizando estados."))
      return keyHandled
    if abaCanaisAtiva():
      pedirCanais(forcar = true)
      falar(t("Atualizando canais.", "Updating channels.", "Actualizando canales."))
      return keyHandled
    enviarComando(CMD_ATUALIZAR)
    falar(t("Atualizando conversas.", "Updating chats.", "Actualizando chats."))
    return keyHandled
  keyNotMine
