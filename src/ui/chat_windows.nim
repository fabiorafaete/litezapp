## Windows, control ids, timers and messages of the chat screen. Only data: who creates and who uses them are other modules.

import winim/lean

const
  ID_LIST_CHATS* = 201
  ID_LIST_MESSAGES* = 202
  ID_EDIT_MESSAGE* = 203
  ID_BTN_PLAY* = 204
  ID_BTN_ATTACH* = 205
  ID_BTN_SEND* = 206
  ID_BTN_RECORD* = 207
  ID_BTN_EMOJIS* = 208
  ID_BTN_MORE_OPTIONS* = 209
  ID_BTN_DISCARD* = 210
  ID_LIST_PINNED* = 211   # área "Mensagens fixadas"
  ID_LIST_COMMUNITY* = 212   # área "Grupos da comunidade"
  ID_LIST_MENTIONS* = 213   # seletor incremental de menções (`@`)
  ID_EDIT_SEARCH* = 231   # pesquisa de conversas
  ID_TAB_MAIN* = 232   # guias: Conversas / Arquivadas / Status / Comunidades / Ligações / Canais
  ID_BTN_LIST_OPTIONS* = 233  # botão "Mais opções das conversas"
  ID_BTN_NEW_STATUS* = 234  # botão "Novo status" (exibido apenas na guia Status)
  ID_BTN_CREATE_LINK* = 240  # botão "Criar link de chamada" (exibido apenas na guia Ligações)
  ID_RAD_ALL* = 235   # filtro Todas (botão de opção)
  ID_RAD_UNREAD* = 236
  ID_RAD_GROUPS* = 237
  ID_RAD_COMMUNITIES* = 230
  ID_BTN_CALL* = 239   # "Ligar" no cabeçalho: menu com chamada de voz e de vídeo
  ID_BTN_INFO* = 214   # nome no alto da conversa: abre os dados do contato ou do grupo
  ID_BTN_PC_AUDIO* = 238   # "Gravar áudio do computador" (abre menu, não grava na hora)
  ID_LIST_LINKS* = 269
  ID_MESSAGE_BUTTON_BASE* = 270   # buttons of the focused message: 270 + position in BUTTON_ACTIONS
  TIMER_SEARCH_ID* = 2     # espera 0,6 s sem digitar para pesquisar dentro das mensagens
  ID_BTN_REMOVE_PREVIEW* = 215
  TIMER_LINK_PREVIEW_ID* = 7702   # the person stopped typing: looks for the preview of the link
  TIMER_OWN_PRESENCE_ID* = 7701   # de tempos em tempos: avisa os outros que estou digitando ou gravando
  TIMER_TYPING_ID* = 7     # "digitando" que não recebeu o aviso de parou: some sozinho
  EDIT_CHANGED* = 0x0300
  # mensagens do controle de abas (SysTabControl32), definidas aqui para não depender de outro módulo
  TABM_INSERT* = 0x133E   # TCM_INSERTITEMW
  TABM_GET_SEL* = 0x130B   # TCM_GETCURSEL
  TABM_SET_SEL* = 0x130C   # TCM_SETCURSEL
  TABN_CHANGED* = -551'i32 # TCN_SELCHANGE
  WM_ANNOUNCE_LIST* = WM_APP + 81   ## um só anúncio da contagem, depois que o filtro assentou
  WM_LOAD_HISTORY* = WM_APP + 82 ## histórico local da conversa recém-aberta, fora do foco inicial

type
  TabItem* = object   # TCITEMW
    mask*: UINT
    dwState*: DWORD
    dwStateMask*: DWORD
    pszText*: pointer
    cchTextMax*: int32
    iImage*: int32
    lParam*: LPARAM

var
  hwndChatParent*: HWND
  hChatFont*: HFONT
  hwndChatHeader*, hwndChatList*: HWND
  hwndBtnInfo*, hwndMessageList*, hwndLblMessage*, hwndEditMessage*: HWND
  hwndLblHistory*: HWND         ## rótulo da lista de mensagens: é dele que o leitor de tela tira o nome da lista
  hwndLblPinned*, hwndPinnedList*: HWND   ## rótulo (com a contagem) + lista das mensagens fixadas
  hwndLblCommunity*, hwndCommunityList*: HWND   ## rótulo + lista dos grupos da comunidade (só nos avisos de uma comunidade)
  hwndMentionList*: HWND            ## lista de sugestões de `@` (flutuante acima do campo de texto)
  hwndBtnPlay*, hwndBtnEmojis*, hwndBtnAttach*, hwndBtnSend*, hwndBtnRecord*: HWND
  hwndBtnRemovePreview*: HWND   ## only while the link in the field has a preview
  hwndBtnPcAudio*: HWND   ## menu: todo o sistema ou aplicativos escolhidos
  hwndBtnMoreOptions*, hwndBtnDiscard*, hwndBtnCall*: HWND
  hwndLinkList*: HWND   ## addresses of the focused message; only visible when it has some
  messageButtonWindows*: seq[HWND]   ## one for each item of BUTTON_ACTIONS; only those of the focused message are visible
  hwndAdminsOnlyNotice*: HWND   ## no lugar do campo de escrever, quando só admins enviam (somente leitura, focável)
  hwndLblSearch*, hwndEditSearch*, hwndTabs*: HWND
  hwndFilterGroup*: HWND   ## quadro "Filtros" em volta dos botões de opção
  hwndRadAll*, hwndRadUnread*, hwndRadGroups*, hwndRadCommunities*: HWND   ## filtros da guia Conversas (um marcado)
  hwndBtnListOptions*: HWND
  hwndBtnNewStatus*: HWND   ## só na guia Status, entre as guias e a lista
  hwndBtnCreateLink*: HWND    ## só na guia Ligações, entre as guias e a lista
  messagePanelOpen* = false
  lastLayoutW*, lastLayoutH* = 0
  hwndVideoPanel*: HWND           ## saída do vídeo da conversa (libmpv): oculto, aparece só enquanto um vídeo toca

proc initCommonControls*() {.stdcall, dynlib: "comctl32", importc: "InitCommonControls".}

proc notifyWinEvent*(event: DWORD, hwnd: HWND, idObject, idChild: int32)
  {.stdcall, dynlib: "user32", importc: "NotifyWinEvent".}
