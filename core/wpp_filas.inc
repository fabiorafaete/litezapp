# LiteZapp — Constantes, comandos/eventos entre a janela e o thread do WPP, filas e travas.
# Parte do wppapi.nim: é incluído por ele (include) e não compila sozinho. A ordem dos includes importa.

const
  LOG_FIXADAS_DETALHADO = false   ## true: volta a gravar no log cada notificação e resposta normal das fixadas
  WM_WPP_EVENTO* = WM_APP + 1
  WM_WPP_CHAMADA* = WM_APP + 60   ## aviso à janela da ligação (fila própria: proximoEventoChamada)

  CMD_INICIAR*        = 1
  CMD_QR*             = 2
  CMD_FONE*           = 3
  CMD_CANCELAR*       = 4
  CMD_ABRIR*          = 5
  CMD_FECHAR_CHAT*    = 6
  CMD_ENVIAR*         = 7
  CMD_ANEXO*          = 8
  CMD_SAIR*           = 9
  CMD_ATUALIZAR*      = 10
  CMD_INSTALAR_NODE*  = 11
  CMD_ENVIAR_AUDIO*   = 12
  CMD_BAIXAR_AUDIO*   = 13
  CMD_PREFETCH_AUDIO* = 14
  CMD_PRESENCA*       = 15
  CMD_MAIS_ANTIGAS*   = 16
  CMD_APAGAR_MENSAGEM* = 17
  CMD_ENCAMINHAR*     = 18
  CMD_RETOMAR*        = 19
  CMD_BUSCAR*         = 20
  CMD_INICIAR_ATUALIZACAO* = 21
  CMD_REAGIR*         = 22
  CMD_RESPONDER*      = 23
  CMD_EDITAR*         = 24
  CMD_FIXAR*          = 25
  CMD_FAVORITAR*      = 26
  CMD_DENUNCIAR*      = 27
  CMD_SALVAR_MIDIA*   = 28
  CMD_LISTAR_FIXADAS* = 29   ## chatId, grupo(1/0): relê as mensagens fixadas da conversa
  CMD_LIGAR*          = 30   ## chatId SEP_CAMPO video(1/0): inicia ligação de voz/vídeo
  CMD_CHAMADA_ATENDER* = 31  ## atende a ligação que está tocando
  CMD_CHAMADA_ENCERRAR* = 32 ## "1" = recusar; "0" = cancelar/encerrar
  CMD_CHAMADA_MUDO*   = 33   ## "1" = desativar o microfone; "0" = ativar
  CMD_CHAMADA_ENTRADA* = 34  ## (interno) ligação recebida avisada pelo webhook
  CMD_CHAMADA_RECUSAR_OUTRA* = 35   ## (interno) id de uma 2ª ligação a recusar
  CMD_ARQUIVAR*       = 36   ## chatId, grupo(1/0), arquivar(1/0)
  CMD_SILENCIAR*      = 37   ## chatId, grupo(1/0), até quando (0 = ativar; -1 = sempre; senão segundos Unix)
  CMD_LIMPAR_CONVERSA* = 38  ## chatId, grupo(1/0), apagar mídias(1/0)
  CMD_FIXAR_CONVERSA* = 39   ## chatId, grupo(1/0), fixar(1/0)
  CMD_SAIR_GRUPO*     = 40   ## chatId do grupo
  CMD_ADD_MEMBROS*    = 41   ## chatId do grupo, números separados por vírgula
  CMD_COMUNIDADE*     = 42   ## idAvisos SEP_CAMPO idComunidade: lista os grupos da comunidade e se sou admin (volta em EV_FIXADAS com prefixo "COM")
  CMD_ENTRAR_SUBGRUPO* = 43  ## idSubgrupo SEP_CAMPO idComunidade SEP_CAMPO idAvisos: pede entrada num grupo da comunidade
  CMD_PARTICIPANTES_GRUPO* = 44 ## chatId do grupo: consulta participantes e papel Admin
  CMD_LISTAR_STATUS*  = 45  ## lista os Status ativos sem abrir/visualizar mídia
  CMD_ABRIR_STATUS_MEDIA* = 46 ## baixa uma mídia de Status e marca o Status como visto
  CMD_MARCAR_STATUS_VISTO* = 47 ## chatId SEP_CAMPO statusId: marca um Status de texto como visto
  CMD_LISTAR_CONTATOS* = 48 ## lista contatos da agenda para criar grupo
  CMD_BLOQUEAR_CONTATO* = 49 ## idContato SEP_CAMPO bloquear(1/0)
  CMD_CRIAR_GRUPO* = 50 ## nome SEP_CAMPO números separados por SEP_REG
  CMD_CHAMADA_COMPARTILHAR* = 51 ## pid SEP_CAMPO pid do leitor (0) SEP_CAMPO volume % SEP_CAMPO nome; "" = parar
  CMD_ENQUETE_INFO* = 52 ## msgId da enquete: pergunta, opções e votos (volta em EV_ENQUETE)
  CMD_ENQUETE_VOTAR* = 53 ## msgId SEP_CAMPO ids das opções separados por vírgula ("" = retirar o voto)
  CMD_ENQUETE_CRIAR* = 54 ## chatId SEP_CAMPO grupo(1/0) SEP_CAMPO várias respostas(1/0) SEP_CAMPO pergunta SEP_CAMPO opções separadas por SEP_REG
  CMD_ENVIAR_CONTATO* = 55 ## chatId SEP_CAMPO grupo(1/0) SEP_CAMPO ids dos contatos (num@c.us) separados por SEP_REG
  CMD_ENVIAR_LOCAL*   = 56 ## chatId SEP_CAMPO grupo(1/0) SEP_CAMPO lat SEP_CAMPO lng SEP_CAMPO nome do lugar SEP_CAMPO endereço
  CMD_FIGURINHA_SOM*  = 57 ## msgId de uma figurinha: baixa e devolve o som (EV_FIGURINHA_SOM) ou fala que não tem
  CMD_FIGURINHA_FAVORITAR* = 58 ## msgId SEP_CAMPO 1/0 SEP_CAMPO nome (opcional) | "fav:"filehash SEP_CAMPO 0 (tirar)
  CMD_FIGURINHAS_LISTAR*   = 59 ## lista das figurinhas favoritas do WhatsApp (volta em EV_FIGURINHAS)
  CMD_FIGURINHA_ENVIAR*    = 60 ## chatId SEP_CAMPO filehash de uma favorita
  CMD_CANAL_INFO*      = 61 ## id do canal: descrição, seguidores, verificado (volta em EV_CANAL_INFO)
  CMD_CANAL_REACOES*   = 62 ## msgId de uma atualização de canal: reações e visualizações (falado)
  CMD_CANAL_SEGUIR*    = 63 ## id do canal SEP_CAMPO 1 seguir / 0 deixar de seguir
  CMD_CANAL_PROCURAR*  = 64 ## texto: procura canais no diretório do WhatsApp (volta em EV_CANAIS_BUSCA)
  CMD_CONVERSA_DADOS*  = 65 ## chatId: dados gerais, favoritas e participantes (volta em EV_CONVERSA_DADOS)
  CMD_PARTICIPANTE_ACAO* = 66 ## grupoId SEP_CAMPO participante SEP_CAMPO remover|promover|rebaixar
  CMD_ENCERRAR*       = 99

  EV_STATUS*        = 1
  EV_ERRO*          = 2
  EV_QR*            = 3
  EV_CODIGO*        = 4
  EV_CONECTADO*     = 5
  EV_DESCONECTADO*  = 6
  EV_CHATS*         = 7
  EV_MSGS*          = 8
  EV_NOVA*          = 9
  EV_ENVIADO*       = 10
  EV_PRONTO*        = 11
  EV_PERGUNTA_NODE* = 12
  EV_AUDIO_PRONTO*  = 13
  EV_PRESENCA*      = 14
  EV_FIM_HISTORICO* = 15
  EV_PROGRESSO*     = 16
  EV_CHATS_CACHE*   = 17
  EV_BUSCA*         = 18
  EV_ATUALIZACAO_PRONTA* = 19
  EV_ATU_PROGRESSO* = 20
  EV_BOOT_PROGRESSO* = 21
  EV_BOOT_FIM*      = 22
  EV_APAGADO*       = 23
  EV_ACAO_OK*       = 24   ## resultado de ação sobre mensagem (texto para falar)
  EV_FIXADAS*       = 25   ## chatId SEP_GRUPO regs; reg = id, remetente, prévia, fixadoEm, expiraEm
  EV_SAIDA*         = 27   ## chave SEP_CAMPO chatId SEP_CAMPO estado(p pendente, e enviando, x enviada, f falhou) SEP_CAMPO texto
  EV_FAVORITAS*     = 26   ## marcar(1/0) SEP_CAMPO ids que FALHARAM (a tela desfaz o estado otimista)
  EV_MIDIA_PROG*    = 28   ## alvo SEP_CAMPO pct (-1 = terminou) SEP_CAMPO texto SEP_CAMPO id real da mensagem (envio)
  EV_MEUS_IDS*      = 29   ## ids/números do próprio contato (separados por SEP_CAMPO)
  EV_ATU_INICIO*    = 30   ## abre diálogo único de preparação ("Preparando o programa")
  EV_ATU_FIM*       = 31   ## fecha diálogo único de preparação
  EV_PARTICIPANTES_GRUPO* = 32 ## groupId SEP_GRUPO souAdmin(1/0) SEP_GRUPO regs (jid, numero, nome, push, exib, admin)
  EV_STATUS_LISTA*  = 33   ## JSON com Status ativos para a tela acessível
  EV_STATUS_VISTO*  = 35   ## JSON com o resultado de marcar Status como visto
  EV_MIDIA_ABERTA*  = 36   ## JSON com o caminho local da prévia de foto/vídeo
  EV_STATUS_AO_VIVO* = 37  ## JSON com um Status recebido em tempo real pelo webhook (status@broadcast)
  EV_CONTATOS*      = 38   ## nome do grupo SEP_GRUPO registros (número SEP_CAMPO nome)
  EV_STATUS_VISTO_EXT* = 39 ## statusId visto externamente (ex.: no celular via onack)
  EV_INICIANDO_SERVIDOR* = 40  ## o processo do wppconnect-server está sendo iniciado agora (não estava no ar)
  EV_ENQUETE*       = 41   ## JSON da enquete (msgId, pergunta, maximo, opcoes, votos) para a janela de votar
  EV_ENQUETE_VOTO*  = 42   ## msgId de uma enquete que recebeu voto agora (webhook onpollresponse)
  EV_FIGURINHA_SOM* = 43   ## msgId SEP_CAMPO arquivo de áudio pronto SEP_CAMPO descrição da figurinha
  EV_FIGURINHAS*    = 44   ## JSON [{id, som, rotulo, nome}] das figurinhas favoritas
  EV_CANAL_INFO*    = 45   ## JSON {id, nome, descricao, seguidores, verificado, silenciado, link...}
  EV_CANAIS_BUSCA*  = 46   ## JSON [{id, nome, descricao, seguidores, verificado, seguindo}] da busca de canais
  EV_CONVERSA_DADOS* = 47  ## JSON {ok, id, tipo, nome, conversa, contagem, favoritas, contato | grupo}

  SEP_REG*   = '\x1e'
  SEP_CAMPO* = '\x1f'
  SEP_GRUPO* = '\x1d'

  SYNC_AVISO_SEG        = 15.0
  SYNC_MIN_PROGRESSO    = 10
  SYNC_RODADAS_HIST     = 6
  HIST_RODADAS_PASSO    = 8
  HIST_MAX_PASSADAS     = 60
  LIMITE_PEDIDO         = 20000
  MAX_MSGS_CHAT         = 20000
  SYNC_MAX_MIDIAS       = 30
  PORTA_WEBHOOK         = 21470
  PORTA_PROXY           = 21471   ## proxy local de medição do envio de mídia (a mesma porta está no patch do servidor)
  SYNC_MAX_FALHAS_MIDIA = 1
  MAX_CONVERSAS         = 5000

  BOOT_THREADS          = 4
  BOOT_RODADAS_HIST     = 3
  BOOT_FLUSH_MSGS       = 800
  BOOT_CHATS_MIDIA      = 60
  BOOT_MAX_VOZ          = 30
  BOOT_MAX_IMAGENS      = 10
  BOOT_MAX_DOCS         = 5
  BOOT_PCT_TEXTO        = 70
  BOOT_MAX_FALHAS_SEGUIDAS = 8

  INTERVALO_FIXADAS_SEG = 20.0   ## releitura periódica das fixadas (a rota pesa no servidor; mensagem nova relê antes)
  HIST_PAUSA_SEG        = 3.0    ## respiro entre um passo e outro do histórico em segundo plano

