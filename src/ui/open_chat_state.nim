## What is known about the open chat: messages loaded, rows on screen, drafts and messages still being sent.

import winim/lean
import std/[strutils, tables, sets]
import message_tools

type
  SaidaMeta* = object
    rotuloMatch*: string
    mencionados*: seq[string]
    citAutor*, citTexto*, citTipo*: string
    citEu*: bool
  Saida* = object
    chave*, chat*, rotulo*: string
    ack*: int
    pronta*: bool   ## enviada: some quando a mensagem real chegar no servidor
    meta*: SaidaMeta
    cmd*: int       ## comando original (CMD_ENVIAR/CMD_ANEXO/...): para reenviar depois de uma falha
    payload*: string  ## payload original do comando, para reenviar

var
  historicoVisitado* = false  ## já entrou na lista desta conversa: ao voltar, o foco fica na mensagem em que estava
  naoLidasAoEntrar* = 0      ## quantas não lidas a conversa tinha ao ser aberta (a lista zera isso ao marcar como lida)
  fixLinhaIds*: seq[string]          ## id de cada linha da lista de fixadas, na ordem da tela
  buscaConvTermo* = ""               ## "Pesquisar" do Mais opções: último texto e última mensagem achada
  buscaConvUltimoId* = ""
  alvoOrigemChat* = ""              ## responder em particular: o grupo da mensagem citada
  chatSoAdmin* = false               ## só administrador envia aqui (avisos, ou subgrupo da comunidade com announce)
  fixadasEventos*: int               ## EV_FIXADAS desta conversa (os 2 primeiros são a abertura: não anunciam nada)
  estadoVoz* = 0          ## 0 = normal, 1 = gravando, 2 = gravação pronta (ouvir, descartar ou enviar)
  arqVoz* = ""             ## arquivo da gravação aguardando envio
  rascunhoPreEdicao* = ""  ## texto do campo antes de entrar em modo de edição de mensagem
  rascunhos* = initTable[string, string]()
  msgPrimeiraCarga* = false
  chatAbertoId*, chatAbertoNome* = ""
  msgsAtuais*: seq[MsgUi]
  linhaMsg*: seq[int]
  ultimoPayloadMsgs* = ""
  statusContatoAberto* = ""         ## status da conversa aberta (online, visto por último...)
  digitandoAberto* = ""             ## "digitando" / "gravando áudio" da conversa aberta (some com o aviso de parou)
  meusContatos* = initHashSet[string]() ## ids/números do próprio contato recebidos do WPP
  chatAbertoProprio* = false        ## true quando a conversa aberta é consigo mesmo
  todasMsgs*: seq[MsgUi]
  idPrimeiraVisivel* = ""
  fimHistorico* = false
  aguardandoMais* = false
  aguardandoDesde* = 0'i64
  modoCarga* = 0
  aguardaPrimeiroPayload* = false   ## o 1º EV_MSGS depois de abrir pode ser menor que o que já está em tela
  linhasTela*: seq[string]          ## texto de cada linha de hwndListMsg (atualização incremental)
  saidas*: seq[Saida]               ## envios ainda sem mensagem real no servidor
  proxSaidasMeta*: seq[SaidaMeta]
  alvoCitMeta*: tuple[autor, texto, tipo: string, eu: bool]
  progMidia* = initTable[string, string]()   ## alvo (chave local ou id da mensagem) -> texto do envio/download em andamento

var retornoNovaConversa*: tuple[chat, chatAntes, nomeAntes, selAntes: string, focoAntes: HWND]
  ## Conversa aberta pelo Ctrl+N e onde o usuário estava antes: ao fechá-la (Esc), o foco volta para lá.

proc ehGrupoId*(id: string): bool = id.endsWith("@g.us")
