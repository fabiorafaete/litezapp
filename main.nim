## LiteZapp — janela principal e telas de autenticação.
import winim/lean
import std/[strutils, os]
import acessibilidade, winutil, qrview, wppapi, chatview, statusplayer, audio, atualizar, baixar_modulos, suporte_node, dialogoprogresso, menuprincipal, segundoplano, sons, atalhos, configview, modelo_transcricao, transcricao, configregras, enquete, figurinhas, canais, dadosconversa
import atualizadorapp
import dialogoatualizacao
import tema
import config

const
  ID_BTN_NUMERO  = 101
  ID_BTN_QRCODE  = 102
  ID_BTN_VOLTAR  = 103
  ID_BTN_QR_NOVO = 104
  ID_BTN_QR_NUM  = 105
  ID_BTN_GERAR   = 106
  ID_BTN_REPETIR = 107
  ID_BTN_ACEITAR = 910
  ID_EDIT_NUM    = 301
  ID_EDIT_COD    = 302
  TIMER_AUDIO_ID = 1
  TIMER_ACEITE_ID = 4  # lê o aviso inicial depois que o leitor de tela terminar de anunciar a janela
  TIMER_AVISO_ID = 3   # fala "Aguarde, carregando." depois que o leitor de tela terminar de anunciar a janela
  TIMER_DISPOSITIVOS_ID = 5   # verifica se o dispositivo de som escolhido ainda existe (aba Dispositivos de Som)
  TIMER_TRANSC_OCIOSA_ID = 6
  TIMER_AGENDADAS_ID = 7      # manda as mensagens agendadas que chegaram na hora

type
  Tela = enum tCarregando, tLogin, tQr, tNumero, tChat, tAviso, tSync

var
  hwndMain, hwndLblStatus: HWND
  hwndBtnNum, hwndBtnQr: HWND
  hwndQrView, hwndBtnQrNovo, hwndBtnQrNum: HWND
  hwndLblNum, hwndEditNum, hwndBtnGerar, hwndLblCod, hwndEditCod, hwndBtnRepetir, hwndBtnVoltar: HWND
  hFontUI: HFONT
  telaAtual = tLogin
  maximizadoPeloQr = false
  qrJaMostrado = false
  aguardandoFone = false
  codigoAtual = ""
  thrWpp: Thread[void]
  thrCheck: Thread[HWND]     ## complementos + atualização (precisa viver enquanto o app roda)
  hwndLblAviso, hwndEditAviso, hwndBtnAceitar: HWND
  hwndProg: HWND               ## barra de progresso da sincronização inicial
  bootUltimaFala = 0           ## último marco (1, 5, 10, 20...) anunciado na sincronização inicial
  bootUltimoPct = 0
  progUltimoMarco = 0          ## idem, para o download em segundo plano ("Baixando conversas 40%")
  progUltimoPct = 0
  servicosIniciados = false
  ultimoControleFocado: HWND = 0
  ultimoFoco: HWND = 0
  ignorarProntoNode = false
  offlineCache = false         ## conversas exibidas a partir da lista salva (ainda reconectando)
  aguardandoConversas = false  ## conectou, mas a lista de conversas ainda não chegou
  fechamentoConfirmado = false ## usuário já confirmou encerrar pelo diálogo de progresso
  abrindoApp = false           ## da abertura até a primeira lista sincronizada: "Iniciando o WPP" só é falado aqui
  aguardandoSincronia = false  ## a sessão conectou; o som de conversas sincronizadas ainda não tocou
  sincroniaInicialLonga = false ## primeira sincronização completa (barra de progresso): o som espera o fim dela

proc mover(h: HWND, x, y, w, hh: int) =
  discard MoveWindow(h, x.int32, y.int32, max(w, 1).int32, max(hh, 1).int32, TRUE)

proc doLayout(w, h: int) =
  case telaAtual
  of tCarregando:
    mover(hwndLblStatus, 20, 20, w - 40, 80)
  of tSync:
    mover(hwndLblStatus, 20, 20, w - 40, 80)
    mover(hwndProg, 20, 110, w - 40, 32)
  of tLogin:
    mover(hwndLblStatus, 20, 20, w - 40, 80)
    let bw = 400
    let bh = 56
    let y0 = max(120, (h - (bh * 2 + 20)) div 2)
    mover(hwndBtnNum, (w - bw) div 2, y0, bw, bh)
    mover(hwndBtnQr, (w - bw) div 2, y0 + bh + 20, bw, bh)
  of tQr:
    mover(hwndLblStatus, 20, 10, w - 40, 60)
    let ladoQr = max(1, min(w - 40, h - 160))
    mover(hwndQrView, (w - ladoQr) div 2, (h - ladoQr) div 2, ladoQr, ladoQr)
    let bw = (w - 40 - 24) div 3
    mover(hwndBtnQrNovo, 20, h - 64, bw, 52)
    mover(hwndBtnQrNum, 20 + bw + 12, h - 64, bw, 52)
    mover(hwndBtnVoltar, 20 + 2 * (bw + 12), h - 64, bw, 52)
  of tNumero:
    let cw = min(w - 40, 580)
    let x0 = (w - cw) div 2
    mover(hwndLblStatus, x0, 10, cw, 90)
    mover(hwndLblNum, x0, 110, cw, 50)
    mover(hwndEditNum, x0, 162, cw, 36)
    mover(hwndBtnGerar, x0, 210, cw, 48)
    mover(hwndLblCod, x0, 272, cw, 26)
    mover(hwndEditCod, x0, 300, cw, 40)
    mover(hwndBtnRepetir, x0, 352, cw, 48)
    mover(hwndBtnVoltar, x0, 412, cw, 48)
  of tChat:
    layoutChat(w, h)
  of tAviso:
    mover(hwndLblAviso, 20, 10, w - 40, 30)
    mover(hwndEditAviso, 20, 46, w - 40, h - 46 - 90)
    let bw = min(w - 40, 400)
    mover(hwndBtnAceitar, (w - bw) div 2, h - 70, bw, 52)