type
  Item = object
    kind: int
    data: ptr UncheckedArray[char]
    len: int

  Fila = object
    itens: array[256, Item]
    ini, cnt: int

var
  lockFilas: Lock
  filaEv, filaCmd: Fila
  hwndDestino: int = 0
  encerrandoApp: bool = false

initLock(lockFilas)

proc novoItem(kind: int, s: string): Item =
  result.kind = kind
  result.len = s.len
  if s.len > 0:
    result.data = cast[ptr UncheckedArray[char]](allocShared(s.len))
    if result.data == nil:
      result.len = 0
    else:
      copyMem(result.data, s[0].unsafeAddr, s.len)

proc empurrar(f: var Fila, it: Item) =
  if f.cnt == f.itens.len:
    if f.itens[f.ini].data != nil:
      deallocShared(f.itens[f.ini].data)
      f.itens[f.ini].data = nil
    f.ini = (f.ini + 1) mod f.itens.len
    dec f.cnt
  f.itens[(f.ini + f.cnt) mod f.itens.len] = it
  inc f.cnt

proc tirar(f: var Fila, kind: var int, s: var string): bool =
  if f.cnt == 0:
    return false
  let it = f.itens[f.ini]
  f.itens[f.ini].data = nil
  f.ini = (f.ini + 1) mod f.itens.len
  dec f.cnt
  kind = it.kind
  s = newString(it.len)
  if it.len > 0 and it.data != nil:
    copyMem(s[0].addr, it.data, it.len)
    deallocShared(it.data)
  true

