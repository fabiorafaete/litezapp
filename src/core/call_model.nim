## What a call is: its state, the events the window receives, time limits and shortcuts.

import i18n

const
  SEP_CH* = '\x1f'   ## separador dos campos do evento (igual ao SEP_CAMPO do wppapi)
  # ---- Política --------------------------------------------------------------------------------
  FECHAR_JANELA_RECUSA* = true       ## fechar a janela (Alt+F4) enquanto toca equivale a recusar; em ligação, a encerrar
  INICIAR_MICROFONE_MUDO* = false    ## true: ao conectar, o microfone já começa desativado (Control D ativa)
  # ---- Tempos (segundos) -----------------------------------------------------------------------
  ESPERA_MUDO_SEG* = 3.0             ## depois de alguém entrar ou sair, o microfone só atualiza a lista, sem fala
  ESPERA_FIM_FORCADO_SEG* = 6.0      ## encerrar/cancelar sem resposta: a janela fecha sozinha depois disto
  TEMPO_MAX_CHAMANDO_SEG* = 60.0     ## feita sem atender: desliga ("não atendeu"); o meowcaller não tem limite próprio
  TEMPO_MAX_TOQUE_SEG* = 75.0        ## recebida sem atender: reserva para o aviso de fim perdido. Maior que o limite
                                     ## de quem liga, para o fim normal (vindo da rede) chegar antes
  TOLERANCIA_RECONEXAO_SEG* = 20.0   ## mídia UDP também em reconexão sem conexão com o WhatsApp: encerra após isto
  TOLERANCIA_SINALIZACAO_COM_MIDIA_SEG* = 120.0 ## sinalização caiu, mas a mídia UDP segue viva: tolera até 120 s
  # ---- Atalhos ---------------------------------------------------------------------------------
  # Modificadores (valores do RegisterHotKey). Os atalhos globais só existem enquanto há ligação.
  MOD_ALT_CH*     = 0x0001
  MOD_CTRL_CH*    = 0x0002
  MOD_SHIFT_CH*   = 0x0004
  MOD_SEMREPETIR* = 0x4000

type
  AcaoAtalho* = enum
    atAtender       ## atender a ligação que está tocando
    atRecusar       ## recusar (tocando) ou encerrar (em ligação / chamando)
    atMicrofone     ## ativar/desativar o microfone em ligação

  Atalho* = object
    mods*: int
    tecla*: int       ## código de tecla virtual (letras: código ASCII maiúsculo)
    rotulo*: string   ## como falar

const
  # Principal e uma alternativa: se o principal já pertence a outro programa, a alternativa é usada.
  ATALHOS_GLOBAIS*: array[AcaoAtalho, array[2, Atalho]] = [
    atAtender: [Atalho(mods: MOD_ALT_CH, tecla: ord('A'), rotulo: "Alt A"),
                Atalho(mods: MOD_CTRL_CH or MOD_SHIFT_CH, tecla: ord('A'), rotulo: "Control Shift A")],
    atRecusar: [Atalho(mods: MOD_ALT_CH, tecla: ord('R'), rotulo: "Alt R"),
                Atalho(mods: MOD_CTRL_CH or MOD_SHIFT_CH, tecla: ord('R'), rotulo: "Control Shift R")],
    atMicrofone: [Atalho(mods: MOD_CTRL_CH or MOD_SHIFT_CH, tecla: ord('D'), rotulo: "Control Shift D"),
                  Atalho(mods: MOD_CTRL_CH or MOD_SHIFT_CH, tecla: 0x7A, rotulo: "Control Shift F11")]]
  QUANTIDADE_ATALHOS_GLOBAIS*: array[AcaoAtalho, int] = [
    atAtender: 2,
    atRecusar: 2,
    atMicrofone: 2]
  ROTULO_ATALHO_MICROFONE_JANELA* = "Control D"   ## dentro da janela da ligação (tratado em call_screen_window.nim)
  ROTULO_ATALHO_CAMERA_JANELA* = "Control E"      ## idem, liga/desliga a câmera (e na conversa, em ligação)

