## Parte de chatview.nim (incluída com `include`: mesmo módulo, mesmas variáveis e mesma ordem).
## Teclado e comandos da tela de conversas (tratarTeclaChat, tratarComandoChat).

proc tratarTeclaChat*(msg: MSG, foco: HWND): bool =
  if foco == hwndEditMsg and msg.message == WM_PASTE:
    if processarAreaDeTransferenciaNoCampo():
      return true

  if (foco == hwndListMsg or foco == hwndListFix or foco == hwndListCom) and msg.message == WM_CHAR and (msg.wParam == VK_SPACE.WPARAM or msg.wParam == VK_RETURN.WPARAM):
    return true

  if foco == hwndListMsg and msg.message in [WM_CHAR.UINT, WM_SYSCHAR.UINT]:
    let altChar = (GetKeyState(VK_MENU) and 0x8000) != 0
    let ctrlChar = (GetKeyState(VK_CONTROL) and 0x8000) != 0
    if altChar and not ctrlChar and (msg.wParam == ord('r').WPARAM or msg.wParam == ord('R').WPARAM):
      return true
    if altChar and not ctrlChar and (msg.wParam == ord('e').WPARAM or msg.wParam == ord('E').WPARAM):
      return true
    if not altChar and not ctrlChar and msg.wParam in ord('1').WPARAM .. ord('6').WPARAM:
      return true
    if not altChar and not ctrlChar and (msg.wParam == ord('r').WPARAM or msg.wParam == ord('R').WPARAM):
      return true

  if (foco == hwndEditMsg or foco == hwndListMencoes) and msg.message == WM_CHAR and mencoesAberto:
    if msg.wParam in [VK_RETURN.WPARAM, VK_TAB.WPARAM, VK_ESCAPE.WPARAM, 10.WPARAM, 13.WPARAM]:
      return true

  if foco == hwndEditMsg and mencoesAberto and
     (msg.message == WM_LBUTTONUP or (msg.message == WM_KEYUP and
      msg.wParam in [VK_LEFT.WPARAM, VK_RIGHT.WPARAM, VK_HOME.WPARAM, VK_END.WPARAM])):
    let texto = getWinText(hwndEditMsg)
    var selIni, selFim: DWORD
    discard SendMessageW(hwndEditMsg, EM_GETSEL, cast[WPARAM](selIni.addr), cast[LPARAM](selFim.addr))
    let curByte = utf16ParaByteUtf8(texto, selFim.int)
    var iniArroba = -1
    var termo = ""
    if not capturarTermoMencao(texto, curByte, iniArroba, termo) and
       not (mencaoEncadeada and curByte == mencaoInicioByte):
      fecharSeletorMencoes(false)
    return false

  # Cabeçalho da conversa (nome e Mais opções) não tem menu de contexto: a tecla Aplicação (ou Shift+F10, que o
  # laço principal já traduz para ela) e o botão direito são ignorados (sem isto o campo do nome abriria o menu
  # do Windows: Copiar, Selecionar tudo...).
  if ehCabecalhoConversa(foco) or ehCabecalhoConversa(msg.hwnd):
    let tecla = msg.message in [WM_KEYDOWN.UINT, WM_KEYUP.UINT, WM_SYSKEYDOWN.UINT, WM_SYSKEYUP.UINT]
    if (tecla and msg.wParam == VK_APPS) or
       (msg.hwnd == hwndLblMsg and msg.message in [WM_RBUTTONDOWN.UINT, WM_RBUTTONUP.UINT, WM_CONTEXTMENU.UINT]):
      return true

  # Clique no nome do contato (cabeçalho): abre "Dados do contato". O clique é entregue antes ao campo
  # (ele solta a captura do mouse) e só depois a tela abre.
  if msg.message == WM_LBUTTONUP and msg.hwnd == hwndLblMsg and chatAbertoId.len > 0:
    var m = msg
    discard DispatchMessageW(m.addr)
    abrirDadosContato()
    return true

  if msg.message notin [WM_KEYDOWN.UINT, WM_SYSKEYDOWN.UINT]: return false

  let ctrlOn = (GetKeyState(VK_CONTROL) and 0x8000) != 0
  let altOn = (GetKeyState(VK_MENU) and 0x8000) != 0

  let shiftOn = (GetKeyState(VK_SHIFT) and 0x8000) != 0
  let repetidaTecla = (msg.lParam and (1 shl 30)) != 0

  # Ctrl+Tab / Ctrl+Shift+Tab só nas guias, nos filtros ou na lista. No campo de mensagem o atalho não troca a guia.
  if msg.wParam == VK_TAB and ctrlOn and not altOn and
     (foco == hwndTabs or foco == hwndListConv or ehBotaoFiltro(foco)):
    if not repetidaTecla:
      let n = N_GUIAS
      let prox = if shiftOn: (indiceGuia() + n - 1) mod n else: (indiceGuia() + 1) mod n
      selecionarAbaPorIndice(prox, foco)
    return true

  # Atalhos do cabeçalho da conversa aberta: Ctrl+I abre os dados do contato/grupo e, com o foco no painel da
  # conversa, Alt+M abre "Mais opções". Fora do painel (lista de conversas, pesquisa), Alt+M continua abrindo
  # o "Menu" da barra de menus.
  if chatAbertoId.len > 0 and painelMsgAberto and not shiftOn:
    if altOn and not ctrlOn and msg.wParam == ord('M').WPARAM and foco in controlesPainelMsg():
      if not repetidaTecla: abrirMaisOpcoesConversa(foco)
      return true
    if ctrlOn and not altOn and msg.wParam == ord('I').WPARAM:
      if not repetidaTecla: abrirDadosContato(foco)
      return true

  if foco == hwndListMsg and altOn and not ctrlOn and not shiftOn and msg.wParam == ord('E').WPARAM:
    if not repetidaTecla and not bloqueadoSomenteLeitura() and not chatAbertoId.endsWith("@newsletter"):
      let idxE = indiceMsgSelecionada()
      if idxE >= 0 and idxE < msgsAtuais.len and not ehApagada(msgsAtuais[idxE]) and
         msgsAtuais[idxE].id.len > 0 and not msgsAtuais[idxE].id.startsWith("lzstreact_"):
        iniciarResposta(msgsAtuais[idxE])
      else:
        falar(t("Não é possível responder a esta mensagem.", "You can't reply to this message.", "No puedes responder a este mensaje."))
    elif not repetidaTecla and chatAbertoId.endsWith("@newsletter"):
      falar(t("Não disponível em canais.", "Not available in channels.", "No disponible en canales."))
    return true

  # Alt+R: responder a mensagem selecionada.
  if foco == hwndListMsg and altOn and not ctrlOn and not shiftOn and msg.wParam == ord('R').WPARAM:
    if not repetidaTecla:
      let ix = indiceMsgSelecionada()
      if chatAbertoId.endsWith("@newsletter"):
        falar(t("Canal é só para ler.", "Channels are read-only.", "El canal es solo para leer."))
      elif ix < 0 or ix >= msgsAtuais.len:
        falar(t("Selecione uma mensagem para responder.", "Select a message to reply to.", "Selecciona un mensaje para responder."))
      elif ehApagada(msgsAtuais[ix]) or msgsAtuais[ix].id.len == 0 or bloqueadoSomenteLeitura():
        falar(t("Não dá para responder esta mensagem.", "This message can't be replied to.", "No se puede responder este mensaje."))
      else: iniciarResposta(msgsAtuais[ix])
    return true

  # Ctrl+C: copia o texto da mensagem em foco (ou das marcadas, se houver seleção).
  if foco == hwndListMsg and ctrlOn and not altOn and not shiftOn and msg.wParam == ord('C').WPARAM:
    if not repetidaTecla:
      let ms = alvosMsgs()
      if ms.len > 0: discard copiarMsgs(hwndPai, ms)
      else: falar(t("Selecione uma mensagem para copiar.", "Select a message to copy.", "Selecciona un mensaje para copiar."))
    return true

  # Ctrl+Shift+R: menu de reações da mensagem selecionada.
  if foco == hwndListMsg and ctrlOn and shiftOn and not altOn and msg.wParam == ord('R').WPARAM:
    if not repetidaTecla:
      var emojiEsc = ""
      let escolheu = escolherReacaoRapida(hwndPai, false, emojiEsc)
      discard SetFocus(hwndListMsg)
      if escolheu:
        reagirMsgSelecionadaCom(emojiEsc)
    return true

  # Alt+E: editar a mensagem selecionada (só as suas de texto, dentro do prazo).
  if foco == hwndListMsg and altOn and not ctrlOn and not shiftOn and msg.wParam == ord('E').WPARAM:
    if not repetidaTecla:
      let ix = indiceMsgSelecionada()
      if ix < 0 or ix >= msgsAtuais.len:
        falar(t("Selecione uma mensagem para editar.", "Select a message to edit.", "Selecciona un mensaje para editar."))
      elif podeEditar(msgsAtuais[ix]): iniciarEdicao(msgsAtuais[ix])
      else: falar(t("Não dá para editar esta mensagem.", "This message can't be edited.", "No se puede editar este mensaje."))
    return true

  if msg.message == WM_SYSKEYDOWN: return false

  # O próximo áudio começou sozinho: a primeira seta leva até ele (a seleção não tinha andado).
  if foco == hwndListMsg and not ctrlOn and not altOn and not shiftOn and
     (msg.wParam == VK_UP or msg.wParam == VK_DOWN) and irParaAudioTocando():
    return true

  # Canal aberto como conversa: só ler, copiar, abrir link e reagir.
  if foco == hwndListMsg and chatAbertoId.endsWith("@newsletter") and not altOn and
     (msg.wParam == VK_DELETE or (ctrlOn and msg.wParam in [ord('E').WPARAM, ord('T').WPARAM]) or
      (not ctrlOn and msg.wParam in [ord('R').WPARAM, ord('M').WPARAM, ord('E').WPARAM])):
    if (msg.lParam and (1 shl 30)) == 0:
      falar(t("Não disponível em canais.", "Not available in channels.", "No disponible en canales."))
    return true

  if foco == hwndListMsg and not ctrlOn and not altOn and not shiftOn:
    let k = msg.wParam.int
    let dig =
      if k >= ord('1') and k <= ord('6'): k - ord('1')
      elif k >= VK_NUMPAD1 and k <= VK_NUMPAD6: k - VK_NUMPAD1
      else: -1
    if dig >= 0 and dig < REACOES_CHAT.len:
      if not repetidaTecla:
        reagirMsgSelecionadaCom(REACOES_CHAT[dig][1])
      return true

  # --- seletor incremental de menções (`@`) mantendo foco no campo de edição ---
  if mencoesAberto and (foco == hwndEditMsg or foco == hwndListMencoes) and not altOn:
    if msg.wParam == VK_DOWN and not ctrlOn and not shiftOn:
      navegarSeletorMencoes(1)
      return true
    if msg.wParam == VK_UP and not ctrlOn and not shiftOn:
      navegarSeletorMencoes(-1)
      return true
    if msg.wParam == VK_ESCAPE and not ctrlOn:
      fecharSeletorMencoes(true)
      discard SetFocus(hwndEditMsg)
      return true
    if msg.wParam == VK_TAB:
      if not ctrlOn and not shiftOn:
        if not repetidaTecla: confirmarMencaoSelecionada(false)
        discard SetFocus(hwndEditMsg)
        return true
      fecharSeletorMencoes(false)
    if msg.wParam == VK_RETURN and not shiftOn:
      if not repetidaTecla: confirmarMencaoSelecionada(ctrlOn)
      discard SetFocus(hwndEditMsg)
      return true

  # --- mensagem de voz: Ctrl+R inicia / finaliza e envia, Espaço pausa e retoma, Esc cancela ---
  if foco == hwndBtnAudioPc and ctrlOn and shiftOn and not altOn and msg.wParam == ord('R').WPARAM:
    if not repetidaTecla: abrirMenuAudioComputador()
    return true
  if ctrlOn and not altOn and not shiftOn and msg.wParam == ord('R').WPARAM:
    if mencoesAberto: fecharSeletorMencoes(false)
    if chatAbertoId.len == 0:
      if not repetidaTecla: falar(t("Abra uma conversa primeiro.", "Open a chat first.", "Abre un chat primero."))
    elif not repetidaTecla:
      if not bloqueadoSomenteLeitura(): atalhoGravacao(foco)
    return true
  if chatAbertoId.len > 0 and estadoVoz == 1 and not ctrlOn and not altOn and msg.wParam == VK_SPACE:
    if not repetidaTecla: discard alternarPausaGravacao()
    return true

  # --- ligações: Control L = voz, Control Shift L = vídeo; durante a ligação Control D = microfone e
  #     Control E = câmera (vale mais que o Control E de encaminhar) ---
  if ctrlOn and not altOn and msg.wParam == ord('L').WPARAM:
    if not repetidaTecla: ligarDaConversa(shiftOn)
    return true
  if ctrlOn and not altOn and not shiftOn and msg.wParam == ord('D').WPARAM and chamadaAtiva():
    if not repetidaTecla: alternarMicrofoneLigacao()
    return true
  if ctrlOn and not altOn and not shiftOn and msg.wParam == ord('E').WPARAM and chamadaAtiva():
    if not repetidaTecla: alternarCameraLigacao()
    return true
  # "1 mensagem não lida" / "N mensagens não lidas": Shift+Tab cai aqui. Seta para baixo entra no histórico.
  if foco == hwndLblNaoLidas and chatAbertoId.len > 0 and not ctrlOn and not altOn:
    if msg.wParam == VK_DOWN or msg.wParam == VK_RETURN:
      if not repetidaTecla or msg.wParam == VK_DOWN: focarMensagensDesdeNaoLidas()
      return true
    if msg.wParam in [VK_UP.WPARAM, VK_LEFT.WPARAM, VK_RIGHT.WPARAM, VK_SPACE.WPARAM]:
      return true
  # Cabeçalho da conversa (nome do contato): seta direita ou para baixo avança e seta esquerda ou para cima
  # volta, sem dar a volta e sem sair do controle: nome -> chamada de voz -> chamada de vídeo.
  # Enter no nome abre "Dados do contato"; numa opção de ligação, liga. Outras teclas (Esc, Tab...) seguem.
  if foco == hwndLblMsg and chatAbertoId.len > 0 and not ctrlOn and not altOn and not shiftOn:
    case msg.wParam.int
    of VK_RIGHT, VK_DOWN:
      if itemLigacao < ultimoItemContato(): mostrarItemContatoFalando(itemLigacao + 1)
      return true
    of VK_LEFT, VK_UP:
      if itemLigacao > 0: mostrarItemContatoFalando(itemLigacao - 1)
      return true
    of VK_RETURN:
      if not repetidaTecla:
        if itemLigacao == 0: abrirDadosContato()
        else: ligarDaConversa(itemLigacao == 2)
      return true
    else: discard
  # Aviso "Somente admins podem enviar..." (no lugar do campo): seta para cima volta às mensagens, como a
  # partir do campo de escrever; as outras setas não fazem nada (não pulam para outro controle).
  if foco == hwndAvisoSoAdmin and not ctrlOn and not altOn and not shiftOn:
    if msg.wParam == VK_UP:
      focarUltimaMensagem()
      return true
    if msg.wParam in [VK_DOWN.WPARAM, VK_LEFT.WPARAM, VK_RIGHT.WPARAM]: return true
  # Botão "Mais opções" (canto direito do cabeçalho): só Enter ou Espaço abrem o menu. As setas não fazem nada
  # (sem isto o Windows as usa para pular para outro controle); sai-se dele só com Tab / Shift+Tab.
  if foco == hwndBtnMaisOpcoes and chatAbertoId.len > 0 and not ctrlOn and not altOn and not shiftOn:
    case msg.wParam.int
    of VK_RETURN, VK_SPACE:
      if not repetidaTecla: abrirMaisOpcoesConversa()
      return true
    of VK_UP, VK_DOWN, VK_LEFT, VK_RIGHT: return true
    else: discard
  # Botão "Ligar": Enter, Espaço, seta para baixo ou Alt+seta para baixo abrem o menu de voz e vídeo.
  if foco == hwndBtnLigar and chatAbertoId.len > 0 and not ctrlOn and not shiftOn:
    case msg.wParam.int
    of VK_RETURN, VK_SPACE, VK_DOWN:
      if not repetidaTecla: abrirMenuLigar()
      return true
    of VK_UP, VK_LEFT, VK_RIGHT: return true
    else: discard

  # --- guias e filtros: seta para baixo desce ao bloco seguinte; para cima volta ---
  if foco == hwndTabs and not ctrlOn and not altOn and not shiftOn and msg.wParam == VK_DOWN:
    if naGuiaConversas() and IsWindowEnabled(hwndRadTodas) != 0:
      focarFiltroMarcado()
      if not leitorDeTelaAtivo(): falar(nomeFiltroAtual() & ".")
    elif abaStatusAtiva() and hwndBtnNovoStatus != 0 and IsWindowEnabled(hwndBtnNovoStatus) != 0:
      discard SetFocus(hwndBtnNovoStatus)
      if not leitorDeTelaAtivo(): falar(t("Novo status, botão.", "New status, button.", "Nuevo estado, botón."))
    else:
      discard SetFocus(hwndListConv)
    return true
  # --- pesquisa ---
  if foco == hwndEditBusca and not altOn and not ctrlOn:
    if msg.wParam == VK_DOWN:          # desce direto aos resultados
      if abaStatusAtiva() and hwndBtnNovoStatus != 0 and IsWindowEnabled(hwndBtnNovoStatus) != 0:
        discard SetFocus(hwndBtnNovoStatus)
        if not leitorDeTelaAtivo(): falar(t("Novo status, botão.", "New status, button.", "Nuevo estado, botón."))
        return true
      if listaConvIds.len > 0 or statusGruposVisiveis.len > 0 or abaCanaisAtiva():
        discard SetFocus(hwndListConv)
        if SendMessageW(hwndListConv, LB_GETCURSEL, 0, 0).int < 0:
          discard SendMessageW(hwndListConv, LB_SETCURSEL, 0, 0)
      else:
        falar(textoContagemConversas())
      return true
    if msg.wParam == VK_UP:
      return true                      # é o topo: não deixa o Windows pular para outro controle
    if msg.wParam == VK_RETURN:
      dispararBuscaConteudo(true)
      return true
    if msg.wParam == VK_ESCAPE:
      if getWinText(hwndEditBusca).len > 0:
        setWinText(hwndEditBusca, "")
        falar(t("Pesquisa limpa.", "Search cleared.", "Búsqueda limpia."))
      else:
        discard SetFocus(hwndListConv)
      return true
  # --- botão Novo status (guia Status) ---
  if foco == hwndBtnNovoStatus and not ctrlOn and not altOn and not shiftOn:
    if msg.wParam == VK_UP:
      discard SetFocus(hwndEditBusca)
      falar(rotuloBuscaAtual() & ".")
      return true
    if msg.wParam == VK_DOWN:
      discard SetFocus(hwndListConv)
      if SendMessageW(hwndListConv, LB_GETCOUNT, 0, 0).int > 0 and
         SendMessageW(hwndListConv, LB_GETCURSEL, 0, 0).int < 0:
        discard SendMessageW(hwndListConv, LB_SETCURSEL, 0, 0)
      return true
    if msg.wParam == VK_RETURN or msg.wParam == VK_SPACE:
      if not repetidaTecla: abrirNovoStatus()
      return true
  # --- opções das conversas: botão (Enter, Espaço ou seta para baixo) e tecla Aplicação na lista ---
  if foco == hwndBtnOpcoesLista and not ctrlOn and not altOn and not shiftOn and
     (msg.wParam == VK_RETURN or msg.wParam == VK_SPACE or msg.wParam == VK_DOWN):
    if not repetidaTecla: abrirMenuLista()
    return true
  if foco == hwndListConv and msg.wParam == VK_APPS and not ctrlOn and not altOn:
    if not repetidaTecla: abrirMenuConversa()
    return true
  # Seta para cima na primeira linha -> pesquisa (ou botão Novo status na guia Status). Segurar a tecla para no topo.
  if foco == hwndListConv and msg.wParam == VK_UP and not ctrlOn and not altOn and not shiftOn and
     SendMessageW(hwndListConv, LB_GETCURSEL, 0, 0).int <= 0:
    if repetidaTecla: return true
    if abaStatusAtiva() and hwndBtnNovoStatus != 0 and IsWindowEnabled(hwndBtnNovoStatus) != 0:
      discard SetFocus(hwndBtnNovoStatus)
      if not leitorDeTelaAtivo(): falar(t("Novo status, botão.", "New status, button.", "Nuevo estado, botón."))
    else:
      discard SetFocus(hwndEditBusca)
      falar(rotuloBuscaAtual() & ".")
    return true
  if ctrlOn and not altOn and msg.wParam == ord('F').WPARAM and foco != hwndEditMsg:
    discard SetFocus(hwndEditBusca)
    falar(rotuloBuscaAtual() & ".")
    return true

  if ctrlOn and not altOn and not shiftOn:
    let k = msg.wParam.int
    let abaIdx =
      if k >= ord('1') and k <= ord('9'): k - ord('1')
      elif k >= VK_NUMPAD1 and k <= VK_NUMPAD9: k - VK_NUMPAD1
      else: -1
    if abaIdx >= 0 and abaIdx < N_GUIAS:
      if not repetidaTecla:
        selecionarAbaPorIndice(abaIdx, foco, irParaLista = true)
      return true

  if foco == hwndEditMsg and not altOn and
     ((ctrlOn and msg.wParam == ord('V').WPARAM) or (shiftOn and not ctrlOn and msg.wParam == VK_INSERT)):
    if processarAreaDeTransferenciaNoCampo():
      return true

  if msg.wParam == VK_ESCAPE:
    if estadoVoz != 0:
      let estavaGravando = estadoVoz == 1
      descartarVoz(true, false)
      ajustarFocoVoz(foco)
      falar(if estavaGravando: t("Cancelado.", "Canceled.", "Cancelado.") else: t("Gravação descartada.", "Recording discarded.", "Grabación descartada."))
      return true
    if modoSel:
      alternarModoSel()
      return true
    if foco == hwndListMsg and progMidia.len > 0:
      # Esc na mensagem que está enviando/baixando cancela a transferência (o arquivo parcial é apagado).
      let idx = indiceMsgSelecionada()
      if idx >= 0 and idx < msgsAtuais.len and textoProgressoMsg(msgsAtuais[idx]).len > 0 and
         cancelarTransferenciaAtual():
        falar(t("Cancelando.", "Canceling.", "Cancelando."))
        return true
    if modoEnvio != meNormal:
      sairModoEnvio(true)
      discard SetFocus(hwndEditMsg)
      return true
    if chatAbertoId.len > 0 or foco != hwndListConv:
      sairModoEnvio(false)
      fecharSeletorMencoes(false)
      if chatAbertoId.len > 0:
        rascunhos[chatAbertoId] = getWinText(hwndEditMsg)
        if mencoesAtivas.len > 0: rascunhosMencoes[chatAbertoId] = mencoesAtivas
        else: rascunhosMencoes.del(chatAbertoId)
      mencoesAtivas.setLen(0)
      msgIdAguardandoDownload = ""
      pararReproducao()
      pararMidiaChat()
      atualizarBotaoReproduzir()
      enviarComando(CMD_FECHAR_CHAT)
      itemLigacao = 0
      let fechada = chatAbertoId
      chatAbertoId = ""
      chatAbertoProprio = false
      naoLidasAoEntrar = 0
      atualizarTextoNaoLidas()
      limparFila()
      resetarHistorico()
      ultimoPayloadMsgs = ""
      mostrarPainelMsg(false)
      fixadasChat.setLen(0)
      atualizarFixadasUI()
      if voltarDaNovaConversa(fechada): return true   # aberta pelo Ctrl+N: volta para onde estava
      discard SetFocus(hwndListConv)
      falar(if abaStatusAtiva(): t("Status.", "Status.", "Estados.") else: t("Conversas.", "Chats.", "Chats."))
      return true

  # --- emojis: Ctrl+Shift+E (não conflita com Ctrl+E de encaminhar) ---
  if ctrlOn and shiftOn and not altOn and msg.wParam == ord('E').WPARAM:
    if not repetidaTecla: abrirSeletorEmojisConversa()
    return true

  if foco == hwndListMsg and not altOn:
    let repetida = (msg.lParam and (1 shl 30)) != 0
    if msg.wParam == ord('E').WPARAM and ctrlOn and not shiftOn:
      if not repetida: encaminharAlvos()
      return true
    if msg.wParam == ord('T').WPARAM and ctrlOn and not shiftOn:
      if not repetida: transcreverMensagemSelecionada()
      return true
    if msg.wParam == VK_SPACE and ctrlOn:
      if not repetida: marcarMsgFocada()
      return true
    if (msg.wParam == ord('M').WPARAM and not ctrlOn) or (msg.wParam == VK_SPACE and modoSel):
      if not repetida: marcarMsgFocada()
      return true
    if msg.wParam == ord('R').WPARAM and not ctrlOn and not shiftOn:
      if not repetida and not bloqueadoSomenteLeitura():
        let idxR = indiceMsgSelecionada()
        if idxR >= 0 and idxR < msgsAtuais.len and not ehApagada(msgsAtuais[idxR]) and
           msgsAtuais[idxR].id.len > 0 and not msgsAtuais[idxR].id.startsWith("lzstreact_"):
          iniciarResposta(msgsAtuais[idxR])
        else:
          falar(t("Não é possível responder a esta mensagem.", "You can't reply to this message.", "No puedes responder a este mensaje."))
      return true

  if chatAbertoId.len > 0 and (msg.wParam == ord('E').WPARAM or msg.wParam == ord('e').WPARAM) and
     (foco == hwndListMsg or foco == hwndLblMsg or foco == hwndBtnMaisOpcoes or foco == hwndBtnLigar or foco == hwndBtnReprod or
      foco == hwndBtnEmojis or foco == hwndBtnAnexar or foco == hwndBtnEnviar or foco == hwndBtnGravar):
    if not ctrlOn and not altOn:
      focarComposicao()
      return true

  if foco == hwndListMsg and ctrlOn and not altOn:
    if msg.wParam == VK_HOME:
      irParaMaisAntiga()
      return true
    if msg.wParam == VK_END:
      irParaMaisRecente()
      return true
  if foco == hwndListMsg and (msg.wParam == VK_UP or msg.wParam == VK_PRIOR) and not ctrlOn and not altOn:
    if subirMensagens(): return true

  # --- área "Mensagens fixadas": Enter vai até a mensagem, Delete desafixa ---
  if foco == hwndListFix and chatAbertoId.len > 0 and not altOn and not ctrlOn and not shiftOn:
    if msg.wParam == VK_RETURN:
      if not repetidaTecla: irParaFixadaSelecionada()
      return true
    if msg.wParam == VK_DELETE:
      if not repetidaTecla: desafixarFixadaSelecionada()
      return true

  # --- área "Grupos da comunidade": Enter abre o grupo ou pede entrada ---
  if foco == hwndListCom and chatAbertoId.len > 0 and not altOn and not ctrlOn and not shiftOn:
    if msg.wParam == VK_RETURN:
      if not repetidaTecla: abrirGrupoDaComunidade()
      return true

  if msg.wParam == VK_TAB and not ctrlOn and not altOn:
    if foco == hwndLblMsg: voltarAoNomeDoContato()   # saiu do controle: volta a mostrar o nome do contato
    let shift = (GetKeyState(VK_SHIFT) and 0x8000) != 0
    var cadeia: seq[HWND] = @[hwndEditMsg]
    cadeia.add botoesBarra()
    for i in 0 ..< min(ctlItens.len, ctlRemover.len):
      cadeia.add ctlItens[i]
      cadeia.add ctlRemover[i]
    let pos = cadeia.find(foco)
    if pos >= 0:
      if shift:
        if pos == 0:
          # No campo de escrever, Shift+Tab volta ao histórico, na mais antiga não lida.
          focarMensagensDesdeNaoLidas()
        else:
          discard SetFocus(cadeia[pos - 1])
      else:
        if pos == cadeia.len - 1:
          return true
        else:
          discard SetFocus(cadeia[pos + 1])
      return true
    if shift:
      for i in 0 ..< ctlItens.len:
        if foco == ctlItens[i]:
          if i == 0: discard SetFocus(hwndBtnGravar)
          else: discard SetFocus(ctlRemover[i - 1])
          return true
        if foco == ctlRemover[i]:
          discard SetFocus(ctlItens[i])
          return true
      if foco == hwndBtnMaisOpcoes:   # primeiro controle do painel da conversa
        return true
      elif foco == hwndBtnLigar:
        discard SetFocus(hwndBtnMaisOpcoes)
        return true
      elif foco == hwndLblMsg:
        discard SetFocus(hwndBtnLigar)
        return true
      elif foco == hwndListFix:
        focarNomeDoContato()
        return true
      elif foco == hwndListCom:
        if fixadasVisiveis() and IsWindowVisible(hwndListFix) != 0: focarListaFixadas()
        else: focarNomeDoContato()
        return true
      elif foco == hwndListMsg:
        focarNaoLidas()
        return true
      elif foco == hwndLblNaoLidas:
        if comAvisos and IsWindowVisible(hwndListCom) != 0: focarListaCom()
        elif fixadasVisiveis() and IsWindowVisible(hwndListFix) != 0: focarListaFixadas()
        else: focarNomeDoContato()
        return true
      elif foco == hwndEditMsg or foco == hwndAvisoSoAdmin:
        focarMensagensDesdeNaoLidas()
        return true
      elif foco == hwndBtnGravar:
        discard SetFocus(hwndBtnEnviar)
        return true
      elif foco == hwndBtnEnviar:
        discard SetFocus(hwndBtnAnexar)
        return true
      elif foco == hwndBtnAnexar:
        discard SetFocus(hwndBtnEmojis)
        return true
      elif foco == hwndBtnEmojis:
        discard SetFocus(hwndEditMsg)
        return true
      elif foco == hwndBtnReprod:
        discard SetFocus(hwndBtnAnexar)
        return true
    else:
      for i in 0 ..< ctlItens.len:
        if foco == ctlItens[i]:
          discard SetFocus(ctlRemover[i])
          return true
        if foco == ctlRemover[i]:
          if i + 1 < ctlItens.len:
            discard SetFocus(ctlItens[i + 1])
          else:
            return true
          return true
      if foco == hwndBtnGravar and ctlItens.len > 0:
        discard SetFocus(ctlItens[0])
        return true
      if foco == hwndBtnMaisOpcoes:
        discard SetFocus(hwndBtnLigar)
        return true
      if foco == hwndBtnLigar:
        focarNomeDoContato()
        return true
      elif foco == hwndLblMsg:
        if fixadasVisiveis() and IsWindowVisible(hwndListFix) != 0: focarListaFixadas()
        elif comAvisos and IsWindowVisible(hwndListCom) != 0: focarListaCom()
        else: focarNaoLidas()
        return true
      elif foco == hwndListFix:
        if comAvisos and IsWindowVisible(hwndListCom) != 0: focarListaCom()
        else: focarNaoLidas()
        return true
      elif foco == hwndListCom:
        focarNaoLidas()
        return true
      elif foco == hwndLblNaoLidas:
        focarMensagensDesdeNaoLidas()
        return true
      elif foco == hwndListMsg:
        focarComposicao()
        return true
      elif foco == hwndAvisoSoAdmin:   # último controle da conversa quando só admins enviam
        return true
      elif foco == hwndEditMsg:
        discard SetFocus(hwndBtnEmojis)
        return true
      elif foco == hwndBtnEmojis:
        discard SetFocus(hwndBtnAnexar)
        return true
      elif foco == hwndBtnAnexar:
        discard SetFocus(hwndBtnEnviar)
        return true
      elif foco == hwndBtnEnviar:
        discard SetFocus(hwndBtnGravar)
        return true
      elif foco == hwndBtnGravar or foco == hwndBtnReprod:
        return true

  if msg.wParam == VK_DELETE and not ctrlOn and not altOn:
    for i in 0 ..< ctlItens.len:
      if foco == ctlItens[i] or foco == ctlRemover[i]:
        discard SendMessageW(hwndPai, WM_COMMAND, (ID_REMOVER_BASE + i).WPARAM, 0)
        return true

  if msg.wParam == VK_F5:
    if hwndTabs != 0 and SendMessageW(hwndTabs, TABM_LER_SEL, 0, 0).int == ABA_STATUS:
      if not carregandoStatus:
        carregandoStatus = true
        enviarComando(CMD_LISTAR_STATUS)
      falar(t("Atualizando status.", "Updating status.", "Actualizando estados."))
      return true
    if abaCanaisAtiva():
      pedirCanais(forcar = true)
      falar(t("Atualizando canais.", "Updating channels.", "Actualizando canales."))
      return true
    enviarComando(CMD_ATUALIZAR)
    falar(t("Atualizando conversas.", "Updating chats.", "Actualizando chats."))
    return true

  if foco == hwndListMsg and msg.wParam == VK_APPS:
    if not repetidaTecla: abrirMenuMensagem()
    return true

  if foco == hwndListMsg and msg.wParam == VK_DELETE and not ctrlOn and not shiftOn and not altOn:
    if not repetidaTecla: apagarAlvos()
    return true

  if tratarTeclaMidia(msg.wParam, foco, ctrlOn, shiftOn, altOn): return true
  if tratarTeclaVideoWeb(msg.wParam, foco, ctrlOn, shiftOn, altOn): return true

  if foco == hwndListMsg and msg.wParam == ord('V').WPARAM:
    falar(alternarVelocidade())
    return true

  if tocando and foco != hwndEditMsg and (msg.wParam == VK_RIGHT or msg.wParam == VK_LEFT) and
     (GetKeyState(VK_SHIFT) and 0x8000) != 0:
    let passo = if (GetKeyState(VK_CONTROL) and 0x8000) != 0: 30.0 else: 5.0
    buscarNoAudioAtual(if msg.wParam == VK_RIGHT: passo else: -passo)
    return true

  if tocando and foco == hwndListMsg and msg.wParam == ord('T').WPARAM:
    let t = textoPosicaoAudio()
    if t.len > 0: falar(t)
    return true

  if foco == hwndListMsg and (msg.wParam == VK_RETURN or msg.wParam == VK_SPACE):
    if (msg.lParam and (1 shl 30)) == 0:
      let idx = indiceMsgSelecionada()
      if acionarBotaoVideo(): discard      # linha "Reproduzir vídeo", acima da mensagem com o link
      elif idx >= 0 and idx < msgsAtuais.len:
        if msg.wParam == VK_RETURN and msgEhEnquete(msgsAtuais[idx]):
          abrirEnquete(msgsAtuais[idx].id, chatAbertoId)
        elif msgEhMidiaMpv(msgsAtuais[idx]):
          reproduzirMidiaMsg(msgsAtuais[idx])   # vídeo e mensagem de áudio; a prévia segue em "Visualizar mídia"
        elif msg.wParam == VK_RETURN and msgEhImagemVideo(msgsAtuais[idx]):
          visualizarMidia(msgsAtuais[idx])
        elif msgEhReproduzivel(msgsAtuais[idx]):
          reproduzirMensagemSelecionada()
        elif msg.wParam == VK_RETURN and qtdLinksMsg(msgsAtuais[idx]) > 0:
          abrirLinkDaMensagem(msgsAtuais[idx], shiftOn)   # Shift+Enter mostra o aviso mesmo com "não perguntar mais"
        elif msg.wParam == VK_RETURN and podeCopiar(msgsAtuais[idx]):
          lerTextoCompleto(msgsAtuais[idx])
        else:
          falar(listaTexto(hwndListMsg, SendMessageW(hwndListMsg, LB_GETCURSEL, 0, 0).int))
    return true

  if msg.wParam == VK_RETURN or msg.wParam == VK_SPACE:
    if foco == hwndListConv:
      if msg.wParam == VK_RETURN:
        abrirConversaSelecionada()
        return true
    if foco == hwndEditMsg:
      if msg.wParam == VK_RETURN:
        if (GetKeyState(VK_SHIFT) and 0x8000) != 0: return false
        enviarTexto()
        return true
    # Aciona botões da barra e anexos tanto com Enter quanto com Espaço
    for b in @[hwndBtnReprod, hwndBtnEmojis, hwndBtnAnexar, hwndBtnEnviar, hwndBtnGravar, hwndBtnAudioPc, hwndBtnDescartar] & ctlRemover:
      if foco == b:
        if (msg.lParam and (1 shl 30)) == 0:
          discard SendMessageW(foco, BM_CLICK, 0, 0)
        return true

  false

