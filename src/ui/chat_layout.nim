## Position and visibility of the controls, and moving the focus inside the open chat.

import winim/lean
import std/strutils
import accessibility, winutil, message_tools, attachments, group_rules, web_video, i18n
import composer_preview, message_buttons, chat_access, chat_controls, chat_tab_info, chat_windows, group_state, mention_state,
  open_chat_state

proc placeVideoPanel*() =
  ## Canto superior direito da lista de mensagens, 16:9, por cima dela (a lista não pinta por baixo).
  if hwndVideoPanel == 0 or hwndMessageList == 0: return
  var rc: RECT
  if GetWindowRect(hwndMessageList, rc.addr) == 0: return
  discard MapWindowPoints(0, hwndChatParent, cast[ptr POINT](rc.addr), 2)
  let larLista = int(rc.right - rc.left)
  let altLista = int(rc.bottom - rc.top)
  var w = min(480, larLista div 2)
  var h = w * 9 div 16
  if h > altLista:
    h = altLista
    w = h * 16 div 9
  if w < 2 or h < 2: return
  discard SetWindowPos(hwndVideoPanel, HWND_TOP, int32(rc.right) - w.int32, rc.top, w.int32, h.int32,
                       SWP_NOACTIVATE)
  ajustarVideoWeb()

proc layoutChatScreen*(w, h: int) =
  lastLayoutW = w
  lastLayoutH = h
  let lw = if messagePanelOpen: 340 else: w
  let rw = w - lw
  let larBtnOp = min(190, lw div 2)
  let altGuia = 34
  let altFiltro = 52
  let altBusca = 58
  mover(hwndLblSearch, 0, 0, lw - larBtnOp, 24)
  mover(hwndBtnListOptions, lw - larBtnOp, 0, larBtnOp, 24)
  mover(hwndEditSearch, 0, 24, lw, 32)
  mover(hwndTabs, 0, altBusca, lw, altGuia)
  let naGuiaConv = onChatsTab()
  let naAbaStatus = statusTabActive()
  if hwndFilterGroup != 0:
    discard ShowWindow(hwndFilterGroup, if naGuiaConv: SW_SHOW else: SW_HIDE)
    if naGuiaConv: mover(hwndFilterGroup, 0, altBusca + altGuia, lw, altFiltro)
  # Each filter as wide as its name needs, in percent.
  var filterX = 0
  for (hb, percent) in [(hwndRadAll, 18), (hwndRadUnread, 25), (hwndRadGroups, 22), (hwndRadCommunities, 35)]:
    if hb == 0: continue
    discard ShowWindow(hb, if naGuiaConv: SW_SHOW else: SW_HIDE)
    discard EnableWindow(hb, if naGuiaConv: TRUE else: FALSE)
    if naGuiaConv:
      let larg = lw * percent div 100
      mover(hb, filterX, altBusca + altGuia + 18, larg, altFiltro - 22)
      filterX += larg
  # HWND_TOP punha os filtros na frente das guias na ordem do Tab. Ficam logo depois da guia.
  if naGuiaConv and hwndTabs != 0:
    for hb in [hwndRadCommunities, hwndRadGroups, hwndRadUnread, hwndRadAll]:
      if hb != 0: discard SetWindowPos(hb, hwndTabs, 0, 0, 0, 0, SWP_NOMOVE or SWP_NOSIZE)
  let naAbaLigacoes = callsTabActive()
  if hwndBtnNewStatus != 0:
    discard ShowWindow(hwndBtnNewStatus, if naAbaStatus: SW_SHOW else: SW_HIDE)
    discard EnableWindow(hwndBtnNewStatus, if naAbaStatus: TRUE else: FALSE)
  if hwndBtnCreateLink != 0:
    discard ShowWindow(hwndBtnCreateLink, if naAbaLigacoes: SW_SHOW else: SW_HIDE)
    discard EnableWindow(hwndBtnCreateLink, if naAbaLigacoes: TRUE else: FALSE)
  var y = altBusca + altGuia
  if naGuiaConv: y += altFiltro
  elif naAbaStatus:
    mover(hwndBtnNewStatus, 0, y, lw, 30)
    y += 32
  elif naAbaLigacoes:
    mover(hwndBtnCreateLink, 0, y, lw, 30)
    y += 32
  mover(hwndChatHeader, 0, y, lw, 22)
  y += 22
  mover(hwndChatList, 0, y, lw, max(h - y, 40))

  mover(hwndBtnInfo, lw, 0, rw - 220, 24)
  mover(hwndBtnCall, lw + rw - 220, 0, 100, 24)
  mover(hwndBtnMoreOptions, lw + rw - 120, 0, 120, 24)
  
  let hFila = alturaFila()
  let base = h - hFila
  var topo = 24
  if messagePanelOpen and pinnedVisible():
    let nFix = min(fixadasChat.len, LIMITE_FIXADAS)
    var altItem = SendMessageW(hwndPinnedList, LB_GETITEMHEIGHT, 0, 0).int
    if altItem <= 0 or altItem > 100: altItem = 20
    let altFix = nFix * altItem + 8
    mover(hwndLblPinned, lw, topo, rw, 22)
    topo += 22
    mover(hwndPinnedList, lw, topo, rw, altFix)
    topo += altFix
  if messagePanelOpen and communityNotices:
    var altItem = SendMessageW(hwndCommunityList, LB_GETITEMHEIGHT, 0, 0).int
    if altItem <= 0 or altItem > 100: altItem = 20
    let altCom = min(max(communityRowMap.len, 2), 8) * altItem + 8
    mover(hwndLblCommunity, lw, topo, rw, 22)
    topo += 22
    mover(hwndCommunityList, lw, topo, rw, altCom)
    topo += altCom
  if messagePanelOpen:
    mover(hwndLblHistory, lw, topo, rw, 22)
    topo += 22
  let altAviso = 36
  # The place of the buttons of the message is always reserved: the list must not change size at each arrow.
  let listEnd = base - (if isReadOnlyChat(): altAviso else: 140) - MESSAGE_BUTTONS_HEIGHT
  mover(hwndMessageList, lw, topo, rw, max(listEnd - topo, 50))
  reserveMessageButtons(lw, listEnd, rw)
  mover(hwndAdminsOnlyNotice, lw, base - altAviso, rw, altAviso)
  if mentionPickerOpen and mentionCandidates.len > 0 and messagePanelOpen and not isReadOnlyChat():
    var altItem = SendMessageW(hwndMentionList, LB_GETITEMHEIGHT, 0, 0).int
    if altItem <= 0 or altItem > 100: altItem = 20
    let altMenc = min(mentionCandidates.len, 6) * altItem + 8
    mover(hwndMentionList, lw, max(topo, base - 140 - altMenc), min(rw, 420), altMenc)
    discard EnableWindow(hwndMentionList, TRUE)
    discard ShowWindow(hwndMentionList, SW_SHOWNA)
    discard BringWindowToTop(hwndMentionList)
  elif hwndMentionList != 0:
    discard ShowWindow(hwndMentionList, SW_HIDE)
    discard EnableWindow(hwndMentionList, FALSE)
  mover(hwndLblMessage, lw, base - 140, rw, 24)
  mover(hwndEditMessage, lw, base - 116, rw, 56)

  let bs = barButtons()
  let bw = rw div bs.len
  for i, hb in bs:
    let larg = if i == bs.len - 1: rw - bw * i else: bw
    mover(hb, lw + bw * i, base - 60, larg, 60)
  posicionarFila(lw, base, rw)
  if hwndVideoPanel != 0 and IsWindowVisible(hwndVideoPanel) != 0: placeVideoPanel()

