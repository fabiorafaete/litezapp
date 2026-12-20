## Position and visibility of the controls, and moving the focus inside the open chat.

import winim/lean
import std/strutils
import accessibility, winutil, message_tools, attachments, group_rules, web_video, i18n
import chat_access, chat_controls, chat_tab_info, chat_windows, group_state, mention_state, message_rows,
  open_chat_state

proc posicionarPainelVideo*() =
  ## Canto superior direito da lista de mensagens, 16:9, por cima dela (a lista não pinta por baixo).
  if hwndPainelVideo == 0 or hwndListMsg == 0: return
  var rc: RECT
  if GetWindowRect(hwndListMsg, rc.addr) == 0: return
  discard MapWindowPoints(0, hwndPai, cast[ptr POINT](rc.addr), 2)
  let larLista = int(rc.right - rc.left)
  let altLista = int(rc.bottom - rc.top)
  var w = min(480, larLista div 2)
  var h = w * 9 div 16
  if h > altLista:
    h = altLista
    w = h * 16 div 9
  if w < 2 or h < 2: return
  discard SetWindowPos(hwndPainelVideo, HWND_TOP, int32(rc.right) - w.int32, rc.top, w.int32, h.int32,
                       SWP_NOACTIVATE)
  ajustarVideoWeb()

proc layoutChat*(w, h: int) =
  ultimoLayoutW = w
  ultimoLayoutH = h
  let lw = if painelMsgAberto: 340 else: w
  let rw = w - lw
  let larBtnOp = min(190, lw div 2)
  let altGuia = 34
  let altFiltro = 52
  let altBusca = 58
  mover(hwndLblBusca, 0, 0, lw - larBtnOp, 24)
  mover(hwndBtnOpcoesLista, lw - larBtnOp, 0, larBtnOp, 24)
  mover(hwndEditBusca, 0, 24, lw, 32)
  mover(hwndTabs, 0, altBusca, lw, altGuia)
  let naGuiaConv = naGuiaConversas()
  let naAbaStatus = abaStatusAtiva()
  let largFiltro = max(lw div 3, 1)
  if hwndQuadroFiltros != 0:
    discard ShowWindow(hwndQuadroFiltros, if naGuiaConv: SW_SHOW else: SW_HIDE)
    if naGuiaConv: mover(hwndQuadroFiltros, 0, altBusca + altGuia, lw, altFiltro)
  for i, hb in [hwndRadTodas, hwndRadNaoLidas, hwndRadGrupos]:
    if hb == 0: continue
    discard ShowWindow(hb, if naGuiaConv: SW_SHOW else: SW_HIDE)
    discard EnableWindow(hb, if naGuiaConv: TRUE else: FALSE)
    if naGuiaConv:
      let larg = if i == 2: lw - largFiltro * 2 else: largFiltro
      mover(hb, largFiltro * i, altBusca + altGuia + 18, larg, altFiltro - 22)
  # HWND_TOP punha os filtros na frente das guias na ordem do Tab. Ficam logo depois da guia.
  if naGuiaConv and hwndTabs != 0:
    for hb in [hwndRadGrupos, hwndRadNaoLidas, hwndRadTodas]:
      if hb != 0: discard SetWindowPos(hb, hwndTabs, 0, 0, 0, 0, SWP_NOMOVE or SWP_NOSIZE)
  let naAbaLigacoes = abaLigacoesAtiva()
  if hwndBtnNovoStatus != 0:
    discard ShowWindow(hwndBtnNovoStatus, if naAbaStatus: SW_SHOW else: SW_HIDE)
    discard EnableWindow(hwndBtnNovoStatus, if naAbaStatus: TRUE else: FALSE)
  if hwndBtnCriarLink != 0:
    discard ShowWindow(hwndBtnCriarLink, if naAbaLigacoes: SW_SHOW else: SW_HIDE)
    discard EnableWindow(hwndBtnCriarLink, if naAbaLigacoes: TRUE else: FALSE)
  var y = altBusca + altGuia
  if naGuiaConv: y += altFiltro
  elif naAbaStatus:
    mover(hwndBtnNovoStatus, 0, y, lw, 30)
    y += 32
  elif naAbaLigacoes:
    mover(hwndBtnCriarLink, 0, y, lw, 30)
    y += 32
  mover(hwndLblConv, 0, y, lw, 22)
  y += 22
  mover(hwndListConv, 0, y, lw, max(h - y, 40))

  mover(hwndBtnDados, lw, 0, rw - 220, 24)
  mover(hwndBtnLigar, lw + rw - 220, 0, 100, 24)
  mover(hwndBtnMaisOpcoes, lw + rw - 120, 0, 120, 24)
  
  let hFila = alturaFila()
  let base = h - hFila
  var topo = 24
  if painelMsgAberto and fixadasVisiveis():
    let nFix = min(fixadasChat.len, LIMITE_FIXADAS)
    var altItem = SendMessageW(hwndListFix, LB_GETITEMHEIGHT, 0, 0).int
    if altItem <= 0 or altItem > 100: altItem = 20
    let altFix = nFix * altItem + 8
    mover(hwndLblFix, lw, topo, rw, 22)
    topo += 22
    mover(hwndListFix, lw, topo, rw, altFix)
    topo += altFix
  if painelMsgAberto and comAvisos:
    var altItem = SendMessageW(hwndListCom, LB_GETITEMHEIGHT, 0, 0).int
    if altItem <= 0 or altItem > 100: altItem = 20
    let altCom = min(max(comMapa.len, 2), 8) * altItem + 8
    mover(hwndLblCom, lw, topo, rw, 22)
    topo += 22
    mover(hwndListCom, lw, topo, rw, altCom)
    topo += altCom
  if painelMsgAberto:
    mover(hwndLblHist, lw, topo, rw, 22)
    topo += 22
  let altAviso = 36
  mover(hwndListMsg, lw, topo, rw, max(base - topo - (if somenteLeituraCom(): altAviso else: 140), 50))
  mover(hwndAvisoSoAdmin, lw, base - altAviso, rw, altAviso)
  if mencoesAberto and candidatosMencao.len > 0 and painelMsgAberto and not somenteLeituraCom():
    var altItem = SendMessageW(hwndListMencoes, LB_GETITEMHEIGHT, 0, 0).int
    if altItem <= 0 or altItem > 100: altItem = 20
    let altMenc = min(candidatosMencao.len, 6) * altItem + 8
    mover(hwndListMencoes, lw, max(topo, base - 140 - altMenc), min(rw, 420), altMenc)
    discard EnableWindow(hwndListMencoes, TRUE)
    discard ShowWindow(hwndListMencoes, SW_SHOWNA)
    discard BringWindowToTop(hwndListMencoes)
  elif hwndListMencoes != 0:
    discard ShowWindow(hwndListMencoes, SW_HIDE)
    discard EnableWindow(hwndListMencoes, FALSE)
  mover(hwndLblEdit, lw, base - 140, rw, 24)
  mover(hwndEditMsg, lw, base - 116, rw, 56)

  let bs = botoesBarra()
  let bw = rw div bs.len
  for i, hb in bs:
    let larg = if i == bs.len - 1: rw - bw * i else: bw
    mover(hb, lw + bw * i, base - 60, larg, 60)
  posicionarFila(lw, base, rw)
  if hwndPainelVideo != 0 and IsWindowVisible(hwndPainelVideo) != 0: posicionarPainelVideo()

