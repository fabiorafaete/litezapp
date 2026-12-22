# LiteZapp — Constantes, comandos/eventos entre a janela e o thread do WPP, filas e travas.
# Parte do wppapi.nim: é incluído por ele (include) e não compila sozinho. A ordem dos includes importa.

const
  WM_WPP_EVENTO* = WM_APP + 1
  WM_WPP_CHAMADA* = WM_APP + 60   ## aviso à janela da ligação (fila própria: proximoEventoChamada)

  CMD_INICIAR*        = 1
  CMD_QR*             = 2
  CMD_FONE*           = 3    ## the forms of the number, separated by commas, the likeliest first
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
  CMD_SALVAR_MIDIA*   = 28
  CMD_LISTAR_FIXADAS* = 29   ## chatId, grupo(1/0): relê as mensagens fixadas da conversa
  CMD_LIGAR*          = 30   ## chatId SEP_CAMPO video(1/0): inicia ligação de voz/vídeo
  CMD_CHAMADA_ATENDER* = 31  ## id da ligação que está tocando
  CMD_CHAMADA_ENCERRAR* = 32 ## id (vazio = a reservada): recusa (tocando), cancela ou encerra
  CMD_CHAMADA_MUDO*   = 33   ## id SEP_CAMPO "1" (desativar o microfone) / "0" (ativar)
  CMD_CHAMADA_CAMERA* = 34   ## id SEP_CAMPO "1" ligar / "0" desligar / "a" aceitar o vídeo do outro SEP_CAMPO ligação já é de vídeo(1/0)
  CMD_CHAMADA_RECUSAR_OUTRA* = 35   ## (interno) id de uma 2ª ligação a recusar
  CMD_ARQUIVAR*       = 36   ## ids separated by commas, grupo(1/0), arquivar(1/0)
  CMD_SILENCIAR*      = 37   ## ids separated by commas, grupo(1/0), até quando (0 = ativar; -1 = sempre; senão segundos Unix)
  CMD_LIMPAR_CONVERSA* = 38  ## ids separated by commas, grupo(1/0), apagar mídias(1/0)
  CMD_FIXAR_CONVERSA* = 39   ## ids separated by commas, grupo(1/0), fixar(1/0)
  CMD_SAIR_GRUPO*     = 40   ## chatId do grupo
  CMD_ADD_MEMBROS*    = 41   ## chatId do grupo, números separados por vírgula
  CMD_COMUNIDADE*     = 42   ## idAvisos SEP_CAMPO idComunidade: lista os grupos da comunidade e se sou admin (volta em EV_FIXADAS com prefixo "COM";
                             ## formato em enviarComunidade, wpp_communities.inc)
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
  CMD_APAGAR_CONVERSA* = 58 ## ids separated by commas, grupo(1/0), apagar mídias(1/0), leave the group first(1/0)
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
  CMD_MINHA_PRESENCA* = 86    ## chat SEP_CAMPO 0 parou, 1 digitando, 2 gravando áudio: o que os outros veem
  CMD_LIGACOES_GRAVAR* = 84   ## ligações terminadas para o registro (call_log.codificar), separadas por SEP_REG
  CMD_CONTATOS_ENVIAR* = 85   ## chatId SEP_CAMPO contatos (dígitos=nome, separados por SEP_REG)
  CMD_TITULO_VIDEO*   = 87    ## endereço do vídeo SEP_CAMPO título: guarda no banco (botão "Reproduzir vídeo")
  CMD_LIMPAR_TODAS*   = 88    ## no WhatsApp também, apagar da lista, apagar as mídias (1/0 cada, com SEP_CAMPO): todas as conversas
  CMD_LINK_CHAMADA_CRIAR* = 89  ## video(1/0) SEP_CAMPO aprovação(1/0): cria o link, grava no registro e volta em EV_LINK_CHAMADA
  CMD_LINK_CHAMADA_ENTRAR* = 90 ## link SEP_CAMPO video(1/0) SEP_CAMPO aprovação(1/0) SEP_CAMPO geração: entra como host
  CMD_CHAMADA_APROVAR* = 91     ## id da ligação SEP_CAMPO jid de quem espera SEP_CAMPO aprovar(1/0)
  CMD_CHAMADA_MAO*    = 92      ## id da ligação SEP_CAMPO levantar(1/0)
  CMD_LIGACAO_REMOVER* = 93     ## ids separated by commas, or "*" for all: out of the call history on this computer only
  CMD_LINK_WHATSAPP* = 94       ## link do WhatsApp (grupo, chamada ou canal): prévia, volta em EV_LINK_WHATSAPP
  CMD_GRUPO_ENTRAR_LINK* = 95   ## código do convite SEP_CAMPO nome do grupo: entra (ou pede); volta em EV_GRUPO_ENTRAR_LINK
  CMD_PERFIL_LIGACAO* = 96      ## jid SEP_CAMPO nome que a pessoa definiu: guarda para o registro das ligações
  CMD_CHAMADA_MODERAR* = 97     ## id da ligação SEP_CAMPO jid SEP_CAMPO "mute" ou "remove" (administrador da chamada)
  CMD_TRANCAR_CONVERSA* = 98    ## ids separated by commas SEP_CAMPO 1 (trancar) / 0 (destrancar): aqui e no WhatsApp (patch "lock")
  CMD_FORWARD_TO_STATUS* = 100  ## chat id SEP_CAMPO ids of the messages (SEP_REG): posts them to my status
  CMD_MARK_READ*      = 101     ## read (1/0) SEP_CAMPO chat ids separated by commas ("" = every unread chat)
  CMD_JOIN_REQUESTS*  = 102     ## group: who asked to join it (answers with EV_JOIN_REQUESTS)
  CMD_ANSWER_JOIN_REQUESTS* = 103  ## group SEP_CAMPO approve/reject SEP_CAMPO jids separated by commas
  CMD_SAVE_DRAFTS*    = 104     ## JSON of saved_drafts.nim
  CMD_PREPARE_MUSE*   = 105     ## checks/prepares Muse WASA session; replies with EV_MUSE_PREPARED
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
  EV_PROGRESSO*     = 16   ## text to speak, already translated
  EV_CHATS_CACHE*   = 17
  EV_BUSCA*         = 18
  EV_BOOT_PROGRESSO* = 21
  EV_BOOT_FIM*      = 22
  EV_APAGADO*       = 23
  EV_ACAO_OK*       = 24   ## resultado de ação sobre mensagem (texto para falar)
  EV_FIXADAS*       = 25   ## chatId SEP_GRUPO regs; reg = id, remetente, prévia, fixadoEm, expiraEm
  EV_SAIDA*         = 27   ## chave SEP_CAMPO chatId SEP_CAMPO estado(p pendente, e enviando, x enviada, f falhou) SEP_CAMPO texto
  EV_FAVORITAS*     = 26   ## ids of every starred message, separated by commas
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
  EV_DIGITANDO*        = 61 ## chatId SEP_CAMPO remetente SEP_CAMPO estado (1 escrevendo, 2 parou) SEP_CAMPO mídia (1 texto, 2 áudio) SEP_CAMPO nome (grupo: salvo, senão o número)
  EV_LINK_CHAMADA*     = 62 ## link oficial (vazio = falhou) SEP_CAMPO erro já em texto falado
  EV_LINK_WHATSAPP*    = 63 ## link SEP_GRUPO erro SEP_GRUPO campos da prévia (SEP_CAMPO; ver cmdLinkWhatsApp)
  EV_VOZ_RECEBIDA*     = 65 ## msgId SEP_CAMPO chatId SEP_CAMPO grupo(1/0): mensagem de voz de outra pessoa, chegou agora
  EV_DOWNLOAD_STAGE*   = 67 ## ord(DownloadStage) SEP_CAMPO percent: the screen decides the title and what to say
  EV_JOIN_REQUESTS*    = 68 ## group SEP_GRUPO error SEP_GRUPO people (SEP_REG): jid, name, unix time (SEP_CAMPO)
  EV_CODIGO_TRANCADAS* = 66 ## UserPassword do código secreto das trancadas, em hexadecimal (vazio = sem código)
  EV_GRUPO_ENTRAR_LINK* = 64 ## jid SEP_CAMPO nome SEP_CAMPO erro SEP_CAMPO pedido(1 = aguarda os admins)
  EV_MUSE_AVAILABLE*   = 69 ## "1" when Muse bot is enabled for this WhatsApp account, "0" otherwise
  EV_MUSE_PREPARED*    = 70 ## "1" when Muse WASA session is ready, "0" when account setup on official WhatsApp is needed

  HIST_MAX_PASSADAS     = 1      ## em segundo plano só as últimas 100 de cada conversa; mais antigas só quando o usuário sobe no topo
  MAX_MSGS_CHAT         = 20000
  MAX_CONVERSAS         = 5000

  BOOT_CHATS_MIDIA      = 60
  AUTO_MAX_PER_CHAT: array[CategoriaMidia, int] = [10, 30, 5, 5, 5]   ## images, voice, audio, videos, documents
  ## Mensagem de voz, áudio ou vídeo maior que isto baixa apenas quando a pessoa abre, salva ou dá play.
  AUTO_MAX_VIDEO_BYTES  = 100 * 1024 * 1024
  BOOT_MAX_BYTES_VOZ    = 5 * 1024 * 1024
  AUTO_MAX_AUDIO_BYTES  = 20 * 1024 * 1024
  BOOT_MAX_FALHAS_SEGUIDAS = 8

  HIST_PAUSA_SEG        = 3.0    ## respiro entre um passo e outro do histórico em segundo plano