proc visibilidade() =
  let todos = @[hwndLblStatus, hwndBtnNum, hwndBtnQr, hwndQrView, hwndBtnQrNovo, hwndBtnQrNum,
                hwndLblNum, hwndEditNum, hwndBtnGerar, hwndLblCod, hwndEditCod, hwndBtnRepetir,
                hwndBtnVoltar, hwndLblAviso, hwndEditAviso, hwndBtnAceitar, hwndProg] & controlesChat()
  let ativos = case telaAtual
    of tCarregando: @[hwndLblStatus]
    of tSync: @[hwndLblStatus, hwndProg]
    of tLogin: @[hwndLblStatus, hwndBtnNum, hwndBtnQr]
    of tQr: @[hwndLblStatus, hwndQrView, hwndBtnQrNovo, hwndBtnQrNum, hwndBtnVoltar]
    of tNumero: @[hwndLblStatus, hwndLblNum, hwndEditNum, hwndBtnGerar, hwndLblCod,
                  hwndEditCod, hwndBtnRepetir, hwndBtnVoltar]
    of tChat: controlesChatAtivos()
    of tAviso: @[hwndLblAviso, hwndEditAviso, hwndBtnAceitar]
  for h in todos:
    let vis = h in ativos
    discard ShowWindow(h, if vis: SW_SHOW else: SW_HIDE)
    # Desabilita controles ocultos para que nenhum leitor de tela foque "Escrever mensagem" em tSync/tCarregando.
    discard EnableWindow(h, if vis: TRUE else: FALSE)
  if telaAtual == tChat: atualizarBotaoReproduzir()

proc controlePadraoDaTela(): HWND =
  case telaAtual
  of tCarregando: hwndLblStatus
  of tSync: hwndLblStatus
  of tLogin: hwndBtnNum
  of tQr: hwndBtnVoltar
  of tNumero: hwndEditNum
  of tChat:
    if chatAbertoId.len > 0: hwndEditMsg
    else: hwndListConv
  of tAviso: hwndEditAviso

proc mostrarTela(t: Tela, foco: HWND, fala: string = "") =
  telaAtual = t
  ultimoControleFocado = foco
  habilitarDesconectar(t == tChat)
  if t == tQr:
    if not maximizadoPeloQr:
      discard ShowWindow(hwndMain, SW_MAXIMIZE)
      maximizadoPeloQr = true
    discard SetWindowPos(hwndMain, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE or SWP_NOSIZE)
  else:
    if maximizadoPeloQr:
      discard ShowWindow(hwndMain, SW_RESTORE)
      maximizadoPeloQr = false
    discard SetWindowPos(hwndMain, HWND_NOTOPMOST, 0, 0, 0, 0, SWP_NOMOVE or SWP_NOSIZE)
  var rc: RECT
  discard GetClientRect(hwndMain, rc.addr)
  visibilidade()
  doLayout(rc.right.int, rc.bottom.int)
  discard SetFocus(foco)
  if fala.len > 0: falar(fala)

proc trazerParaFrente() =
  ## QR Code em primeiro plano, acima de qualquer outro programa aberto.
  if IsIconic(hwndMain) != 0: discard ShowWindow(hwndMain, SW_RESTORE)
  let fg = GetForegroundWindow()
  let tFg = if fg != 0: GetWindowThreadProcessId(fg, nil) else: 0
  let tMeu = GetCurrentThreadId()
  let anexou = tFg != 0 and tFg != tMeu and AttachThreadInput(tFg, tMeu, TRUE) != 0
  discard SetWindowPos(hwndMain, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE or SWP_NOSIZE)
  discard BringWindowToTop(hwndMain)
  discard SetForegroundWindow(hwndMain)
  if anexou: discard AttachThreadInput(tFg, tMeu, FALSE)

proc voltarParaLogin(fala: string) =
  aguardandoFone = false
  offlineCache = false
  aguardandoConversas = false
  qrJaMostrado = false
  limparQr()
  setWinText(hwndLblStatus, "Escolha como conectar ao WhatsApp.")
  mostrarTela(tLogin, hwndBtnNum, fala)

proc iniciarQr(forcar: bool) =
  qrJaMostrado = false
  aguardandoFone = false
  limparQr()
  setWinText(hwndLblStatus, "Solicitando o QR Code ao servidor. Aguarde.")
  mostrarTela(tQr, hwndBtnVoltar, "Aguarde, gerando QR Code.")
  enviarComando(CMD_QR, if forcar: "1" else: "")

proc irParaNumero() =
  aguardandoFone = false
  setWinText(hwndLblStatus, "Conectar por número")
  mostrarTela(tNumero, hwndEditNum, "Digite seu telefone com código do país e DDD.")

proc gerarCodigo() =
  var fone = apenasDigitos(getWinText(hwndEditNum))
  if fone.len < 10:
    falar("Número incompleto.")
    discard SetFocus(hwndEditNum)
    return
  if fone.len <= 11: fone = "55" & fone
  aguardandoFone = true
  codigoAtual = ""
  setWinText(hwndEditCod, "")
  setWinText(hwndLblStatus, "Gerando código...")
  enviarComando(CMD_FONE, fone)

const TEXTO_AVISO =
  "LiteZapp é uma alternativa ao WhatsApp oficial, feita para acessibilidade. " &
  "Não é o aplicativo oficial.\r\n\r\n" &
  "Ao aceitar, você confirma que está ciente disso. Se faltar, o LiteZapp vai baixar " &
  "alguns complementos e o Chrome para funcionar. Mantenha a internet ligada.\r\n\r\n" &
  "Pressione Tab e ative o botão Aceitar. Para recusar, feche a janela."

proc arquivoAceite(): string = getAppDir() / "aceite.ok"

proc orquestrarPreparacao(hPai: HWND) {.thread, gcsafe.} =
  ## Ordem estrita: 1) módulos + configuração local unificados -> 2) só após concluir, checar API.
  let (okMod, baixouMod) = garantirModulosWpp()
  if not okMod or cancelando: return
  prepararEAtualizar(hPai, baixouMod)

proc cancelarPreparacaoPelaUI() =
  fecharPausando = true
  fechamentoConfirmado = true
  progressoVisivel = false
  cancelarOperacao(false)

proc iniciarServicos(aposAceite: bool) =
  if servicosIniciados: return
  servicosIniciados = true
  abrindoApp = true
  setWinText(hwndLblStatus, if aposAceite: "Preparando o LiteZapp. Aguarde..." else: "Aguarde, carregando...")
  if aposAceite:
    mostrarTela(tCarregando, hwndLblStatus,
      "Aceito. Preparando o LiteZapp. Aguarde.")
  else:
    mostrarTela(tCarregando, hwndLblStatus)
    discard SetTimer(hwndMain, TIMER_AVISO_ID, 700, nil)
  let cacheLocal = listaChatsLocal()     # conversas salvas aparecem na hora, sem esperar o servidor
  if cacheLocal.len > 0:
    preencherChats(cacheLocal, true)
    if chatIds.len > 0:
      offlineCache = true
      mostrarTela(tChat, hwndListConv)
  createThread(thrWpp, threadWpp)
  createThread(thrCheck, orquestrarPreparacao, hwndMain)
  atualizadorapp.definirPerguntaUsuario(dialogoatualizacao.perguntarAtualizacaoDialogo)
  if config.verificarAtualizacoesAuto():
    atualizadorapp.verificarAtualizacoes(hwndMain, false)

