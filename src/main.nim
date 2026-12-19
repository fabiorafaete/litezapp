## LiteZapp — janela principal e telas de autenticação.
import pastadlls  # primeiro: registra bin/ para as DLLs carregadas na inicialização (OpenSSL)
import winim/lean
import std/[strutils, os]
import acessibilidade, winutil, qrview, wppapi, chatview, convregras, statusplayer, videoweb, audio, menuprincipal, segundoplano, sons, atalhos, configview, configuracoes, modelo_transcricao, transcricao, grupoacoes
import setaslistas
from janelachamada import ehJanelaDaChamada, traduzirTeclaChamada
import atualizadorapp
import dialogoatualizacao
import tema
from somdopc import pararSomPc
import config
import registro
import protocolowhatsapp
import linkswhatsapp
from criarlinkchamada import aoLinkChamada
from linkwhatsapp import aoLinkWhatsApp
import i18n
import emojis

const
  ID_BTN_NUMERO  = 101
  ID_BTN_QRCODE  = 102
  ID_BTN_VOLTAR  = 103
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

type
  Tela = enum tCarregando, tLogin, tQr, tNumero, tChat, tAviso, tSync

var
  hwndMain, hwndLblStatus: HWND
  hwndBtnNum, hwndBtnQr: HWND
  hwndQrView, hwndBtnQrNum: HWND
  hwndLblNum, hwndEditNum, hwndBtnGerar, hwndLblCod, hwndEditCod, hwndBtnRepetir, hwndBtnVoltar: HWND
  hFontUI: HFONT
  telaAtual = tLogin
  maximizadoPeloQr = false
  qrJaMostrado = false
  aguardandoFone = false
  codigoAtual = ""
  thrWpp: Thread[void]
  hwndLblAviso, hwndEditAviso, hwndBtnAceitar: HWND
  hwndProg: HWND               ## barra de progresso da sincronização inicial
  bootUltimaFala = 0           ## último marco (1, 5, 10, 20...) anunciado na sincronização inicial
  bootUltimoPct = 0
  progUltimoMarco = 0          ## idem, para o download em segundo plano ("Baixando conversas 40%")
  progUltimoPct = 0
  somCarregandoTocado = false
  somConversasTocado = false
  servicosIniciados = false
  ultimoControleFocado: HWND = 0
  ultimoFoco: HWND = 0
  offlineCache = false         ## conversas exibidas a partir da lista salva (ainda reconectando)
  aguardandoConversas = false  ## conectou, mas a lista de conversas ainda não chegou
  fechamentoConfirmado = false ## usuário já confirmou encerrar
  menuPrincipalAberto = false  ## menu nativo (Alt / menu do sistema) aberto no momento
  focoPendenteAposMenu = false ## troca de tela ocorreu com menu aberto: restaura foco ao fechar o menu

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
    mover(hwndQrView, 20, 80, w - 40, max(120, h - 160))
    let bw = (w - 40 - 12) div 2
    mover(hwndBtnQrNum, 20, h - 64, bw, 52)
    mover(hwndBtnVoltar, 20 + bw + 12, h - 64, bw, 52)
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
  let todos = @[hwndLblStatus, hwndBtnNum, hwndBtnQr, hwndQrView, hwndBtnQrNum,
                hwndLblNum, hwndEditNum, hwndBtnGerar, hwndLblCod, hwndEditCod, hwndBtnRepetir,
                hwndBtnVoltar, hwndLblAviso, hwndEditAviso, hwndBtnAceitar, hwndProg] & controlesChat()
  let ativos = case telaAtual
    of tCarregando: @[hwndLblStatus]
    of tSync: @[hwndLblStatus, hwndProg]
    of tLogin: @[hwndLblStatus, hwndBtnNum, hwndBtnQr]
    of tQr: @[hwndLblStatus, hwndQrView, hwndBtnQrNum, hwndBtnVoltar]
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

proc focoInicialConversas(): HWND =
  ## Ao entrar no aplicativo o foco vai direto para a lista de conversas, não para as guias e filtros.
  if hwndListConv != 0: hwndListConv else: hwndTabs

proc controlePadraoDaTela(): HWND =
  case telaAtual
  of tCarregando: hwndLblStatus
  of tSync: hwndProg
  of tLogin: hwndBtnNum
  of tQr: hwndBtnVoltar
  of tNumero: hwndEditNum
  of tChat:
    if chatAbertoId.len > 0: hwndEditMsg
    else: focoInicialConversas()
  of tAviso: hwndEditAviso

var linkPendente = ""   ## link do WhatsApp que abriu o programa (linha de comando ou outra cópia), ainda não aberto

proc linkDaLinhaDeComando(): string =
  ## "LiteZapp.exe whatsapp://chat/?code=..." (o Windows chama assim pelo protocolo) ou um link https do WhatsApp.
  for i in 1 .. paramCount():
    let p = paramStr(i).strip()
    if p.toLowerAscii().startsWith("whatsapp:") or lerLinkWhatsApp(p).tipo != lwNenhum: return p
  ""

proc abrirLinkPendente() =
  ## Só com a lista de conversas na tela e o WhatsApp conectado: a tela do link precisa do servidor.
  if linkPendente.len == 0 or telaAtual != tChat or offlineCache: return
  let link = linkPendente
  linkPendente = ""
  abrirLinkExterno(link)

proc darTeclasLogin() =
  ## Telas de entrada: Alt+letra nos botões, sem repetir as letras da barra de menus. O chat tem as suas.
  if telaAtual == tChat: return
  var reservadas: set[char]
  for c in t("MCJ", "MSH", "MAY"): reservadas.incl c
  darTeclas(hwndMain, reservadas)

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
  darTeclasLogin()
  doLayout(rc.right.int, rc.bottom.int)
  if menuPrincipalAberto or escondido:
    focoPendenteAposMenu = true
  else:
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