proc alternarCtrl*(h: HWND, visivel: bool) =
  if h == 0: return
  discard ShowWindow(h, if visivel: SW_SHOW else: SW_HIDE)
  discard EnableWindow(h, if visivel: TRUE else: FALSE)

proc atualizarBarraVoz*() =
  let rotulo = if estadoVoz == 1: t("Parar gravação", "Stop recording", "Detener grabación")
               else: t("Mensagem de voz", "Voice message", "Mensaje de voz")
  if getWinText(hwndBtnGravar) != rotulo: setWinText(hwndBtnGravar, rotulo)
  if painelMsgAberto:
    let ativos = if somenteLeituraCom(): newSeq[HWND]() else: botoesBarra()
    let f = GetFocus()
    for hb in [hwndBtnReprod, hwndBtnDescartar, hwndBtnEmojis, hwndBtnAnexar, hwndBtnEnviar, hwndBtnGravar, hwndBtnAudioPc]:
      alternarCtrl(hb, hb in ativos)
    if f != 0 and f notin ativos and
       f in [hwndBtnReprod, hwndBtnDescartar, hwndBtnEmojis, hwndBtnAnexar, hwndBtnEnviar, hwndBtnGravar, hwndBtnAudioPc]:
      discard SetFocus(if somenteLeituraCom(): hwndListMsg else: hwndEditMsg)
  if ultimoLayoutW > 0: layoutChat(ultimoLayoutW, ultimoLayoutH)

proc sincronizarBotaoEnviar*() =
  ## Mostra ou esconde Enviar quando o campo, a fila ou a gravação mudam. Não refaz a barra à toa.
  let quer = temOQueEnviar()
  let mostra = hwndBtnEnviar != 0 and IsWindowVisible(hwndBtnEnviar) != 0 and IsWindowEnabled(hwndBtnEnviar) != 0
  if quer == mostra: return
  atualizarBarraVoz()