proc marcoDeProgresso(pct: int): int =
  ## Marcos dinâmicos para sincronização (Evita encher o buffer do leitor de tela)
  ## Fala 1, 2, 3, 4, 5, 10, 15, 20, 30, 40...
  if pct >= 20: (pct div 10) * 10
  elif pct >= 5: (pct div 5) * 5
  else: pct

proc passouMarco(pct: int, ultimoMarco, ultimoPct: var int): bool =
  ## true quando `pct` chegou a um marco novo que vale a pena falar. Se a porcentagem voltou atrás
  ## (começou outra sincronização), recomeça a contar. Serve à sincronização inicial e à em segundo plano.
  if pct < ultimoPct: ultimoMarco = 0
  ultimoPct = pct
  let m = marcoDeProgresso(pct)
  if m <= ultimoMarco: return false
  ultimoMarco = m
  true

proc janelaAtiva(): bool =
  ## O LiteZapp (ou uma caixa de diálogo dele) está em primeiro plano? O progresso de sincronização
  ## só é falado com a janela em uso: em outro programa o leitor de tela não deve ser interrompido.
  let fg = GetForegroundWindow()
  fg != 0 and (fg == hwndMain or GetAncestor(fg, 3) == hwndMain)   # 3 = GA_ROOTOWNER

proc reaparecer() =
  ## Traz a janela de volta da bandeja. A lista de conversas não foi atualizada enquanto estava escondida:
  ## pede uma agora.
  let estavaEscondida = escondido
  mostrarJanela(hwndMain)
  if estavaEscondida and telaAtual == tChat: enviarComando(CMD_ATUALIZAR)
  if configJanelaAberta(): focarConfig()

const TEXTO_SYNC_PARCIAL = "Não deu para sincronizar tudo agora. O restante continua em segundo plano."
const TEXTO_INICIANDO_SERVIDOR = "Iniciando o WPP."
const TEXTO_SINCRONIZANDO = "Sincronizando conversas."

proc concluirSincronia() =
  ## Primeira lista de conversas depois de conectar: som de conversas sincronizadas (na bandeja, silêncio).
  if not aguardandoSincronia: return
  aguardandoSincronia = false
  sincroniaInicialLonga = false
  abrindoApp = false
  if not escondido: tocarSom(sConversasSincronizadas)

