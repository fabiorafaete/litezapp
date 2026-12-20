## Windows, control ids, timers and messages of the chat screen. Only data: who creates and who uses them are other modules.

import winim/lean

const
  ID_LIST_CONV*       = 201
  ID_LIST_MSG*        = 202
  ID_EDIT_MSG*        = 203
  ID_BTN_REPROD*      = 204
  ID_BTN_ANEXAR*      = 205
  ID_BTN_ENVIAR*      = 206
  ID_BTN_GRAVAR*      = 207
  ID_BTN_EMOJIS*      = 208
  ID_BTN_MAIS_OPCOES* = 209
  ID_BTN_DESCARTAR*   = 210
  ID_LIST_FIX*        = 211   # área "Mensagens fixadas"
  ID_LIST_COM*        = 212   # área "Grupos da comunidade"
  ID_LIST_MENCOES*    = 213   # seletor incremental de menções (`@`)
  ID_EDIT_BUSCA*      = 231   # pesquisa de conversas
  ID_TAB_CONV*        = 232   # guias: Conversas / Arquivadas / Status / Comunidades / Ligações / Canais
  ID_BTN_OPCOES_LISTA* = 233  # botão "Mais opções das conversas"
  ID_BTN_NOVO_STATUS*  = 234  # botão "Novo status" (exibido apenas na guia Status)
  ID_BTN_CRIAR_LINK*   = 240  # botão "Criar link de chamada" (exibido apenas na guia Ligações)
  ID_RAD_TODAS*        = 235   # filtro Todas (botão de opção)
  ID_RAD_NAO_LIDAS*    = 236
  ID_RAD_GRUPOS*       = 237
  ID_BTN_LIGAR*        = 239   # "Ligar" no cabeçalho: menu com chamada de voz e de vídeo
  ID_BTN_DADOS*        = 214   # nome no alto da conversa: abre os dados do contato ou do grupo
  ID_BTN_AUDIO_PC*     = 238   # "Gravar áudio do computador" (abre menu, não grava na hora)
  TIMER_BUSCA_ID*     = 2     # espera 0,6 s sem digitar para pesquisar dentro das mensagens
  TIMER_MINHA_PRESENCA_ID* = 7701   # de tempos em tempos: avisa os outros que estou digitando ou gravando
  TIMER_DIGITANDO_ID* = 7     # "digitando" que não recebeu o aviso de parou: some sozinho
  EN_MUDOU*           = 0x0300
  # mensagens do controle de abas (SysTabControl32), definidas aqui para não depender de outro módulo
  TABM_INSERIR*       = 0x133E   # TCM_INSERTITEMW
  TABM_LER_SEL*       = 0x130B   # TCM_GETCURSEL
  TABM_DEF_SEL*       = 0x130C   # TCM_SETCURSEL
  TABN_MUDOU*         = -551'i32 # TCN_SELCHANGE
  WM_ANUNCIO_LISTA* = WM_APP + 81   ## um só anúncio da contagem, depois que o filtro assentou
  WM_CARGA_HISTORICO* = WM_APP + 82 ## histórico local da conversa recém-aberta, fora do foco inicial

type
  ItemAba* = object   # TCITEMW
    mask*: UINT
    dwState*: DWORD
    dwStateMask*: DWORD
    pszText*: pointer
    cchTextMax*: int32
    iImage*: int32
    lParam*: LPARAM

var
  hwndPai*: HWND
  hFonteChat*: HFONT
  hwndLblConv*, hwndListConv*: HWND
  hwndBtnDados*, hwndListMsg*, hwndLblEdit*, hwndEditMsg*: HWND
  hwndLblHist*: HWND         ## rótulo da lista de mensagens: é dele que o leitor de tela tira o nome da lista
  hwndLblFix*, hwndListFix*: HWND   ## rótulo (com a contagem) + lista das mensagens fixadas
  hwndLblCom*, hwndListCom*: HWND   ## rótulo + lista dos grupos da comunidade (só nos avisos de uma comunidade)
  hwndListMencoes*: HWND            ## lista de sugestões de `@` (flutuante acima do campo de texto)
  hwndBtnReprod*, hwndBtnEmojis*, hwndBtnAnexar*, hwndBtnEnviar*, hwndBtnGravar*: HWND
  hwndBtnAudioPc*: HWND   ## menu: todo o sistema ou aplicativos escolhidos
  hwndBtnMaisOpcoes*, hwndBtnDescartar*, hwndBtnLigar*: HWND
  hwndAvisoSoAdmin*: HWND   ## no lugar do campo de escrever, quando só admins enviam (somente leitura, focável)
  hwndLblBusca*, hwndEditBusca*, hwndTabs*: HWND
  hwndQuadroFiltros*: HWND   ## quadro "Filtros" em volta dos botões de opção
  hwndRadTodas*, hwndRadNaoLidas*, hwndRadGrupos*: HWND   ## filtros da guia Conversas (um marcado)
  hwndBtnOpcoesLista*: HWND
  hwndBtnNovoStatus*: HWND   ## só na guia Status, entre as guias e a lista
  hwndBtnCriarLink*: HWND    ## só na guia Ligações, entre as guias e a lista
  painelMsgAberto* = false
  ultimoLayoutW*, ultimoLayoutH* = 0
  hwndPainelVideo*: HWND           ## saída do vídeo da conversa (libmpv): oculto, aparece só enquanto um vídeo toca

proc initCommonControls*() {.stdcall, dynlib: "comctl32", importc: "InitCommonControls".}

proc notifyWinEvent*(event: DWORD, hwnd: HWND, idObject, idChild: int32)
  {.stdcall, dynlib: "user32", importc: "NotifyWinEvent".}
