## Ajuda somente leitura com os atalhos de teclado do LiteZapp.
import winim/lean

const TEXTO_ATALHOS = """
GERAL
F1 — Abre esta lista de atalhos.
Alt — Abre o menu principal.
F5 — Atualiza as conversas (na tela de conversas).
Esc — Volta para a lista de conversas ou cancela a ação atual.

CONVERSAS E MENSAGENS
Ctrl+F — Pesquisa conversas (fora do campo de mensagem).
Enter — Abre a conversa selecionada; na mensagem, envia o texto.
Shift+Enter — Insere uma nova linha no campo de mensagem.
Ctrl+R — Inicia/finaliza e envia uma mensagem de voz.
Espaço — Pausa/retoma a gravação de voz.
M ou Espaço — Marca/desmarca a mensagem selecionada.
Ctrl+Espaço — Marca/desmarca a mensagem selecionada.
Ctrl+E — Encaminha as mensagens selecionadas.
Delete — Apaga as mensagens selecionadas.
Ctrl+Home / Ctrl+End — Vai à mensagem mais antiga / mais recente.
V — Alterna a velocidade de reprodução da mensagem de áudio.
T — Lê a posição atual do áudio.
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
"""

proc mostrarAjudaAtalhos*(janelaPai: HWND) =
  discard MessageBoxW(janelaPai, TEXTO_ATALHOS, "Atalhos do LiteZapp", MB_OK or MB_ICONINFORMATION)
