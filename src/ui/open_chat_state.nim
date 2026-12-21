## What is known about the open chat: messages loaded, rows on screen, drafts and messages still being sent.

import winim/lean
import std/[strutils, tables, sets]
import message_tools, unread_row

const UNREAD_ROW* = -1     ## in messageOfRow: the "3 unread messages" row, which is not a message

type
  OutgoingMeta* = object
    rotuloMatch*: string
    mencionados*: seq[string]
    citAutor*, citTexto*, citTipo*: string
    citEu*: bool
  OutgoingRow* = object
    chave*, chat*, rotulo*: string
    ack*: int
    pronta*: bool   ## enviada: some quando a mensagem real chegar no servidor
    meta*: OutgoingMeta
    cmd*: int       ## comando original (CMD_ENVIAR/CMD_ANEXO/...): para reenviar depois de uma falha
    payload*: string  ## payload original do comando, para reenviar

var
  historyVisited* = false  ## já entrou na lista desta conversa: ao voltar, o foco fica na mensagem em que estava
  unreadOnEntry* = 0      ## quantas não lidas a conversa tinha ao ser aberta (a lista zera isso ao marcar como lida)
  unreadMarker*: UnreadMarker          ## the "3 unread messages" row of the open chat
  unreadToPlace* = 0      ## unread messages whose row could not be placed yet: not all of them are loaded
  pinnedRowIds*: seq[string]          ## id de cada linha da lista de fixadas, na ordem da tela
  chatSearchTerm* = ""               ## "Pesquisar" do Mais opções: último texto e última mensagem achada
  chatSearchLastId* = ""
  replyOriginChat* = ""              ## responder em particular: o grupo da mensagem citada
  chatAdminsOnly* = false               ## só administrador envia aqui (avisos, ou subgrupo da comunidade com announce)
  pinnedEvents*: int               ## EV_FIXADAS desta conversa (os 2 primeiros são a abertura: não anunciam nada)
  voiceState* = 0          ## 0 = normal, 1 = gravando, 2 = gravação pronta (ouvir, descartar ou enviar)
  voiceFile* = ""             ## arquivo da gravação aguardando envio
  draftBeforeEdit* = ""  ## texto do campo antes de entrar em modo de edição de mensagem
  drafts* = initTable[string, string]()
  firstMessageLoad* = false
  openChatId*, openChatName* = ""
  shownMessages*: seq[MsgUi]
  messageOfRow*: seq[int]   ## message of each row, or UNREAD_ROW
  lastMessagesPayload* = ""
  openContactStatus* = ""         ## status da conversa aberta (online, visto por último...)
  typingInOpenChat* = ""             ## "digitando" / "gravando áudio" da conversa aberta (some com o aviso de parou)
  myContacts* = initHashSet[string]() ## ids/números do próprio contato recebidos do WPP
  openChatIsOwn* = false        ## true quando a conversa aberta é consigo mesmo
  museAvailable* = false        ## true when Muse bot is enabled for this WhatsApp account
  loadedMessages*: seq[MsgUi]
  firstVisibleId* = ""
  historyEnded* = false
  waitingOlder* = false
  waitingOlderSince* = 0'i64
  loadMode* = 0
  awaitingFirstPayload* = false   ## o 1º EV_MSGS depois de abrir pode ser menor que o que já está em tela
  screenRows*: seq[string]          ## texto de cada linha de hwndMessageList (atualização incremental)
  outgoingRows*: seq[OutgoingRow]               ## envios ainda sem mensagem real no servidor
  nextOutgoingMeta*: seq[OutgoingMeta]
  replyMeta*: tuple[autor, texto, tipo: string, eu: bool]
  mediaProgress* = initTable[string, string]()   ## alvo (chave local ou id da mensagem) -> texto do envio/download em andamento

var newChatReturnFocus*: tuple[chat, chatAntes, nomeAntes, selAntes: string, focoAntes: HWND]
  ## Conversa aberta pelo Ctrl+N e onde o usuário estava antes: ao fechá-la (Esc), o foco volta para lá.

proc isGroupId*(id: string): bool = id.endsWith("@g.us")