type
  EtapaJanela = enum ejNormal, ejSync, ejMidias

var etapaJanela = ejNormal

proc interromperEtapaJanela() =
  ## A conexão caiu ou a sessão acabou no meio da sincronização ou das mídias: o título volta ao normal,
  ## sem o som de conversas prontas (nada terminou).
  if etapaJanela == ejNormal: return
  etapaJanela = ejNormal
  setWinText(hwndMain, "LiteZapp")

proc voltarParaLogin(fala: string) =
  interromperEtapaJanela()
  somCarregandoTocado = false       # a próxima conta toca de novo os sons de carregar e de conversas prontas
  somConversasTocado = false
  bootUltimaFala = 0
  bootUltimoPct = 0
  progUltimoMarco = 0
  progUltimoPct = 0
  aguardandoFone = false
  offlineCache = false
  aguardandoConversas = false
  qrJaMostrado = false
  limparQr()
  setWinText(hwndLblStatus, t("Escolha como conectar ao WhatsApp.",
    "Choose how to connect to WhatsApp.",
    "Elige cómo conectarte a WhatsApp."))
  mostrarTela(tLogin, hwndBtnNum, fala)

proc iniciarQr(forcar: bool) =
  qrJaMostrado = false
  aguardandoFone = false
  limparQr()
  setWinText(hwndLblStatus, t("Solicitando o QR Code ao servidor. Aguarde.",
    "Requesting the QR code from the server. Please wait.",
    "Pidiendo el código QR al servidor. Espera."))
  mostrarTela(tQr, hwndBtnVoltar, t("Aguarde, gerando QR Code.", "Please wait, generating the QR code.", "Espera, generando el código QR."))
  enviarComando(CMD_QR, if forcar: "1" else: "")

proc irParaNumero() =
  aguardandoFone = false
  setWinText(hwndLblStatus, t("Conectar por número", "Connect with a number", "Conectar con número"))
  mostrarTela(tNumero, hwndEditNum, t("Digite seu telefone com código do país e DDD. Fora do Brasil, comece com +.",
    "Enter your phone number with country code and area code, starting with +.",
    "Escribe tu teléfono con código de país y área, empezando con +."))

proc gerarCodigo() =
  let digitado = getWinText(hwndEditNum).strip()
  var fone = apenasDigitos(digitado)
  if fone.len < 10:
    falar(t("Número incompleto.", "Incomplete number.", "Número incompleto."))
    discard SetFocus(hwndEditNum)
    return
  # Com "+" o número já vem com o código do país. Sem "+":
  # - 11 dígitos: celular brasileiro sem o 55 tem o 3º dígito 9 (DDD + 9); EUA/Canadá (1 + 10 dígitos)
  #   nunca têm 9 ali, porque nenhum código de área de lá tem 9 no meio.
  # - 10 dígitos: fixo brasileiro ou EUA sem o 1; decide pelo país do Windows.
  if not digitado.startsWith("+"):
    if fone.len == 11 and fone[2] == '9': fone = "55" & fone
    elif fone.len == 10 and windowsDoBrasil(): fone = "55" & fone
  aguardandoFone = true
  codigoAtual = ""
  setWinText(hwndEditCod, "")
  setWinText(hwndLblStatus, t("Gerando código...", "Generating code...", "Generando código..."))
  enviarComando(CMD_FONE, fone)

template TEXTO_AVISO: string =
  t("LiteZapp é uma alternativa ao WhatsApp oficial, feita para acessibilidade. " &
    "Não é o aplicativo oficial.\r\n\r\n" &
    "Ao aceitar, você confirma que está ciente disso e deseja continuar usando o aplicativo.\r\n\r\n" &
    "Pressione Tab e ative o botão Aceitar. Para recusar, feche a janela.",
    "LiteZapp is an accessible alternative to the official WhatsApp. " &
    "It is not the official app.\r\n\r\n" &
    "By accepting, you confirm that you understand this and want to keep using the app.\r\n\r\n" &
    "Press Tab and activate the Accept button. To decline, close the window.",
    "LiteZapp es una alternativa accesible al WhatsApp oficial. " &
    "No es la aplicación oficial.\r\n\r\n" &
    "Al aceptar, confirmas que lo sabes y quieres seguir usando la aplicación.\r\n\r\n" &
    "Pulsa Tab y activa el botón Aceptar. Para rechazar, cierra la ventana.")

proc arquivoAceite(): string = getAppDir() / "aceite.ok"

proc iniciarServicos(aposAceite: bool) =
  if servicosIniciados: return
  servicosIniciados = true
  setWinText(hwndLblStatus, if aposAceite:
    t("Preparando o LiteZapp. Aguarde...", "Preparing LiteZapp. Please wait...", "Preparando LiteZapp. Espera...")
    else: t("Aguarde, carregando...", "Please wait, loading...", "Espera, cargando..."))
  if aposAceite:
    mostrarTela(tCarregando, hwndLblStatus,
      t("Aceito. Preparando o LiteZapp. Aguarde.",
        "Accepted. Preparing LiteZapp. Please wait.",
        "Aceptado. Preparando LiteZapp. Espera."))
  else:
    mostrarTela(tCarregando, hwndLblStatus)
    discard SetTimer(hwndMain, TIMER_AVISO_ID, 700, nil)
  let cacheLocal = listaChatsLocal()     # conversas salvas aparecem na hora, sem esperar o servidor
  if cacheLocal.len > 0:
    preencherChats(cacheLocal, true)
    if chatIds.len > 0:
      offlineCache = true
      mostrarTela(tChat, focoInicialConversas())
  createThread(thrWpp, threadWpp)
  enviarComando(CMD_INICIAR)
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