proc tratarEvento(k: int, s: string) =
  case k
  of EV_STATUS:
    setWinText(hwndLblStatus, s)
    falar(s)
  of EV_STATUS_LISTA:
    mostrarListaStatus(hwndMain, s)
  of EV_STATUS_AO_VIVO:
    registrarStatusAoVivo(s)
  of EV_STATUS_VISTO:
    aoStatusVisto(s)
  of EV_STATUS_VISTO_EXT:
    aoStatusVistoExterno(s)
  of EV_MIDIA_ABERTA:
    aoMidiaPronta(s)
  of EV_ERRO:
    fecharProgresso()
    progressoVisivel = false
    if msgIdAguardandoDownload.len > 0:
      msgIdAguardandoDownload = ""
      pararReproducao()
      atualizarBotaoReproduzir()
    setWinText(hwndLblStatus, "Erro: " & s)
    if telaAtual == tSync:
      mostrarTela(tCarregando, hwndLblStatus)
    falar("Erro. " & s)
  of EV_ATU_INICIO:
    if not cancelando:
      abrirProgresso(hwndMain, hFontUI, cancelarPreparacaoPelaUI)
    else:
      progressoVisivel = false
  of EV_ATU_PROGRESSO:
    if cancelando: return
    if not janelaProgressoAtiva():
      abrirProgresso(hwndMain, hFontUI, cancelarPreparacaoPelaUI)
    let f = s.split(SEP_CAMPO, 2)
    let (falarTexto, pct) =
      if f.len >= 2: (f[0] == "1", (try: parseInt(f[1]) except ValueError: -1))
      else: (false, -1)
    if pct >= 0:
      atualizarProgresso(pct, falarTexto)
  of EV_ATU_FIM:
    fecharProgresso()
    progressoVisivel = false
  of EV_ATUALIZACAO_PRONTA:
    if cancelando:
      trabalhoEmAndamento = false
      fecharProgresso()
      progressoVisivel = false
      return
    abrirProgresso(hwndMain, hFontUI, cancelarPreparacaoPelaUI)
    iniciarJanelaEProcesso()
  of EV_INICIANDO_SERVIDOR:
    # Só na abertura do app e com a janela à vista; numa reconexão durante o uso o servidor sobe calado.
    if abrindoApp and not escondido:
      discard KillTimer(hwndMain, TIMER_AVISO_ID)   # o "Aguarde." genérico daria lugar a esta fala
      if telaAtual == tCarregando: setWinText(hwndLblStatus, "Iniciando o WPP...")
      falar(TEXTO_INICIANDO_SERVIDOR, false)
  of EV_PRONTO:
    abrindoApp = false
    aguardandoSincronia = false
    if ignorarProntoNode:
      ignorarProntoNode = false
    else:
      atualizadorapp.confirmarInicializacaoOk()
      if telaAtual in {tCarregando, tSync} or (telaAtual == tChat and offlineCache):
        if telaAtual == tChat: limparEstadoChat()
        voltarParaLogin("Autenticação necessária. Escolha como conectar ao WhatsApp.")
        if escondido: reaparecer()      # precisa de login e ninguém está vendo a janela
  of EV_PERGUNTA_NODE:
    falar("O Node.js não está instalado. Deseja instalar agora?")
    if MessageBoxW(hwndMain,
        "O Node.js não está instalado e é necessário para o servidor do WhatsApp.\n\nDeseja instalar agora?",
        "Instalar Node.js", MB_YESNO or MB_ICONQUESTION) == IDYES:
      ignorarProntoNode = true
      setWinText(hwndLblStatus, "Instalando o Node.js. Aguarde.")
      enviarComando(CMD_INSTALAR_NODE)
    else:
      voltarParaLogin("Sem o Node.js não é possível conectar.")
  of EV_QR:
    if telaAtual == tNumero and not aguardandoFone: return
    if definirQrPng(s):
      let primeira = not qrJaMostrado
      if telaAtual != tQr: mostrarTela(tQr, hwndBtnVoltar)
      setWinText(hwndLblStatus, "Aponte a câmera para a tela.")
      qrJaMostrado = true
      if primeira:
        trazerParaFrente()
        falar("Aponte a câmera para a tela.")   # renovação automática é silenciosa
  of EV_CODIGO:
    if telaAtual == tNumero:
      codigoAtual = s
      setWinText(hwndEditCod, s)
      setWinText(hwndLblStatus, "Código: " & s)
      discard SetFocus(hwndEditCod)
      discard SendMessageW(hwndEditCod, EM_SETSEL, 0, 0)   # setas começam no 1º caractere
      falar("Código: " & soletrar(s))
  of EV_CONECTADO:
    aguardandoFone = false
    qrJaMostrado = false
    limparQr()
    offlineCache = false
    inicializarStatusCacheLocal()
    # A API carregou e a sessão conectou: som e "Sincronizando conversas"; o fim toca outro som (concluirSincronia).
    aguardandoSincronia = true
    sincroniaInicialLonga = false
    if not escondido: tocarSom(sApiPronta)
    let falaConectado = if s == "1": TEXTO_SINCRONIZANDO else: "Aguarde."
    if telaAtual != tChat:
      chatsPrimeiraCarga = true
      aguardandoConversas = true
      bootUltimaFala = 0
      bootUltimoPct = 0

      # Evita o "desconhecido" do leitor de tela numa lista vazia: texto provisório até a lista chegar.
      listaConvProvisoria("Carregando conversas.")

      setWinText(hwndLblStatus, if s == "1": "Sincronizando conversas..." else: "Aguarde...")
      mostrarTela(tCarregando, hwndLblStatus, if escondido: "" else: falaConectado)
    elif s == "1" and not escondido:
      falar(TEXTO_SINCRONIZANDO, false)   # lista salva já aberta
  of EV_DESCONECTADO:
    abrindoApp = false
    aguardandoSincronia = false
    limparEstadoChat()
    voltarParaLogin(s)
    if escondido: reaparecer()        # sessão perdida em segundo plano: traz a janela para entrar de novo
  of EV_CHATS:
    if not sincroniaInicialLonga: concluirSincronia()   # na sincronização completa, quem conclui é EV_BOOT_FIM
    if escondido: return              # na bandeja ninguém vê a lista: ela é pedida de novo ao reaparecer
    preencherChats(s)
    # Abre a lista mesmo que o aviso aguardandoConversas tenha se perdido (ex.: a lista salva já estava
    # na tela quando a sincronização começou): senão a tela ficava presa em "Abrindo as conversas".
    if aguardandoConversas or telaAtual in {tCarregando, tSync}:
      aguardandoConversas = false
      mostrarTela(tChat, hwndListConv)
  of EV_CHATS_CACHE:
    if telaAtual in {tCarregando, tSync} and not aguardandoConversas:
      preencherChats(s, true)
      if chatIds.len > 0:
        offlineCache = true
        mostrarTela(tChat, hwndListConv)
  of EV_BUSCA: aoResultadoBusca(s)
  of EV_PROGRESSO:
    # Marcos 1%, 2%, 3%, 4%, 5%, 10%... (o servidor manda cada porcentagem nova; aqui só se fala o marco)
    # Fora da janela não se fala nada (e o marco não é gasto: ao voltar, o próximo é anunciado).
    let ativa = janelaAtiva()
    if s.endsWith("%"):
      let sp = s.rfind(' ')
      let pct = try: parseInt(s[sp + 1 .. ^2]) except ValueError: -1
      if pct >= 0 and not (ativa and passouMarco(pct, progUltimoMarco, progUltimoPct)): return
    else:
      progUltimoMarco = 0
      progUltimoPct = 0
    if ativa: falar(s, false)
  of EV_MSGS: preencherMsgs(s)
  of EV_FIXADAS: aoFixadas(s)
  of EV_SAIDA: aoSaida(s)
  of EV_MIDIA_PROG: aoProgressoMidia(s)
  of EV_FAVORITAS: aoFavoritas(s)
  of EV_PRESENCA: atualizarStatusContato(s)
  of EV_MEUS_IDS: definirMeusContatos(s)
  of EV_PARTICIPANTES_GRUPO: aoParticipantesGrupo(s)
  of EV_CONTATOS: aoContatosGrupo(s)
  of EV_ENQUETE: receberEnquete(hwndMain, s)
  of EV_ENQUETE_VOTO: votoNaEnquete(s)
  of EV_FIGURINHA_SOM: aoSomFigurinha(s)
  of EV_FIGURINHAS: receberFigurinhas(hwndMain, s)
  of EV_CANAL_INFO: mostrarInfoCanal(hwndMain, s)
  of EV_CANAIS_BUSCA: receberBuscaCanais(s)
  of EV_CONVERSA_DADOS: receberDadosConversa(s)
  of EV_FIM_HISTORICO: aoFimHistorico(s)
  of EV_AUDIO_PRONTO:
    let f = s.split(SEP_CAMPO, 3)
    if f.len == 4:
      let msgId = f[0]
      let apenasCache = f[1] == "1"
      let caminho = f[3]
      aoAudioParaTranscricao(msgId, caminho)
      if not apenasCache and msgId == msgIdAguardandoDownload:
        msgIdAguardandoDownload = ""
        var erro = ""
        if tocarArquivoLocal(caminho, msgId, erro):
          atualizarBotaoReproduzir()
          agendarPrefetchProximoFila()
        else:
          pararReproducao()
          atualizarBotaoReproduzir()
          falar("Erro ao reproduzir: " & erro)
  of EV_BOOT_PROGRESSO:
    if aguardandoSincronia: sincroniaInicialLonga = true
    let f = s.split(SEP_CAMPO, 1)
    if f.len == 2:
      let pct = try: parseInt(f[0]) except ValueError: 0
      # Só a tela de espera troca para a de progresso. Se a lista de conversas já está aberta, ela
      # continua utilizável e o progresso apenas é falado; em outras telas (login, QR) nem isso.
      if telaAtual notin {tCarregando, tSync, tChat}: return
      if telaAtual == tCarregando:
        setWinText(hwndLblStatus, "Aguarde...")
        mostrarTela(tSync, hwndLblStatus, (if janelaAtiva(): "Aguarde." else: ""))
      if telaAtual == tSync:
        discard SendMessageW(hwndProg, 0x0402, pct, 0)
      if janelaAtiva() and passouMarco(pct, bootUltimaFala, bootUltimoPct):
        falar(f[1], false)
  of EV_BOOT_FIM:
    concluirSincronia()
    bootUltimaFala = 0
    bootUltimoPct = 0
    let ativa = janelaAtiva()
    if telaAtual == tSync:
      setWinText(hwndLblStatus, "Conectado. Abrindo as conversas...")
      mostrarTela(tCarregando, hwndLblStatus,
        (if not ativa: ""
         elif s == "1": "Sincronização concluída. Abrindo as conversas."
         else: TEXTO_SYNC_PARCIAL))
    elif telaAtual == tChat and s != "1" and ativa:
      falar(TEXTO_SYNC_PARCIAL, false)   # lista já aberta: só avisa que o resto continua em segundo plano
  of EV_NOVA:
    # chatId, grupo (1/0), nome da conversa, "remetente: texto"
    let f = s.split(SEP_CAMPO, 3)
    if f.len == 4:
      let emUso = janelaAtiva()
      if not conversaArquivada(f[0]) and deveNotificar(f[0], chatAbertoId, emUso):
        # Regras de Configurações do WhatsApp > Notificações, separadas para conversas e grupos.
        let grupo = f[1] == "1"
        let cfgApp = carregarConfigApp()
        let regra = regraNotificacao(cfgApp, grupo)
        let texto = textoDaNotificacao(cfgApp, grupo, f[3])
        if regra.sons: tocarSom(if grupo: sGrupo else: sMensagem)
        # Janela em uso: fala curta, como antes. Em outro programa ou na bandeja: notificação do Windows
        # (o leitor de tela lê sozinho), a menos que o usuário tenha desligado em Configurações > Geral
        # ou os alertas em Notificações. Essas opções só controlam a notificação visual do Windows —
        # o aviso falado (acessibilidade) sempre acontece quando ela não foi mostrada.
        if emUso:
          falar(textoFalaAviso(f[2], texto, grupo), false)
        else:
          let mostrou = config.mostrarNotificacaoMensagem() and regra.alertas and
                        mostrarAviso(f[2], corpoDoAviso(f[2], texto, grupo))
          if not mostrou:
            falar(textoFalaAviso(f[2], texto, grupo), false)
  of EV_APAGADO, EV_ACAO_OK: falar(s)   # resultado de apagar/reagir/editar/fixar/favoritar/salvar...
  of EV_ENVIADO: tocarSom(sEnviada)   # só chega aqui quando o servidor confirmou o envio (offline não emite)
  else: discard

