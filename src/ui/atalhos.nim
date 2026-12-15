## Ajuda somente leitura com os atalhos de teclado do LiteZapp.
import winim/lean
import std/strutils

const TEXTO_ATALHOS = """
GERAL
F1 — Abre esta lista de atalhos.
F4 — Abre as configurações do aplicativo.
Ctrl+, — Abre as configurações do WhatsApp.
Ctrl+N — Inicia uma nova conversa.
Alt — Abre a barra de menus (Menu, Configurações e Ajuda).
F5 — Atualiza as conversas (na tela de conversas).
Esc — Volta para a lista de conversas ou cancela a ação atual.

CONVERSAS E MENSAGENS
Ctrl+Tab / Ctrl+Shift+Tab — Com o foco nas guias, nos filtros ou na lista, avança ou volta a guia (Conversas, Arquivadas, Status, Comunidades e Ligações). Nas configurações, troca a categoria.
Ctrl+1 a Ctrl+5 — Vai direto a uma guia, na mesma ordem.
Filtros (guia Conversas) — Tab cai no filtro marcado (Todas, Não lidas ou Grupos). As setas trocam o filtro.
Ctrl+F — Pesquisa conversas (fora do campo de mensagem).
Enter — Abre a conversa selecionada; na mensagem, envia o texto.
Shift+Enter — Insere uma nova linha no campo de mensagem.
Shift+Tab no campo de mensagem — Volta para o histórico de mensagens.
Ctrl+R — Inicia a gravação de voz. O botão Enviar entra no Tab para enviar o áudio. De novo, finaliza e envia.
Gravar áudio do sistema — Enter, Espaço ou Ctrl+Shift+R abre o menu (não grava na hora). Setas escolhem, Enter confirma, Esc fecha e volta ao botão. A opção Incluir minha voz vem marcada: a voz entra junto. Desmarcada, fica só o som do computador.
Espaço — Pausa/retoma a gravação de voz.
M ou Espaço — Marca/desmarca a mensagem selecionada.
Ctrl+Espaço — Marca/desmarca a mensagem selecionada.
Ctrl+E — Encaminha as mensagens selecionadas.
Ctrl+T — Transcreve a mensagem de voz selecionada.
Delete — Apaga as mensagens selecionadas.
Ctrl+Home / Ctrl+End — Vai à mensagem mais antiga / mais recente.
V — Alterna a velocidade de reprodução da mensagem de áudio.
T — Lê a posição atual do áudio.
R — Responde à mensagem selecionada.
1 a 6 — Reage rapidamente (ou remove sua reação) na mensagem selecionada.
Alt+R — Abre o menu acessível de reações da mensagem selecionada.
Shift+Seta esquerda/direita — Volta/avança 5 segundos no áudio.
Ctrl+Shift+Seta esquerda/direita — Volta/avança 30 segundos no áudio.
Tecla Aplicação (ou Shift+F10) — Abre as opções da conversa ou da mensagem selecionada.
Tecla Aplicação numa conversa da lista — A primeira opção é Dados do contato ou Dados do grupo.
E (nas mensagens, no nome do contato ou nos botões da conversa) — Vai para o campo de mensagem.
Ctrl+Shift+E — Abre o seletor de emojis na conversa.
Shift+Tab nas mensagens — Vai para o nome do contato; mais um Shift+Tab vai para Mais opções.
Setas no nome do contato — Direita/baixo e esquerda/cima percorrem: nome, Chamada de voz e Chamada de vídeo.
Enter no nome do contato ou do grupo — Abre Dados do contato ou Dados do grupo (Esc fecha); Enter numa chamada — Liga.
Em Dados do contato — Setas percorrem as linhas; Enter ou Espaço aciona; Esc fecha.
Em Dados do grupo — Três partes: Grupo, Membros e Opções (Sair e Denunciar). Setas andam dentro da parte; Tab / Shift+Tab passam para a próxima / anterior; Enter ou Espaço aciona; Enter num membro abre as opções dele.
Seta para cima no aviso "Somente admins podem enviar mensagens" — Volta para as mensagens.
Enter ou Espaço em Mais opções — Abre o menu da conversa (Esc fecha).
Alt+M — Abre Mais opções da conversa aberta, de qualquer ponto da conversa.
Ctrl+I — Abre Dados do contato ou Dados do grupo da conversa aberta.

COMUNIDADES (GUIA COMUNIDADES — CTRL+4)
Enter numa comunidade — Abre a tela da comunidade; Tab passa pelas partes: Comunidade, Grupos de que você participa, Grupos para participar e Opções.
Enter em Avisos ou num grupo de que participa — Abre a conversa.
Enter num grupo para participar — Pede para entrar (grupo aberto: entra; com aprovação: o pedido vai aos admins).
Opções — Sair da comunidade; para admin também Convidar membros, Adicionar grupos existentes e editar nome e descrição.

NOVO GRUPO E NOVA COMUNIDADE (Mais opções da tela inicial)
Novo grupo — Pesquise e marque os membros com Espaço; Enter avança; depois digite o nome e Enter cria o grupo.
Nova comunidade — Nome e descrição (opcional); Enter avança; marque os grupos de que você é admin (opcional) e Enter cria.
Esc — No primeiro passo cancela; no segundo volta ao anterior.

LIGAÇÕES
Ctrl+L — Faz uma chamada de voz na conversa aberta.
Ctrl+Shift+L — Faz uma chamada de vídeo na conversa aberta.
Ctrl+D — Liga/desliga o microfone durante a ligação.
Ctrl+E — Liga/desliga a câmera durante a ligação (fora da ligação, Ctrl+E encaminha).
Alt+A — Atende uma chamada recebida; atalho global, de qualquer programa.
Alt+R — Recusa a chamada ou encerra a ligação; atalho global, de qualquer programa.
Ctrl+Shift+A — Alternativa para atender, só se Alt+A estiver ocupado por outro programa.
Ctrl+Shift+R — Alternativa para recusar/encerrar, só se Alt+R estiver ocupado.
Ctrl+Shift+D — Liga/desliga o microfone durante a ligação; atalho global, de qualquer programa.
Ctrl+Shift+F11 — Alternativa para o microfone, só se Ctrl+Shift+D estiver ocupado.

Na janela de chamada, use Tab para alternar os botões, Enter para ativar e Esc para recusar ou cancelar.

STATUS (GUIA STATUS — CTRL+3)
Tab a partir das guias — Vai para o botão Novo status; outro Tab vai para a lista. A pesquisa fica depois da lista.
Seta para cima na primeira linha da lista — Volta para Novo status.
Enter ou Espaço em Novo status — Abre Texto, Foto ou vídeo, ou Voz.
Na voz do status — Mensagem de voz grava o microfone. Gravar áudio do sistema abre o mesmo menu da conversa (Enter, Espaço ou Ctrl+Shift+R; não grava na hora). Setas escolhem, Enter confirma, Esc fecha e volta ao botão. Incluir minha voz vem marcada.
Ctrl+V (ou arrastar e soltar) — Cola imagem ou vídeo no diálogo Novo status (MP4/3GP até 90s; JPG/PNG/WebP).
Ctrl+Shift+E — Abre o seletor de emojis no Texto do status ou na Legenda.
Enter / Ctrl+Enter — Publica o status (Shift+Enter insere nova linha no texto).
R ou Enter (na visualização de status) — Abre a barra para responder ao status.
L — Repete a leitura do status atual.
1 a 8 ou Alt+R (na visualização de status) — Reage rapidamente ao status.
Alt+V (no Meu status) — Mostra quem visualizou e reagiu.
Esc — Fecha o diálogo ou volta na navegação de Status (todas as opções também têm botões acessíveis).
"""