type
  Direcao* = enum dirEntrada, dirSaida

  Fase* = enum
    faseNenhuma
    faseChamando    ## saída: pedido enviado, ainda não toca do outro lado
    faseTocando     ## saída: o aparelho do outro lado está tocando
    faseRecebendo   ## entrada: tocando aqui, esperando o usuário
    faseConectando  ## aceita, conectando o áudio
    faseEmLigacao   ## conectada

  AcaoEv* = enum
    aeNova     ## ligação recebida: abrir a janela e tocar
    aeFase     ## mudou a fase (ou o servidor revelou o id da ligação)
    aeMudo     ## microfone ligado/desligado
    aeFim      ## a ligação acabou
    aeNegada   ## pedido de atender/encerrar/microfone não cumprido: a ligação em curso continua
    aeNaoIniciou  ## pedido de ligar recusado (regra ou servidor): fechar a janela já aberta
    aeMudoOutro  ## o microfone do OUTRO lado mudou (mudo)
    aeCamera     ## a DLL confirmou a câmera local ligada/desligada (camera)
    aeVideoOutro ## a câmera do OUTRO lado mudou (camera; pedidoVideo = pediu para passar a vídeo)
    aeOrientacao ## o vídeo do outro lado girou (orientacao: quartos de volta, sentido horário)
    aeQuadroChave ## o outro lado perdeu quadros: o próximo enviado deve ser quadro-chave
    aeParticipantes    ## chamada em grupo: lista nova da DLL em `texto` ("jid,pn,estado;...")
    aeMudoParticipante ## microfone de um participante (peer = quem; mudo)
    aeAdicaoFalhou     ## o convite para `peer` não saiu (texto = erro da DLL, ver textoFalhaAdicionar)
    aeReconexao        ## a conexão DESTA ponta caiu e está sendo refeita (conectou = false) ou voltou (true)
    aeVideoParticipante ## G3: vídeo em grupo fixado automaticamente no participante `peer` (1º IDR)
    aeAvisoCodec       ## QL1: servidor negociou codec diferente de MLow (use_mlow_codec_v1=false)
    aeSalaEspera       ## chamada por link: quem aguarda aprovação (texto = "admin;jid,pn,estado;...")
    aeMao              ## mão levantada (texto "1") ou abaixada ("0") de `peer` (você incluído)
    aeLimite           ## o servidor informou quantas pessoas cabem na chamada (texto = número, você incluído)
    aeModeracao        ## resposta do servidor a silenciar/remover `peer` (texto = "mute"/"remove"; conectou = aceito)

  EventoChamada* = object
    acao*: AcaoEv
    id*: string
    direcao*: Direcao
    video*, grupo*: bool
    peer*: string       ## id de quem liga / de quem foi chamado
    grupoId*: string    ## só em ligação de grupo
    fase*: Fase
    mudo*: bool
    porMim*, conectou*: bool   ## aeFim: quem encerrou e se chegou a conectar
    duracaoSeg*: int           ## aeFim: tempo conectado
    resultado*: string         ## aeFim: canceled, missed, rejected, connected... (nomes do wa-js; vazio = não informado)
    texto*: string             ## aeNegada (ou fim sem detalhe): frase pronta para falar
    camera*: bool              ## aeCamera / aeVideoOutro: câmera ligada
    pedidoVideo*: bool         ## aeVideoOutro: o outro lado pediu para passar a ligação a vídeo
    orientacao*: int           ## aeVideoOutro / aeOrientacao

# Estado da ligação na janela
type
  Chamada* = object
    ativa*: bool
    id*: string
    direcao*: Direcao
    video*, grupo*: bool
    peer*, grupoId*: string
    nome*: string           ## nome mostrado (grupo: nome do grupo)
    quem*: string           ## grupo: quem iniciou
    fase*: Fase
    mudo*: bool
    outroMudo*: bool        ## microfone do outro lado (último estado informado pela rede)
    camera*: bool           ## câmera local ligada (enviando vídeo)
    cameraOutro*: bool      ## câmera do outro lado ligada (recebendo vídeo)
    inicio*: float          ## epochTime do pedido, do toque ou da entrada (vai para o registro)
    conectouEm*: float      ## epochTime da conexão (0 = ainda não conectou)
    reconectando*: bool     ## a conexão desta ponta caiu e a DLL está refazendo (aeReconexao)
    reentrada*: bool        ## entrando de novo numa chamada em grupo em andamento (aba Ligações)
    porLink*: bool          ## entrando pela chamada de um link de chamada (aba Ligações)
    naEspera*: bool         ## entrou pelo link de outra pessoa e aguarda o criador aprovar (sala de espera)
    limite*: int            ## pessoas que cabem na chamada, você incluído (connected-limit; 0 = LIMITE_CHAMADA_GRUPO)
    minhaMao*: bool         ## você está com a mão levantada (Alt+H)

proc nomeExibido*(c: Chamada): string =
  if c.grupo and c.quem.len > 0 and c.quem != c.nome: c.nome & t(", iniciada por ", ", started by ", ", iniciada por ") & c.quem
  else: c.nome

proc podeAtender*(c: Chamada): bool = c.ativa and c.direcao == dirEntrada and c.fase == faseRecebendo

proc podeMudo*(c: Chamada): bool =
  c.ativa and c.fase in {faseChamando, faseTocando, faseConectando, faseEmLigacao}

proc grupoSoDeVoz*(c: Chamada): bool =
  ## Chamada em grupo (ou de link) de voz: o servidor decide o tipo pela lista e não há passagem a vídeo
  ## (meowcaller: "group call is not a video call").
  (c.grupo or c.porLink) and not c.video

proc podeCamera*(c: Chamada): bool =
  ## Em ligação sempre (voz de duas pessoas pode passar a vídeo); antes de atender, só na chamada de vídeo
  ## feita. Nunca na chamada em grupo de voz.
  c.ativa and not grupoSoDeVoz(c) and (c.fase in {faseConectando, faseEmLigacao} or
               (c.video and c.direcao == dirSaida and c.fase in {faseChamando, faseTocando}))

proc temVideo*(c: Chamada): bool = c.ativa and (c.camera or c.cameraOutro)

proc podeSomPc*(c: Chamada): bool =
  ## Só com a ligação conectada e com id: a mistura usa o áudio já aberto da ligação, na DLL.
  c.ativa and c.fase == faseEmLigacao and c.id.len > 0

proc podeAdicionarParticipante*(c: Chamada): bool =
  ## Convidar alguém só com a ligação atendida (a DLL recusa antes disso).
  c.ativa and c.fase == faseEmLigacao and c.id.len > 0