proc descricaoFoco(h: HWND): string =
  if h == hwndListConv:
    let idx = SendMessageW(hwndListConv, LB_GETCURSEL, 0, 0).int
    if idx >= 0: listaTexto(hwndListConv, idx)
    else: "Conversas"
  elif h == hwndListMsg:
    let idx = SendMessageW(hwndListMsg, LB_GETCURSEL, 0, 0).int
    if idx >= 0: listaTexto(hwndListMsg, idx)
    else: "Histórico de mensagens"
  elif h == hwndListFix: descricaoFixadas()
  elif h == hwndEditMsg: "Escrever mensagem"
  elif h == hwndEditBusca: rotuloBuscaAtual()
  elif h == hwndTabs: "Guias, " & nomeGuiaAtual()
  elif h == hwndFiltros: "Filtros de conversa, " & nomeFiltroAtual()
  elif h == hwndEditNum: "Número de telefone"
  elif h == hwndEditAviso: "Termo de aceite. " & getWinText(h)
  elif h == hwndEditCod: "Código: " & soletrar(getWinText(h))
  else: getWinText(h)

proc restaurarFocoGlobal() =
  var alvo = ultimoControleFocado
  if alvo == 0 or IsWindow(alvo) == 0 or IsWindowVisible(alvo) == 0 or IsWindowEnabled(alvo) == 0:
    alvo = controlePadraoDaTela()
  ultimoFoco = 0
  if alvo != 0:
    discard SetFocus(alvo)
    if not leitorDeTelaAtivo():
      let d = descricaoFoco(alvo)
      if d.len > 0:
        falar(d)
    ultimoFoco = alvo