type
  Item = object
    kind: int
    data: ptr UncheckedArray[char]
    len: int

  Fila = object
    itens: array[4096, Item]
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
    escreverLog("FILA cheia: item " & $f.itens[f.ini].kind & " descartado")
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

proc nomeEvento*(k: int): string =  ## nome para o registro (gerado da lista acima)
  case k
  of 1: "EV_STATUS"
  of 2: "EV_ERRO"
  of 3: "EV_QR"
  of 4: "EV_CODIGO"
  of 5: "EV_CONECTADO"
  of 6: "EV_DESCONECTADO"
  of 7: "EV_CHATS"
  of 8: "EV_MSGS"
  of 9: "EV_NOVA"
  of 10: "EV_ENVIADO"
  of 11: "EV_PRONTO"
  of 13: "EV_AUDIO_PRONTO"
  of 14: "EV_PRESENCA"
  of 15: "EV_FIM_HISTORICO"
  of 16: "EV_PROGRESSO"
  of 67: "EV_DOWNLOAD_STAGE"
  of 68: "EV_JOIN_REQUESTS"
  of 17: "EV_CHATS_CACHE"
  of 18: "EV_BUSCA"
  of 21: "EV_BOOT_PROGRESSO"
  of 22: "EV_BOOT_FIM"
  of 23: "EV_APAGADO"
  of 24: "EV_ACAO_OK"
  of 25: "EV_FIXADAS"
  of 27: "EV_SAIDA"
  of 26: "EV_FAVORITAS"
  of 28: "EV_MIDIA_PROG"
  of 29: "EV_MEUS_IDS"
  of 32: "EV_PARTICIPANTES_GRUPO"
  of 33: "EV_STATUS_LISTA"
  of 35: "EV_STATUS_VISTO"
  of 36: "EV_MIDIA_ABERTA"
  of 37: "EV_STATUS_AO_VIVO"
  of 38: "EV_STATUS_VISTO_EXT"
  of 39: "EV_CONTATOS_SALVOS"
  of 40: "EV_CONTATO_RESULTADO"
  of 41: "EV_STATUS_PUBLICADO"
  of 42: "EV_STATUS_REMOVIDO"
  of 43: "EV_STATUS_VISTOS_LISTA"
  of 44: "EV_REACAO_MSG"
  of 45: "EV_STATUS_RESPOSTA"
  of 46: "EV_STATUS_REACAO"
  of 47: "EV_BANDEJA"
  of 48: "EV_BLOQUEADOS"
  of 49: "EV_LID_FONES"
  of 50: "EV_GRUPO_LINK"
  of 51: "EV_INFO_CONTATO"
  of 52: "EV_FOTO_PERFIL"
  of 53: "EV_BUSCA_CONVERSA"
  of 54: "EV_GRUPO_CRIADO"
  of 55: "EV_CANAIS"
  of 56: "EV_CANAL_ATUALIZACOES"
  of 57: "EV_CANAL_ACAO"
  of 58: "EV_ENQUETE"
  of 59: "EV_ENQUETE_VOTO"
  of 60: "EV_LIGACOES"
  of 61: "EV_DIGITANDO"
  of 62: "EV_LINK_CHAMADA"
  of 63: "EV_LINK_WHATSAPP"
  of 64: "EV_GRUPO_ENTRAR_LINK"
  of 65: "EV_VOZ_RECEBIDA"
  of 66: "EV_CODIGO_TRANCADAS"
  of 69: "EV_MUSE_AVAILABLE"
  of 70: "EV_MUSE_PREPARED"
  else: "#" & $k