proc pedirDesconectar*() =
  ## Item do menu principal (Alt): pergunta e, se confirmado, desconecta o aparelho.
  if MessageBoxW(hwndPai, t("Desconectar este aparelho do WhatsApp?", "Disconnect this device from WhatsApp?", "¿Desconectar este dispositivo de WhatsApp?"), t("Confirmar", "Confirm", "Confirmar"),
                 MB_YESNO or MB_ICONQUESTION) == IDYES:
    enviarComando(CMD_SAIR)

proc tratarComandoChat*(id, code: int): bool =
  if id == ID_EDIT_BUSCA:
    if code == EN_MUDOU: aoDigitarBusca()
    return true
  if id == ID_EDIT_MSG:
    if code == EN_MUDOU: aoDigitarMsg()
    return true
  if id == ID_LIST_MENCOES:
    if code == LBN_DBLCLK:
      let idx = SendMessageW(hwndListMencoes, LB_GETCURSEL, 0, 0).int
      if idx >= 0 and idx < candidatosMencao.len:
        indiceMencao = idx
        confirmarMencaoSelecionada(false)
      discard SetFocus(hwndEditMsg)
      return true
    if code == LBN_SELCHANGE:
      let idx = SendMessageW(hwndListMencoes, LB_GETCURSEL, 0, 0).int
      if idx >= 0 and idx < candidatosMencao.len:
        indiceMencao = idx
        falar(candidatosMencao[idx].nomeExibicao & ", " & $(idx + 1) & t(" de ", " of ", " de ") & $candidatosMencao.len)
      discard SetFocus(hwndEditMsg)
      return true
    return false
  if id >= ID_REMOVER_BASE and id < ID_REMOVER_BASE + MAX_FILA:
    let index = id - ID_REMOVER_BASE
    if index >= 0 and index < fila.len:
      let nomeRemovido = fila[index].nome
      removerAnexo(index)
      reconstruirControles(hwndPai, hFonteChat, painelMsgAberto)
      sincronizarBotaoEnviar()
      if fila.len > 0 and ctlRemover.len > 0:
        discard SetFocus(ctlRemover[min(index, min(fila.len, ctlRemover.len) - 1)])
      else: discard SetFocus(hwndEditMsg)
      falar(t("Removido ", "Removed ", "Quitado ") & nomeRemovido & ". " &
        (if fila.len == 0: t("Fila vazia.", "Queue empty.", "Cola vacía.") else: $fila.len & t(" na fila.", " in the queue.", " en la cola.")))
    return true

  if code == LBN_DBLCLK and id == ID_LIST_FIX:
    irParaFixadaSelecionada()
    return true
  if code == LBN_SELCHANGE and id == ID_LIST_FIX:
    if not leitorDeTelaAtivo():
      let idx = SendMessageW(hwndListFix, LB_GETCURSEL, 0, 0).int
      if idx >= 0: falar(listaTexto(hwndListFix, idx))
    return true
  if code == LBN_DBLCLK and id == ID_LIST_COM:
    abrirGrupoDaComunidade()
    return true
  if code == LBN_SELCHANGE and id == ID_LIST_COM:
    if not leitorDeTelaAtivo():
      let idx = SendMessageW(hwndListCom, LB_GETCURSEL, 0, 0).int
      if idx >= 0: falar(listaTexto(hwndListCom, idx))
    return true
  if code == LBN_DBLCLK and id == ID_LIST_CONV:
    abrirConversaSelecionada()
    return true
  if code == LBN_DBLCLK and id == ID_LIST_MSG:
    if acionarBotaoVideo(): return true
    let idx = indiceMsgSelecionada()
    if idx >= 0 and idx < msgsAtuais.len and msgEhMidiaMpv(msgsAtuais[idx]):
      reproduzirMidiaMsg(msgsAtuais[idx])
    elif idx >= 0 and idx < msgsAtuais.len and msgEhImagemVideo(msgsAtuais[idx]):
      visualizarMidia(msgsAtuais[idx])
    elif idx >= 0 and idx < msgsAtuais.len and not msgEhReproduzivel(msgsAtuais[idx]) and
         qtdLinksMsg(msgsAtuais[idx]) > 0:
      abrirLinkDaMensagem(msgsAtuais[idx])
    else:
      reproduzirMensagemSelecionada()
    return true
  if code == LBN_SELCHANGE and id == ID_LIST_CONV:
    if not leitorDeTelaAtivo():
      let idx = SendMessageW(hwndListConv, LB_GETCURSEL, 0, 0).int
      if idx >= 0: falar(listaTexto(hwndListConv, idx))
    return true
  if code == LBN_SELCHANGE and id == ID_LIST_MSG:
    atualizarBotaoReproduzir()
    if not leitorDeTelaAtivo():
      let idx = SendMessageW(hwndListMsg, LB_GETCURSEL, 0, 0).int
      if idx >= 0: falar(listaTexto(hwndListMsg, idx))
    return true

  case id
  of ID_BTN_OPCOES_LISTA:
    abrirMenuLista()
    return true
  of ID_BTN_MAIS_OPCOES:   # clique no ⋮ do cabeçalho (o teclado é tratado em tratarTeclaChat)
    abrirMaisOpcoesConversa()
    return true
  of ID_BTN_LIGAR:         # clique no Ligar do cabeçalho
    abrirMenuLigar()
    return true
  of ID_BTN_NOVO_STATUS:
    abrirNovoStatus()
    return true
  of ID_RAD_TODAS, ID_RAD_NAO_LIDAS, ID_RAD_GRUPOS:
    if code == BN_CLICKED: aplicarSelecaoFiltro(anunciarSempre = false)
    return true
  of ID_BTN_REPROD:
    if estadoVoz == 2: reproduzirPrevia()
    else: reproduzirMensagemSelecionada()
    return true
  of ID_BTN_DESCARTAR:
    descartarVoz()
    return true
  of ID_BTN_EMOJIS:
    abrirSeletorEmojisConversa()
    return true
  of ID_BTN_ANEXAR:
    escolherAnexoComMenu()
    return true
  of ID_BTN_ENVIAR:
    enviarTexto()
    return true
  of ID_BTN_GRAVAR:
    alternarGravacao()
    return true
  of ID_BTN_AUDIO_PC:
    abrirMenuAudioComputador()
    return true
  else:
    return false