proc WindowProc(hwnd: HWND, msg: UINT, wParam: WPARAM, lParam: LPARAM): LRESULT {.stdcall.} =
  try:
    if ehTaskbarCriada(msg):
      recriarBandeja(hwnd)            # o Explorer reiniciou: o ícone da bandeja precisa ser posto de novo
      return 0
    case msg
    of WM_ACTIVATE:
      let estado = (wParam and 0xFFFF).int
      if estado == WA_INACTIVE:
        let f = GetFocus()
        if f != 0 and f != hwndMain:
          ultimoControleFocado = f
        ultimoFoco = 0
      elif configJanelaAberta():
        focarConfig()
      else:
        restaurarFocoGlobal()
      return 0
    of WM_SETFOCUS:
      if configJanelaAberta(): focarConfig()
      else: restaurarFocoGlobal()
      return 0
    of WM_TIMER:
      if wParam == TIMER_AUDIO_ID:
        verificarEsperaDownload()
        # Captura ANTES de verificarFimDeFaixa(): ela já chama pararSomAtual() (que zera
        # `tocando`) quando a faixa termina, então checar statusEstaTocando() depois sempre
        # dava falso e esse ramo nunca era tomado (Status de áudio não avançava sozinho, e o
        # botão Pausar/Reproduzir ficava com o texto desatualizado ao terminar).
        let eraStatus = statusEstaTocando()
        if verificarFimDeFaixa():
          if eraStatus:
            avancarStatus()
            atualizarBotoesPlayerStatus()
          else: avancarFilaAudio()
      elif wParam == TIMER_ACEITE_ID:
        discard KillTimer(hwndMain, TIMER_ACEITE_ID)
        if telaAtual == tAviso and leitorDeTelaAtivo():
          falar("Termo de aceite. " & TEXTO_AVISO.replace("\r\n", " "))
      elif wParam == TIMER_AVISO_ID:
        discard KillTimer(hwndMain, TIMER_AVISO_ID)
        if telaAtual == tCarregando and not aguardandoConversas:
          falar("Aguarde.", false)
      elif wParam == TIMER_DISPOSITIVOS_ID:
        verificarDispositivosDesconectados()
      elif wParam == TIMER_AGENDADAS_ID:
        if telaAtual == tChat: enviarAgendadasVencidas()
      elif wParam == TIMER_TRANSC_OCIOSA_ID:
        verificarOciosidadeTranscricao()
      else:
        discard tratarTimerChat(wParam.int)   # pesquisa de conversas (espera de 0,6 s)
      return 0
    of WM_NOTIFY:
      if telaAtual == tChat and tratarNotifyChat(lParam): return 0
      return DefWindowProc(hwnd, msg, wParam, lParam)
    of WM_CTLCOLORSTATIC:
      return cast[LRESULT](tema.tratarCorControle(cast[HDC](wParam), deEdicao = false))
    of WM_CTLCOLOREDIT, WM_CTLCOLORLISTBOX:
      return cast[LRESULT](tema.tratarCorControle(cast[HDC](wParam), deEdicao = true))
    of WM_SETTINGCHANGE:
      tema.recarregarSeSistema(lParam)   # ignora trocas de configuração do Windows que não são de tema
      return 0
    of WM_WPP_EVENTO:
      var k = 0
      var s = ""
      while proximoEvento(k, s): tratarEvento(k, s)
      return 0
    of WM_LZ_ATUALIZACAO:
      var texto = ""
      var deveFalar = false
      while atualizadorapp.proximoProgresso(texto, deveFalar):
        if deveFalar: falar(texto, false)
      if atualizadorapp.consumirPedidoFechamento():
        ## A atualização já relançou uma nova instância confirmada: fecha esta (a antiga) de verdade
        ## (mesmo caminho do item de menu "Fechar") para não disputar a porta do servidor local.
        fecharPausando = true
        discard PostMessageW(hwnd, WM_CLOSE, 0, 0)
      return 0
    of WM_BANDEJA:
      case tratarBandeja(hwnd, lParam)
      of abAbrir:
        reaparecer()
        focarProgresso()
      of abFechar:
        fecharPausando = true         # igual ao item Fechar do menu: sai de vez e derruba o servidor
        if janelaProgressoAtiva(): pedirFecharProgresso()
        else: discard PostMessageW(hwnd, WM_CLOSE, 0, 0)
      of abNenhuma: discard
      return 0
    of WM_ABRIR_INSTANCIA:
      reaparecer()                    # o usuário abriu o programa de novo: mostra a cópia que já roda
      return 0
    of WM_MODELO_TRANSCRICAO:
      if wParam != 0:
        if transcricaoAtivaNasConfigs():
          falar("Componentes da transcrição prontos.", false)
      else:
        let detalhe = ultimoErroDownloadModelo()
        if not detalhe.toLowerAscii().contains("cancelado"):
          falar("Não foi possível baixar o componente de transcrição. Verifique sua conexão.", false)
      return 0
    of WM_TRANSCRICAO_MSG:
      tratarResultadosTranscricao()
      return 0
    of WM_COMMAND:
      let id = (wParam and 0xFFFF).int
      let code = ((wParam shr 16) and 0xFFFF).int
      if tratarComandoMenu(hwnd, id, hFontUI): return 0
      if telaAtual == tChat and tratarComandoChat(id, code):
        return 0
      case id
      of ID_BTN_NUMERO:
        enviarComando(CMD_CANCELAR)
        irParaNumero()
      of ID_BTN_QR_NUM:
        enviarComando(CMD_CANCELAR)
        limparQr()
        irParaNumero()
      of ID_BTN_QRCODE: iniciarQr(false)
      of ID_BTN_QR_NOVO: iniciarQr(true)
      of ID_BTN_GERAR: gerarCodigo()
      of ID_BTN_REPETIR:
        if codigoAtual.len > 0: falar(soletrar(codigoAtual))
      of ID_BTN_ACEITAR:
        try: writeFile(arquivoAceite(), "aceito")
        except Exception: discard
        iniciarServicos(true)
      of ID_BTN_VOLTAR:
        enviarComando(CMD_CANCELAR)
        voltarParaLogin("Cancelado.")
      else: discard
      return 0
    of WM_SIZE:
      var rc: RECT
      discard GetClientRect(hwnd, rc.addr)
      doLayout(rc.right.int, rc.bottom.int)
      return 0
    of 0x0218:   # WM_POWERBROADCAST: o Windows acordou de suspensão/hibernação
      if wParam == 0x07 or wParam == 0x12:   # PBT_APMRESUMESUSPEND / PBT_APMRESUMEAUTOMATIC
        notificarRetomada()
      return 1
    of WM_CLOSE:
      if not fechamentoConfirmado:
        # Alt+F4 / X com o WhatsApp conectado: não fecha, fica em segundo plano recebendo as mensagens
        # (a menos que o usuário tenha desligado "Minimizar para a bandeja" em Configurações > Geral).
        if config.minimizarBandejaAoFechar() and not fecharPausando and not trabalhoEmAndamento and
           telaAtual in {tChat, tSync} and ocultarJanela(hwnd):
          return 0
        if trabalhoEmAndamento:
          # Em vez de ignorar o Alt+F4 (a janela parecia travada), pergunta. "Não" é o botão padrão.
          let resp = MessageBoxW(hwnd,
            "A preparação do programa está em andamento.\n\nDeseja cancelar e fechar o programa? " &
            "Ela será retomada na próxima vez que você abrir.",
            "Preparando o programa", MB_YESNO or MB_ICONQUESTION or MB_DEFBUTTON2)
          if resp != IDYES:
            fecharPausando = false      # desistiu: o próximo fechamento volta a ser o comum
            return 0
          fechamentoConfirmado = true
          fecharProgresso()
          progressoVisivel = false
          cancelarOperacao(false)
        elif config.confirmarAntesSair():
          if MessageBoxW(hwnd, "Tem certeza que deseja sair do LiteZapp?", "Sair do LiteZapp",
                          MB_YESNO or MB_ICONQUESTION or MB_DEFBUTTON2) != IDYES:
            fecharPausando = false   # desistiu: o próximo Alt+F4/X volta a só minimizar para a bandeja
            return 0
      return DefWindowProc(hwnd, msg, wParam, lParam)
    of WM_DESTROY:
      fecharProgresso()
      progressoVisivel = false
      discard KillTimer(hwndMain, TIMER_AUDIO_ID)
      discard KillTimer(hwndMain, TIMER_DISPOSITIVOS_ID)
      discard KillTimer(hwndMain, TIMER_TRANSC_OCIOSA_ID)
      discard KillTimer(hwndMain, TIMER_AGENDADAS_ID)
      removerBandeja(hwnd)
      pararSons()
      encerrarMotorAudio()
      enviarComando(CMD_ENCERRAR, "1")   # WM_DESTROY so ocorre no fechamento real (Alt+F4 so oculta): sempre derruba o servidor
      PostQuitMessage(0)
      return 0
    else:
      return DefWindowProc(hwnd, msg, wParam, lParam)
  except Exception:
    registrarExcecao("Erro na janela principal")
    return DefWindowProc(hwnd, msg, wParam, lParam)