proc nomeComando*(k: int): string =  ## nome para o registro (gerado da lista acima)
  case k
  of 1: "CMD_INICIAR"
  of 2: "CMD_QR"
  of 3: "CMD_FONE"
  of 4: "CMD_CANCELAR"
  of 5: "CMD_ABRIR"
  of 6: "CMD_FECHAR_CHAT"
  of 7: "CMD_ENVIAR"
  of 8: "CMD_ANEXO"
  of 9: "CMD_SAIR"
  of 10: "CMD_ATUALIZAR"
  of 12: "CMD_ENVIAR_AUDIO"
  of 13: "CMD_BAIXAR_AUDIO"
  of 14: "CMD_PREFETCH_AUDIO"
  of 15: "CMD_PRESENCA"
  of 16: "CMD_MAIS_ANTIGAS"
  of 17: "CMD_APAGAR_MENSAGEM"
  of 18: "CMD_ENCAMINHAR"
  of 19: "CMD_RETOMAR"
  of 20: "CMD_BUSCAR"
  of 22: "CMD_REAGIR"
  of 23: "CMD_RESPONDER"
  of 24: "CMD_EDITAR"
  of 25: "CMD_FIXAR"
  of 26: "CMD_FAVORITAR"
  of 28: "CMD_SALVAR_MIDIA"
  of 29: "CMD_LISTAR_FIXADAS"
  of 30: "CMD_LIGAR"
  of 31: "CMD_CHAMADA_ATENDER"
  of 32: "CMD_CHAMADA_ENCERRAR"
  of 33: "CMD_CHAMADA_MUDO"
  of 34: "CMD_CHAMADA_CAMERA"
  of 35: "CMD_CHAMADA_RECUSAR_OUTRA"
  of 36: "CMD_ARQUIVAR"
  of 37: "CMD_SILENCIAR"
  of 38: "CMD_LIMPAR_CONVERSA"
  of 39: "CMD_FIXAR_CONVERSA"
  of 40: "CMD_SAIR_GRUPO"
  of 41: "CMD_ADD_MEMBROS"
  of 42: "CMD_COMUNIDADE"
  of 43: "CMD_ENTRAR_SUBGRUPO"
  of 44: "CMD_PARTICIPANTES_GRUPO"
  of 45: "CMD_LISTAR_STATUS"
  of 47: "CMD_MARCAR_STATUS_VISTO"
  of 48: "CMD_LISTAR_CONTATOS"
  of 49: "CMD_SALVAR_CONTATO"
  of 50: "CMD_REMOVER_CONTATO"
  of 51: "CMD_PUBLICAR_STATUS"
  of 100: "CMD_FORWARD_TO_STATUS"
  of 52: "CMD_REMOVER_STATUS"
  of 53: "CMD_VISTOS_STATUS"
  of 54: "CMD_RESPONDER_STATUS"
  of 55: "CMD_REAGIR_STATUS"
  of 56: "CMD_MARCAR_REPRODUZIDO"
  of 57: "CMD_BLOQUEAR"
  of 58: "CMD_APAGAR_CONVERSA"
  of 59: "CMD_GRUPO_NOME"
  of 60: "CMD_GRUPO_DESCRICAO"
  of 61: "CMD_GRUPO_MEMBRO"
  of 62: "CMD_GRUPO_CONFIG"
  of 63: "CMD_TEMPORARIAS"
  of 64: "CMD_GRUPO_LINK"
  of 65: "CMD_INFO_CONTATO"
  of 66: "CMD_FOTO_PERFIL"
  of 67: "CMD_BUSCAR_NA_CONVERSA"
  of 68: "CMD_EXPORTAR_CONVERSA"
  of 69: "CMD_CRIAR_GRUPO"
  of 70: "CMD_CRIAR_COMUNIDADE"
  of 71: "CMD_VINCULAR_GRUPOS"
  of 72: "CMD_SAIR_COMUNIDADE"
  of 73: "CMD_LISTAR_CANAIS"
  of 74: "CMD_CANAL_ATUALIZACOES"
  of 75: "CMD_CANAL_ACAO"
  of 76: "CMD_SEGUIR_CANAL_LINK"
  of 77: "CMD_ENQUETE_INFO"
  of 78: "CMD_ENQUETE_VOTAR"
  of 79: "CMD_ENQUETE_CRIAR"
  of 80: "CMD_AGENDAR"
  of 81: "CMD_DESAGENDAR"
  of 82: "CMD_CHAMADA_ADICIONAR"
  of 83: "CMD_CHAMADA_ENTRAR"
  of 84: "CMD_LIGACOES_GRAVAR"
  of 85: "CMD_CONTATOS_ENVIAR"
  of 86: "CMD_MINHA_PRESENCA"
  of 87: "CMD_TITULO_VIDEO"
  of 88: "CMD_LIMPAR_TODAS"
  of 89: "CMD_LINK_CHAMADA_CRIAR"
  of 90: "CMD_LINK_CHAMADA_ENTRAR"
  of 91: "CMD_CHAMADA_APROVAR"
  of 92: "CMD_CHAMADA_MAO"
  of 93: "CMD_LIGACAO_REMOVER"
  of 94: "CMD_LINK_WHATSAPP"
  of 95: "CMD_GRUPO_ENTRAR_LINK"
  of 96: "CMD_PERFIL_LIGACAO"
  of 97: "CMD_CHAMADA_MODERAR"
  of 98: "CMD_TRANCAR_CONVERSA"
  of 99: "CMD_ENCERRAR"
  of 101: "CMD_MARK_READ"
  of 102: "CMD_JOIN_REQUESTS"
  of 103: "CMD_ANSWER_JOIN_REQUESTS"
  of 104: "CMD_SAVE_DRAFTS"
  else: "#" & $k