proc aplicarEtapaJanela(etapa: EtapaJanela) =
  ## Título da janela (Insert+T) e anúncio da etapa. O som de carregamento toca uma vez ao entrar
  ## na sincronização; o de conversas prontas, uma vez ao voltar ao título normal depois disso.
  if etapaJanela == etapa: return
  etapaJanela = etapa
  let titulo = case etapa
    of ejSync: t("LiteZapp, Sincronizando conversas", "LiteZapp, Syncing chats", "LiteZapp, Sincronizando chats")
    of ejMidias: t("LiteZapp, baixando mídias", "LiteZapp, downloading media", "LiteZapp, descargando archivos")
    of ejNormal: "LiteZapp"
  setWinText(hwndMain, titulo)
  if etapa != ejNormal and janelaAtiva(): falar(titulo, false)
  if etapa == ejSync and not somCarregandoTocado:
    somCarregandoTocado = true
    tocarSom(sCarregando)
  elif etapa == ejNormal and somCarregandoTocado and not somConversasTocado:
    somConversasTocado = true
    tocarSom(sConversasProntas)

proc reaparecer() =
  ## Traz a janela de volta da bandeja. Atualiza a lista mesmo se a janela foi minimizada
  ## durante o carregamento/sincronização inicial e restaura o foco com segurança.
  let estavaEscondida = escondido
  mostrarJanela(hwndMain)
  if estavaEscondida and telaAtual in {tChat, tCarregando, tSync}:
    enviarComando(CMD_ATUALIZAR)
  if configJanelaAberta():
    focarConfig()
  elif telaAtual in {tCarregando, tSync} and bootUltimoPct > 0 and bootUltimoPct < 100:
    falar(t("Sincronizando conversas ", "Syncing chats ", "Sincronizando chats ") & $bootUltimoPct & "%", false)

template TEXTO_SYNC_PARCIAL: string =
  t("Não deu para sincronizar tudo agora. O restante continua em segundo plano.",
    "Couldn't sync everything now. The rest continues in the background.",
    "No se pudo sincronizar todo ahora. El resto sigue en segundo plano.")

