## Part of chatview.nim (included: same module, same variables, same order).
## Chat screen keyboard: tabs, filters, search, chat list, Tab order and F5.

proc handleTabSwitch(key: KeyPress): KeyOutcome =
  ## Ctrl+Tab / Ctrl+Shift+Tab only in the tabs, the filters or the list. In the message field they do not switch tabs.
  if key.wParam == VK_TAB and key.ctrl and not key.alt and
     (key.focus == hwndTabs or key.focus == hwndListConv or ehBotaoFiltro(key.focus)):
    if not key.repeated:
      let n = N_GUIAS
      let prox = if key.shift: (indiceGuia() + n - 1) mod n else: (indiceGuia() + 1) mod n
      selecionarAbaPorIndice(prox, key.focus)
    return keyHandled
  keyNotMine

proc handleTabsDownArrow(key: KeyPress): KeyOutcome =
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

proc handleSearchField(key: KeyPress): KeyOutcome =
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

proc handleTabActionButton(key: KeyPress): KeyOutcome =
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

proc handleChatList(key: KeyPress): KeyOutcome =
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
    if linha >= 0 and linha < listaConvIds.len and acharLigacao(listaConvIds[linha], r) and ehLink(r):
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

proc handleSearchAndTabNumbers(key: KeyPress): KeyOutcome =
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
    if abaIdx >= 0 and abaIdx < N_GUIAS:
      if not key.repeated:
        selecionarAbaPorIndice(abaIdx, key.focus, irParaLista = true)
      return keyHandled
  keyNotMine

proc focusPreviousControl(key: KeyPress): KeyOutcome =
  ## Shift+Tab from the controls outside the message bar.
  for i in 0 ..< ctlItens.len:
    if key.focus == ctlItens[i]:
      if i == 0: discard SetFocus(hwndBtnGravar)
      else: discard SetFocus(ctlRemover[i - 1])
      return keyHandled
    if key.focus == ctlRemover[i]:
      discard SetFocus(ctlItens[i])
      return keyHandled
  if key.focus == hwndBtnMaisOpcoes:   # first control of the conversation panel
    return keyHandled
  elif key.focus == hwndBtnLigar:
    discard SetFocus(hwndBtnMaisOpcoes)
    return keyHandled
  elif key.focus == hwndBtnDados:
    discard SetFocus(hwndBtnLigar)
    return keyHandled
  elif key.focus == hwndListFix:
    focarNomeDoContato()
    return keyHandled
  elif key.focus == hwndListCom:
    if fixadasVisiveis() and IsWindowVisible(hwndListFix) != 0: focarListaFixadas()
    else: focarNomeDoContato()
    return keyHandled
  elif key.focus == hwndListMsg:
    if comAvisos and IsWindowVisible(hwndListCom) != 0: focarListaCom()
    elif fixadasVisiveis() and IsWindowVisible(hwndListFix) != 0: focarListaFixadas()
    else: focarNomeDoContato()
    return keyHandled
  elif key.focus == hwndEditMsg or key.focus == hwndAvisoSoAdmin:
    focarMensagens()
    return keyHandled
  elif key.focus == hwndBtnGravar:
    discard SetFocus(hwndBtnEnviar)
    return keyHandled
  elif key.focus == hwndBtnEnviar:
    discard SetFocus(hwndBtnAnexar)
    return keyHandled
  elif key.focus == hwndBtnAnexar:
    discard SetFocus(hwndBtnEmojis)
    return keyHandled
  elif key.focus == hwndBtnEmojis:
    discard SetFocus(hwndEditMsg)
    return keyHandled
  elif key.focus == hwndBtnReprod:
    discard SetFocus(hwndBtnAnexar)
    return keyHandled
  keyNotMine

proc focusNextControl(key: KeyPress): KeyOutcome =
  ## Tab from the controls outside the message bar.
  for i in 0 ..< ctlItens.len:
    if key.focus == ctlItens[i]:
      discard SetFocus(ctlRemover[i])
      return keyHandled
    if key.focus == ctlRemover[i]:
      if i + 1 < ctlItens.len:
        discard SetFocus(ctlItens[i + 1])
      else:
        return keyHandled
      return keyHandled
  if key.focus == hwndBtnGravar and ctlItens.len > 0:
    discard SetFocus(ctlItens[0])
    return keyHandled
  if key.focus == hwndBtnMaisOpcoes:
    discard SetFocus(hwndBtnLigar)
    return keyHandled
  if key.focus == hwndBtnLigar:
    focarNomeDoContato()
    return keyHandled
  elif key.focus == hwndBtnDados:
    if fixadasVisiveis() and IsWindowVisible(hwndListFix) != 0: focarListaFixadas()
    elif comAvisos and IsWindowVisible(hwndListCom) != 0: focarListaCom()
    else: focarMensagens()
    return keyHandled
  elif key.focus == hwndListFix:
    if comAvisos and IsWindowVisible(hwndListCom) != 0: focarListaCom()
    else: focarMensagens()
    return keyHandled
  elif key.focus == hwndListCom:
    focarMensagens()
    return keyHandled
  elif key.focus == hwndListMsg:
    focarComposicao()
    return keyHandled
  elif key.focus == hwndAvisoSoAdmin:   # last control of the conversation when only admins can send
    return keyHandled
  elif key.focus == hwndEditMsg:
    discard SetFocus(hwndBtnEmojis)
    return keyHandled
  elif key.focus == hwndBtnEmojis:
    discard SetFocus(hwndBtnAnexar)
    return keyHandled
  elif key.focus == hwndBtnAnexar:
    discard SetFocus(hwndBtnEnviar)
    return keyHandled
  elif key.focus == hwndBtnEnviar:
    discard SetFocus(hwndBtnGravar)
    return keyHandled
  elif key.focus == hwndBtnGravar or key.focus == hwndBtnReprod:
    return keyHandled
  keyNotMine

proc handleTabOrder(key: KeyPress): KeyOutcome =
  ## Tab and Shift+Tab: first the message bar and the attachments, then the other controls of the conversation.
  if key.wParam == VK_TAB and not key.ctrl and not key.alt:
    let shift = (GetKeyState(VK_SHIFT) and 0x8000) != 0
    var cadeia: seq[HWND] = @[hwndEditMsg]
    cadeia.add botoesBarra()
    for i in 0 ..< min(ctlItens.len, ctlRemover.len):
      cadeia.add ctlItens[i]
      cadeia.add ctlRemover[i]
    let pos = cadeia.find(key.focus)
    if pos >= 0:
      if shift:
        if pos == 0:
          # In the message field, Shift+Tab goes back to the history, on the message where it was.
          focarMensagens()
        else:
          discard SetFocus(cadeia[pos - 1])
      else:
        if pos == cadeia.len - 1:
          return keyHandled
        else:
          discard SetFocus(cadeia[pos + 1])
      return keyHandled
    if shift: return focusPreviousControl(key)
    return focusNextControl(key)
  keyNotMine

proc handleRefresh(key: KeyPress): KeyOutcome =
  ## F5: refreshes the list of the current tab.
  if key.wParam == VK_F5:
    if hwndTabs != 0 and SendMessageW(hwndTabs, TABM_LER_SEL, 0, 0).int == ABA_STATUS:
      if not carregandoStatus:
        carregandoStatus = true
        enviarComando(CMD_LISTAR_STATUS)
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
