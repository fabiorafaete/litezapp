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
Ctrl+1 a Ctrl+6 — Troca rapidamente entre as guias (Todas, Não lidas, Grupos, Arquivadas, Ligações e Status).
Ctrl+F — Pesquisa conversas (fora do campo de mensagem).
Enter — Abre a conversa selecionada; na mensagem, envia o texto.
Shift+Enter — Insere uma nova linha no campo de mensagem.
Ctrl+R — Inicia/finaliza e envia uma mensagem de voz.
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
Tecla Aplicação — Abre as opções da conversa ou da mensagem selecionada.

LIGAÇÕES
Ctrl+L — Faz uma chamada de voz na conversa aberta.
Ctrl+Shift+L — Faz uma chamada de vídeo na conversa aberta.
Ctrl+D — Liga/desliga o microfone na janela da chamada.
Alt+A — Atende uma chamada recebida; atalho global, de qualquer programa.
Alt+R — Recusa a chamada ou encerra a ligação; atalho global, de qualquer programa.
Ctrl+Shift+A — Alternativa para atender se Alt+A estiver ocupado.
Ctrl+Shift+R — Alternativa para recusar/encerrar se Alt+R estiver ocupado.
Ctrl+Shift+D — Liga/desliga o microfone durante a ligação.
Ctrl+Shift+F9/F10 — Alternativas para atender/recusar se os atalhos anteriores estiverem ocupados.
Ctrl+Shift+F11 — Alternativa para o microfone se Ctrl+Shift+D estiver ocupado.

Na janela de chamada, use Tab para alternar os botões, Enter para ativar e Esc para recusar ou cancelar.

STATUS (GUIA STATUS — CTRL+6)
Seta para baixo na pesquisa ou Tab — Vai para o botão Novo status.
Enter ou Espaço em Novo status — Abre Texto, Foto ou vídeo, ou Voz.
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