proc onDownloadStage(payload: string) =
  ## History and automatic media download. Only the media queue changes the window title.
  ## Nothing is spoken outside the window, and then the milestone is not spent: the next one is announced on return.
  if telaAtual in {tLogin, tQr, tNumero}: return   # left over from a session that ended
  let fields = payload.split(SEP_CAMPO)
  if fields.len < 2: return
  let percent = try: parseInt(fields[1]) except ValueError: 0
  let stage = try: DownloadStage(parseInt(fields[0])) except ValueError, RangeDefect: return
  var text = ""
  case stage
  of dsMediaStarted:
    if config.baixarMidiasAuto(): aplicarEtapaJanela(ejMidias)
    return
  of dsMediaDone:
    if etapaJanela == ejMidias: aplicarEtapaJanela(ejNormal)
    return
  of dsChatsStarted:
    text = t("Baixando todas as conversas. Você pode continuar usando o aplicativo.",
             "Downloading all chats. You can keep using the app.",
             "Descargando todos los chats. Puedes seguir usando la aplicación.")
  of dsChatsDone:
    if etapaJanela != ejMidias: aplicarEtapaJanela(ejNormal)
    text = t("Download das conversas concluído.", "Chats downloaded.", "Descarga de los chats completada.")
  of dsChatsProgress:
    # Milestones: 1%, 2%, 3%, 4%, 5%, 10%... The core sends every new percentage.
    if not (janelaAtiva() and passouMarco(percent, progUltimoMarco, progUltimoPct)): return
    text = t("Baixando conversas ", "Downloading chats ", "Descargando chats ") & $percent & "%"
  if stage != dsChatsProgress:
    progUltimoMarco = 0
    progUltimoPct = 0
  if janelaAtiva(): falar(text, false)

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
  of EV_STATUS_PUBLICADO:
    aoResultadoPublicarStatus(s)
  of EV_STATUS_REMOVIDO:
    aoResultadoRemoverStatus(s)
  of EV_STATUS_VISTOS_LISTA:
    aoResultadoVistosStatus(s)
  of EV_STATUS_RESPOSTA:
    aoResultadoResponderStatus(s)
  of EV_STATUS_REACAO:
    aoResultadoReacaoStatus(s)
  of EV_MIDIA_ABERTA:
    aoMidiaPronta(s)
  of EV_ERRO:
    aoErroMidiaChat()
    if msgIdAguardandoDownload.len > 0:
      msgIdAguardandoDownload = ""
      pararReproducao()
      atualizarBotaoReproduzir()
    setWinText(hwndLblStatus, t("Erro: ", "Error: ", "Error: ") & s)
    if telaAtual == tSync:
      mostrarTela(tCarregando, hwndLblStatus)
    falar(t("Erro. ", "Error. ", "Error. ") & s)
  of EV_PRONTO:
    atualizadorapp.confirmarInicializacaoOk()
    if telaAtual in {tCarregando, tSync} or (telaAtual == tChat and offlineCache):
      if telaAtual == tChat: limparEstadoChat()
      voltarParaLogin(t("Autenticação necessária. Escolha como conectar ao WhatsApp.",
        "Sign-in required. Choose how to connect to WhatsApp.",
        "Hace falta iniciar sesión. Elige cómo conectarte a WhatsApp."))
      if escondido: reaparecer()      # precisa de login e ninguém está vendo a janela
  of EV_QR:
    if telaAtual == tNumero and not aguardandoFone: return
    if definirQrPng(s):
      let primeira = not qrJaMostrado
      if telaAtual != tQr: mostrarTela(tQr, hwndBtnVoltar)
      setWinText(hwndLblStatus, t("Aponte a câmera para a tela.", "Point the camera at the screen.", "Apunta la cámara a la pantalla."))
      qrJaMostrado = true
      if primeira:
        trazerParaFrente()
        falar(t("Aponte a câmera para a tela.", "Point the camera at the screen.", "Apunta la cámara a la pantalla."))   # renovação automática é silenciosa
  of EV_CODIGO:
    if telaAtual == tNumero:
      codigoAtual = s
      setWinText(hwndEditCod, s)
      setWinText(hwndLblStatus, t("Código: ", "Code: ", "Código: ") & s)
      discard SetFocus(hwndEditCod)
      discard SendMessageW(hwndEditCod, EM_SETSEL, 0, 0)   # setas começam no 1º caractere
      falar(t("Código: ", "Code: ", "Código: ") & soletrar(s))
  of EV_CONECTADO:
    aguardandoFone = false
    qrJaMostrado = false
    limparQr()
    offlineCache = false
    iniciarSincronizacaoStatusAoConectar()
    if linkPendente.len > 0: discard PostMessageW(hwndMain, WM_ABRIR_LINK, 0, 0)
    if telaAtual != tChat:
      chatsPrimeiraCarga = true
      aguardandoConversas = true
      bootUltimaFala = 0
      bootUltimoPct = 0

      # Evita o "desconhecido" do leitor de tela numa lista vazia: texto provisório até a lista chegar.
      listaConvProvisoria(t("Carregando...", "Loading...", "Cargando..."))

      setWinText(hwndLblStatus, t("Aguarde...", "Please wait...", "Espera..."))
      mostrarTela(tCarregando, hwndLblStatus, if s == "1": t("Conectado.", "Connected.", "Conectado.") else: "")
      aplicarEtapaJanela(ejSync)
    elif s == "1":
      falar(t("Conectado.", "Connected.", "Conectado."), false)   # lista salva já aberta
    if s == "1":
      retomarStatusSeAguardandoConexao()
  of EV_DESCONECTADO:
    limparEstadoChat()
    voltarParaLogin(s)
    if escondido: reaparecer()        # sessão perdida em segundo plano: traz a janela para entrar de novo
  of EV_CHATS:
    preencherChats(s)
    if linkPendente.len > 0: discard PostMessageW(hwndMain, WM_ABRIR_LINK, 0, 0)
    # Atualiza e transiciona a tela mesmo em segundo plano/menu aberto; o foco é restaurado ao reaparecer/sair do menu.
    if aguardandoConversas or telaAtual in {tCarregando, tSync}:
      aguardandoConversas = false
      mostrarTela(tChat, focoInicialConversas())
  of EV_CHATS_CACHE:
    if telaAtual in {tCarregando, tSync} and not aguardandoConversas:
      preencherChats(s, true)
      if chatIds.len > 0:
        offlineCache = true
        mostrarTela(tChat, focoInicialConversas())
  of EV_BUSCA: aoResultadoBusca(s)
  of EV_LIGACOES: aoMudarRegistroLigacoes()
  of EV_LINK_CHAMADA: aoLinkChamada(s)
  of EV_LINK_WHATSAPP: aoLinkWhatsApp(s)
  of EV_GRUPO_ENTRAR_LINK: aoGrupoEntrarLink(s)
  of EV_PROGRESSO:
    if telaAtual notin {tLogin, tQr, tNumero} and janelaAtiva(): falar(s, false)
  of EV_DOWNLOAD_STAGE: onDownloadStage(s)
  of EV_MSGS: preencherMsgs(s)
  of EV_REACAO_MSG: aoReacaoMsgAtualizada(s)
  of EV_BLOQUEADOS: definirBloqueados(s)
  of EV_LID_FONES: aoFonesDosLids(s)
  of EV_FIXADAS: aoFixadas(s)
  of EV_CANAIS: aoCanais(s)
  of EV_CANAL_ATUALIZACOES: aoCanalAtualizacoes(s)
  of EV_CANAL_ACAO: aoCanalAcao(s)
  of EV_ENQUETE: aoEnquete(s)
  of EV_ENQUETE_VOTO: aoVotoEnquete(s)
  of EV_SAIDA: aoSaida(s)
  of EV_MIDIA_PROG: aoProgressoMidia(s)
  of EV_FAVORITAS: aoFavoritas(s)
  of EV_PRESENCA: atualizarStatusContato(s)
  of EV_DIGITANDO: aoDigitando(s)
  of EV_MEUS_IDS: definirMeusContatos(s)
  of EV_CONTATOS_SALVOS: definirContatosSalvos(s)
  of EV_CONTATO_RESULTADO: aoResultadoContato(s)
  of EV_PARTICIPANTES_GRUPO: aoParticipantesGrupo(s)
  of EV_INFO_CONTATO: aoInfoContato(s)
  of EV_GRUPO_LINK: aoLinkGrupo(hwndMain, s)
  of EV_FOTO_PERFIL: aoFotoPerfil(hwndMain, s)
  of EV_BUSCA_CONVERSA: aoBuscaConversa(s)
  of EV_GRUPO_CRIADO: aoGrupoCriado(s)
  of EV_FIM_HISTORICO: aoFimHistorico(s)
  of EV_VOZ_RECEBIDA: aoVozRecebida(s)
  of EV_AUDIO_PRONTO:
    let f = s.split(SEP_CAMPO, 3)
    if f.len == 4:
      let msgId = f[0]
      let apenasCache = f[1] == "1"
      let caminho = f[3]
      aoAudioParaTranscricao(msgId, caminho)
      if not apenasCache and aoMidiaChatPronta(msgId, caminho):
        discard   # mensagem de áudio/vídeo: tocou na libmpv
      elif not apenasCache and msgId == msgIdAguardandoDownload:
        msgIdAguardandoDownload = ""
        var erro = ""
        if tocarArquivoLocal(caminho, msgId, erro):
          notificarAudioReproduzido(msgId)
          atualizarBotaoReproduzir()
          agendarPrefetchProximoFila()
        else:
          pararReproducao()
          atualizarBotaoReproduzir()
          falar(t("Erro ao reproduzir: ", "Playback error: ", "Error al reproducir: ") & erro)
  of EV_BOOT_PROGRESSO:
    let f = s.split(SEP_CAMPO, 1)
    if f.len == 2:
      let pct = try: parseInt(f[0]) except ValueError: 0
      # Só a tela de espera troca para a de progresso. Se a lista de conversas já está aberta, ela
      # continua utilizável e o progresso apenas é falado; em outras telas (login, QR) nem isso.
      if telaAtual notin {tCarregando, tSync, tChat}: return
      if telaAtual in {tCarregando, tSync}:
        # O foco fica na barra de progresso (controle de verdade, com nome e porcentagem), não no rótulo de
        # texto: num rótulo focado o leitor de tela dizia "desconhecido" logo depois de "Sincronizando".
        setWinText(hwndLblStatus, f[1])
        setWinText(hwndProg, f[1])
        discard SendMessageW(hwndProg, 0x0402, pct, 0)   # PBM_SETPOS antes de mostrar: nunca aparece vazia
      if telaAtual == tCarregando:
        mostrarTela(tSync, hwndProg, "")
      aplicarEtapaJanela(ejSync)
      if janelaAtiva() and passouMarco(pct, bootUltimaFala, bootUltimoPct):
        falar(f[1], false)
  of EV_BANDEJA:
    definirDicaBandeja(case s
                       of "2": t("liteZapp Conectado", "liteZapp Connected", "liteZapp Conectado")
                       of "1": t("liteZapp sincronizando as conversas", "liteZapp syncing chats", "liteZapp sincronizando los chats")
                       else: "liteZapp")
    # "2" = conectado, fora da sincronização inicial e da rajada offline. O histórico antigo
    # em segundo plano não segura o título.
    if s == "2" and etapaJanela == ejSync: aplicarEtapaJanela(ejNormal)
    elif s notin ["1", "2"]: interromperEtapaJanela()   # sem conexão nada está sendo baixado
  of EV_BOOT_FIM:
    bootUltimaFala = 0
    bootUltimoPct = 0
    if etapaJanela == ejSync: aplicarEtapaJanela(ejNormal)
    let ativa = janelaAtiva()
    if telaAtual == tSync:
      setWinText(hwndLblStatus, t("Conectado. Abrindo as conversas...",
        "Connected. Opening chats...", "Conectado. Abriendo los chats..."))
      mostrarTela(tCarregando, hwndLblStatus,
        (if not ativa: ""
         elif s == "1": t("Sincronização concluída. Abrindo as conversas.",
           "Sync finished. Opening chats.", "Sincronización terminada. Abriendo los chats.")
         else: TEXTO_SYNC_PARCIAL))
    elif telaAtual == tChat and s != "1" and ativa:
      falar(TEXTO_SYNC_PARCIAL, false)   # lista já aberta: só avisa que o resto continua em segundo plano
  of EV_NOVA:
    # chatId, grupo (1/0), nome da conversa, "remetente: texto"
    let f = s.split(SEP_CAMPO, 3)
    if f.len == 4:
      let emUso = janelaAtiva()
      if not conversaArquivada(f[0]) and deveNotificar(f[0], chatAbertoId, emUso):
        tocarSom(if f[1] == "1": sGrupo else: sMensagem)
        # Janela em uso: fala curta, como antes. Em outro programa ou na bandeja: notificação do Windows
        # (o leitor de tela lê sozinho), a menos que o usuário tenha desligado em Configurações > Geral.
        # Essa opção só controla a notificação visual do Windows — o aviso falado (acessibilidade)
        # sempre acontece quando ela não foi mostrada, desligada ou não.
        if emUso:
          falar(textoFalaAviso(f[2], f[3], f[1] == "1"), false)
        else:
          let mostrou = config.mostrarNotificacaoMensagem() and
                        mostrarAviso(f[2], corpoDoAviso(f[2], f[3], f[1] == "1"))
          if not mostrou:
            falar(textoFalaAviso(f[2], f[3], f[1] == "1"), false)
  of EV_APAGADO, EV_ACAO_OK: falar(s)   # resultado de apagar/reagir/editar/fixar/favoritar/salvar...
  of EV_ENVIADO: tocarSom(sEnviada)   # só chega aqui quando o servidor confirmou o envio (offline não emite)
  else: discard