let TEXTO_ATALHOS_TELA = TEXTO_ATALHOS.replace("\r\n", "\n").replace("\n", "\r\n")
  ## O controle EDIT do Windows só quebra linha com \r\n; o texto acima usa só \n.

const ID_AJUDA_FECHAR = 9501
var hwndAjuda, hwndCampoAjuda, hwndBotaoAjuda: HWND

proc ajudaAtalhosAberta*(): bool =
  ## true enquanto a janela de atalhos está aberta: o laço principal deve só despachar as
  ## mensagens (sem os atalhos da tela de chat), senão Esc ali rouba o foco e atalhos somem.
  hwndAjuda != 0 and IsWindowVisible(hwndAjuda) != 0

proc fecharAjudaAtalhos*() =
  if hwndAjuda != 0: discard DestroyWindow(hwndAjuda)

proc moverAjuda(h: HWND, x, y, w, hh: int) =
  discard MoveWindow(h, x.int32, y.int32, max(w, 1).int32, max(hh, 1).int32, TRUE)

proc wndProcAjuda(hwnd: HWND, msg: UINT, wParam: WPARAM, lParam: LPARAM): LRESULT {.stdcall.} =
  case msg
  of WM_SIZE:
    var rc: RECT
    discard GetClientRect(hwnd, rc.addr)
    let w = rc.right.int
    let h = rc.bottom.int
    moverAjuda(hwndCampoAjuda, 12, 12, w - 24, h - 58)
    moverAjuda(hwndBotaoAjuda, w - 128, h - 42, 116, 30)
    return 0
  of WM_COMMAND:
    if (wParam and 0xFFFF).int == ID_AJUDA_FECHAR:
      discard DestroyWindow(hwnd)
      return 0
  of WM_KEYDOWN:
    if wParam == VK_ESCAPE:
      discard DestroyWindow(hwnd)
      return 0
  of WM_CLOSE:
    discard DestroyWindow(hwnd)
    return 0
  of WM_DESTROY:
    hwndAjuda = 0
    hwndCampoAjuda = 0
    hwndBotaoAjuda = 0
    return 0
  else: discard
  DefWindowProcW(hwnd, msg, wParam, lParam)