proc mostrarPainelMsg*(visivel: bool) =
  painelMsgAberto = visivel
  for h in controlesPainelMsg():
    alternarCtrl(h, visivel)
  if not visivel:
    for hb in [hwndBtnReprod, hwndBtnDescartar, hwndBtnEmojis, hwndBtnAnexar, hwndBtnEnviar, hwndBtnGravar, hwndBtnAudioPc,
               hwndLblEdit, hwndEditMsg, hwndAvisoSoAdmin, hwndLblCom, hwndListCom]:
      alternarCtrl(hb, false)
  atualizarBarraVoz()

proc atualizarFixadasUI*() =
  ## Reflete fixadasChat na área "Mensagens fixadas": o rótulo traz a contagem ("2 mensagens fixadas") e
  ## cada linha é "remetente: prévia", da mais recente para a mais antiga. Sem fixadas, some por completo.
  if hwndListFix == 0 or hwndLblFix == 0: return
  podarFixadas()
  let n = fixadasChat.len
  let mostrar = painelMsgAberto and n > 0
  let linhaAntes = SendMessageW(hwndListFix, LB_GETCURSEL, 0, 0).int
  let idAntes = if linhaAntes >= 0 and linhaAntes < fixLinhaIds.len: fixLinhaIds[linhaAntes] else: ""
  fixLinhaIds.setLen(0)
  discard SendMessageW(hwndListFix, WM_SETREDRAW, 0, 0)
  try:
    discard SendMessageW(hwndListFix, LB_RESETCONTENT, 0, 0)
    var sel = -1
    for i, f in fixadasChat:
      listaAdicionar(hwndListFix, linhaFixada(f))
      fixLinhaIds.add f.id
      if f.id == idAntes: sel = i
    if n > 0:
      if sel < 0: sel = min(max(linhaAntes, 0), n - 1)
      discard SendMessageW(hwndListFix, LB_SETCURSEL, sel.WPARAM, 0)
  finally:
    discard SendMessageW(hwndListFix, WM_SETREDRAW, 1, 0)
    discard InvalidateRect(hwndListFix, nil, TRUE)
  if n > 0:
    let t = textoQtdFixadas(n)
    if getWinText(hwndLblFix) != t: setWinText(hwndLblFix, t)
  if not mostrar and GetFocus() == hwndListFix:   # o foco não pode ficar num controle que some
    discard SetFocus(if painelMsgAberto: hwndListMsg else: hwndListConv)
  alternarCtrl(hwndLblFix, mostrar)
  alternarCtrl(hwndListFix, mostrar)
  if ultimoLayoutW > 0: layoutChat(ultimoLayoutW, ultimoLayoutH)

proc descricaoFixadas*(): string =
  ## Fala do foco quando não há leitor de tela: contagem + linha atual.
  result = textoQtdFixadas(fixadasChat.len)
  let idx = SendMessageW(hwndListFix, LB_GETCURSEL, 0, 0).int
  if idx >= 0 and idx < fixLinhaIds.len: result &= ". " & listaTexto(hwndListFix, idx)

proc irParaUltimaMensagem*() =
  ## Foco na última mensagem da conversa (onde se lê quando não dá para escrever).
  discard SetFocus(hwndListMsg)
  let total = SendMessageW(hwndListMsg, LB_GETCOUNT, 0, 0).int
  if total > 0: discard SendMessageW(hwndListMsg, LB_SETCURSEL, (total - 1).WPARAM, 0)

proc fecharSeletorMencoes*(anunciar: bool = false) =
  let estavaAberto = mencoesAberto
  mencoesAberto = false
  mencaoEncadeada = false
  mencaoInicioByte = -1
  mencaoCursorByte = -1
  indiceMencao = 0
  ultimoAnunciadoMencao = ""
  candidatosMencao.setLen(0)
  if hwndListMencoes != 0:
    discard SendMessageW(hwndListMencoes, LB_RESETCONTENT, 0, 0)
    discard ShowWindow(hwndListMencoes, SW_HIDE)
    discard EnableWindow(hwndListMencoes, FALSE)
  if anunciar and estavaAberto:
    falar(t("Menção cancelada.", "Mention canceled.", "Mención cancelada."))