proc criarControles(hInst: HINSTANCE) =
  template btn(texto: string, id: int): HWND =
    CreateWindowW("BUTTON", texto, WS_CHILD or WS_TABSTOP or BS_PUSHBUTTON,
      0, 0, 0, 0, hwndMain, cast[HMENU](id), hInst, nil)
  template rotulo(texto: string): HWND =
    CreateWindowW("STATIC", texto, WS_CHILD or SS_LEFT, 0, 0, 0, 0, hwndMain, 0, hInst, nil)
  template campo(id: int, estilo: DWORD): HWND =
    CreateWindowExW(WS_EX_CLIENTEDGE, "EDIT", "", WS_CHILD or WS_TABSTOP or estilo,
      0, 0, 0, 0, hwndMain, cast[HMENU](id), hInst, nil)

  hwndLblStatus = rotulo("Escolha como conectar ao WhatsApp.")
  hwndBtnNum = btn("Conectar por número de telefone", ID_BTN_NUMERO)
  hwndBtnQr = btn("Conectar por QR Code", ID_BTN_QRCODE)

  hwndQrView = criarQrView(hwndMain, hInst)
  hwndBtnQrNovo = btn("Gerar novo QR Code", ID_BTN_QR_NOVO)
  hwndBtnQrNum = btn("Conectar por número", ID_BTN_QR_NUM)

  hwndLblNum = rotulo("Número de telefone")
  hwndEditNum = campo(ID_EDIT_NUM, ES_AUTOHSCROLL.DWORD)
  hwndBtnGerar = btn("Gerar código", ID_BTN_GERAR)
  hwndLblCod = rotulo("Código de pareamento")
  hwndEditCod = campo(ID_EDIT_COD, (ES_READONLY or ES_AUTOHSCROLL).DWORD)
  hwndBtnRepetir = btn("Repetir código", ID_BTN_REPETIR)
  hwndBtnVoltar = btn("Voltar", ID_BTN_VOLTAR)
  hwndLblAviso = rotulo("Termo de aceite")   # nome do campo abaixo (o leitor usa o rótulo anterior)
  hwndEditAviso = CreateWindowExW(WS_EX_CLIENTEDGE, "EDIT", "",
    WS_CHILD or WS_TABSTOP or WS_VSCROLL or ES_MULTILINE or ES_READONLY or ES_AUTOVSCROLL,
    0, 0, 0, 0, hwndMain, 0, hInst, nil)
  hwndBtnAceitar = btn("Aceitar", ID_BTN_ACEITAR)

  for h in [hwndLblStatus, hwndBtnNum, hwndBtnQr, hwndBtnQrNovo, hwndBtnQrNum, hwndLblNum,
            hwndEditNum, hwndBtnGerar, hwndLblCod, hwndEditCod, hwndBtnRepetir, hwndBtnVoltar, hwndLblAviso, hwndEditAviso, hwndBtnAceitar]:
    setFont(h, hFontUI)

  criarControlesChat(hwndMain, hInst, hFontUI)

  hwndProg = CreateWindowExW(0, "msctls_progress32", "Progresso da sincronização", WS_CHILD,
    0, 0, 0, 0, hwndMain, 0, hInst, nil)
  discard SendMessageW(hwndProg, 0x0406, 0, 100)             # PBM_SETRANGE32 0..100