proc mostrarAjudaAtalhos*(janelaPai: HWND) =
  if hwndAjuda != 0:
    discard SetWindowTextW(hwndCampoAjuda, TEXTO_ATALHOS_TELA)
    discard SetForegroundWindow(hwndAjuda)
    return
  let inst = GetModuleHandle(nil)
  let nomeClasse = "LiteZappAtalhosAjuda"
  var wc = WNDCLASSW(lpfnWndProc: wndProcAjuda, hInstance: inst,
    lpszClassName: nomeClasse, hCursor: LoadCursor(0, IDC_ARROW),
    hbrBackground: cast[HBRUSH](COLOR_WINDOW + 1))
  discard RegisterClassW(wc.addr)
  hwndAjuda = CreateWindowExW(WS_EX_APPWINDOW, nomeClasse, "Atalhos do LiteZapp",
    WS_OVERLAPPEDWINDOW or WS_VISIBLE, CW_USEDEFAULT, CW_USEDEFAULT, 760, 600,
    janelaPai, 0, inst, nil)
  if hwndAjuda == 0: return
  hwndCampoAjuda = CreateWindowExW(WS_EX_CLIENTEDGE, "EDIT", TEXTO_ATALHOS_TELA,
    WS_CHILD or WS_VISIBLE or WS_TABSTOP or WS_VSCROLL or ES_MULTILINE or ES_READONLY or ES_AUTOVSCROLL,
    12, 12, 720, 500, hwndAjuda, 0, inst, nil)
  hwndBotaoAjuda = CreateWindowExW(0, "BUTTON", "Fechar",
    WS_CHILD or WS_VISIBLE or WS_TABSTOP or BS_DEFPUSHBUTTON,
    616, 528, 116, 30, hwndAjuda, cast[HMENU](ID_AJUDA_FECHAR), inst, nil)
  discard SetFocus(hwndCampoAjuda)
  discard ShowWindow(hwndAjuda, SW_SHOW)
  discard UpdateWindow(hwndAjuda)