proc atualizarVisibilidadeComposicao*() =
  ## Contrato único da barra de baixo: quem pode enviar vê o campo e os botões; quando só admins enviam,
  ## no mesmo lugar fica o aviso "Somente admins podem enviar mensagens neste grupo." (focável, só leitura).
  ## O que some também sai do Tab (alternarCtrl desabilita), e o foco nunca fica num controle escondido.
  # Canal não é grupo: sem campo de escrever e sem o aviso de "só admins".
  let canal = chatAbertoId.endsWith("@newsletter")
  let soAdmins = painelMsgAberto and somenteLeituraCom() and not canal
  let compor = painelMsgAberto and not soAdmins and not canal
  # Canal não tem ligação: o botão Ligar some (e sai do Tab).
  if canal and GetFocus() == hwndBtnLigar: discard SetFocus(hwndBtnMaisOpcoes)
  alternarCtrl(hwndBtnLigar, painelMsgAberto and not canal)
  let aviso = if comAdmin.len == 0: TEXTO_CARREGANDO_PERMISSAO else: TEXTO_SO_ADMINS_ENVIAM
  if getWinText(hwndAvisoSoAdmin) != aviso: setWinText(hwndAvisoSoAdmin, aviso)
  let f = GetFocus()
  alternarCtrl(hwndLblEdit, compor)
  alternarCtrl(hwndEditMsg, compor)
  alternarCtrl(hwndAvisoSoAdmin, soAdmins)
  if soAdmins:
    fecharSeletorMencoes(false)
    # Estava no campo de escrever quando se soube que só admins enviam: vai para a última mensagem.
    if f == hwndEditMsg or f == hwndBtnEmojis or f == hwndBtnAnexar or f == hwndBtnEnviar or f == hwndBtnGravar or f == hwndBtnAudioPc:
      irParaUltimaMensagem()
  elif canal and (f == hwndEditMsg or f == hwndAvisoSoAdmin or f == hwndBtnEmojis or f == hwndBtnAnexar or
                  f == hwndBtnEnviar or f == hwndBtnGravar or f == hwndBtnAudioPc):
    irParaUltimaMensagem()
  elif compor and f == hwndAvisoSoAdmin:
    discard SetFocus(hwndEditMsg)
  atualizarBarraVoz()

proc focarComposicao*() =
  ## Área de baixo da conversa: o campo de escrever ou, quando só admins enviam, o aviso.
  if chatAbertoId.endsWith("@newsletter"): irParaUltimaMensagem()
  else: discard SetFocus(if somenteLeituraCom(): hwndAvisoSoAdmin else: hwndEditMsg)

proc textoNaoLidas*(n: int): string =
  if n == 1: t("1 mensagem não lida", "1 unread message", "1 mensaje no leído")
  else: $n & t(" mensagens não lidas", " unread messages", " mensajes no leídos")

proc focarMensagens*() =
  ## Entra na lista de mensagens (Shift+Tab do campo, Tab do cabeçalho). Na primeira vez em cada conversa, na
  ## mais antiga não lida ou, sem nenhuma, na mais recente. Depois disso o foco volta sempre para a mensagem em
  ## que o usuário estava (ex.: respondeu com Alt+R e voltou); Ctrl+End leva à mais recente.
  ## A seleção muda antes do foco, para a fala do foco ser a mensagem certa.
  let total = SendMessageW(hwndListMsg, LB_GETCOUNT, 0, 0).int
  if total > 0:
    var sel = SendMessageW(hwndListMsg, LB_GETCURSEL, 0, 0).int
    if not historicoVisitado or sel < 0:
      # Conta em mensagens, não em linhas: o botão de vídeo também é uma linha.
      sel = if naoLidasAoEntrar > 0 and linhaMsg.len > 0: linhaDaMsg(max(0, msgsAtuais.len - naoLidasAoEntrar))
            else: total - 1
      discard SendMessageW(hwndListMsg, LB_SETCURSEL, sel.WPARAM, 0)
    if linhaMsg.len > 0:       # com a lista ainda em "Carregando...", a entrada de verdade é a próxima
      historicoVisitado = true
      naoLidasAoEntrar = 0
  discard SetFocus(hwndListMsg)

proc focarUltimaMensagem*() =
  ## Volta da área de baixo para a lista de mensagens, na mensagem selecionada (ou na última).
  discard SetFocus(hwndListMsg)
  let total = SendMessageW(hwndListMsg, LB_GETCOUNT, 0, 0).int
  if total > 0:
    var sel = SendMessageW(hwndListMsg, LB_GETCURSEL, 0, 0).int
    if sel < 0 or sel >= total: sel = total - 1
    discard SendMessageW(hwndListMsg, LB_SETCURSEL, sel.WPARAM, 0)

proc nomeBotaoAudioPc*(expandido: bool) =
  definirNomeAcessivel(hwndBtnAudioPc, rotuloAudioSistema(expandido))