proc main() =
  try:
    ## --pos-atualizacao: instalador.nim lança esta cópia nova enquanto a antiga ainda está viva
    ## (esperando a confirmação de que esta iniciou bem, para poder reverter se não iniciar). As
    ## duas coexistem de propósito por alguns segundos, então não trata como "outra cópia rodando".
    let lancadoPosAtualizacao = (paramCount() >= 1 and paramStr(1) == "--pos-atualizacao")
    if not instanciaUnica(esperandoAntigaEncerrar = lancadoPosAtualizacao): ExitProcess(0)
    inicializarVoz()
    if atualizadorapp.verificarRollbackPendente():
      falar("A atualização anterior não conseguiu iniciar; a versão anterior foi restaurada.")
      discard MessageBoxW(0,
        "A atualização do LitZap não conseguiu iniciar corretamente.\n\n" &
        "A versão anterior foi restaurada automaticamente. Você pode continuar usando o LitZap normalmente.",
        "Atualização revertida", MB_OK or MB_ICONINFORMATION)
    iniciarGdiplus()
    hFontUI = CreateFontW(-20, 0, 0, 0, FW_NORMAL, FALSE, FALSE, FALSE, DEFAULT_CHARSET,
      OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, DEFAULT_QUALITY, DEFAULT_PITCH or FF_SWISS, "Segoe UI")

    let hInst = GetModuleHandle(nil)
    var wc = WNDCLASSW(
      lpfnWndProc: WindowProc,
      hInstance: hInst,
      lpszClassName: "ZapAcessivelClass",
      hCursor: LoadCursor(0, IDC_ARROW),
      hbrBackground: cast[HBRUSH](COLOR_WINDOW + 1)
    )
    discard RegisterClassW(wc.addr)
    hwndMain = CreateWindowExW(0, "ZapAcessivelClass", "LiteZapp",
      WS_OVERLAPPEDWINDOW, CW_USEDEFAULT, CW_USEDEFAULT, 1000, 680, 0, 0, hInst, nil)
    tema.aplicarFundoJanela(hwndMain)
    criarControles(hInst)
    criarMenuPrincipal(hwndMain, hFontUI)
    discard registrarBandeja(hwndMain)
    carregarConfigSons()
    preaquecerMotorAudio()   # abre o dispositivo de áudio já na inicialização
    # Aplica os dispositivos escolhidos em Configurações > Dispositivos de Som (precisa vir depois
    # de preaquecerMotorAudio, que é quem cria o motor de reprodução).
    let dispSaida = config.dispositivoSaidaId()
    if dispSaida.len > 0 and not definirDispositivoSaida(dispSaida):
      config.definirDispositivoSaidaId("")   # não existe mais: não insiste nas próximas inicializações
    definirDispositivoEntrada(config.dispositivoEntradaId())
    discard SetTimer(hwndMain, TIMER_AUDIO_ID, 120, nil)
    discard SetTimer(hwndMain, TIMER_DISPOSITIVOS_ID, 5000, nil)
    discard SetTimer(hwndMain, TIMER_TRANSC_OCIOSA_ID, 30_000, nil)
    discard SetTimer(hwndMain, TIMER_AGENDADAS_ID, 15_000, nil)
    if transcricaoAtivaNasConfigs() and transcricaoUsaModeloLocal() and not temModeloTranscricao():
      discard garantirModeloTranscricao(hwndMain)

    definirJanela(hwndMain)
    discard ShowWindow(hwndMain, SW_SHOW)
    
    if fileExists(arquivoAceite()):
      iniciarServicos(false)
    else:
      setWinText(hwndEditAviso, TEXTO_AVISO)
      mostrarTela(tAviso, hwndEditAviso)
      discard SendMessageW(hwndEditAviso, EM_SETSEL, 0, 0)
      discard SetTimer(hwndMain, TIMER_ACEITE_ID, 700, nil)

    var msg: MSG
    while GetMessage(msg.addr, 0, 0, 0) > 0:
      try:
        let foco = GetFocus()
        if foco != 0 and foco != hwndMain and not janelaProgressoAtiva() and
           not configJanelaAberta() and not statusJanelaAberta() and IsWindowVisible(foco) != 0:
          ultimoControleFocado = foco
          if foco != ultimoFoco:
            ultimoFoco = foco
            if not leitorDeTelaAtivo():
              let d = descricaoFoco(foco)
              if d.len > 0: falar(d)

        if janelaProgressoAtiva():
          if msg.message in [WM_KEYDOWN.UINT, WM_SYSKEYDOWN.UINT, WM_CHAR.UINT] and
             msg.wParam in [VK_ESCAPE.WPARAM, VK_TAB.WPARAM]:
            focarProgresso()
            continue
          discard TranslateMessage(msg.addr)
          discard DispatchMessage(msg.addr)
          continue

        if msg.message == WM_KEYDOWN and msg.wParam == VK_F1:
          mostrarAjudaAtalhos(hwndMain)
          continue

        if ajudaAtalhosAberta():
          # A janela de atalhos é uma janela própria, independente da tela de chat: sem este
          # desvio, Esc era tratado pelos atalhos do chat (ex.: limpar pesquisa) e tirava o foco/
          # ativação da janela de atalhos sem fechá-la, deixando-a "morta" atrás da principal.
          if msg.message == WM_KEYDOWN and msg.wParam == VK_ESCAPE:
            fecharAjudaAtalhos()
          elif IsDialogMessage(hwndMain, msg.addr) == 0:
            discard TranslateMessage(msg.addr)
            discard DispatchMessage(msg.addr)
          continue

        if statusJanelaAberta():
          if not processarMensagemStatus(msg.addr):
            discard TranslateMessage(msg.addr)
            discard DispatchMessage(msg.addr)
          continue

        if telaAtual == tChat and tratarTeclaChat(msg, foco):
          continue

        if telaAtual == tAviso and msg.message == WM_KEYDOWN:
          if msg.wParam == VK_TAB:
            discard SetFocus(if foco == hwndBtnAceitar: hwndEditAviso else: hwndBtnAceitar)
            continue
          elif msg.wParam == VK_RETURN:
            if foco == hwndBtnAceitar: discard SendMessageW(hwndBtnAceitar, BM_CLICK, 0, 0)
            continue

        if msg.message == WM_KEYDOWN:
          if msg.wParam == VK_ESCAPE and atualizadorapp.atualizacaoEmAndamento():
            atualizadorapp.cancelarDownloadAtualizacao()
          if msg.wParam == VK_ESCAPE and (telaAtual == tQr or telaAtual == tNumero):
            enviarComando(CMD_CANCELAR)
            voltarParaLogin("Cancelado.")
            continue
          elif msg.wParam == VK_SPACE and foco == hwndEditNum and
               apenasDigitos(getWinText(hwndEditNum)).len >= 10:
            gerarCodigo()
            continue
          elif msg.wParam == VK_RETURN:
            for b in [hwndBtnNum, hwndBtnQr, hwndBtnVoltar, hwndBtnQrNovo, hwndBtnQrNum, hwndBtnGerar, hwndBtnRepetir, hwndBtnAceitar]:
              if foco == b:
                discard SendMessageW(foco, BM_CLICK, 0, 0)
                break
            if foco == hwndEditNum:
              gerarCodigo()
              continue

        if foco == hwndEditCod and msg.message == WM_KEYDOWN and
           msg.wParam in [VK_LEFT.WPARAM, VK_RIGHT.WPARAM, VK_HOME.WPARAM, VK_END.WPARAM]:
          if IsDialogMessage(hwndMain, msg.addr) == 0:
            discard TranslateMessage(msg.addr)
            discard DispatchMessage(msg.addr)
          if not leitorDeTelaAtivo():     # NVDA já lê a setas; só a voz SAPI precisa disto
            var ini, fim: DWORD
            discard SendMessageW(hwndEditCod, EM_GETSEL, cast[WPARAM](ini.addr), cast[LPARAM](fim.addr))
            let t = getWinText(hwndEditCod)
            if ini.int < t.len: falar(soletrar($t[ini.int]))
          continue

        if IsDialogMessage(hwndMain, msg.addr) == 0:
          discard TranslateMessage(msg.addr)
          discard DispatchMessage(msg.addr)

      except Exception:
        registrarExcecao("Erro no laço de mensagens")
    encerrarStatusPlayer()
    encerrarDownloadModelo()
    encerrarTranscricao()
    aguardarEncerramentoWpp(10.0)   # deixa o thread do WPPConnect fechar banco e servidor
    encerrarGdiplus()
  except Exception:
    registrarExcecao("Erro fatal na main")
  ExitProcess(0)

main()