proc showControl*(h: HWND, visivel: bool) =
  if h == 0: return
  discard ShowWindow(h, if visivel: SW_SHOW else: SW_HIDE)
  discard EnableWindow(h, if visivel: TRUE else: FALSE)

proc refreshVoiceBar*() =
  let rotulo = if voiceState == 1: t("Parar gravação", "Stop recording", "Detener grabación")
               else: t("Mensagem de voz", "Voice message", "Mensaje de voz")
  if getWinText(hwndBtnRecord) != rotulo: setWinText(hwndBtnRecord, rotulo)
  if messagePanelOpen:
    let ativos = if isReadOnlyChat(): newSeq[HWND]() else: barButtons()
    let f = GetFocus()
    for hb in [hwndBtnPlay, hwndBtnDiscard, hwndBtnRemovePreview, hwndBtnEmojis, hwndBtnAttach, hwndBtnSend, hwndBtnRecord, hwndBtnPcAudio]:
      showControl(hb, hb in ativos)
    if f != 0 and f notin ativos and
       f in [hwndBtnPlay, hwndBtnDiscard, hwndBtnRemovePreview, hwndBtnEmojis, hwndBtnAttach, hwndBtnSend, hwndBtnRecord, hwndBtnPcAudio]:
      discard SetFocus(if isReadOnlyChat(): hwndMessageList else: hwndEditMessage)
  if lastLayoutW > 0: layoutChatScreen(lastLayoutW, lastLayoutH)