proc definirJanela*(h: HWND) =
  hwndDestino = cast[int](h)

proc enviarEvento*(kind: int, s: string = "") {.gcsafe.}

var saveFailureTold {.threadvar.}: bool

proc gravarLoteAberto() {.gcsafe.} =
  ## Mensagens acumuladas são gravadas em lotes (processarEventosNeonize): o lote vai para o banco antes de
  ## avisar a tela, que lê por outra conexão, e antes de usar a rede.
  try: fecharLoteBanco()
  except Exception:
    registrarExcecao("Lote de mensagens: falha ao gravar")
    if saveFailureTold: return
    saveFailureTold = true      # the lot is already closed: this does not come back here
    enviarEvento(EV_ERRO, t("Não foi possível guardar mensagens recebidas. Confira se há espaço livre no disco.",
                            "Couldn't save received messages. Check that the disk has free space.",
                            "No se pudieron guardar los mensajes recibidos. Comprueba que haya espacio libre en el disco."))

var
  chatsNaTela {.threadvar.}: string
    ## Last EV_CHATS that went to the window ("" = the next one always goes). See enviarListaChats.
  participantesNaTela {.threadvar.}: string
    ## Last EV_PARTICIPANTES_GRUPO that went to the window ("" = the next one always goes).

proc enviarEvento*(kind: int, s: string = "") {.gcsafe.} =
  if kind in [EV_CONECTADO, EV_DESCONECTADO, EV_CHATS_CACHE]:
    # The window starts its list and groups again: the next ones go even when equal to the last.
    chatsNaTela = ""
    participantesNaTela = ""
  gravarLoteAberto()
  registrarEvento("evento " & nomeEvento(kind) & " (" & $s.len & " bytes)")
  acquire(lockFilas)
  try:
    empurrar(filaEv, novoItem(kind, s))
  finally:
    release(lockFilas)
  if hwndDestino != 0:
    discard PostMessageW(cast[HWND](hwndDestino), WM_WPP_EVENTO, 0, 0)