proc limparFila(f: var Fila) =
  while f.cnt > 0:
    if f.itens[f.ini].data != nil:
      deallocShared(f.itens[f.ini].data)
      f.itens[f.ini].data = nil
    f.ini = (f.ini + 1) mod f.itens.len
    dec f.cnt

proc definirJanela*(h: HWND) =
  hwndDestino = cast[int](h)

proc enviarEvento*(kind: int, s: string = "") =
  acquire(lockFilas)
  try:
    empurrar(filaEv, novoItem(kind, s))
  finally:
    release(lockFilas)
  if hwndDestino != 0:
    discard PostMessageW(cast[HWND](hwndDestino), WM_WPP_EVENTO, 0, 0)

proc proximoEvento*(kind: var int, s: var string): bool =
  acquire(lockFilas)
  try:
    result = tirar(filaEv, kind, s)
  finally:
    release(lockFilas)

var leituraLocalBloqueada = false

proc bloquearLeituraLocal*() =
  leituraLocalBloqueada = true
  fecharBanco()

proc liberarLeituraLocal*() = leituraLocalBloqueada = false

proc enviarComando*(kind: int, s: string = "") =
  if kind == CMD_ENCERRAR: encerrandoApp = true
  if kind == CMD_SAIR: bloquearLeituraLocal()
  acquire(lockFilas)
  try:
    empurrar(filaCmd, novoItem(kind, s))
  finally:
    release(lockFilas)

proc notificarRetomada*() =
  enviarComando(CMD_RETOMAR)