proc syncSendButton*() =
  ## Mostra ou esconde Enviar quando o campo, a fila ou a gravação mudam. Não refaz a barra à toa.
  let quer = hasSomethingToSend()
  let mostra = hwndBtnSend != 0 and IsWindowVisible(hwndBtnSend) != 0 and IsWindowEnabled(hwndBtnSend) != 0
  if quer == mostra: return
  refreshVoiceBar()

proc showMessagePanel*(visivel: bool) =
  messagePanelOpen = visivel
  for h in messagePanelControls():
    showControl(h, visivel)
  if not visivel:
    for hb in [hwndBtnPlay, hwndBtnDiscard, hwndBtnRemovePreview, hwndBtnEmojis, hwndBtnAttach, hwndBtnSend, hwndBtnRecord, hwndBtnPcAudio,
               hwndLblMessage, hwndEditMessage, hwndAdminsOnlyNotice, hwndLblCommunity, hwndCommunityList]:
      showControl(hb, false)
  refreshMessageButtons()
  refreshVoiceBar()

proc refreshPinnedUi*() =
  ## Reflete fixadasChat na área "Mensagens fixadas": o rótulo traz a contagem ("2 mensagens fixadas") e
  ## cada linha é "remetente: prévia", da mais recente para a mais antiga. Sem fixadas, some por completo.
  if hwndPinnedList == 0 or hwndLblPinned == 0: return
  podarFixadas()
  let n = fixadasChat.len
  let mostrar = messagePanelOpen and n > 0
  let linhaAntes = SendMessageW(hwndPinnedList, LB_GETCURSEL, 0, 0).int
  let idAntes = if linhaAntes >= 0 and linhaAntes < pinnedRowIds.len: pinnedRowIds[linhaAntes] else: ""
  pinnedRowIds.setLen(0)
  discard SendMessageW(hwndPinnedList, WM_SETREDRAW, 0, 0)
  try:
    discard SendMessageW(hwndPinnedList, LB_RESETCONTENT, 0, 0)
    var sel = -1
    for i, f in fixadasChat:
      listaAdicionar(hwndPinnedList, linhaFixada(f))
      pinnedRowIds.add f.id
      if f.id == idAntes: sel = i
    if n > 0:
      if sel < 0: sel = min(max(linhaAntes, 0), n - 1)
      discard SendMessageW(hwndPinnedList, LB_SETCURSEL, sel.WPARAM, 0)
  finally:
    discard SendMessageW(hwndPinnedList, WM_SETREDRAW, 1, 0)
    discard InvalidateRect(hwndPinnedList, nil, TRUE)
  if n > 0:
    let t = textoQtdFixadas(n)
    if getWinText(hwndLblPinned) != t: setWinText(hwndLblPinned, t)
  if not mostrar and GetFocus() == hwndPinnedList:   # o foco não pode ficar num controle que some
    discard SetFocus(if messagePanelOpen: hwndMessageList else: hwndChatList)
  showControl(hwndLblPinned, mostrar)
  showControl(hwndPinnedList, mostrar)
  if lastLayoutW > 0: layoutChatScreen(lastLayoutW, lastLayoutH)

proc pinnedDescription*(): string =
  ## Fala do foco quando não há leitor de tela: contagem + linha atual.
  result = textoQtdFixadas(fixadasChat.len)
  let idx = SendMessageW(hwndPinnedList, LB_GETCURSEL, 0, 0).int
  if idx >= 0 and idx < pinnedRowIds.len: result &= ". " & listaTexto(hwndPinnedList, idx)

proc goToLastMessage*() =
  ## Foco na última mensagem da conversa (onde se lê quando não dá para escrever).
  let total = SendMessageW(hwndMessageList, LB_GETCOUNT, 0, 0).int
  if total > 0: discard SendMessageW(hwndMessageList, LB_SETCURSEL, (total - 1).WPARAM, 0)   # before the focus: one row is read
  discard SetFocus(hwndMessageList)

proc closeMentionPicker*(anunciar: bool = false) =
  let estavaAberto = mentionPickerOpen
  mentionPickerOpen = false
  chainedMention = false
  mentionStartByte = -1
  mentionCursorByte = -1
  mentionIndex = 0
  lastAnnouncedMention = ""
  mentionCandidates.setLen(0)
  if hwndMentionList != 0:
    discard SendMessageW(hwndMentionList, LB_RESETCONTENT, 0, 0)
    discard ShowWindow(hwndMentionList, SW_HIDE)
    discard EnableWindow(hwndMentionList, FALSE)
  if anunciar and estavaAberto:
    falar(t("Menção cancelada.", "Mention canceled.", "Mención cancelada."))