proc descricaoFoco(h: HWND): string =
  if h == hwndListConv:
    let idx = SendMessageW(hwndListConv, LB_GETCURSEL, 0, 0).int
    if idx >= 0: listaTexto(hwndListConv, idx)
    else: t("Conversas", "Chats", "Chats")
  elif h == hwndListMsg:
    let idx = SendMessageW(hwndListMsg, LB_GETCURSEL, 0, 0).int
    if idx >= 0: listaTexto(hwndListMsg, idx)
    else: t("Histórico de mensagens", "Message history", "Historial de mensajes")
  elif h == hwndListFix: descricaoFixadas()
  elif h == hwndEditMsg: rotuloCampoMsg()
  elif h == hwndEditBusca: rotuloBuscaAtual()
  elif h == hwndTabs: nomeAbaAtual()
  elif ehBotaoFiltro(h): nomeFiltroAtual()
  elif h == hwndEditNum: t("Número de telefone", "Phone number", "Número de teléfono")
  elif h == hwndEditAviso: t("Termo de aceite. ", "Acceptance notice. ", "Término de aceptación. ") & getWinText(h)
  elif h == hwndEditCod: t("Código: ", "Code: ", "Código: ") & soletrar(getWinText(h))
  else: getWinText(h)

proc daJanelaPrincipal(h: HWND): bool =
  ## Controle da janela principal. A janela da chamada roda nesta mesma thread: o foco nela não pode ser
  ## lembrado aqui, senão voltar à janela principal devolveria o foco à chamada (e prenderia o usuário nela).
  h != 0 and h != hwndMain and IsChild(hwndMain, h) != 0