proc enviarListaChats(p: string) =
  ## EV_CHATS only when the list changed. A message in a chat that the list does not show (Status, for example)
  ## rebuilt the same list every few seconds, and the window received 85 KB to find out that nothing changed.
  if p.len > 0 and p == chatsNaTela: return
  chatsNaTela = p
  enviarEvento(EV_CHATS, p)

type
  DownloadStage* = enum   ## payload of EV_DOWNLOAD_STAGE
    dsChatsStarted, dsChatsProgress, dsChatsDone, dsMediaStarted, dsMediaDone

proc reportDownloadStage(stage: DownloadStage, percent = 0) =
  enviarEvento(EV_DOWNLOAD_STAGE, $stage.ord & SEP_CAMPO & $percent)

proc proximoEvento*(kind: var int, s: var string): bool =
  acquire(lockFilas)
  try:
    result = tirar(filaEv, kind, s)
  finally:
    release(lockFilas)

var leituraLocalBloqueada = false

# Names that the WhatsApp thread passes to the window thread. They are kept as bytes in a block of their own
# (allocShared), copied in and out under the lock: no Nim table or string is shared by the two threads. A shared
# Table was found broken when a large group was reopened (SIGSEGV, 20/12/2026).
var
  sharedNamesLock: Lock
  sharedNamesBuf: ptr UncheckedArray[char]   ## chatId, then jid and name pairs (see packNames); nil = none
  sharedNamesLen: int