proc refreshComposerVisibility*() =
  ## Contrato único da barra de baixo: quem pode enviar vê o campo e os botões; quando só admins enviam,
  ## no mesmo lugar fica o aviso "Somente admins podem enviar mensagens neste grupo." (focável, só leitura).
  ## O que some também sai do Tab (showControl desabilita), e o foco nunca fica num controle escondido.
  # Canal não é grupo: sem campo de escrever e sem o aviso de "só admins".
  let canal = openChatId.endsWith("@newsletter")
  let soAdmins = messagePanelOpen and isReadOnlyChat() and not canal
  let compor = messagePanelOpen and not soAdmins and not canal
  # Canal não tem ligação: o botão Ligar some (e sai do Tab).
  if canal and GetFocus() == hwndBtnCall: discard SetFocus(hwndBtnMoreOptions)
  showControl(hwndBtnCall, messagePanelOpen and not canal)
  let aviso = if communityAdmin.len == 0: TEXTO_CARREGANDO_PERMISSAO else: TEXTO_SO_ADMINS_ENVIAM
  if getWinText(hwndAdminsOnlyNotice) != aviso: setWinText(hwndAdminsOnlyNotice, aviso)
  let f = GetFocus()
  showControl(hwndLblMessage, compor)
  showControl(hwndEditMessage, compor)
  showControl(hwndAdminsOnlyNotice, soAdmins)
  if soAdmins:
    closeMentionPicker(false)
    # Estava no campo de escrever quando se soube que só admins enviam: vai para a última mensagem.
    if f == hwndEditMessage or f == hwndBtnEmojis or f == hwndBtnAttach or f == hwndBtnSend or f == hwndBtnRecord or f == hwndBtnPcAudio:
      goToLastMessage()
  elif canal and (f == hwndEditMessage or f == hwndAdminsOnlyNotice or f == hwndBtnEmojis or f == hwndBtnAttach or
                  f == hwndBtnSend or f == hwndBtnRecord or f == hwndBtnPcAudio):
    goToLastMessage()
  elif compor and f == hwndAdminsOnlyNotice:
    discard SetFocus(hwndEditMessage)
  refreshVoiceBar()

proc focusComposer*() =
  ## Área de baixo da conversa: o campo de escrever ou, quando só admins enviam, o aviso.
  if openChatId.endsWith("@newsletter"): goToLastMessage()
  else: discard SetFocus(if isReadOnlyChat(): hwndAdminsOnlyNotice else: hwndEditMessage)

proc focusMessages*() =
  ## Entra na lista de mensagens (Shift+Tab do campo, Tab do cabeçalho). Na primeira vez em cada conversa, na
  ## linha "3 mensagens não lidas" ou, sem nenhuma, na mensagem mais recente. Depois disso o foco volta sempre para a mensagem em
  ## que o usuário estava (ex.: respondeu com Alt+R e voltou); Ctrl+End leva à mais recente.
  ## A seleção muda antes do foco, para a fala do foco ser a mensagem certa.
  let total = SendMessageW(hwndMessageList, LB_GETCOUNT, 0, 0).int
  if total > 0:
    var sel = SendMessageW(hwndMessageList, LB_GETCURSEL, 0, 0).int
    if not historyVisited or sel < 0:
      sel = if unreadOnEntry > 0: messageOfRow.find(UNREAD_ROW) else: -1
      if sel < 0: sel = total - 1
      discard SendMessageW(hwndMessageList, LB_SETCURSEL, sel.WPARAM, 0)
    if messageOfRow.len > 0:       # com a lista ainda em "Carregando...", a entrada de verdade é a próxima
      historyVisited = true
      unreadOnEntry = 0
  discard SetFocus(hwndMessageList)

proc focusLastMessage*() =
  ## Volta da área de baixo para a lista de mensagens, na mensagem selecionada (ou na última).
  discard SetFocus(hwndMessageList)
  let total = SendMessageW(hwndMessageList, LB_GETCOUNT, 0, 0).int
  if total > 0:
    var sel = SendMessageW(hwndMessageList, LB_GETCURSEL, 0, 0).int
    if sel < 0 or sel >= total: sel = total - 1
    discard SendMessageW(hwndMessageList, LB_SETCURSEL, sel.WPARAM, 0)

proc pcAudioButtonName*(expandido: bool) =
  definirNomeAcessivel(hwndBtnPcAudio, rotuloAudioSistema(expandido))

previewChanged = refreshVoiceBar
