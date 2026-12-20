## The controls of the chat screen: which are visible, filters and labels.

import winim/lean
import std/strutils
import accessibility, winutil, message_tools, attachments, chat_list, i18n
import chat_access, chat_tab_info, chat_windows, group_state, open_chat_state

proc controlesChat*(): seq[HWND] =
  result = @[hwndBtnOpcoesLista, hwndLblBusca, hwndEditBusca, hwndTabs, hwndQuadroFiltros, hwndRadTodas, hwndRadNaoLidas, hwndRadGrupos, hwndBtnNovoStatus, hwndBtnCriarLink, hwndLblConv, hwndListConv, hwndBtnDados, hwndLblFix, hwndListFix, hwndLblCom, hwndListCom, hwndLblHist, hwndListMsg,
             hwndListMencoes, hwndAvisoSoAdmin, hwndLblEdit, hwndEditMsg, hwndBtnReprod, hwndBtnEmojis, hwndBtnAnexar, hwndBtnEnviar, hwndBtnGravar, hwndBtnAudioPc, hwndBtnMaisOpcoes, hwndBtnDescartar]
  result.add ctlItens
  result.add ctlRemover

proc temOQueEnviar*(): bool =
  ## Texto (sem espaços), anexo na fila ou gravação pronta para revisar.
  estadoVoz == 2 or fila.len > 0 or
    (hwndEditMsg != 0 and getWinText(hwndEditMsg).strip().len > 0)

proc botoesBarra*(): seq[HWND] =
  ## Botões da barra inferior, na ordem de tela e de Tab, conforme o estado da mensagem de voz.
  ## Enviar só entra quando há texto, anexo ou gravação pronta — senão o Tab para num botão sem ação.
  case estadoVoz
  of 1: result = @[hwndBtnGravar, hwndBtnDescartar, hwndBtnEnviar]   # gravando: parar, descartar ou enviar o áudio
  of 2: result = @[hwndBtnReprod, hwndBtnDescartar, hwndBtnEnviar]   # pronta: ouvir, descartar ou enviar
  else:
    result = @[hwndBtnEmojis, hwndBtnAnexar]
    if temOQueEnviar(): result.add hwndBtnEnviar
    result.add hwndBtnGravar
    result.add hwndBtnAudioPc

proc fixadasVisiveis*(): bool =
  ## A área só existe (e só entra no Tab/Shift+Tab) quando a conversa tem mensagens fixadas.
  podarFixadas()
  fixadasChat.len > 0

proc controlesPainelMsg*(): seq[HWND] =
  result = @[hwndBtnMaisOpcoes, hwndBtnLigar, hwndBtnDados]   # ordem do Tab: Mais opções, Ligar e nome do contato
  if fixadasVisiveis():
    result.add hwndLblFix
    result.add hwndListFix
  if comAvisos:
    result.add hwndLblCom
    result.add hwndListCom
  result.add hwndLblHist
  result.add hwndListMsg
  if somenteLeituraCom():
    result.add hwndAvisoSoAdmin
  else:
    result.add hwndLblEdit
    result.add hwndEditMsg
    result.add botoesBarra()
  result.add ctlItens
  result.add ctlRemover

proc ehBotaoFiltro*(h: HWND): bool =
  h != 0 and h in [hwndRadTodas, hwndRadNaoLidas, hwndRadGrupos]

proc focarFiltroMarcado*() =
  let alvo =
    if indiceFiltro() == FILTER_UNREAD: hwndRadNaoLidas
    elif indiceFiltro() == FILTER_GROUPS: hwndRadGrupos
    else: hwndRadTodas
  if alvo != 0: discard SetFocus(alvo)

proc marcarFiltro*(indice: int) =
  if hwndRadTodas == 0: return
  discard SendMessageW(hwndRadTodas, BM_SETCHECK, (if indice == FILTER_ALL: BST_CHECKED else: BST_UNCHECKED).WPARAM, 0)
  discard SendMessageW(hwndRadNaoLidas, BM_SETCHECK, (if indice == FILTER_UNREAD: BST_CHECKED else: BST_UNCHECKED).WPARAM, 0)
  discard SendMessageW(hwndRadGrupos, BM_SETCHECK, (if indice == FILTER_GROUPS: BST_CHECKED else: BST_UNCHECKED).WPARAM, 0)

proc definirRotuloBusca*(texto: string) =
  ## Chamado a cada tecla da pesquisa: só mexe no nome do campo quando ele muda de verdade.
  if hwndLblBusca == 0 or getWinText(hwndLblBusca) == texto: return
  setWinText(hwndLblBusca, texto)
  definirNomeAcessivel(hwndEditBusca, texto)

proc botaoDaAba*(): HWND =
  ## Botão entre as guias e a lista, quando a guia tem um: "Novo status" (Status) ou "Criar link de chamada"
  ## (Ligações). 0 = nenhum.
  if abaStatusAtiva() and hwndBtnNovoStatus != 0 and IsWindowEnabled(hwndBtnNovoStatus) != 0: hwndBtnNovoStatus
  elif abaLigacoesAtiva() and hwndBtnCriarLink != 0 and IsWindowEnabled(hwndBtnCriarLink) != 0: hwndBtnCriarLink
  else: 0

proc falarBotaoDaAba*() =
  ## Sem leitor de tela, o botão que recebeu o foco é falado aqui (com leitor, ele mesmo lê).
  let b = botaoDaAba()
  if b != 0 and not leitorDeTelaAtivo(): falar(getWinText(b) & t(", botão.", ", button.", ", botón."))

proc controlesChatAtivos*(): seq[HWND] =
  ## Tab: Mais opções -> pesquisa -> guias -> filtros (só em Conversas) -> lista -> painel da conversa.
  result = @[hwndBtnOpcoesLista, hwndLblBusca, hwndEditBusca, hwndTabs]
  if naGuiaConversas():
    result.add @[hwndRadTodas, hwndRadNaoLidas, hwndRadGrupos]
  let botaoAba = botaoDaAba()
  if botaoAba != 0: result.add botaoAba
  result.add hwndLblConv
  result.add hwndListConv
  if painelMsgAberto: result.add controlesPainelMsg()