proc restaurarFocoGlobal() =
  var alvo = ultimoControleFocado
  if not daJanelaPrincipal(alvo) or IsWindowVisible(alvo) == 0 or IsWindowEnabled(alvo) == 0:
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
        if daJanelaPrincipal(f):
          ultimoControleFocado = f
        ultimoFoco = 0
      elif menuPrincipalAberto:
        focoPendenteAposMenu = true
      elif configJanelaAberta():
        focarConfig()
      else:
        restaurarFocoGlobal()
      return 0
    of 0x0211:   # WM_ENTERMENULOOP (tecla Alt, Barra de Menus ou Menu do Sistema)
      menuPrincipalAberto = true
      return 0
    of 0x0212:   # WM_EXITMENULOOP
      menuPrincipalAberto = false
      if focoPendenteAposMenu:
        focoPendenteAposMenu = false
        if not configJanelaAberta() and not escondido:
          restaurarFocoGlobal()
      return 0
    of WM_SETFOCUS:
      if menuPrincipalAberto:
        focoPendenteAposMenu = true
      elif configJanelaAberta(): focarConfig()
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
          falar(t("Termo de aceite. ", "Acceptance notice. ", "Término de aceptación. ") & TEXTO_AVISO.replace("\r\n", " "))
      elif wParam == TIMER_AVISO_ID:
        discard KillTimer(hwndMain, TIMER_AVISO_ID)
        if telaAtual == tCarregando and not aguardandoConversas:
          falar(t("Aguarde.", "Please wait.", "Espera."), false)
      elif wParam == TIMER_DISPOSITIVOS_ID:
        verificarDispositivosDesconectados()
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
    of WM_MIDIA_CHAT:
      aoEventoMidiaChat()
      return 0
    of WM_VIDEO_WEB:
      aoEventoVideoWeb()
      return 0
    of WM_TITULO_VIDEO:
      aoTituloVideo()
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
      of abFechar:
        fecharPausando = true         # igual ao item Fechar do menu: sai de vez e derruba o servidor
        discard PostMessageW(hwnd, WM_CLOSE, 0, 0)
      of abNenhuma: discard
      return 0
    of WM_ABRIR_INSTANCIA:
      reaparecer()                    # o usuário abriu o programa de novo: mostra a cópia que já roda
      return 0
    of WM_COPYDATA:
      # Outra cópia aberta por um link "whatsapp:" (site do convite, outro programa) manda o link para esta.
      let cds = cast[ptr COPYDATASTRUCT](lParam)
      if cds != nil and cds.dwData == ULONG_PTR(COPIA_LINK) and cds.cbData > 0 and cds.cbData < 4096:
        var link = newString(cds.cbData.int)
        copyMem(link[0].addr, cds.lpData, cds.cbData.int)
        linkPendente = link
        reaparecer()
        discard PostMessageW(hwnd, WM_ABRIR_LINK, 0, 0)   # abre depois de responder à outra cópia
        return 1
    of WM_ABRIR_LINK:
      abrirLinkPendente()
      return 0
    of WM_HOTKEY:
      if atalhoMostrarDisparado(wParam.int):
        let emSync = telaAtual in {tCarregando, tSync} and bootUltimoPct > 0 and bootUltimoPct < 100
        reaparecer()
        if not emSync and not configJanelaAberta() and telaAtual == tChat:
          prepararLeituraNaoLidas()
      return 0
    of WM_ANUNCIO_LISTA:
      concluirAnuncioLista()
      return 0
    of WM_CARGA_HISTORICO:
      carregarHistoricoLocal()
      return 0
    of WM_MODELO_TRANSCRICAO:
      if wParam != 0:
        if transcricaoAtivaNasConfigs():
          falar(t("Componentes da transcrição prontos.",
            "Transcription components are ready.", "Los componentes de transcripción están listos."), false)
      else:
        let detalhe = ultimoErroDownloadModelo()
        if not detalhe.toLowerAscii().contains("cancelado"):
          falar(t("Não foi possível baixar o componente de transcrição. Verifique sua conexão.",
            "Couldn't download the transcription component. Check your connection.",
            "No se pudo descargar el componente de transcripción. Revisa tu conexión."), false)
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
      of ID_BTN_GERAR: gerarCodigo()
      of ID_BTN_REPETIR:
        if codigoAtual.len > 0: falar(soletrar(codigoAtual))
      of ID_BTN_ACEITAR:
        try: writeFile(arquivoAceite(), "aceito")
        except Exception: discard
        aplicarEtapaJanela(ejSync)
        iniciarServicos(true)
      of ID_BTN_VOLTAR:
        enviarComando(CMD_CANCELAR)
        voltarParaLogin(t("Cancelado.", "Cancelled.", "Cancelado."))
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
    of 0x0011:   # WM_QUERYENDSESSION: o Windows vai desligar/reiniciar/sair da conta
      return 1   # permite; o fechamento seguro acontece em WM_ENDSESSION
    of 0x0016:   # WM_ENDSESSION: sem isto o processo é morto sem gravar o que o WhatsApp já entregou
      if wParam != 0:
        removerBandeja(hwnd)
        pararSons()
        enviarComando(CMD_ENCERRAR, "1")
        aguardarEncerramentoWpp(4.5)   # o Windows dá ~5 s antes de encerrar à força
      return 0
    of WM_CLOSE:
      if not fechamentoConfirmado:
        # Alt+F4 / X com o WhatsApp conectado: não fecha, fica em segundo plano recebendo as mensagens
        # (a menos que o usuário tenha desligado "Minimizar para a bandeja" em Configurações > Geral).
        if config.minimizarBandejaAoFechar() and not fecharPausando and
           telaAtual in {tChat, tSync} and ocultarJanela(hwnd):
          pararMidiaChat()   # janela fechada (foi para a bandeja): a mensagem de áudio/vídeo para e libera a libmpv
          return 0
        if config.confirmarAntesSair():
          if MessageBoxW(hwnd,
              t("Tem certeza que deseja sair do LiteZapp?",
                "Are you sure you want to leave LiteZapp?",
                "¿Seguro que quieres salir de LiteZapp?"),
              t("Sair do LiteZapp", "Leave LiteZapp", "Salir de LiteZapp"),
              MB_YESNO or MB_ICONQUESTION or MB_DEFBUTTON2) != IDYES:
            fecharPausando = false   # desistiu: o próximo Alt+F4/X volta a só minimizar para a bandeja
            return 0
      return DefWindowProc(hwnd, msg, wParam, lParam)
    of WM_DESTROY:
      discard KillTimer(hwndMain, TIMER_AUDIO_ID)
      discard KillTimer(hwndMain, TIMER_DISPOSITIVOS_ID)
      discard KillTimer(hwndMain, TIMER_TRANSC_OCIOSA_ID)
      removerBandeja(hwnd)
      pararMidiaChat()
      pararSons()
      pararSomPc()                       # captura do som do PC (se houver ligação compartilhando) antes da DLL parar
      encerrarMotorAudio()
      enviarComando(CMD_ENCERRAR, "1")   # WM_DESTROY so ocorre no fechamento real (Alt+F4 so oculta): sempre derruba o servidor
      PostQuitMessage(0)
      return 0
    else:
      return DefWindowProc(hwnd, msg, wParam, lParam)
  except Exception:
    registrarExcecao("Erro na janela principal")
    return DefWindowProc(hwnd, msg, wParam, lParam)

