## Part of chatview.nim (used with `include`: same module and same variables).
## Messages of the open chat: what is loaded, what is on screen and what is still being sent.

const
  JANELA_MSGS = 150
  MSGS_POR_PAGINA = 30   ## carga inicial e cada página lida do SQLite ao rolar para cima
  LIMITE_BUSCA_FIXADA = 20000   ## teto de mensagens lidas do SQLite ao procurar uma fixada antiga

type
  SaidaMeta = object
    rotuloMatch: string
    mencionados: seq[string]
    citAutor, citTexto, citTipo: string
    citEu: bool

  Saida = object
    chave, chat, rotulo: string
    ack: int
    pronta: bool   ## enviada: some quando a mensagem real chegar no servidor
    meta: SaidaMeta
    cmd: int       ## comando original (CMD_ENVIAR/CMD_ANEXO/...): para reenviar depois de uma falha
    payload: string  ## payload original do comando, para reenviar

var
  todasMsgs: seq[MsgUi]
  idPrimeiraVisivel = ""
  fimHistorico = false
  aguardandoMais = false
  aguardandoDesde = 0'i64
  modoCarga = 0
  aguardaPrimeiroPayload = false   ## o 1º EV_MSGS depois de abrir pode ser menor que o que já está em tela
  linhasTela: seq[string]          ## texto de cada linha de hwndListMsg (atualização incremental)
  saidas: seq[Saida]               ## envios ainda sem mensagem real no servidor
  proxSaidasMeta: seq[SaidaMeta]
  alvoCitMeta: tuple[autor, texto, tipo: string, eu: bool]
  progMidia = initTable[string, string]()   ## alvo (chave local ou id da mensagem) -> texto do envio/download em andamento

# Forward declarations corrigidas e sincronizadas
proc atualizarBarraVoz()
proc atualizarBotaoReproduzir*()
proc preencherMsgs*(payload: string)
proc redesenharMarcas(i: int = -1)
proc linhaDaMsg(i: int): int
proc fecharSeletorMencoes*(anunciar: bool = false)

proc rotuloHistorico(): string = t("Histórico de mensagens", "Message history", "Historial de mensajes")
proc rotuloCampoMsg*(): string = t("Digite uma mensagem", "Write a message", "Escribir mensaje")

proc listaAviso(texto: string) =
  ## Lista com um único item de texto (sem mensagem real por trás: linhaMsg fica vazio).
  discard SendMessageW(hwndListMsg, LB_RESETCONTENT, 0, 0)
  linhasTela.setLen(0)
  listaAdicionar(hwndListMsg, texto)
  discard SendMessageW(hwndListMsg, LB_SETCURSEL, 0, 0)

proc resetarHistorico() =
  limparSel()
  esquecerPedidosTitulo()
  todasMsgs.setLen(0)
  idPrimeiraVisivel = ""
  fimHistorico = false
  aguardandoMais = false
  modoCarga = 0