initLock(sharedNamesLock)

proc packNames(chatId: string, names: Table[string, string]): string =
  ## Each text as its length (4 bytes) then its bytes: no separator to escape.
  template put(x: string) =
    let n = x.len
    for i in 0 .. 3: result.add char((n shr (8 * i)) and 0xFF)
    result.add x
  put chatId
  for k, v in names.pairs:
    put k
    put v

proc takeName(data: string, pos: var int, ok: var bool): string =
  ## One text of packNames at `pos`; ok = false when the data ends before it.
  if pos + 4 > data.len:
    ok = false
    return
  var n = 0
  for i in 0 .. 3: n = n or (ord(data[pos + i]) shl (8 * i))
  pos += 4
  if n < 0 or pos + n > data.len:
    ok = false
    return
  result = data[pos ..< pos + n]
  pos += n

proc unpackNames(data, chatId: string): Table[string, string] =
  ## The names when `data` is of `chatId`; an empty table otherwise or when the data is not whole.
  var pos = 0
  var ok = true
  if takeName(data, pos, ok) != chatId or not ok: return
  while ok and pos < data.len:
    let k = takeName(data, pos, ok)
    let v = takeName(data, pos, ok)
    if ok: result[k] = v

proc shareNames(chatId: string, names: Table[string, string]) =
  ## The contacts are only in memory in the WhatsApp thread: without this, an older page would show the phone number
  ## in place of the saved name.
  let data = if chatId.len > 0: packNames(chatId, names) else: ""
  var novo: ptr UncheckedArray[char] = nil
  if data.len > 0:
    novo = cast[ptr UncheckedArray[char]](allocShared(data.len))
    copyMem(novo, unsafeAddr data[0], data.len)
  var velho: ptr UncheckedArray[char]
  {.cast(gcsafe).}:
    withLock sharedNamesLock:
      velho = sharedNamesBuf
      sharedNamesBuf = novo
      sharedNamesLen = data.len
  if velho != nil: deallocShared(velho)

proc namesShared(chatId: string): Table[string, string] =
  var data = ""
  {.cast(gcsafe).}:
    withLock sharedNamesLock:
      if sharedNamesBuf != nil and sharedNamesLen > 0:
        data = newString(sharedNamesLen)
        copyMem(addr data[0], sharedNamesBuf, sharedNamesLen)
  if data.len > 0: result = unpackNames(data, chatId)

proc bloquearLeituraLocal*() =
  leituraLocalBloqueada = true
  shareNames("", initTable[string, string]())
  fecharBanco()

proc liberarLeituraLocal*() = leituraLocalBloqueada = false

proc enviarComando*(kind: int, s: string = "") =
  registrarEvento("comando " & nomeComando(kind) & " (" & $s.len & " bytes)")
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