proc aplicarTextosLogin() =
  if hwndBtnNum == 0: return
  if telaAtual == tLogin:
    setWinText(hwndLblStatus, t("Escolha como conectar ao WhatsApp.",
      "Choose how to connect to WhatsApp.",
      "Elige cómo conectarte a WhatsApp."))
  setWinText(hwndBtnNum, t("Conectar por número de telefone", "Connect with a phone number", "Conectar con número de teléfono"))
  setWinText(hwndBtnQr, t("Conectar por QR Code", "Connect with QR code", "Conectar con código QR"))
  setWinText(hwndBtnQrNum, t("Conectar por número", "Connect with a number", "Conectar con número"))
  setWinText(hwndLblNum, t("Número de telefone", "Phone number", "Número de teléfono"))
  setWinText(hwndBtnGerar, t("Gerar código", "Generate code", "Generar código"))
  setWinText(hwndLblCod, t("Código de pareamento", "Pairing code", "Código de vinculación"))
  setWinText(hwndBtnRepetir, t("Repetir código", "Repeat code", "Repetir código"))
  setWinText(hwndBtnVoltar, t("Voltar", "Back", "Volver"))
  setWinText(hwndLblAviso, t("Termo de aceite", "Acceptance notice", "Término de aceptación"))
  setWinText(hwndBtnAceitar, t("Aceitar", "Accept", "Aceptar"))
  darTeclasLogin()
  if hwndProg != 0:
    setWinText(hwndProg, t("Progresso da sincronização", "Sync progress", "Progreso de la sincronización"))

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

  for h in [hwndLblStatus, hwndBtnNum, hwndBtnQr, hwndBtnQrNum, hwndLblNum,
            hwndEditNum, hwndBtnGerar, hwndLblCod, hwndEditCod, hwndBtnRepetir, hwndBtnVoltar, hwndLblAviso, hwndEditAviso, hwndBtnAceitar]:
    setFont(h, hFontUI)
  aplicarTextosLogin()

  criarControlesChat(hwndMain, hInst, hFontUI)
  aplicarTextosChat()

  hwndProg = CreateWindowExW(0, "msctls_progress32",
    t("Progresso da sincronização", "Sync progress", "Progreso de la sincronización"), WS_CHILD,
    0, 0, 0, 0, hwndMain, 0, hInst, nil)
  discard SendMessageW(hwndProg, 0x0406, 0, 100)             # PBM_SETRANGE32 0..100

aoMudarIdioma(aplicarTextosLogin)

