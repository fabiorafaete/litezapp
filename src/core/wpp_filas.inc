# LiteZapp — Constantes, comandos/eventos entre a janela e o thread do WPP, filas e travas.
# Parte do wppapi.nim: é incluído por ele (include) e não compila sozinho. A ordem dos includes importa.

const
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
  CMD_ENVIAR_AUDIO*   = 12
  CMD_BAIXAR_AUDIO*   = 13
  CMD_PREFETCH_AUDIO* = 14
  CMD_PRESENCA*       = 15
  CMD_MAIS_ANTIGAS*   = 16
  CMD_APAGAR_MENSAGEM* = 17
  CMD_ENCAMINHAR*     = 18
  CMD_RETOMAR*        = 19
  CMD_BUSCAR*         = 20
  CMD_REAGIR*         = 22
  CMD_RESPONDER*      = 23
  CMD_EDITAR*         = 24
  CMD_FIXAR*          = 25
  CMD_FAVORITAR*      = 26
  CMD_DENUNCIAR*      = 27
  CMD_SALVAR_MIDIA*   = 28
  CMD_LISTAR_FIXADAS* = 29   ## chatId, grupo(1/0): relê as mensagens fixadas da conversa
  CMD_LIGAR*          = 30   ## chatId SEP_CAMPO video(1/0): inicia ligação de voz/vídeo
  CMD_CHAMADA_ATENDER* = 31  ## id da ligação que está tocando
  CMD_CHAMADA_ENCERRAR* = 32 ## id (vazio = a reservada): recusa (tocando), cancela ou encerra
  CMD_CHAMADA_MUDO*   = 33   ## id SEP_CAMPO "1" (desativar o microfone) / "0" (ativar)
  CMD_CHAMADA_CAMERA* = 34   ## id SEP_CAMPO "1" ligar / "0" desligar / "a" aceitar o vídeo do outro SEP_CAMPO ligação já é de vídeo(1/0)
  CMD_CHAMADA_RECUSAR_OUTRA* = 35   ## (interno) id de uma 2ª ligação a recusar
  CMD_ARQUIVAR*       = 36   ## chatId, grupo(1/0), arquivar(1/0)
  CMD_SILENCIAR*      = 37   ## chatId, grupo(1/0), até quando (0 = ativar; -1 = sempre; senão segundos Unix)
  CMD_LIMPAR_CONVERSA* = 38  ## chatId, grupo(1/0), apagar mídias(1/0)
  CMD_FIXAR_CONVERSA* = 39   ## chatId, grupo(1/0), fixar(1/0)
  CMD_SAIR_GRUPO*     = 40   ## chatId do grupo
  CMD_ADD_MEMBROS*    = 41   ## chatId do grupo, números separados por vírgula
  CMD_COMUNIDADE*     = 42   ## idAvisos SEP_CAMPO idComunidade: lista os grupos da comunidade e se sou admin (volta em EV_FIXADAS com prefixo "COM";
                             ## formato em enviarComunidade, wpp_grupos.inc)
  CMD_ENTRAR_SUBGRUPO* = 43  ## idSubgrupo SEP_CAMPO idComunidade SEP_CAMPO idAvisos: pede entrada num grupo da comunidade
  CMD_PARTICIPANTES_GRUPO* = 44 ## chatId do grupo: consulta participantes e papel Admin
  CMD_LISTAR_STATUS*  = 45  ## lista os Status ativos sem abrir/visualizar mídia
  CMD_MARCAR_STATUS_VISTO* = 47 ## chatId SEP_CAMPO statusId: marca um Status como visto
  CMD_LISTAR_CONTATOS* = 48 ## recarrega contatos salvos (/all-contacts)
  CMD_SALVAR_CONTATO*  = 49 ## idAnterior SEP_CAMPO numeroOuJid SEP_CAMPO nome SEP_CAMPO sobrenome SEP_CAMPO modo(a/e)
  CMD_REMOVER_CONTATO* = 50 ## jid do contato salvo
  CMD_PUBLICAR_STATUS* = 51 ## JSON {tipo, texto, path, caption, cor, fonte, contacts}
  CMD_REMOVER_STATUS*  = 52 ## statusId do meu status a excluir
  CMD_VISTOS_STATUS*   = 53 ## statusId do meu status para consultar quem viu
  CMD_RESPONDER_STATUS* = 54 ## chatId SEP_CAMPO statusId SEP_CAMPO mensagem
  CMD_REAGIR_STATUS*   = 55 ## chatId SEP_CAMPO statusId SEP_CAMPO emoji SEP_CAMPO contato SEP_CAMPO previa
  CMD_MARCAR_REPRODUZIDO* = 56 ## chatId SEP_CAMPO msgId: envia recibo played / played-self ao reproduzir voz
  CMD_BLOQUEAR*        = 57 ## jid SEP_CAMPO bloquear(1/0)
  CMD_APAGAR_CONVERSA* = 58 ## chatId, grupo(1/0), apagar mídias(1/0)
  CMD_GRUPO_NOME*      = 59 ## grupo SEP_CAMPO novo nome
  CMD_GRUPO_DESCRICAO* = 60 ## grupo SEP_CAMPO nova descrição (vazia = apagar)
  CMD_GRUPO_MEMBRO*    = 61 ## grupo SEP_CAMPO acao(remove/promote/demote) SEP_CAMPO jid
  CMD_GRUPO_CONFIG*    = 62 ## grupo SEP_CAMPO ConfigGrupo(ord) SEP_CAMPO ligar(1/0) [SEP_REG mais pares]
  CMD_TEMPORARIAS*     = 63 ## chatId SEP_CAMPO segundos (0 = desativar)
  CMD_GRUPO_LINK*      = 64 ## grupo SEP_CAMPO revogar(1/0): link de convite (volta em EV_GRUPO_LINK)
  CMD_INFO_CONTATO*    = 65 ## jid: recado e grupos em comum (volta em EV_INFO_CONTATO)
  CMD_FOTO_PERFIL*     = 66 ## jid (contato ou grupo): endereço da foto (volta em EV_FOTO_PERFIL)
  CMD_BUSCAR_NA_CONVERSA* = 67 ## chatId SEP_CAMPO termo SEP_CAMPO antesDeId (vazio = das mais novas)
  CMD_EXPORTAR_CONVERSA* = 68  ## chatId SEP_CAMPO nome da conversa: grava um .txt na pasta Downloads
  CMD_CRIAR_GRUPO*     = 69 ## nome SEP_CAMPO números dos membros separados por vírgula
  CMD_CRIAR_COMUNIDADE* = 70 ## nome SEP_CAMPO descrição SEP_CAMPO ids dos grupos a incluir, separados por vírgula
  CMD_VINCULAR_GRUPOS* = 71  ## idComunidade SEP_CAMPO idAvisos SEP_CAMPO ids dos grupos (sou admin) separados por vírgula
  CMD_SAIR_COMUNIDADE* = 72  ## idComunidade: sai da comunidade e de todos os grupos dela
  CMD_LISTAR_CANAIS*  = 73   ## (vazio): canais que sigo; volta em EV_CANAIS
  CMD_CANAL_ATUALIZACOES* = 74 ## idCanal: as atualizações mais recentes; volta em EV_CANAL_ATUALIZACOES
  CMD_CANAL_ACAO*     = 75   ## idCanal SEP_CAMPO acao(seguir/deixar/silenciar/ativar/reagir) SEP_CAMPO serverId SEP_CAMPO emoji
  CMD_SEGUIR_CANAL_LINK* = 76 ## link ou código do canal: segue; volta em EV_CANAL_ACAO (acao "link")
  CMD_ENQUETE_INFO*   = 77 ## msgId da enquete: volta em EV_ENQUETE (JSON) ou EV_ERRO
  CMD_ENQUETE_VOTAR*  = 78 ## msgId SEP_CAMPO posições das opções, com vírgula (vazio = tirar o voto)
  CMD_ENQUETE_CRIAR*  = 79 ## chatId, grupo, várias respostas, pergunta, opções (SEP_REG), com SEP_CAMPO
  CMD_AGENDAR*        = 80 ## chatId SEP_CAMPO grupo(1/0) SEP_CAMPO quando (Unix) SEP_CAMPO nome da conversa SEP_CAMPO texto
  CMD_DESAGENDAR*     = 81 ## id da mensagem agendada: cancela
  CMD_CHAMADA_ADICIONAR* = 82 ## id da ligação SEP_CAMPO número/JID: convida mais alguém (vira chamada em grupo)
  CMD_CHAMADA_ENTRAR* = 83    ## id da chamada em grupo em andamento SEP_CAMPO geração: entra de novo nela
  CMD_LIGACOES_GRAVAR* = 84   ## ligações terminadas para o registro (registroligacoes.codificar), separadas por SEP_REG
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
  EV_AUDIO_PRONTO*  = 13
  EV_PRESENCA*      = 14
  EV_FIM_HISTORICO* = 15
  EV_PROGRESSO*     = 16
  EV_CHATS_CACHE*   = 17
  EV_BUSCA*         = 18
  EV_BOOT_PROGRESSO* = 21
  EV_BOOT_FIM*      = 22
  EV_APAGADO*       = 23
  EV_ACAO_OK*       = 24   ## resultado de ação sobre mensagem (texto para falar)
  EV_FIXADAS*       = 25   ## chatId SEP_GRUPO regs; reg = id, remetente, prévia, fixadoEm, expiraEm
  EV_SAIDA*         = 27   ## chave SEP_CAMPO chatId SEP_CAMPO estado(p pendente, e enviando, x enviada, f falhou) SEP_CAMPO texto
  EV_FAVORITAS*     = 26   ## marcar(1/0) SEP_CAMPO ids que FALHARAM (a tela desfaz o estado otimista)
  EV_MIDIA_PROG*    = 28   ## alvo SEP_CAMPO pct (-1 = terminou) SEP_CAMPO texto SEP_CAMPO id real da mensagem (envio)
  EV_MEUS_IDS*      = 29   ## ids/números do próprio contato (separados por SEP_CAMPO)
  EV_PARTICIPANTES_GRUPO* = 32 ## groupId SEP_GRUPO souAdmin(1/0) SEP_GRUPO regs (jid, numero, nome, push, exib, admin)
  EV_STATUS_LISTA*  = 33   ## JSON com Status ativos para a tela acessível
  EV_STATUS_VISTO*  = 35   ## JSON com o resultado de marcar Status como visto
  EV_MIDIA_ABERTA*  = 36   ## JSON com o caminho local da prévia de foto/vídeo
  EV_STATUS_AO_VIVO* = 37  ## JSON com um Status recebido em tempo real pelo webhook (status@broadcast)
  EV_STATUS_VISTO_EXT* = 38 ## statusId visto externamente (ex.: no celular via onack)
  EV_CONTATOS_SALVOS*  = 39 ## pares jid SEP_CAMPO nomeSalvo separados por SEP_REG
  EV_CONTATO_RESULTADO* = 40 ## ok(1/0) SEP_CAMPO acao(a/e/r) SEP_CAMPO jid SEP_CAMPO nome SEP_CAMPO mensagem
  EV_STATUS_PUBLICADO* = 41 ## JSON {status, kind, message, response}
  EV_STATUS_REMOVIDO*  = 42 ## JSON {status, statusId, message}
  EV_STATUS_VISTOS_LISTA* = 43 ## JSON {status, statusId, response:{supported,total,viewers,message}}
  EV_REACAO_MSG*       = 44 ## chatId SEP_CAMPO msgId SEP_CAMPO reacoesSerializadas
  EV_STATUS_RESPOSTA*  = 45 ## JSON {status, statusId, chatId, message}
  EV_STATUS_REACAO*    = 46 ## JSON {status, statusId, chatId, emoji, fromMe, senderJid, senderName, t, message}
  EV_BANDEJA*          = 47 ## estado para a bandeja: 0 desconectado, 1 sincronizando, 2 conectado
  EV_BLOQUEADOS*       = 48 ## jids bloqueados separados por SEP_REG (lista completa)
  EV_LID_FONES*        = 49 ## pares lid SEP_CAMPO jidTelefone separados por SEP_REG (menções de @lid)
  EV_GRUPO_LINK*       = 50 ## grupo SEP_CAMPO link (vazio = falhou) SEP_CAMPO revogado(1/0)
  EV_INFO_CONTATO*     = 51 ## jid SEP_GRUPO recado SEP_GRUPO grupos em comum (id SEP_CAMPO nome, SEP_REG)
  EV_FOTO_PERFIL*      = 52 ## jid SEP_CAMPO url (vazio = sem foto visível) SEP_CAMPO erro
  EV_BUSCA_CONVERSA*   = 53 ## chatId SEP_CAMPO termo SEP_CAMPO msgId achada (vazio = nenhuma mais antiga)
  EV_GRUPO_CRIADO*     = 54 ## id SEP_CAMPO nome SEP_CAMPO comunidade(1/0): a tela abre a conversa nova
  EV_CANAIS* = 55          ## erro SEP_GRUPO regs (SEP_REG); reg = id, nome, descrição, seguidores, verificado, silenciado, papel, convite, tipo, texto e arquivo da última atualização
  EV_CANAL_ATUALIZACOES* = 56 ## idCanal SEP_GRUPO erro SEP_GRUPO regs; reg = serverId, tipo, texto, arquivo, visualizações, reações (emoji:n,...)
  EV_CANAL_ACAO* = 57      ## idCanal SEP_CAMPO acao SEP_CAMPO ok(1/0) SEP_CAMPO detalhe (nome do canal, emoji ou erro)
  EV_ENQUETE* = 58         ## JSON da enquete: msgId, pergunta, maximo, opcoes [{id, nome}], votos [{de, nome, opcoes, eu}]
  EV_ENQUETE_VOTO* = 59    ## msgId da enquete que recebeu um voto (a tela pede os dados de novo, se estiver aberta)
  EV_LIGACOES*         = 60 ## o registro das ligações mudou: a aba Ligações relê o banco

  SEP_REG*   = '\x1e'
  SEP_CAMPO* = '\x1f'
  SEP_GRUPO* = '\x1d'

  HIST_MAX_PASSADAS     = 1      ## em segundo plano só as últimas 100 de cada conversa; mais antigas só quando o usuário sobe no topo
  MAX_MSGS_CHAT         = 20000
  MAX_CONVERSAS         = 5000

  BOOT_CHATS_MIDIA      = 60
  BOOT_MAX_VOZ          = 30
  BOOT_MAX_IMAGENS      = 10
  BOOT_MAX_DOCS         = 5
  ## Só com "Baixar mídias automaticamente" marcada. Mensagem de voz maior que isto e vídeo baixam apenas
  ## quando a pessoa abre, salva ou dá play.
  BOOT_MAX_BYTES_VOZ    = 5 * 1024 * 1024
  BOOT_MAX_FALHAS_SEGUIDAS = 8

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
  eventoCmd: HANDLE = CreateEventW(nil, FALSE, FALSE, nil) ## acorda threadWpp na hora (Q6a: sem sleep 20+40 ms)

initLock(lockFilas)
if eventoCmd != 0: definirEventoFilaNeonize(cast[pointer](eventoCmd))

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
  if eventoCmd != 0:
    discard SetEvent(eventoCmd)

proc aguardarComandoWpp(ms: int = 20) =
  if eventoCmd != 0:
    discard WaitForSingleObject(eventoCmd, DWORD(ms))
  else:
    sleep(ms)

proc notificarRetomada*() =
  enviarComando(CMD_RETOMAR)
