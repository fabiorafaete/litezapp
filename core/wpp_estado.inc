# LiteZapp — Tipos do thread do WPP: Modo, Saida, Estado e afins.
# Parte do wppapi.nim: é incluído por ele (include) e não compila sozinho. A ordem dos includes importa.

type
  Resp = object
    recebeu: bool
    codigo: int
    corpo: string
    erro: string

  Modo = enum
    mOciosa, mLogin, mConectado, mReconectando, mAtualizando

  FalhaServidor = enum
    fsNenhuma, fsTransitoria, fsFatal

  ResEnvio = enum
    reEnviada, reOffline, reSemResposta, reFalhou
    ## reOffline: sem resposta e sem internet/servidor (pode ter saído: vira "incerta" e é conferida antes de reenviar).
    ## reSemResposta: estourou o tempo com internet e servidor no ar (confere uma vez; não reenvia).

  Saida = object
    chave, chat, rotulo, payload: string
    cmd: int
    tentativaT: int64                ## unix da última tentativa (janela da conferência)
    incerta: bool                    ## a tentativa pode ter saído: conferir no servidor antes de reenviar

  Estado = object
    cfg: Config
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
    semPresenceInfo: bool
    ultimoTextoPres: string
    setOnlineFeito: bool
    midiaFalhou: Table[string, float]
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
    reconForcar: bool                ## depois de acordar: espera a internet e reinicia o servidor (Chromium) uma vez
    reconZumbis: int                 ## vezes seguidas em que a sessão ficou "conectada" sem responder
    ipRede: string                   ## endereço da rede na última checagem (detecta troca de internet)
    convCarregado: bool
    convArq: Table[string, bool]       ## escolhas feitas aqui: conversa -> arquivada (valem mais que o servidor)
    convSil: Table[string, int64]      ## escolhas feitas aqui: conversa -> silenciada até (0 = não, -1 = sempre)
    srvArquivadas: HashSet[string]     ## o que o servidor informou na última lista de conversas
    srvSilencio: Table[string, int64]
    convFix: Table[string, bool]       ## escolhas feitas aqui: conversa -> fixada
    srvFixadas: HashSet[string]        ## fixadas segundo o servidor
    srvGrupo: Table[string, string]    ## grupo -> "0" não participa, "1" pode adicionar membros, "2" não pode
    contatosBloqueados: HashSet[string] ## números bloqueados segundo a lista do WhatsApp
    bloqueadosAtualizadoEm: float
    srvCom: Table[string, string]      ## grupo -> "C|idComunidade" (avisos) ou "S|idComunidade" (subgrupo)
    comOculta: HashSet[string]         ## o próprio grupo-pai da comunidade: não aparece na lista (a comunidade é o grupo de avisos)
    comNomePai: Table[string, string]  ## idComunidade -> nome da comunidade
    comAnuncio: HashSet[string]        ## grupos da comunidade em que só administradores enviam (announce)
    comDiagLog: HashSet[string]        ## comunidades cujo "nenhum grupo disponível" já foi registrado no log
    comAdmin: Table[string, string]    ## idAvisos -> "1" sou admin, "0" não sou (última resposta do servidor)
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
    saidas: seq[Saida]               ## envios na ordem; o primeiro só sai quando há conexão
    saidaSeq: int
    saidaProx: float
    okRecentes: seq[(string, int64)]  ## (chat + conteúdo, unix) dos envios confirmados: não contam como "o da tentativa incerta"
    emitirMsgsPendente: bool         ## a conversa aberta ainda não recebeu a lista completa do thread
    grupoParticipantes: Table[string, seq[ParticipanteGrupo]] ## cache em memória de participantes por grupo
    grupoSouAdmin: Table[string, bool]                         ## cache se usuário é admin no grupo
    grupoPartConsulta: Table[string, float]                    ## timestamp da última busca na API por grupo
    contatosAgenda: Table[string, RegistroContato]             ## agenda salva (/all-contacts) para priorizar nome salvo > perfil > número
    agendaAtualizadaEm: float
    chamada: Monitor                 ## acompanhamento da ligação de voz/vídeo em curso (chamadas.nim)
    proxSondaLigacao: float          ## próxima consulta por ligação recebida quando não há ligação em curso
    meuUser: string                  ## número do próprio WhatsApp (sem @c.us)
    meusIds: HashSet[string]         ## ids conhecidos do próprio contato (@c.us, @lid...)
    meuLidBuscado: bool              ## já consultou /contact/pn-lid para o próprio número
    ultimoEvMeusIds: string          ## último payload enviado em EV_MEUS_IDS