proc main() =
  garantirPastaDlls()
  try:
    ## --pos-atualizacao: instalador.nim lança esta cópia nova enquanto a antiga ainda está viva
    ## (esperando a confirmação de que esta iniciou bem, para poder reverter se não iniciar). As
    ## duas coexistem de propósito por alguns segundos, então não trata como "outra cópia rodando".
    let lancadoPosAtualizacao = (paramCount() >= 1 and paramStr(1) == "--pos-atualizacao")
    linkPendente = linkDaLinhaDeComando()
    if not instanciaUnica(esperandoAntigaEncerrar = lancadoPosAtualizacao, link = linkPendente): ExitProcess(0)
    let protocolo = registrarProtocoloWhatsApp()
    if protocolo.len > 0: escreverLog("LINKS whatsapp: " & protocolo)
    semEstrangulamentoEmSegundoPlano()   # na bandeja, eventos e toque de ligação sem atraso do Windows
    inicializarVoz()
    carregarConfig()
    if atualizadorapp.verificarRollbackPendente():
      falar(t("A atualização anterior não conseguiu iniciar; a versão anterior foi restaurada.",
        "The previous update couldn't start; the earlier version was restored.",
        "La actualización anterior no pudo iniciar; se restauró la versión anterior."))
      discard MessageBoxW(0,
        t("A atualização do LitZap não conseguiu iniciar corretamente.\n\n" &
          "A versão anterior foi restaurada automaticamente. Você pode continuar usando o LitZap normalmente.",
          "The LitZap update couldn't start correctly.\n\n" &
          "The earlier version was restored automatically. You can keep using LitZap as usual.",
          "La actualización de LitZap no pudo iniciar bien.\n\n" &
          "La versión anterior se restauró sola. Puedes seguir usando LitZap con normalidad."),
        t("Atualização revertida", "Update rolled back", "Actualización revertida"),
        MB_OK or MB_ICONINFORMATION)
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
    let atalhoMostrar = config.atalhoMostrar()
    if not aplicarAtalhoMostrar(atalhoMostrar.mods, atalhoMostrar.tecla):
      escreverLog("ATALHO: a combinação para mostrar a janela já está em uso por outro programa")
    carregarConfigSons()
    definirIdiomaEmojis(codigoIdioma())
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
    discard adotarModeloJaBaixado()
    if transcricaoAtivaNasConfigs() and not transcricaoOnlineEscolhida() and not temModeloTranscricao():
      discard garantirModeloTranscricao(hwndMain)

    definirJanela(hwndMain)
    discard ShowWindow(hwndMain, SW_SHOW)
    
    if fileExists(arquivoAceite()):
      aplicarEtapaJanela(ejSync)
      iniciarServicos(false)
    else:
      setWinText(hwndEditAviso, TEXTO_AVISO)
      mostrarTela(tAviso, hwndEditAviso)
      discard SendMessageW(hwndEditAviso, EM_SETSEL, 0, 0)
      discard SetTimer(hwndMain, TIMER_ACEITE_ID, 700, nil)

    instalarBloqueioSetasListas()   # listas: só cima e baixo
    var msg: MSG
    while GetMessage(msg.addr, 0, 0, 0) > 0:
      try:
        traduzirShiftF10(msg)          # Shift+F10 = tecla Aplicação em todo o programa
        let foco = GetFocus()
        if foco != 0 and foco != hwndMain and
           not configJanelaAberta() and not statusJanelaAberta() and IsWindowVisible(foco) != 0:
          if daJanelaPrincipal(foco): ultimoControleFocado = foco
          if foco != ultimoFoco:
            ultimoFoco = foco
            if not leitorDeTelaAtivo():
              let d = descricaoFoco(foco)
              if d.len > 0: falar(d)

        if msg.message == WM_KEYDOWN and msg.wParam == VK_F1:
          mostrarAjudaAtalhos(hwndMain)
          continue

        if msg.message == WM_KEYDOWN and (msg.lParam and (1 shl 30)) == 0 and GetActiveWindow() == hwndMain:
          let ctrlOn = (GetKeyState(VK_CONTROL) and 0x8000) != 0
          let altOn = (GetKeyState(VK_MENU) and 0x8000) != 0
          let shiftOn = (GetKeyState(VK_SHIFT) and 0x8000) != 0
          if msg.wParam == 0xBC.WPARAM and ctrlOn and not altOn and not shiftOn:   # Ctrl+, (vírgula)
            configuracoes.abrirConfiguracoes(hwndMain, hFontUI)
            continue
          if msg.wParam == ord('N').WPARAM and ctrlOn and not altOn and not shiftOn and telaAtual == tChat:
            abrirNovaConversa()
            continue

        if ajudaAtalhosAberta():
          # A janela de atalhos é uma janela própria, independente da tela de chat: sem este
          # desvio, Esc era tratado pelos atalhos do chat (ex.: limpar pesquisa) e tirava o foco/
          # ativação da janela de atalhos sem fechá-la, deixando-a "morta" atrás da principal.
          if msg.message == WM_KEYDOWN and msg.wParam == VK_ESCAPE:
            fecharAjudaAtalhos()
          elif not tratarTeclaAjuda(msg.addr) and IsDialogMessage(hwndMain, msg.addr) == 0:
            discard TranslateMessage(msg.addr)
            discard DispatchMessage(msg.addr)
          continue

        if statusJanelaAberta():
          if not processarMensagemStatus(msg.addr):
            discard TranslateMessage(msg.addr)
            discard DispatchMessage(msg.addr)
          continue

        if ehJanelaDaChamada(msg.hwnd):          # a janela da chamada trata as próprias teclas
          traduzirTeclaChamada(msg)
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
            voltarParaLogin(t("Cancelado.", "Cancelled.", "Cancelado."))
            continue
          elif msg.wParam == VK_SPACE and foco == hwndEditNum and
               apenasDigitos(getWinText(hwndEditNum)).len >= 10:
            gerarCodigo()
            continue
          elif msg.wParam == VK_RETURN:
            for b in [hwndBtnNum, hwndBtnQr, hwndBtnVoltar, hwndBtnQrNum, hwndBtnGerar, hwndBtnRepetir, hwndBtnAceitar]:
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
          if not leitorDeTelaAtivo():     # com leitor, a seta já é lida por ele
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
    encerrarVideoWeb()
    encerrarDownloadModelo()
    encerrarTranscricao()
    aguardarEncerramentoWpp(10.0)   # deixa o thread do backend fechar banco e sessão Neonize
    encerrarGdiplus()
  except Exception:
    registrarExcecao("Erro fatal na main")
  ExitProcess(0)

main()
