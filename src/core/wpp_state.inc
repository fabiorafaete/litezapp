# LiteZapp — Tipos do thread do Neonize: Modo, Saida, Estado e afins.
# Parte do wppapi.nim: é incluído por ele (include) e não compila sozinho. A ordem dos includes importa.

type
  Modo = enum
    mOciosa, mLogin, mConectado, mReconectando, mAtualizando

  FalhaServidor = enum
    fsNenhuma, fsFatal

  ResEnvio = enum
    reEnviada, reOffline, reFalhou, reUploading, reUnsent, reGiveUp
    ## reOffline: sem resposta e sem internet/servidor (pode ter saído: vira "incerta" e é conferida antes de reenviar).
    ## reUploading: the file is being uploaded by another thread, which continues the sending.
    ## reUnsent: no connection, and it is certain that nothing was sent.
    ## reGiveUp: canceled, or a file that can never be sent: trying again makes no sense.

  Saida = object
    chave, chat, rotulo, payload: string
    msgId: string                    ## the same in every try: the other side shows the message once
    cmd: int
    uploading: bool
    tentativas: int                  ## quantas vezes já tentou depois de uma falha dura (reFalhou)

  VotoEsperando = object       ## voto que chegou antes da enquete estar guardada
    alvo, payload, chat, sender: string
    nm: PbNeonizeMessage

  Estado = object
    cfg: Config
    previasCanais: Table[string, tuple[tipo, texto, arquivo: string]]   ## última postagem de cada canal
    votosEsperando: seq[VotoEsperando]
    modo: Modo
    viaFone: bool
    iniciouEm, ultimoPoll, ultimoChats, ultimoMsgs, ultimoCheck, ultimoPresenca, ultimoFixadas: float
    ultimaUrl, ultimoStatus: string
    tentativas, falhas: int
    chatId, chatNome: string
    chatGrupo: bool
    naoLidas: Table[string, int]
    primeiraLista: bool
    pendCmd: int
    pendPayload: string
    srvPid: DWORD
    srvHandle: HANDLE
    presencaChat: string
    presencaLogs: int
    ultimaAssinatura: float
    lidFone: Table[string, string]
    ultimoTextoPres: string
    setOnlineFeito: bool
    midiaFalhou: Table[string, float]
    conexaoSeq: int                  ## sobe a cada ConnectedEv (retomada da fila de mídias)
    presencaProx: float
    contagemMsgs: int
    primeiroIdMsgs: string
    syncOk: bool
    ultimoRestartQr: float
    retomou: bool
    falhaServidor: FalhaServidor
    srvIniciadoEm: float
    reconInicial, reconAvisou: bool
    reconTent, reconStarts, reconFalhasSessao: int
    reconInicio, reconProx, reconStartEm, reconQrDesde, reconZumbiDesde, reconFaseDesde: float
    reconStatus, reconMsg: string
    reconForcar: bool                ## depois de acordar: espera a internet e reinicia a conexão uma vez
    reconZumbis: int                 ## vezes seguidas em que a sessão ficou "conectada" sem responder
    ipRede: string                   ## endereço da rede na última checagem (detecta troca de internet)
    convCarregado: bool
    convArq: Table[string, bool]       ## conversa -> arquivada: escolha feita aqui ou o último aviso do WhatsApp
    convSil: Table[string, int64]      ## escolhas feitas aqui: conversa -> silenciada até (0 = não, -1 = sempre)
    srvArquivadas: HashSet[string]     ## o que o servidor informou na última lista de conversas
    srvSilencio: Table[string, int64]
    convFix: Table[string, bool]       ## conversa -> fixada: escolha feita aqui ou o último aviso do WhatsApp
    srvFixadas: HashSet[string]        ## fixadas segundo o servidor
    tempCarregado: bool
    trancCarregado: bool
    collectionsReloaded: HashSet[string]   ## app state collections already fetched again in this run
    starredChanged: bool               ## the window does not have the current list of starred messages yet
    trancadas: HashSet[string]         ## conversas trancadas (vindas do celular na sincronização ou trancadas aqui)
    removedChats: RemovedChats         ## deleted chats: what arrives late about them does not bring them back
    removedLoaded: bool
    convTemp: Table[string, tuple[seg, ts: int64]] ## conversa individual -> mensagens temporárias (segundos; 0 = desativadas) e quando mudou
    srvGrupo: Table[string, string]    ## grupo -> "0" não participa, "1" admin (pode adicionar membros), "2" membro comum
    srvCom: Table[string, string]      ## grupo -> "C|idComunidade" (avisos) ou "S|idComunidade" (subgrupo)
    comOculta: HashSet[string]         ## o próprio grupo-pai da comunidade: não aparece na lista (a comunidade é o grupo de avisos)
    comNomePai: Table[string, string]  ## idComunidade -> nome da comunidade
    comAnuncio: HashSet[string]        ## grupos da comunidade em que só administradores enviam (announce)
    comDiagLog: HashSet[string]        ## comunidades cujo "nenhum grupo disponível" já foi registrado no log
    comAdmin: Table[string, string]    ## idAvisos -> "1" sou admin, "0" não sou (última resposta do servidor)
    comPedidos: HashSet[string]        ## grupos da comunidade em que pedi para entrar (aguardam um admin)
    chatsSync: seq[ChatInfo]
    idsBusca: seq[string]
    listaSalva: string
    syncPendente, syncAtiva, syncPrimeira, syncAvisou, syncMostrar, syncJaRodou, chatsAplicadas: bool
    syncAvisaFim, syncFimFalar: bool
    syncFila, syncMidias: seq[string]
    syncT: Table[string, int64]
    syncTotal, syncFeitos, syncFalhasMidia, syncUltimoPct: int
    syncInicio: float
    tVisto: Table[string, int64]
    histIniciado: bool
    histProx: float
    histFila: seq[string]
    histPassadas: Table[string, int]
    histConcluidos: Table[string, bool]
    histPasso: float                 ## próximo instante em que o histórico em segundo plano pode dar outro passo
    bootPctAtual: int                ## último percentual emitido em EV_BOOT_PROGRESSO
    bootConectadoEm: float           ## instante da conexão atual para encerramento seguro do bootstrap inicial
    histProgIniciado: bool
    histProgConcluidos: bool
    histProgTotal: int
    histProgFeitos: int
    chatsNotifSuprimidas: Table[string, int]
    saidas: seq[Saida]               ## envios na ordem; o primeiro só sai quando há conexão
    saidaSeq: int
    saidaProx: float
    sendError: string                ## why the last try failed, spoken only when there is no other try
    emitirMsgsPendente: bool         ## a conversa aberta ainda não recebeu a lista completa do thread
    grupoParticipantes: Table[string, seq[ParticipanteGrupo]] ## cache em memória de participantes por grupo
    botsLoaded: bool                 ## GetBotListV2/GetBotProfiles already fetched in this connection
    enabledBots: seq[tuple[jid, name: string]] ## WhatsApp bots enabled for this account (e.g. Muse)
    grupoSouAdmin: Table[string, bool]                         ## cache se usuário é admin no grupo
    grupoPartConsulta: Table[string, float]                    ## timestamp da última busca na API por grupo
    contatosAgenda: Table[string, RegistroContato]             ## agenda salva (/all-contacts) para priorizar nome salvo > perfil > número
    agendaAtualizadaEm: float
    meuUser: string                  ## número do próprio WhatsApp (sem @c.us)
    meusIds: HashSet[string]         ## ids conhecidos do próprio contato (@c.us, @lid...)
    meuLidBuscado: bool              ## já consultou LID para o próprio número
    ultimoEvMeusIds: string          ## último payload enviado em EV_MEUS_IDS
    chatsHist: Table[string, PbConversation]     ## conversas de contatos vindas de HistorySyncEv / ao vivo
    histPushnames: Table[string, string]         ## pushnames vindos de HistorySyncEv / mensagens
    histContatos: Table[string, PbInlineContact] ## contatos inline vindos de HistorySyncEv
    ultimasHist: Table[string, tuple[texto: string, euMesmo: bool, ack: int, t: int64, autor: string, senderJid: string, duracao: int]]
    chatsDirty: bool
    chatsFlushEm: float
    offlineSyncConcluido: bool
    agendaRecarregarEm: float         ## releitura da agenda marcada (eventos em rajada viram uma só); 0 = nenhuma
    perfisTelaEm: float               ## nomes de perfil novos a levar para a tela (um por mensagem viram uma vez só); 0 = nenhum
    perfisNovos: HashSet[string]      ## jids com nome de perfil novo ainda não levado para a tela
    histInicialRecebido: bool         ## o celular já mandou o histórico principal (INITIAL_BOOTSTRAP, RECENT ou FULL)
    histEsperaDesde: float            ## início da espera por esse histórico na sincronização inicial (0 = não espera)
    histReconexoes: int               ## reconexões já feitas para receber o histórico que ficou no servidor
    histAnunciar: bool                ## fala o progresso do histórico (só na primeira sincronização)
    trayEstado: int                   ## 0 desconectado, 1 sincronizando, 2 conectado (último enviado)
    offlineDesde: float              ## início da conexão atual: mensagens que chegam até o OfflineSyncCompleted são as acumuladas
    offlineUltima: float             ## quando chegou a última mensagem acumulada desta conexão
    avisosOffline: int               ## avisos (som/fala) já dados para mensagens acumuladas nesta conexão
    msgsOfflineSuprimidas: int       ## mensagens acumuladas que entraram sem aviso individual (resumo no fim)
    neonizeOnline: bool
    esperaConnectedEv: bool          ## já entrou como conectado, mas o ConnectedEv desta conexão ainda está na fila
    confirmacaoLeitura: bool
    privacidadeCarregada: bool
    msgRemetentes: Table[string, string]
    gruposMeta*: Table[string, PbGroupInfo]
    gruposAtualizadosEm*: float
