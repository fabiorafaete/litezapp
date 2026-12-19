## LiteZapp — janela "Configurações", aberta pelo menu principal.
##
## Classe própria, loop de mensagens próprio (mesmo padrão de ui/dialogoatualizacao.nim), com uma
## faixa de abas (SysTabControl32, mesmo padrão de ui/chatview.nim). Cada aba guarda seus próprios
## controles em `paginas[i]`; trocar de aba só mostra/esconde esse grupo. A janela tem tamanho fixo
## (sem WS_THICKFRAME), então o layout é calculado uma única vez, na criação.
import winim/lean
import winutil
import tema
import config
import segundoplano
import i18n
import emojis
import autostart
import acessibilidade
import sons
import audio
import midia
import atualizadorapp
import versao
import configview
from convmenu import EscolhaLimparTodas, perguntarLimparTodas
from convregras import limparTodasConversas
from attachment_rules import formatFileSize

const
  CLASSE = "LitZapConfiguracoesClass"
  ID_TAB = 1
  LARGURA = 640
  LARGURA_QUADRO = LARGURA - 32   ## quadros dos grupos, de margem a margem
  ALTURA_RODAPE = 44   ## faixa fixa no fim da janela com os botões OK/Cancelar, fora das abas
  ALTURA = 620 + ALTURA_RODAPE
  N_ABAS = 7
  ABA_GERAL = 0
  ABA_SONS = 1
  ABA_DISPOSITIVOS = 2
  ABA_MIDIA = 3
  ABA_REPRODUCAO = 4
  ABA_TRANSCRICAO = 5
  ABA_SOBRE = 6
  # Mensagens do controle de abas (SysTabControl32) — mesmos valores de ui/chatview.nim, repetidos
  # aqui para não criar uma dependência entre os dois módulos.
  TABM_INSERIR = 0x133E   # TCM_INSERTITEMW
  TABM_LER_SEL = 0x130B   # TCM_GETCURSEL
  TABM_DEF_SEL = 0x130C   # TCM_SETCURSEL
  TABN_MUDOU   = -551'i32 # TCN_SELCHANGE
  # Mensagens e estilos do controle de trackbar (msctls_trackbar32) — winim/lean não expõe commctrl.nim,
  # mesma razão de ui/chatview.nim redeclarar as constantes da aba em vez de importá-las.
  TBS_HORZ      = 0x0
  TBS_AUTOTICKS = 0x1
  TBM_GETPOS    = WM_USER
  TBM_SETPOS    = WM_USER + 5
  TBM_SETRANGE  = WM_USER + 6
  # Controles da aba Geral
  ID_CB_IDIOMA        = 200
  ID_CHK_AUTOSTART    = 201
  ID_CHK_MINIMIZAR    = 202
  ID_CHK_CONFIRMAR    = 203
  ID_CB_TEMA          = 204
  ID_CHK_AUTO_UPDATE  = 205
  ID_CHK_NOTIFICACAO  = 206
  ID_BTN_RESTAURAR    = 207
  ID_EDIT_ATALHO      = 208
  ID_BTN_DEFINIR_ATALHO = 209
  ID_BTN_LIMPAR_ATALHO  = 210
  MOD_ALT_MOSTRAR = 0x0001
  MOD_CTRL_MOSTRAR = 0x0002
  MOD_SHIFT_MOSTRAR = 0x0004
  MOD_WIN_MOSTRAR = 0x0008
  IDIOMAS_TEXTO = ["Português", "English", "Español"]   # i18n-ok: idiomas pelo nome nativo
  # Controles da aba Sons do Aplicativo
  ID_TRACK_VOL_GERAL   = 300
  ID_TRACK_VOL_LIGACAO = 301
  ID_LISTA_SONS        = 340   ## lista única com os sons: setas navega e toca cada um; Tab sai dela
  ID_CHK_SOM_SEL       = 341   ## ativa/desativa o som atualmente selecionado na lista
  ID_CB_ARQUIVO_SEL    = 342   ## combo com os arquivos do som selecionado — fica escondido; só aparece
                                ## (já aberto) quando o botão "Alterar som" é acionado
  ID_BTN_ALTERAR_SOM   = 343   ## abre o combo acima para trocar o arquivo do som selecionado na lista

  # Controles da aba Dispositivos de Som
  ID_CB_SAIDA           = 400
  ID_CB_ENTRADA         = 401
  ID_BTN_ATUALIZAR_DISP = 402
  ID_BTN_TESTAR_MIC     = 403
  ID_PROGRESS_MIC       = 404

  TIMER_MEDIDOR_MIC_ID  = 9101
  TIMER_FALA_MIC_ID     = 9102   ## anúncio periódico por voz do nível do microfone (barra sozinha
                                 ## não serve para quem não vê a tela — AGENTS.md secão 2)
  # Mensagens do controle de barra de progresso (msctls_progress32) — mesma razão das constantes
  # de trackbar acima: winim/lean não expõe commctrl.nim.
  PBM_SETRANGE = WM_USER + 1
  PBM_SETPOS   = WM_USER + 2
  # Controles da aba Armazenamento de mídia
  ID_BTN_ABRIR_PASTA_MIDIA = 500
  ID_BTN_LIMPAR_MIDIA      = 501
  ID_CHK_BAIXAR_MIDIAS     = 502   ## desmarcado por padrão: mídia só baixa quando o usuário abre
  ID_BTN_LIMPAR_TODAS      = 503   ## t("Limpar todas as conversas", "Clear all chats", "Vaciar todos los chats"): age na hora, não espera o OK
  # Controles da aba Reprodução
  ID_CHK_VIDEO_LINK        = 550   ## desmarcado por padrão: vídeo de link tocado dentro da conversa
  # Controles da aba Transcrições (as escolhas ficam em ui/configview.nim)
  ID_CHK_TRANSCREVER   = 800
  ID_CB_TRANS_MOTOR    = 801
  ID_CB_TRANS_QUALID   = 802   ## no computador; ocupa o mesmo lugar da chave (só um aparece)
  ID_BTN_TRANS_CHAVE   = 803   ## online
  ID_CB_TRANS_IDIOMA   = 804
  ID_CB_TRANS_AUTO     = 805   ## mensagem de voz que chega é transcrita sozinha: não, individuais, grupos ou as duas
  # Controles da aba Sobre
  ID_BTN_VERIFICAR_AGORA = 600
  ID_BTN_DEV_BASE        = 610   ## + índice em DESENVOLVEDORES
  DESENVOLVEDORES = [
    ("Fábio Rafaete", "https://github.com/fabiorafaete"),
    ("Paulo Santesso", "https://github.com/paulosantesso1"),
    ("Martim", "https://github.com/martimpcctrl"),
    ("Eduardo Ferreira", "https://github.com/Ed-Fe")]
  # Rodapé (fora das abas, sempre visível)
  ID_BTN_OK        = 700
  ID_BTN_CANCELAR  = 701
  LARGURA_BOTAO_RODAPE = 90

type
  ItemAba = object   # TCITEMW
    mask: UINT
    dwState: DWORD
    dwStateMask: DWORD
    pszText: pointer
    cchTextMax: int32
    iImage: int32
    lParam: LPARAM

proc initCommonControls() {.stdcall, dynlib: "comctl32", importc: "InitCommonControls".}
# Mesma razão da nota em utils/segundoplano.nim: declarado aqui para não depender do módulo
# shellapi completo do winim só por isto.
proc shellExecuteW(hwnd: HWND, operacao, arquivo, parametros, pasta: LPCWSTR, show: cint): HINSTANCE
  {.stdcall, dynlib: "shell32", importc: "ShellExecuteW".}

var
  classeRegistrada = false
  hwndCfg: HWND = 0
  hwndTabs: HWND = 0
  paginas: array[N_ABAS, seq[HWND]]
  # Controles da aba Geral (guardados à parte para ler/ajustar o estado deles)
  hwndCbIdioma, hwndChkAutostart, hwndChkMinimizar, hwndChkConfirmar: HWND
  hwndCbTema, hwndChkAutoUpdate, hwndChkNotificacao, hwndBtnRestaurar: HWND
  hwndLblIdioma, hwndLblTema, hwndLblAtalho, hwndEditAtalho: HWND
  hwndBtnDefinirAtalho, hwndBtnLimparAtalho: HWND
  capturandoAtalho = false
  # Controles da aba Sons do Aplicativo
  hwndTrackVolGeral, hwndTrackVolLigacao: HWND
  hwndListaSons: HWND                   ## lista única dos 7 sons: setas navega e toca
  hwndChkSomSel, hwndCbArquivoSel: HWND ## painel lateral: ativo/arquivo do som selecionado na lista
  hwndBtnAlterarSom: HWND
  hwndLblVolGeral, hwndLblVolLigacao, hwndLblListaSons: HWND               ## abre hwndCbArquivoSel (escondido) para trocar o arquivo
  arquivosDoComboSel: seq[string]       ## combo atual -> nome do arquivo (índice 0 = padrão); só vale
                                         ## enquanto o som selecionado continuar sendo o mesmo
  # Controles da aba Dispositivos de Som
  hwndCbSaida, hwndCbEntrada, hwndBtnAtualizarDisp, hwndBtnTestarMic, hwndProgressMic: HWND
  hwndLblSaida, hwndLblEntrada: HWND
  dispositivosSaidaCombo, dispositivosEntradaCombo: seq[string]   ## índice 0 = "" (padrão)
  testandoMic = false
  silenciarListaSons = false
  # Rodapé
  hwndBtnOk, hwndBtnCancelar: HWND
  hwndChkVideoLink: HWND
  hwndChkBaixarMidias, hwndLblMidia, hwndEditMidia, hwndLblVersao, hwndLblSobre: HWND
  hwndBtnDev: array[4, HWND]
  # Controles da aba Transcrições
  hwndChkTranscrever, hwndCbTransMotor, hwndCbTransQualid, hwndBtnTransChave, hwndCbTransIdioma: HWND
  hwndLblTransMotor, hwndLblTransQualid, hwndLblTransIdioma: HWND
  hwndLblTransAuto, hwndCbTransAuto: HWND
  qualidadePendente = false   ## qualidade trocada e o download ainda não pedido (pede ao sair da caixa)
  autoAoEntrar = -1           ## "Transcrever automaticamente" quando o foco entrou na caixa (o aviso compara com ela)

type
  GrupoCfg = enum   ## quadros das abas: o leitor de tela diz o nome do quadro ao entrar nos controles dele
    gcAparencia, gcInicio, gcAvisos, gcAtalho, gcVolumes, gcSons, gcDispositivos, gcTesteMic,
    gcPastaMidia, gcLimpeza, gcTranscricao, gcCreditos

var hwndGrupo: array[GrupoCfg, HWND]

type
  SnapshotConfig = object
    idioma: config.Idioma
    autostart, minimizar, confirmar, autoUpdate, notificacao, baixarMidias, videoLink: bool
    tema: config.Tema
    dispositivoSaida, dispositivoEntrada: string
    volumeGeral, volumeLigacao: int
    atalhoMods, atalhoTecla: int
    somAtivo: array[Som, bool]
    comboIdxSom: array[Som, int]   ## índice no combo de arquivo (0 = padrão); só usado se trocável

var snapshotAbertura: SnapshotConfig

proc atualizarCampoAtalho()

proc nomesAbas(): array[N_ABAS, string] =
  [t("Geral", "General", "General"),
   t("Sons do Aplicativo", "App sounds", "Sonidos de la app"),
   t("Dispositivos de Som", "Sound devices", "Dispositivos de sonido"),
   t("Armazenamento de mídia", "Media storage", "Almacenamiento"),
   t("Reprodução", "Playback", "Reproducción"),
   t("Transcrições", "Transcripts", "Transcripciones"),
   t("Sobre", "About", "Acerca de")]

proc nomeGrupo(g: GrupoCfg): string =
  case g
  of gcAparencia: t("Idioma e aparência", "Language and appearance", "Idioma y apariencia")
  of gcInicio: t("Abrir e fechar o programa", "Opening and closing the program", "Abrir y cerrar el programa")
  of gcAvisos: t("Avisos e atualizações", "Notices and updates", "Avisos y actualizaciones")
  of gcAtalho: t("Atalho para mostrar a janela", "Shortcut to show the window", "Atajo para mostrar la ventana")
  of gcVolumes: t("Volumes", "Volumes", "Volúmenes")
  of gcSons: t("Sons do programa", "Program sounds", "Sonidos del programa")
  of gcDispositivos: t("Dispositivos", "Devices", "Dispositivos")
  of gcTesteMic: t("Teste do microfone", "Microphone test", "Prueba del micrófono")
  of gcPastaMidia: t("Pasta das mídias", "Media folder", "Carpeta de archivos")
  of gcLimpeza: t("Limpeza", "Cleanup", "Limpieza")
  of gcTranscricao: t("Como transcrever", "How to transcribe", "Cómo transcribir")
  of gcCreditos: t("Desenvolvido por", "Developed by", "Desarrollado por")

proc nomesTemas(): array[3, string] =
  [t("Claro", "Light", "Claro"),
   t("Escuro", "Dark", "Oscuro"),
   t("Seguir o sistema", "Match the system", "Seguir el sistema")]

proc nomesSons(): array[Som, string] =
  [t("Mensagem", "Message", "Mensaje"),
   t("Grupo", "Group", "Grupo"),
   t("Ligação recebida", "Incoming call", "Llamada entrante"),
   t("Mensagem enviada", "Message sent", "Mensaje enviado"),
   t("Início da gravação", "Recording started", "Inicio de la grabación"),
   t("Envio da gravação", "Recording sent", "Envío de la grabación"),
   t("Nova mensagem na conversa aberta", "New message in the open chat", "Mensaje nuevo en el chat abierto"),
   t("Chamando (ligação feita)", "Calling (outgoing call)", "Llamando (llamada hecha)"),
   t("Ligação encerrada", "Call ended", "Llamada finalizada"),
   t("Carregando conversas", "Loading chats", "Cargando chats"),
   t("Conversas carregadas", "Chats loaded", "Chats cargados"),
   t("Próximo áudio", "Next voice message", "Siguiente audio"),
   t("Fim dos áudios", "End of voice messages", "Fin de los audios"),
   t("Microfone desligado na ligação", "Microphone muted in call", "Micrófono silenciado en la llamada"),
   t("Microfone ligado na ligação", "Microphone unmuted in call", "Micrófono activado en la llamada"),
   t("Ligação atendida", "Call answered", "Llamada contestada"),
   t("Ninguém atendeu", "No answer", "Nadie contestó"),
   t("Conexão fraca na ligação", "Weak connection in call", "Conexión débil en la llamada"),
   t("Alguém entrou na ligação", "Someone joined the call", "Alguien entró en la llamada"),
   t("Alguém saiu da ligação", "Someone left the call", "Alguien salió de la llamada"),
   t("Ligação de grupo recebida", "Incoming group call", "Llamada de grupo entrante"),
   t("Gravação descartada", "Recording discarded", "Grabación descartada"),
   t("Gravação parada para ouvir", "Recording stopped to review", "Grabación detenida para escuchar")]

proc textoArquivoPadrao(): string =
  t("(arquivo padrão)", "(default file)", "(archivo predeterminado)")

proc textoDispPadrao(): string =
  t("(padrão do sistema)", "(system default)", "(predeterminado del sistema)")

proc encherCombo(cb: HWND, itens: openArray[string], sel: int) =
  if cb == 0: return
  discard SendMessageW(cb, CB_RESETCONTENT, 0, 0)
  for item in itens:
    var w = utf8ToWchar(item)
    discard SendMessageW(cb, CB_ADDSTRING, 0, cast[LPARAM](w[0].addr))
  discard SendMessageW(cb, CB_SETCURSEL, max(0, sel).WPARAM, 0)

proc textoSobre(): string
proc textoCampoAtalho(): string

proc aplicarTextosConfiguracoes() =
  if hwndCfg == 0: return
  setWinText(hwndCfg, t("Configurações", "Settings", "Ajustes"))
  let abas = nomesAbas()
  for i, nome in abas:
    var w = utf8ToWchar(nome)
    var item: ItemAba
    item.mask = 0x0001
    item.pszText = cast[pointer](w[0].addr)
    discard SendMessageW(hwndTabs, 0x133F, i.WPARAM, cast[LPARAM](item.addr))
  for g in GrupoCfg:
    if hwndGrupo[g] != 0: setWinText(hwndGrupo[g], nomeGrupo(g))
  if hwndLblIdioma != 0: setWinText(hwndLblIdioma, t("Idioma", "Language", "Idioma"))
  if hwndChkAutostart != 0: setWinText(hwndChkAutostart, t("Abrir o LiteZapp ao iniciar o Windows", "Open LiteZapp when Windows starts", "Abrir LiteZapp al iniciar Windows"))
  if hwndChkMinimizar != 0: setWinText(hwndChkMinimizar, t("Minimizar para a bandeja ao fechar", "Minimize to the tray when closing", "Minimizar a la bandeja al cerrar"))
  if hwndChkConfirmar != 0: setWinText(hwndChkConfirmar, t("Confirmar antes de sair do LiteZapp", "Confirm before leaving LiteZapp", "Confirmar antes de salir de LiteZapp"))
  if hwndLblTema != 0: setWinText(hwndLblTema, t("Tema", "Theme", "Tema"))
  if hwndCbTema != 0: encherCombo(hwndCbTema, nomesTemas(), config.tema().ord)
  if hwndChkAutoUpdate != 0: setWinText(hwndChkAutoUpdate, t("Verificar atualizações automaticamente", "Check for updates automatically", "Buscar actualizaciones automáticamente"))
  if hwndChkNotificacao != 0: setWinText(hwndChkNotificacao, t("Mostrar notificação ao receber mensagem", "Show a notification when a message arrives", "Mostrar una notificación al recibir un mensaje"))
  if hwndBtnRestaurar != 0: setWinText(hwndBtnRestaurar, t("Restaurar padrões", "Restore defaults", "Restaurar valores"))
  if hwndLblAtalho != 0: setWinText(hwndLblAtalho, t("Atalho atual", "Current shortcut", "Atajo actual"))
  if hwndEditAtalho != 0: setWinText(hwndEditAtalho, textoCampoAtalho())
  if hwndBtnDefinirAtalho != 0: setWinText(hwndBtnDefinirAtalho, t("Definir atalho", "Set shortcut", "Definir atajo"))
  if hwndBtnLimparAtalho != 0: setWinText(hwndBtnLimparAtalho, t("Limpar atalho", "Clear shortcut", "Quitar atajo"))
  atualizarCampoAtalho()
  if hwndLblVolGeral != 0: setWinText(hwndLblVolGeral, t("Volume geral", "Overall volume", "Volumen general"))
  if hwndLblVolLigacao != 0: setWinText(hwndLblVolLigacao, t("Volume do toque de ligação", "Ringtone volume", "Volumen del tono de llamada"))
  if hwndLblListaSons != 0: setWinText(hwndLblListaSons, t("Sons (setas para ouvir cada um)", "Sounds (arrows to hear each one)", "Sonidos (flechas para oír cada uno)"))
  if hwndListaSons != 0:
    let sel = SendMessageW(hwndListaSons, LB_GETCURSEL, 0, 0).int
    silenciarListaSons = true
    discard SendMessageW(hwndListaSons, LB_RESETCONTENT, 0, 0)
    for nome in nomesSons():
      var w = utf8ToWchar(nome)
      discard SendMessageW(hwndListaSons, LB_ADDSTRING, 0, cast[LPARAM](w[0].addr))
    discard SendMessageW(hwndListaSons, LB_SETCURSEL, max(0, sel).WPARAM, 0)
    silenciarListaSons = false
  if hwndChkSomSel != 0: setWinText(hwndChkSomSel, t("Som ativado", "Sound on", "Sonido activado"))
  if hwndBtnAlterarSom != 0: setWinText(hwndBtnAlterarSom, t("Alterar som", "Change sound", "Cambiar sonido"))
  if hwndLblSaida != 0: setWinText(hwndLblSaida, t("Dispositivo de saída", "Output device", "Dispositivo de salida"))
  if hwndLblEntrada != 0: setWinText(hwndLblEntrada, t("Dispositivo de entrada (microfone)", "Input device (microphone)", "Dispositivo de entrada (micrófono)"))
  if hwndBtnAtualizarDisp != 0: setWinText(hwndBtnAtualizarDisp, t("Atualizar dispositivos", "Refresh devices", "Actualizar dispositivos"))
  if hwndBtnTestarMic != 0: setWinText(hwndBtnTestarMic, t("Testar microfone", "Test microphone", "Probar micrófono"))
  if hwndChkBaixarMidias != 0: setWinText(hwndChkBaixarMidias, t("Baixar mídias automaticamente", "Download media automatically", "Descargar archivos automáticamente"))
  if hwndChkVideoLink != 0: setWinText(hwndChkVideoLink, t("Tentar reproduzir vídeos pelo link (YouTube, TikTok e outros)", "Try to play videos from links (YouTube, TikTok, and others)", "Intentar reproducir videos desde el enlace (YouTube, TikTok y otros)"))
  if hwndLblMidia != 0: setWinText(hwndLblMidia, t(
    "Onde ficam as mídias baixadas do WhatsApp",
    "Where media downloaded from WhatsApp is kept",
    "Dónde se guardan los archivos descargados de WhatsApp"))
  let btnAbrir = GetDlgItem(hwndCfg, ID_BTN_ABRIR_PASTA_MIDIA)
  if btnAbrir != 0: setWinText(btnAbrir, t("Abrir pasta", "Open folder", "Abrir carpeta"))
  let btnLimpar = GetDlgItem(hwndCfg, ID_BTN_LIMPAR_MIDIA)
  if btnLimpar != 0: setWinText(btnLimpar, t("Limpar mídia baixada", "Clear downloaded media", "Borrar archivos descargados"))
  let btnLimparTodas = GetDlgItem(hwndCfg, ID_BTN_LIMPAR_TODAS)
  if btnLimparTodas != 0:
    setWinText(btnLimparTodas, t("Limpar todas as conversas", "Clear all chats", "Vaciar todos los chats"))
  if hwndChkTranscrever != 0:
    setWinText(hwndChkTranscrever, t("Transcrever mensagens de voz", "Transcribe voice messages", "Transcribir mensajes de voz"))
    setWinText(hwndLblTransMotor, t("Onde transcrever", "Where to transcribe", "Dónde transcribir"))
    setWinText(hwndLblTransQualid, t("Qualidade no computador", "On-computer quality", "Calidad en el equipo"))
    setWinText(hwndLblTransIdioma, t("Idioma da maioria das mensagens que você recebe",
      "Language of most messages you receive", "Idioma de la mayoría de los mensajes que recibes"))
    encherCombo(hwndCbTransMotor, nomesMotorTranscricao(), indiceMotorTranscricao())
    encherCombo(hwndCbTransQualid, nomesQualidadeTranscricao(), indiceQualidadeTranscricao())
    encherCombo(hwndCbTransIdioma, nomesIdiomaTranscricao(), indiceIdiomaTranscricao())
    setWinText(hwndBtnTransChave, textoTranscricaoChave())
    setWinText(hwndLblTransAuto, t("Transcrever automaticamente todas as mensagens de voz",
      "Automatically transcribe all voice messages",
      "Transcribir automáticamente todos los mensajes de voz"))
    encherCombo(hwndCbTransAuto, nomesTranscreverSozinho(), indiceTranscreverSozinho())
  if hwndLblVersao != 0: setWinText(hwndLblVersao, t("LiteZapp versão ", "LiteZapp version ", "LiteZapp versión ") & VERSAO_APP)
  if hwndLblSobre != 0: setWinText(hwndLblSobre, textoSobre())
  let btnVer = GetDlgItem(hwndCfg, ID_BTN_VERIFICAR_AGORA)
  if btnVer != 0: setWinText(btnVer, t("Verificar atualizações agora", "Check for updates now", "Buscar actualizaciones ahora"))
  for i, dev in DESENVOLVEDORES:
    if hwndBtnDev[i] != 0:
      setWinText(hwndBtnDev[i], dev[0] & t(" — abrir GitHub", " — open GitHub", " — abrir GitHub"))
  if hwndBtnOk != 0: setWinText(hwndBtnOk, "OK")
  if hwndBtnCancelar != 0: setWinText(hwndBtnCancelar, t("Cancelar", "Cancel", "Cancelar"))
  if hwndCbArquivoSel != 0: definirNomeAcessivel(hwndCbArquivoSel, t("Arquivo do som", "Sound file", "Archivo del sonido"))
  darTeclas(hwndCfg)

proc centralizar(hwnd, hOwner: HWND, w, h: int) =
  var rc: RECT
  if hOwner != 0 and GetWindowRect(hOwner, rc.addr) != 0:
    let cx = (rc.left + rc.right) div 2
    let cy = (rc.top + rc.bottom) div 2
    discard SetWindowPos(hwnd, 0, (cx - w div 2).int32, (cy - h div 2).int32,
                          w.int32, h.int32, SWP_NOZORDER)
  else:
    discard SetWindowPos(hwnd, 0, 200, 200, w.int32, h.int32, SWP_NOZORDER)

proc mostrarBotoesTranscricao(abaVisivel: bool) =
  ## Com a caixa "Transcrever" desmarcada, só ela aparece. Marcada, aparecem as escolhas;
  ## Qualidade (no computador) e Chave (online) ficam no mesmo lugar: só um aparece, conforme onde transcrever.
  if hwndCbTransQualid == 0: return
  let ligada = abaVisivel and transcricaoLigada()
  let vis: int32 = if ligada: SW_SHOW else: SW_HIDE
  for h in [hwndGrupo[gcTranscricao], hwndLblTransMotor, hwndCbTransMotor, hwndLblTransIdioma, hwndCbTransIdioma,
            hwndLblTransAuto, hwndCbTransAuto]:
    discard ShowWindow(h, vis)
  let online = transcricaoOnline()
  let noPc: int32 = if ligada and not online: SW_SHOW else: SW_HIDE
  discard ShowWindow(hwndLblTransQualid, noPc)
  discard ShowWindow(hwndCbTransQualid, noPc)
  discard ShowWindow(hwndBtnTransChave, if ligada and online: SW_SHOW else: SW_HIDE)
  if abaVisivel: darTeclas(hwndCfg)

proc mostrarAba(indice: int) =
  for i, pagina in paginas:
    let visivel = i == indice
    for h in pagina:
      discard ShowWindow(h, if visivel: SW_SHOW else: SW_HIDE)
  mostrarBotoesTranscricao(indice == ABA_TRANSCRICAO)
  if indice != ABA_SONS: sons.pararPrevia()
  if indice != ABA_SONS and hwndCbArquivoSel != 0:
    discard ShowWindow(hwndCbArquivoSel, SW_HIDE)   # fora de `paginas`: "Alterar som" é quem o mostra
  darTeclas(hwndCfg)   # Alt+letra de cada controle da aba

proc avancarAba(passo: int) =
  ## Ctrl+Tab (passo 1) e Ctrl+Shift+Tab (passo -1) trocam a categoria sem depender das setas.
  if hwndTabs == 0: return
  let atual = SendMessageW(hwndTabs, TABM_LER_SEL, 0, 0).int
  let prox = (atual + passo + N_ABAS) mod N_ABAS
  let jaNaFaixa = GetFocus() == hwndTabs
  discard SendMessageW(hwndTabs, TABM_DEF_SEL, prox.WPARAM, 0)
  mostrarAba(prox)
  # Com leitor, o foco na faixa faz o NVDA ou o JAWS dizerem o nome. A voz do app só entra se o foco já estava lá.
  if not jaNaFaixa: discard SetFocus(hwndTabs)
  if not leitorDeTelaAtivo() or jaNaFaixa: falar(nomesAbas()[prox] & ".")

const
  ALTURA_FAIXA_ABAS = 28   ## a faixa de abas é só uma tira fina no topo (mesma ideia de ui/chatview.nim);
  Y_CONTEUDO = 8 + ALTURA_FAIXA_ABAS + 8   ## o conteúdo de cada aba começa abaixo dela, sem sobrepor

proc layout(hwnd: HWND) =
  var rc: RECT
  discard GetClientRect(hwnd, rc.addr)
  let w = (rc.right - rc.left).int
  let h = (rc.bottom - rc.top).int
  discard SetWindowPos(hwndTabs, 0, 8, 8, (w - 16).int32, ALTURA_FAIXA_ABAS.int32, SWP_NOZORDER)
  # Rodapé: sempre no fim da janela, fora das abas (criado antes do primeiro WM_SIZE, ver criarControles).
  if hwndBtnOk != 0:
    let yBotoes = h - ALTURA_RODAPE + 8
    discard SetWindowPos(hwndBtnCancelar, 0, (w - 16 - LARGURA_BOTAO_RODAPE).int32, yBotoes.int32,
      LARGURA_BOTAO_RODAPE.int32, 28, SWP_NOZORDER)
    discard SetWindowPos(hwndBtnOk, 0,
      (w - 16 - LARGURA_BOTAO_RODAPE * 2 - 12).int32, yBotoes.int32,
      LARGURA_BOTAO_RODAPE.int32, 28, SWP_NOZORDER)

proc marcarCheckbox(hwnd: HWND, marcado: bool) =
  discard SendMessageW(hwnd, BM_SETCHECK, (if marcado: BST_CHECKED else: 0).WPARAM, 0)

proc checkboxMarcado(hwnd: HWND): bool =
  SendMessageW(hwnd, BM_GETCHECK, 0, 0) == BST_CHECKED

proc nomeTeclaVirtual(vk: int): string =
  var scan = MapVirtualKeyW(vk.UINT, 0).int32   # MAPVK_VK_TO_VSC
  if vk in [VK_LEFT, VK_RIGHT, VK_UP, VK_DOWN, VK_INSERT, VK_DELETE, VK_HOME, VK_END,
            VK_PRIOR, VK_NEXT, VK_DIVIDE, VK_NUMLOCK]:
    scan = scan or (1'i32 shl 24)
  var buf: array[64, uint16]
  let n = GetKeyNameTextW(scan shl 16, addr buf[0], buf.len.int32)
  if n <= 0: return "VK" & $vk
  wcharToUtf8(addr buf[0], n)

proc textoAtalhoMostrar(mods, tecla: int): string =
  if tecla <= 0:
    return t("Nenhum", "None", "Ninguno")
  var partes: seq[string] = @[]
  if (mods and MOD_CTRL_MOSTRAR) != 0: partes.add "Ctrl"
  if (mods and MOD_ALT_MOSTRAR) != 0: partes.add "Alt"
  if (mods and MOD_SHIFT_MOSTRAR) != 0: partes.add "Shift"
  if (mods and MOD_WIN_MOSTRAR) != 0: partes.add "Win"
  partes.add nomeTeclaVirtual(tecla)
  result = partes[0]
  for i in 1 ..< partes.len: result.add "+" & partes[i]

proc textoCampoAtalho(): string =
  if capturandoAtalho:
    return t("Pressione as teclas do atalho. Esc cancela.",
             "Press the shortcut keys. Esc cancels.",
             "Pulse las teclas del atajo. Esc cancela.")
  let at = config.atalhoMostrar()
  textoAtalhoMostrar(at.mods, at.tecla)   # o que é vem do quadro e do rótulo

proc atualizarCampoAtalho() =
  if hwndEditAtalho != 0: setWinText(hwndEditAtalho, textoCampoAtalho())

proc modsAtalhoAgora(): int =
  if (GetKeyState(VK_CONTROL) and 0x8000) != 0: result = result or MOD_CTRL_MOSTRAR
  if (GetKeyState(VK_MENU) and 0x8000) != 0: result = result or MOD_ALT_MOSTRAR
  if (GetKeyState(VK_SHIFT) and 0x8000) != 0: result = result or MOD_SHIFT_MOSTRAR
  if (GetKeyState(VK_LWIN) and 0x8000) != 0 or (GetKeyState(VK_RWIN) and 0x8000) != 0:
    result = result or MOD_WIN_MOSTRAR

proc gravarAtalhoMostrar(mods, tecla: int) =
  let anterior = config.atalhoMostrar()
  config.definirAtalhoMostrar(mods, tecla)
  if aplicarAtalhoMostrar(mods, tecla):
    atualizarCampoAtalho()
    if tecla <= 0:
      falar(t("Atalho removido.", "Shortcut cleared.", "Atajo quitado."))
    else:
      falar(t("Atalho definido: ", "Shortcut set: ", "Atajo definido: ") & textoAtalhoMostrar(mods, tecla) & ".")
    return
  config.definirAtalhoMostrar(anterior.mods, anterior.tecla)
  discard aplicarAtalhoMostrar(anterior.mods, anterior.tecla)
  atualizarCampoAtalho()
  falar(t("Essa combinação já está em uso. O atalho anterior foi mantido.",
          "That combination is already in use. The previous shortcut was kept.",
          "Esa combinación ya está en uso. Se mantuvo el atajo anterior."))

proc teclaEhModificador(vk: int): bool =
  vk in [VK_SHIFT, VK_LSHIFT, VK_RSHIFT, VK_CONTROL, VK_LCONTROL, VK_RCONTROL,
         VK_MENU, VK_LMENU, VK_RMENU, VK_LWIN, VK_RWIN]

proc consumirTeclaAtalho(msg: MSG): bool =
  ## true = a mensagem foi do modo "definir atalho" e não segue para o diálogo.
  if not capturandoAtalho: return false
  if msg.message notin [WM_KEYDOWN.UINT, WM_SYSKEYDOWN.UINT]: return false
  if (msg.lParam and (1 shl 30)) != 0: return true
  let vk = msg.wParam.int
  if teclaEhModificador(vk): return true
  if vk == VK_ESCAPE.int:
    capturandoAtalho = false
    atualizarCampoAtalho()
    falar(t("Cancelado.", "Cancelled.", "Cancelado."))
    return true
  if vk == VK_TAB.int: return true
  let mods = modsAtalhoAgora()
  let ehFuncao = vk >= VK_F1.int and vk <= VK_F24.int
  if mods == 0 and not ehFuncao:
    falar(t("Use Ctrl, Alt, Shift ou a tecla Windows junto com outra tecla. Teclas de função podem ir sozinhas.",
            "Use Ctrl, Alt, Shift or the Windows key with another key. Function keys can be used alone.",
            "Use Ctrl, Alt, Shift o la tecla Windows junto con otra tecla. Las teclas de función pueden ir solas."))
    return true
  capturandoAtalho = false
  gravarAtalhoMostrar(mods, vk)
  true

proc recarregarControlesGeral() =
  ## Lê o estado atual (config.cfg + registro do Windows) e reflete nos controles — usado ao abrir
  ## a janela e depois de t("Restaurar padrões", "Restore defaults", "Restaurar valores").
  discard SendMessageW(hwndCbIdioma, CB_SETCURSEL, config.idioma().ord.WPARAM, 0)
  marcarCheckbox(hwndChkAutostart, autostart.autostartAtivo())
  marcarCheckbox(hwndChkMinimizar, config.minimizarBandejaAoFechar())
  marcarCheckbox(hwndChkConfirmar, config.confirmarAntesSair())
  discard SendMessageW(hwndCbTema, CB_SETCURSEL, config.tema().ord.WPARAM, 0)
  marcarCheckbox(hwndChkAutoUpdate, config.verificarAtualizacoesAuto())
  marcarCheckbox(hwndChkNotificacao, config.mostrarNotificacaoMensagem())
  if not capturandoAtalho:
    atualizarCampoAtalho()
    let at = config.atalhoMostrar()
    if not aplicarAtalhoMostrar(at.mods, at.tecla):
      falar(t("Essa combinação já está em uso por outro programa.",
              "That combination is already in use by another program.",
              "Esa combinación ya está en uso por otro programa."))

proc somSelecionado(): Som =
  ## Som da linha atualmente selecionada na lista (nunca -1: a lista sempre tem seleção após criada).
  let i = SendMessageW(hwndListaSons, LB_GETCURSEL, 0, 0).int
  Som(max(0, min(Som.high.ord, i)))

proc atualizarPainelSomSelecionado() =
  ## Reflete na checkbox lateral e no combo escondido (hwndCbArquivoSel) o som atualmente selecionado
  ## na lista — chamado sempre que a seleção muda, para o painel nunca mostrar o estado do som errado.
  let s = somSelecionado()
  marcarCheckbox(hwndChkSomSel, sons.somAtivo(s))
  let trocavel = sons.somEhTrocavel(s)
  if trocavel:
    let arquivos = sons.listarArquivosSons()
    arquivosDoComboSel = @[""] & arquivos   # índice 0 = "" (volta ao arquivo padrão)
    discard SendMessageW(hwndCbArquivoSel, CB_RESETCONTENT, 0, 0)
    for item in @[textoArquivoPadrao()] & arquivos:
      var w = utf8ToWchar(item)
      discard SendMessageW(hwndCbArquivoSel, CB_ADDSTRING, 0, cast[LPARAM](w[0].addr))
    let arquivoAtual = sons.arquivoDoSom(s)
    var idx = 0
    for i, nome in arquivosDoComboSel:
      if i > 0 and nome == arquivoAtual: idx = i
    discard SendMessageW(hwndCbArquivoSel, CB_SETCURSEL, idx.WPARAM, 0)
  else:
    arquivosDoComboSel = @[]
    discard SendMessageW(hwndCbArquivoSel, CB_RESETCONTENT, 0, 0)
  discard EnableWindow(hwndBtnAlterarSom, if trocavel: TRUE else: FALSE)

proc recarregarControlesSons() =
  discard SendMessageW(hwndTrackVolGeral, TBM_SETPOS, 1.WPARAM, sons.volumeSons().LPARAM)
  discard SendMessageW(hwndTrackVolLigacao, TBM_SETPOS, 1.WPARAM, sons.volumeLigacao().LPARAM)
  if SendMessageW(hwndListaSons, LB_GETCURSEL, 0, 0).int < 0:
    discard SendMessageW(hwndListaSons, LB_SETCURSEL, 0.WPARAM, 0)
  atualizarPainelSomSelecionado()

proc tratarComandoSons(id, code: int) =
  case id
  of ID_LISTA_SONS:
    # LBN_SELCHANGE: usuário moveu a seleção com as setas (ou clicou) — toca o som na hora.
    if code == LBN_SELCHANGE:
      if silenciarListaSons: return
      let i = SendMessageW(hwndListaSons, LB_GETCURSEL, 0, 0).int
      if i >= 0:
        atualizarPainelSomSelecionado()
        sons.tocarPrevia(Som(i))   # corta a prévia anterior
  of ID_CHK_SOM_SEL:
    if code == BN_CLICKED:
      sons.definirAtivo(somSelecionado(), checkboxMarcado(hwndChkSomSel))
      if not checkboxMarcado(hwndChkSomSel): sons.pararPrevia()
  of ID_BTN_ALTERAR_SOM:
    # Tab a partir da lista chega aqui. O combo de arquivos fica escondido o resto do tempo; o botão
    # só o mostra e já abre o menu, para o usuário escolher na hora sem precisar de mais um Tab.
    if code == BN_CLICKED:
      if sons.somEhTrocavel(somSelecionado()):
        discard ShowWindow(hwndCbArquivoSel, SW_SHOW)
        discard SetFocus(hwndCbArquivoSel)
        discard SendMessageW(hwndCbArquivoSel, CB_SHOWDROPDOWN, TRUE.WPARAM, 0)
      else:
        falar(t("Esse som é do próprio aplicativo e não pode ser trocado.", "This sound belongs to the app and can't be changed.", "Este sonido es propio de la aplicación y no se puede cambiar."))
  of ID_CB_ARQUIVO_SEL:
    if code == CBN_SELCHANGE:
      let i = SendMessageW(hwndCbArquivoSel, CB_GETCURSEL, 0, 0).int
      if i >= 0 and i < arquivosDoComboSel.len:
        discard sons.definirSom(somSelecionado(), arquivosDoComboSel[i])   # índice 0 = volta ao padrão
    elif code == CBN_CLOSEUP:
      # Dropdown fechado (com ou sem escolha nova): esconde o combo de novo e devolve o foco ao botão,
      # assim ele só aparece durante a escolha, igual um menu.
      discard ShowWindow(hwndCbArquivoSel, SW_HIDE)
      discard SetFocus(hwndBtnAlterarSom)
  else: discard

proc nomesComTextoPadrao(nomes: seq[string]): seq[string] =
  @[textoDispPadrao()] & nomes

proc indiceDoNome(combo: seq[string], nome: string): int =
  for i, n in combo:
    if i > 0 and n == nome: return i
  0   # "" ou não encontrado (pode ter sido desconectado): mostra "(padrão do sistema)"

proc recarregarControlesDispositivos() =
  let saidas = audio.listarDispositivosSaida()
  let entradas = audio.listarDispositivosEntrada()
  dispositivosSaidaCombo = @[""] & saidas
  dispositivosEntradaCombo = @[""] & entradas
  discard SendMessageW(hwndCbSaida, CB_RESETCONTENT, 0, 0)
  for item in nomesComTextoPadrao(saidas):
    var w = utf8ToWchar(item)
    discard SendMessageW(hwndCbSaida, CB_ADDSTRING, 0, cast[LPARAM](w[0].addr))
  discard SendMessageW(hwndCbEntrada, CB_RESETCONTENT, 0, 0)
  for item in nomesComTextoPadrao(entradas):
    var w = utf8ToWchar(item)
    discard SendMessageW(hwndCbEntrada, CB_ADDSTRING, 0, cast[LPARAM](w[0].addr))
  discard SendMessageW(hwndCbSaida, CB_SETCURSEL,
    indiceDoNome(dispositivosSaidaCombo, config.dispositivoSaidaId()).WPARAM, 0)
  discard SendMessageW(hwndCbEntrada, CB_SETCURSEL,
    indiceDoNome(dispositivosEntradaCombo, config.dispositivoEntradaId()).WPARAM, 0)

proc categoriaNivelMic(nivel: int): string =
  if nivel <= 2: t("sem som", "no sound", "sin sonido")
  elif nivel < 20: t("som baixo", "low sound", "sonido bajo")
  elif nivel < 60: t("som médio", "medium sound", "sonido medio")
  else: t("som alto", "loud sound", "sonido alto")

proc pararTesteMicrofone() =
  if not testandoMic: return
  discard KillTimer(hwndCfg, TIMER_MEDIDOR_MIC_ID)
  discard KillTimer(hwndCfg, TIMER_FALA_MIC_ID)
  audio.pararTesteMicrofone()
  discard SendMessageW(hwndProgressMic, PBM_SETPOS, 0, 0)
  setWinText(hwndBtnTestarMic, t("Testar microfone", "Test microphone", "Probar micrófono"))
  testandoMic = false

proc tratarComandoDispositivos(id, code: int) =
  case id
  of ID_CB_SAIDA:
    if code == CBN_SELCHANGE:
      let i = SendMessageW(hwndCbSaida, CB_GETCURSEL, 0, 0).int
      let nome = dispositivosSaidaCombo[i]
      if audio.definirDispositivoSaida(nome):
        config.definirDispositivoSaidaId(nome)
      else:
        discard SendMessageW(hwndCbSaida, CB_SETCURSEL,
          indiceDoNome(dispositivosSaidaCombo, config.dispositivoSaidaId()).WPARAM, 0)
        falar(t("Não foi possível trocar o dispositivo de saída agora.", "Couldn't change the output device right now.", "No se pudo cambiar el dispositivo de salida ahora."))
  of ID_CB_ENTRADA:
    if code == CBN_SELCHANGE:
      let i = SendMessageW(hwndCbEntrada, CB_GETCURSEL, 0, 0).int
      let nome = dispositivosEntradaCombo[i]
      audio.definirDispositivoEntrada(nome)
      config.definirDispositivoEntradaId(nome)
  of ID_BTN_ATUALIZAR_DISP:
    if code == BN_CLICKED:
      recarregarControlesDispositivos()
      falar(t("Lista de dispositivos atualizada.", "Device list updated.", "Lista de dispositivos actualizada."))
  of ID_BTN_TESTAR_MIC:
    if code == BN_CLICKED:
      if testandoMic:
        pararTesteMicrofone()
      elif audio.iniciarTesteMicrofone():
        discard SetTimer(hwndCfg, TIMER_MEDIDOR_MIC_ID, 100, nil)
        discard SetTimer(hwndCfg, TIMER_FALA_MIC_ID, 900, nil)
        setWinText(hwndBtnTestarMic, t("Parar teste", "Stop test", "Detener prueba"))
        falar(t("Testando microfone. Você ouve a sua voz na hora; use fone de ouvido para não dar eco.", "Testing microphone. You hear your voice live; use headphones to avoid echo.", "Probando el micrófono. Oyes tu voz al momento; usa auriculares para evitar eco."))
        testandoMic = true
      else:
        falar(t("Não foi possível abrir o microfone para teste.", "Couldn't open the microphone for testing.", "No se pudo abrir el micrófono para la prueba."))
  else: discard

proc abrirUrl(url: string) =
  var wOp = utf8ToWchar("open")
  var wUrl = utf8ToWchar(url)
  discard shellExecuteW(hwndCfg, wOp[0].addr, wUrl[0].addr, nil, nil, SW_SHOWNORMAL)

proc perguntarELimparTodas() =
  ## Age na hora, como "Limpar mídia baixada": o Cancelar das Configurações não desfaz.
  let tamanho = midia.tamanhoMidiaBaixada()
  var escolha: EscolhaLimparTodas
  if perguntarLimparTodas(hwndCfg, (if tamanho > 0: formatFileSize(tamanho) else: ""), escolha):
    limparTodasConversas(escolha.noWhatsapp, escolha.apagarConversas, escolha.apagarMidias)

proc tratarComandoMidia(id, code: int) =
  case id
  of ID_BTN_ABRIR_PASTA_MIDIA:
    if code == BN_CLICKED: abrirUrl(midia.pastaMidia())
  of ID_BTN_LIMPAR_MIDIA:
    if code == BN_CLICKED:
      if MessageBoxW(hwndCfg,
          t("Isso vai apagar todas as fotos, vídeos, áudios e documentos baixados do WhatsApp.\n\n" &
            "As conversas continuam, só a mídia já baixada é removida (o que ainda não foi aberto " &
            "precisa ser baixado de novo quando você for ver). Esta ação não pode ser desfeita.\n\n" &
            "Continuar?",
            "This deletes every photo, video, audio and document already downloaded from WhatsApp.\n\n" &
            "Chats stay. Only downloaded media is removed (anything not opened yet has to be downloaded again). This cannot be undone.\n\n" &
            "Continue?",
            "Esto borra todas las fotos, videos, audios y documentos ya descargados de WhatsApp.\n\n" &
            "Los chats siguen. Solo se quitan los archivos descargados (lo que todavía no se abrió hay que bajarlo de nuevo). No se puede deshacer.\n\n" &
            "¿Continuar?"),
          t("Limpar mídia baixada", "Clear downloaded media", "Borrar archivos descargados"),
          MB_YESNO or MB_ICONWARNING or MB_DEFBUTTON2) == IDYES:
        midia.apagarMidiaBaixada()
        falar(t("Mídia baixada removida.", "Downloaded media removed.", "Archivos descargados eliminados."))
  of ID_BTN_LIMPAR_TODAS:
    if code == BN_CLICKED: perguntarELimparTodas()
  of ID_CHK_BAIXAR_MIDIAS:
    if code == BN_CLICKED:
      config.definirBaixarMidiasAuto(checkboxMarcado(hwndChkBaixarMidias))
  else: discard

proc tratarComandoReproducao(id, code: int) =
  if id == ID_CHK_VIDEO_LINK and code == BN_CLICKED:
    config.definirVideoNaConversa(checkboxMarcado(hwndChkVideoLink))

proc atualizarAbaTranscricao() =
  marcarCheckbox(hwndChkTranscrever, transcricaoLigada())
  encherCombo(hwndCbTransMotor, nomesMotorTranscricao(), indiceMotorTranscricao())
  encherCombo(hwndCbTransQualid, nomesQualidadeTranscricao(), indiceQualidadeTranscricao())
  encherCombo(hwndCbTransIdioma, nomesIdiomaTranscricao(), indiceIdiomaTranscricao())
  setWinText(hwndBtnTransChave, textoTranscricaoChave())
  encherCombo(hwndCbTransAuto, nomesTranscreverSozinho(), indiceTranscreverSozinho())
  let aba = SendMessageW(hwndTabs, TABM_LER_SEL, 0, 0).int
  mostrarBotoesTranscricao(aba == ABA_TRANSCRICAO)

proc baixarQualidadePendente() =
  ## O download do modelo só começa quando o foco sai da caixa de qualidade (ou no OK),
  ## para as setas poderem andar pela lista sem baixar cada item.
  if not qualidadePendente: return
  qualidadePendente = false
  let aviso = baixarModeloTranscricao()
  if aviso.len > 0: falar(aviso, false)

proc confirmarAutoPesado() =
  ## Escolheu transcrever todas as mensagens de voz (de um tipo ou de todas as conversas): avisa que pesa.
  ## Sai quando o foco deixa a caixa (ou no OK), para as setas andarem pela lista sem um aviso a cada item.
  if autoAoEntrar < 0: return
  let antes = autoAoEntrar
  autoAoEntrar = -1
  let agora = indiceTranscreverSozinho()
  if agora == antes or not transcreverSozinhoPesado(agora): return
  if MessageBoxW(hwndCfg,
      t("Transcrever todas as mensagens de voz deixa o computador mais pesado: cada áudio que chegar ocupa o " &
        "processador enquanto é transcrito, e grupos movimentados mandam muitos áudios. Com um serviço online, " &
        "cada áudio também gasta da sua cota.\n\n" &
        "Para só algumas conversas, deixe Desativado e marque cada uma no menu dela " &
        "(tecla Aplicação, \"Transcrever áudios automaticamente\").\n\nContinuar mesmo assim?",
        "Transcribing every voice message makes the computer heavier: each incoming audio keeps the processor " &
        "busy while it is transcribed, and busy groups send many audios. With an online service, each audio " &
        "also uses your quota.\n\n" &
        "For just some chats, leave it Off and mark each one in its menu " &
        "(Applications key, \"Transcribe voice messages automatically\").\n\nContinue anyway?",
        "Transcribir todos los mensajes de voz hace más pesado el equipo: cada audio que llega ocupa el " &
        "procesador mientras se transcribe, y los grupos con mucho movimiento mandan muchos audios. Con un " &
        "servicio en línea, cada audio también gasta de tu cuota.\n\n" &
        "Para solo algunos chats, déjalo Desactivado y marca cada uno en su menú " &
        "(tecla Aplicación, \"Transcribir audios automáticamente\").\n\n¿Continuar de todos modos?"),
      t("Transcrição automática", "Automatic transcription", "Transcripción automática"),
      MB_YESNO or MB_ICONWARNING or MB_DEFBUTTON2) != IDYES:
    definirTranscreverSozinho(antes)
    encherCombo(hwndCbTransAuto, nomesTranscreverSozinho(), antes)
    falar(t("Mantida a opção anterior: ", "Previous option kept: ", "Se mantuvo la opción anterior: ") &
          nomesTranscreverSozinho()[antes], false)

proc tratarComandoTranscricao(id, code: int) =
  case id
  of ID_CHK_TRANSCREVER:
    if code == BN_CLICKED:
      definirTranscricaoLigada(checkboxMarcado(hwndChkTranscrever))
      mostrarBotoesTranscricao(true)
  of ID_CB_TRANS_MOTOR:
    if code == CBN_SELCHANGE:
      definirMotorTranscricao(SendMessageW(hwndCbTransMotor, CB_GETCURSEL, 0, 0).int)
      setWinText(hwndBtnTransChave, textoTranscricaoChave())
      mostrarBotoesTranscricao(true)
  of ID_CB_TRANS_QUALID:
    if code == CBN_SELCHANGE:
      definirQualidadeTranscricao(SendMessageW(hwndCbTransQualid, CB_GETCURSEL, 0, 0).int)
      qualidadePendente = true
    elif code == CBN_KILLFOCUS:
      baixarQualidadePendente()
  of ID_CB_TRANS_IDIOMA:
    if code == CBN_SELCHANGE:
      definirIdiomaTranscricao(SendMessageW(hwndCbTransIdioma, CB_GETCURSEL, 0, 0).int)
  of ID_CB_TRANS_AUTO:
    if code == CBN_SETFOCUS:
      if autoAoEntrar < 0: autoAoEntrar = indiceTranscreverSozinho()
    elif code == CBN_SELCHANGE:
      definirTranscreverSozinho(SendMessageW(hwndCbTransAuto, CB_GETCURSEL, 0, 0).int)
    elif code == CBN_KILLFOCUS:
      confirmarAutoPesado()
  of ID_BTN_TRANS_CHAVE:
    if code == BN_CLICKED:
      pedirChaveTranscricao(hwndCfg)
      atualizarAbaTranscricao()          # o nome do serviço mostra "chave salva" ou "sem chave"
      discard SetFocus(hwndBtnTransChave)
      if not leitorDeTelaAtivo(): falar(getWinText(hwndBtnTransChave))
  else: discard

proc tratarComandoSobre(id, code: int) =
  if id == ID_BTN_VERIFICAR_AGORA:
    if code == BN_CLICKED: atualizadorapp.verificarAtualizacoes(hwndCfg, true)
    return
  if id >= ID_BTN_DEV_BASE and id < ID_BTN_DEV_BASE + DESENVOLVEDORES.len and code == BN_CLICKED:
    abrirUrl(DESENVOLVEDORES[id - ID_BTN_DEV_BASE][1])

proc tratarComandoGeral(id, code: int) =
  case id
  of ID_CB_IDIOMA:
    if code == CBN_SELCHANGE:
      let i = SendMessageW(hwndCbIdioma, CB_GETCURSEL, 0, 0).int
      if i >= config.idPt.ord and i <= config.idEs.ord:
        config.definirIdioma(config.Idioma(i))
        definirIdiomaEmojis(config.codigoIdioma())
        notificarIdioma()
        falar(t("Idioma: português.", "Language: English.", "Idioma: español."))
  of ID_CHK_AUTOSTART:
    if code == BN_CLICKED:
      let quer = checkboxMarcado(hwndChkAutostart)
      if not autostart.definirAutostart(quer):
        marcarCheckbox(hwndChkAutostart, not quer)   # falhou: volta ao estado anterior
        falar(t("Não foi possível alterar a inicialização com o Windows.",
                "Could not change the Windows startup setting.",
                "No se pudo cambiar el inicio con Windows."))
  of ID_CHK_MINIMIZAR:
    if code == BN_CLICKED: config.definirMinimizarBandejaAoFechar(checkboxMarcado(hwndChkMinimizar))
  of ID_CHK_CONFIRMAR:
    if code == BN_CLICKED: config.definirConfirmarAntesSair(checkboxMarcado(hwndChkConfirmar))
  of ID_CB_TEMA:
    if code == CBN_SELCHANGE:
      let i = SendMessageW(hwndCbTema, CB_GETCURSEL, 0, 0).int
      config.definirTema(config.Tema(i))
      tema.recarregar()
  of ID_CHK_AUTO_UPDATE:
    if code == BN_CLICKED: config.definirVerificarAtualizacoesAuto(checkboxMarcado(hwndChkAutoUpdate))
  of ID_CHK_NOTIFICACAO:
    if code == BN_CLICKED: config.definirMostrarNotificacaoMensagem(checkboxMarcado(hwndChkNotificacao))
  of ID_BTN_DEFINIR_ATALHO:
    if code == BN_CLICKED:
      capturandoAtalho = true
      atualizarCampoAtalho()
      if hwndEditAtalho != 0: discard SetFocus(hwndEditAtalho)
      falar(t("Pressione as teclas do atalho. Esc cancela.",
              "Press the shortcut keys. Esc cancels.",
              "Pulse las teclas del atajo. Esc cancela."))
  of ID_BTN_LIMPAR_ATALHO:
    if code == BN_CLICKED:
      capturandoAtalho = false
      gravarAtalhoMostrar(0, 0)
  of ID_BTN_RESTAURAR:
    if code == BN_CLICKED:
      if MessageBoxW(hwndCfg,
          t("Isso vai voltar todas as opções da aba Geral para o padrão.\n\nContinuar?",
            "This resets every option on the General tab.\n\nContinue?",
            "Esto vuelve todas las opciones de la pestaña General al valor inicial.\n\n¿Continuar?"),
          t("Restaurar padrões", "Restore defaults", "Restaurar valores"),
          MB_YESNO or MB_ICONQUESTION or MB_DEFBUTTON2) == IDYES:
        capturandoAtalho = false
        config.restaurarPadroes()
        marcarCheckbox(hwndChkVideoLink, config.videoNaConversa())
        if autostart.autostartAtivo(): discard autostart.definirAutostart(false)
        tema.recarregar()
        discard audio.definirDispositivoSaida("")   # restaurarPadroes() já zerou os dois no config.cfg;
        audio.definirDispositivoEntrada("")         # aqui é só aplicar isso ao vivo e refletir na aba
        definirIdiomaEmojis(config.codigoIdioma())
        notificarIdioma()
        recarregarControlesGeral()
        recarregarControlesDispositivos()
  else: discard

proc capturarSnapshot(): SnapshotConfig =
  ## Estado completo ao abrir a janela — usado por "Cancelar" para desfazer tudo (cada controle já
  ## aplica a mudança na hora, não existe "ainda não salvo" para reverter de outro jeito).
  result.idioma = config.idioma()
  result.autostart = autostart.autostartAtivo()
  result.minimizar = config.minimizarBandejaAoFechar()
  result.confirmar = config.confirmarAntesSair()
  result.tema = config.tema()
  result.autoUpdate = config.verificarAtualizacoesAuto()
  result.notificacao = config.mostrarNotificacaoMensagem()
  result.baixarMidias = config.baixarMidiasAuto()
  result.videoLink = config.videoNaConversa()
  result.dispositivoSaida = config.dispositivoSaidaId()
  result.dispositivoEntrada = config.dispositivoEntradaId()
  result.volumeGeral = sons.volumeSons()
  result.volumeLigacao = sons.volumeLigacao()
  let atalho = config.atalhoMostrar()
  result.atalhoMods = atalho.mods
  result.atalhoTecla = atalho.tecla
  let arquivos = sons.listarArquivosSons()
  for s in Som:
    result.somAtivo[s] = sons.somAtivo(s)
    if sons.somEhTrocavel(s):
      let atual = sons.arquivoDoSom(s)
      for i, nome in arquivos:
        if nome == atual: result.comboIdxSom[s] = i + 1   # índice 0 = "" (padrão)

proc restaurarSnapshot(s: SnapshotConfig) =
  config.definirIdioma(s.idioma)
  definirIdiomaEmojis(config.codigoIdioma())
  notificarIdioma()
  if autostart.autostartAtivo() != s.autostart: discard autostart.definirAutostart(s.autostart)
  config.definirMinimizarBandejaAoFechar(s.minimizar)
  config.definirConfirmarAntesSair(s.confirmar)
  config.definirTema(s.tema)
  tema.recarregar()
  config.definirVerificarAtualizacoesAuto(s.autoUpdate)
  config.definirMostrarNotificacaoMensagem(s.notificacao)
  config.definirBaixarMidiasAuto(s.baixarMidias)
  marcarCheckbox(hwndChkBaixarMidias, s.baixarMidias)
  config.definirVideoNaConversa(s.videoLink)
  marcarCheckbox(hwndChkVideoLink, s.videoLink)
  if audio.definirDispositivoSaida(s.dispositivoSaida):
    config.definirDispositivoSaidaId(s.dispositivoSaida)
  audio.definirDispositivoEntrada(s.dispositivoEntrada)
  config.definirDispositivoEntradaId(s.dispositivoEntrada)
  sons.definirVolume(s.volumeGeral)
  sons.definirVolumeLigacao(s.volumeLigacao)
  capturandoAtalho = false
  config.definirAtalhoMostrar(s.atalhoMods, s.atalhoTecla)
  let arquivos = sons.listarArquivosSons()
  for som in Som:
    sons.definirAtivo(som, s.somAtivo[som])
    if sons.somEhTrocavel(som):
      let idx = s.comboIdxSom[som]
      let nome = if idx > 0 and idx - 1 < arquivos.len: arquivos[idx - 1] else: ""
      discard sons.definirSom(som, nome)
  recarregarControlesGeral()
  recarregarControlesSons()
  recarregarControlesDispositivos()
  qualidadePendente = false
  autoAoEntrar = -1
  desfazerTranscricao()
  atualizarAbaTranscricao()

proc tratarComandoRodape(id, code: int) =
  case id
  of ID_BTN_OK:
    if code == BN_CLICKED:
      baixarQualidadePendente()
      confirmarAutoPesado()
      discard PostMessageW(hwndCfg, WM_CLOSE, 0, 0)
  of ID_BTN_CANCELAR, IDCANCEL:   # IDCANCEL: o Esc, que o IsDialogMessage transforma nisto
    if code == BN_CLICKED:
      restaurarSnapshot(snapshotAbertura)
      discard PostMessageW(hwndCfg, WM_CLOSE, 0, 0)
  else: discard

proc WndProcConfiguracoes(hwnd: HWND, msg: UINT, wParam: WPARAM, lParam: LPARAM): LRESULT {.stdcall.} =
  case msg
  of WM_NOTIFY:
    let nm = cast[ptr NMHDR](lParam)
    if nm != nil and nm.hwndFrom == hwndTabs and cast[int32](nm.code) == TABN_MUDOU:
      mostrarAba(SendMessageW(hwndTabs, TABM_LER_SEL, 0, 0).int)
      return 0
    return DefWindowProc(hwnd, msg, wParam, lParam)
  of WM_COMMAND:
    let id = (wParam and 0xFFFF).int
    let code = ((wParam shr 16) and 0xFFFF).int
    tratarComandoGeral(id, code)
    tratarComandoSons(id, code)
    tratarComandoDispositivos(id, code)
    tratarComandoMidia(id, code)
    tratarComandoReproducao(id, code)
    tratarComandoTranscricao(id, code)
    tratarComandoSobre(id, code)
    tratarComandoRodape(id, code)
    return 0
  of WM_HSCROLL:
    # SB_THUMBTRACK dispara a cada pixel arrastado — só grava em disco quando o arraste termina
    # (SB_ENDSCROLL) ou num clique/seta isolado, senão sons.cfg seria regravado dezenas de vezes por
    # segundo durante o arraste.
    let codigo = (wParam and 0xFFFF).int
    if codigo != SB_THUMBTRACK:
      let hCtl = cast[HWND](lParam)
      if hCtl == hwndTrackVolGeral:
        sons.definirVolume(SendMessageW(hCtl, TBM_GETPOS, 0, 0).int)
      elif hCtl == hwndTrackVolLigacao:
        sons.definirVolumeLigacao(SendMessageW(hCtl, TBM_GETPOS, 0, 0).int)
    return 0
  of WM_TIMER:
    if wParam == TIMER_MEDIDOR_MIC_ID:
      let nivel = (audio.nivelCapturaAtual() * 100.0).int
      discard nivel   # sem barra de progresso: o nível é falado (TIMER_FALA_MIC_ID)
    elif wParam == TIMER_FALA_MIC_ID:
      # A barra de progresso é só visual — quem não vê a tela precisa do nível falado também.
      falar(categoriaNivelMic((audio.nivelCapturaAtual() * 100.0).int), false)
    return 0
  of WM_CTLCOLORSTATIC:
    return cast[LRESULT](tema.tratarCorControle(cast[HDC](wParam), deEdicao = false))
  of WM_CTLCOLOREDIT, WM_CTLCOLORLISTBOX:
    return cast[LRESULT](tema.tratarCorControle(cast[HDC](wParam), deEdicao = true))
  of WM_SIZE:
    layout(hwnd)
    return 0
  of WM_KEYDOWN:
    if capturandoAtalho: return 0
    if wParam == VK_ESCAPE:
      # Esc equivale a Cancelar (convenção padrão de diálogo): desfaz o que foi mudado nesta sessão.
      restaurarSnapshot(snapshotAbertura)
      discard PostMessageW(hwnd, WM_CLOSE, 0, 0)
      return 0
    return DefWindowProc(hwnd, msg, wParam, lParam)
  of WM_CLOSE:
    discard DestroyWindow(hwnd)
    return 0
  of WM_DESTROY:
    sons.pararPrevia()      # fechar a janela cala o som que estava sendo ouvido
    pararTesteMicrofone()   # não deixa o microfone aberto nem o timer rodando além da janela
    tema.removerJanela(hwnd)
    hwndCfg = 0   # o loop em abrirConfiguracoes já sai sozinho ao ver isto (if hwndCfg == 0: break).
                  # NUNCA chamar PostQuitMessage aqui: esse loop é aninhado dentro do loop do app
                  # principal (mesma thread) — um WM_QUIT postado e não consumido antes do break acima
                  # fica pendente na fila e é entregue ao loop principal na próxima vez que ele chamar
                  # GetMessageW, fechando o LiteZapp inteiro assim que as Configurações são fechadas.
    return 0
  else:
    return DefWindowProc(hwnd, msg, wParam, lParam)

proc registrarClasse(hInst: HINSTANCE) =
  if classeRegistrada: return
  var wc: WNDCLASSEX
  wc.cbSize = sizeof(wc).UINT
  wc.lpfnWndProc = WndProcConfiguracoes
  wc.hInstance = hInst
  wc.hCursor = LoadCursor(0, IDC_ARROW)
  wc.lpszClassName = CLASSE
  discard RegisterClassEx(wc.addr)
  classeRegistrada = true

proc rotulo(hwnd: HINSTANCE, pai: HWND, texto: string, x, y, w, h: int): HWND =
  CreateWindowW("STATIC", texto, WS_CHILD or SS_LEFT, x.int32, y.int32, w.int32, h.int32,
    pai, 0, hwnd, nil)

proc grupo(hInst: HINSTANCE, pai: HWND, g: GrupoCfg, x, y, w, h: int): HWND =
  ## Quadro com nome. Criado antes dos controles dele (e cobrindo a área deles): é assim que o leitor de tela
  ## sabe de qual quadro cada controle é.
  result = CreateWindowW("BUTTON", nomeGrupo(g), WS_CHILD or WS_GROUP or BS_GROUPBOX,
    x.int32, y.int32, w.int32, h.int32, pai, 0, hInst, nil)
  hwndGrupo[g] = result

proc iniciarGrupo(h: HWND) =
  ## Primeiro controle de cada bloco: as setas não passam de um quadro para o outro.
  discard SetWindowLongPtrW(h, GWL_STYLE, GetWindowLongPtrW(h, GWL_STYLE) or WS_GROUP.LONG_PTR)

proc checkbox(hwnd: HINSTANCE, pai: HWND, texto: string, id, x, y, w: int): HWND =
  CreateWindowW("BUTTON", texto, WS_CHILD or WS_TABSTOP or BS_AUTOCHECKBOX,
    x.int32, y.int32, w.int32, 22, pai, cast[HMENU](id), hwnd, nil)

proc comboboxLista(hwnd: HINSTANCE, pai: HWND, id, x, y, w: int, itens: openArray[string]): HWND =
  result = CreateWindowW("COMBOBOX", "", WS_CHILD or WS_TABSTOP or WS_VSCROLL or CBS_DROPDOWNLIST,
    x.int32, y.int32, w.int32, 200, pai, cast[HMENU](id), hwnd, nil)
  for item in itens:
    var w2 = utf8ToWchar(item)
    discard SendMessageW(result, CB_ADDSTRING, 0, cast[LPARAM](w2[0].addr))

proc trackbarVolume(hwnd: HINSTANCE, pai: HWND, id, x, y, w: int): HWND =
  result = CreateWindowW("msctls_trackbar32", "",
    WS_CHILD or WS_TABSTOP or TBS_HORZ or TBS_AUTOTICKS, x.int32, y.int32, w.int32, 28,
    pai, cast[HMENU](id), hwnd, nil)
  discard SendMessageW(result, TBM_SETRANGE, 1.WPARAM, MAKELONG(0, 100).LPARAM)

proc criarAbaSons(hInst: HINSTANCE, pai: HWND): seq[HWND] =
  let y0 = Y_CONTEUDO
  result = @[grupo(hInst, pai, gcVolumes, 8, y0, LARGURA_QUADRO, 96)]
  hwndLblVolGeral = rotulo(hInst, pai, t("Volume geral", "Overall volume", "Volumen general"), 16, y0 + 24, 150, 20)
  hwndTrackVolGeral = trackbarVolume(hInst, pai, ID_TRACK_VOL_GERAL, 170, y0 + 20, 280)
  hwndLblVolLigacao = rotulo(hInst, pai, t("Volume do toque de ligação", "Ringtone volume", "Volumen del tono de llamada"), 16, y0 + 56, 150, 34)
  hwndTrackVolLigacao = trackbarVolume(hInst, pai, ID_TRACK_VOL_LIGACAO, 170, y0 + 56, 280)
  iniciarGrupo(hwndLblVolGeral)
  result.add [hwndLblVolGeral, hwndTrackVolGeral, hwndLblVolLigacao, hwndTrackVolLigacao]

  # Lista única dos sons: setas (ou clique) andam item a item e tocam cada um na hora (LBN_SELCHANGE
  # em tratarComandoSons). Tab sai da lista normalmente — vai para a checkbox e depois "Alterar som".
  let yLista = y0 + 124
  result.add grupo(hInst, pai, gcSons, 8, y0 + 104, LARGURA_QUADRO, 230)
  hwndLblListaSons = rotulo(hInst, pai, t("Sons (setas para ouvir cada um)", "Sounds (arrows to hear each one)", "Sonidos (flechas para oír cada uno)"), 16, yLista, 250, 20)
  hwndListaSons = CreateWindowW("LISTBOX", "",
    WS_CHILD or WS_TABSTOP or WS_VSCROLL or WS_BORDER or LBS_NOTIFY or LBS_HASSTRINGS,
    16.int32, (yLista + 22).int32, 260, 180, pai, cast[HMENU](ID_LISTA_SONS), hInst, nil)
  for nome in nomesSons():
    var w = utf8ToWchar(nome)
    discard SendMessageW(hwndListaSons, LB_ADDSTRING, 0, cast[LPARAM](w[0].addr))
  discard SendMessageW(hwndListaSons, LB_SETCURSEL, 0.WPARAM, 0)

  # Painel lateral do som selecionado: checkbox "ativado" e botão "Alterar som" (tratarComandoSons).
  # O combo de arquivos fica escondido (SW_HIDE) — "Alterar som" é quem mostra e abre, como um menu;
  # ele próprio não é tabstop, então não ocupa um Tab extra enquanto está escondido.
  let xPainel = 296
  hwndChkSomSel = checkbox(hInst, pai, t("Som ativado", "Sound on", "Sonido activado"), ID_CHK_SOM_SEL, xPainel, yLista + 22, 220)
  hwndBtnAlterarSom = CreateWindowW("BUTTON", t("Alterar som", "Change sound", "Cambiar sonido"),
    WS_CHILD or WS_TABSTOP or BS_PUSHBUTTON, xPainel.int32, (yLista + 54).int32, 160, 28,
    pai, cast[HMENU](ID_BTN_ALTERAR_SOM), hInst, nil)
  hwndCbArquivoSel = CreateWindowW("COMBOBOX", "", WS_CHILD or WS_VSCROLL or CBS_DROPDOWNLIST,
    xPainel.int32, (yLista + 54).int32, 220, 200, pai, cast[HMENU](ID_CB_ARQUIVO_SEL), hInst, nil)
  discard ShowWindow(hwndCbArquivoSel, SW_HIDE)
  # hwndCbArquivoSel não entra em `result`: mostrarAba troca de aba com ShowWindow incondicional, e
  # ele só deve aparecer quando "Alterar som" o abre (CBN_CLOSEUP, em tratarComandoSons, escondendo-o
  # de novo) — nunca por troca de aba.
  iniciarGrupo(hwndLblListaSons)
  result.add [hwndLblListaSons, hwndListaSons, hwndChkSomSel, hwndBtnAlterarSom]

proc progressBar(hwnd: HINSTANCE, pai: HWND, id, x, y, w: int): HWND =
  result = CreateWindowW("msctls_progress32", "", WS_CHILD or WS_TABSTOP,
    x.int32, y.int32, w.int32, 22, pai, cast[HMENU](id), hwnd, nil)
  discard SendMessageW(result, PBM_SETRANGE, 0.WPARAM, MAKELONG(0, 100).LPARAM)

proc criarAbaDispositivos(hInst: HINSTANCE, pai: HWND): seq[HWND] =
  let y0 = Y_CONTEUDO
  let quadro = grupo(hInst, pai, gcDispositivos, 8, y0, LARGURA_QUADRO, 172)
  hwndLblSaida = rotulo(hInst, pai, t("Dispositivo de saída", "Output device", "Dispositivo de salida"), 16, y0 + 20, 260, 20)
  hwndCbSaida = comboboxLista(hInst, pai, ID_CB_SAIDA, 16, y0 + 42, 300, @[textoDispPadrao()])
  hwndLblEntrada = rotulo(hInst, pai, t("Dispositivo de entrada (microfone)", "Input device (microphone)", "Dispositivo de entrada (micrófono)"), 16, y0 + 76, 260, 20)
  hwndCbEntrada = comboboxLista(hInst, pai, ID_CB_ENTRADA, 16, y0 + 98, 300, @[textoDispPadrao()])
  hwndBtnAtualizarDisp = CreateWindowW("BUTTON", t("Atualizar dispositivos", "Refresh devices", "Actualizar dispositivos"),
    WS_CHILD or WS_TABSTOP or BS_PUSHBUTTON, 16, (y0 + 134).int32, 190, 28,
    pai, cast[HMENU](ID_BTN_ATUALIZAR_DISP), hInst, nil)
  let quadroMic = grupo(hInst, pai, gcTesteMic, 8, y0 + 182, LARGURA_QUADRO, 62)
  hwndBtnTestarMic = CreateWindowW("BUTTON", t("Testar microfone", "Test microphone", "Probar micrófono"),
    WS_CHILD or WS_TABSTOP or WS_GROUP or BS_PUSHBUTTON, 16, (y0 + 204).int32, 160, 28,
    pai, cast[HMENU](ID_BTN_TESTAR_MIC), hInst, nil)
  iniciarGrupo(hwndLblSaida)
  result = @[quadro, hwndLblSaida, hwndCbSaida, hwndLblEntrada, hwndCbEntrada, hwndBtnAtualizarDisp,
             quadroMic, hwndBtnTestarMic]

proc criarAbaMidia(hInst: HINSTANCE, pai: HWND): seq[HWND] =
  let y0 = Y_CONTEUDO
  hwndChkBaixarMidias = checkbox(hInst, pai, t("Baixar mídias automaticamente", "Download media automatically", "Descargar archivos automáticamente"), ID_CHK_BAIXAR_MIDIAS, 16, y0, 440)
  marcarCheckbox(hwndChkBaixarMidias, config.baixarMidiasAuto())
  let quadroPasta = grupo(hInst, pai, gcPastaMidia, 8, y0 + 34, LARGURA_QUADRO, 110)
  hwndLblMidia = rotulo(hInst, pai, t("Onde ficam as mídias baixadas do WhatsApp", "Where media downloaded from WhatsApp is kept", "Dónde se guardan los archivos descargados de WhatsApp"), 16, y0 + 54, 500, 20)
  # Campo só de leitura: entra no Tab, então o caminho pode ser lido e copiado pelo teclado.
  hwndEditMidia = CreateWindowExW(WS_EX_CLIENTEDGE, "EDIT", midia.pastaMidia(),
    WS_CHILD or WS_TABSTOP or ES_READONLY or ES_AUTOHSCROLL,
    16, (y0 + 76).int32, (LARGURA_QUADRO - 20).int32, 26, pai, 0, hInst, nil)
  let btnAbrir = CreateWindowW("BUTTON", t("Abrir pasta", "Open folder", "Abrir carpeta"), WS_CHILD or WS_TABSTOP or BS_PUSHBUTTON,
    16, (y0 + 108).int32, 150, 28, pai, cast[HMENU](ID_BTN_ABRIR_PASTA_MIDIA), hInst, nil)
  let quadroLimpeza = grupo(hInst, pai, gcLimpeza, 8, y0 + 154, LARGURA_QUADRO, 62)
  let btnLimpar = CreateWindowW("BUTTON", t("Limpar mídia baixada", "Clear downloaded media", "Borrar archivos descargados"),
    WS_CHILD or WS_TABSTOP or WS_GROUP or BS_PUSHBUTTON, 16, (y0 + 176).int32, 220, 28,
    pai, cast[HMENU](ID_BTN_LIMPAR_MIDIA), hInst, nil)
  let btnLimparTodas = CreateWindowW("BUTTON", t("Limpar todas as conversas", "Clear all chats", "Vaciar todos los chats"),
    WS_CHILD or WS_TABSTOP or BS_PUSHBUTTON, 246, (y0 + 176).int32, 220, 28,
    pai, cast[HMENU](ID_BTN_LIMPAR_TODAS), hInst, nil)
  iniciarGrupo(hwndLblMidia)
  result = @[hwndChkBaixarMidias, quadroPasta, hwndLblMidia, hwndEditMidia, btnAbrir,
             quadroLimpeza, btnLimpar, btnLimparTodas]

proc criarAbaReproducao(hInst: HINSTANCE, pai: HWND): seq[HWND] =
  hwndChkVideoLink = checkbox(hInst, pai, t("Tentar reproduzir vídeos pelo link (YouTube, TikTok e outros)", "Try to play videos from links (YouTube, TikTok, and others)", "Intentar reproducir videos desde el enlace (YouTube, TikTok y otros)"),
    ID_CHK_VIDEO_LINK, 16, Y_CONTEUDO, 580)
  marcarCheckbox(hwndChkVideoLink, config.videoNaConversa())
  result = @[hwndChkVideoLink]

proc criarAbaTranscricao(hInst: HINSTANCE, pai: HWND): seq[HWND] =
  let y0 = Y_CONTEUDO
  let larg = LARGURA - 48
  hwndChkTranscrever = checkbox(hInst, pai, t("Transcrever mensagens de voz", "Transcribe voice messages", "Transcribir mensajes de voz"), ID_CHK_TRANSCREVER, 16, y0, 440)
  discard grupo(hInst, pai, gcTranscricao, 8, y0 + 30, LARGURA_QUADRO, 252)   # até a caixa "Transcrever automaticamente"
  hwndLblTransMotor = rotulo(hInst, pai, t("Onde transcrever", "Where to transcribe", "Dónde transcribir"), 16, y0 + 50, larg, 20)
  iniciarGrupo(hwndLblTransMotor)
  hwndCbTransMotor = comboboxLista(hInst, pai, ID_CB_TRANS_MOTOR, 16, y0 + 72, larg, newSeq[string]())
  hwndLblTransQualid = rotulo(hInst, pai, t("Qualidade no computador", "On-computer quality", "Calidad en el equipo"), 16, y0 + 106, larg, 20)
  hwndCbTransQualid = comboboxLista(hInst, pai, ID_CB_TRANS_QUALID, 16, y0 + 128, larg, newSeq[string]())
  hwndBtnTransChave = CreateWindowW("BUTTON", "", WS_CHILD or WS_TABSTOP or BS_PUSHBUTTON or BS_LEFT,
    16, (y0 + 122).int32, larg.int32, 30, pai, cast[HMENU](ID_BTN_TRANS_CHAVE), hInst, nil)
  hwndLblTransIdioma = rotulo(hInst, pai, t("Idioma da maioria das mensagens que você recebe", "Language of most messages you receive", "Idioma de la mayoría de los mensajes que recibes"), 16, y0 + 164, larg, 20)
  hwndCbTransIdioma = comboboxLista(hInst, pai, ID_CB_TRANS_IDIOMA, 16, y0 + 186, larg, newSeq[string]())
  hwndLblTransAuto = rotulo(hInst, pai, t("Transcrever automaticamente todas as mensagens de voz", "Automatically transcribe all voice messages", "Transcribir automáticamente todos los mensajes de voz"), 16, y0 + 222, larg, 20)
  hwndCbTransAuto = comboboxLista(hInst, pai, ID_CB_TRANS_AUTO, 16, y0 + 244, larg, newSeq[string]())
  # Só a caixa "Transcrever" fica em `paginas`: as escolhas dependem dela (mostrarBotoesTranscricao).
  result = @[hwndChkTranscrever]

proc textoSobre(): string =
  ## Texto longo da aba Sobre. Caixa só de leitura: o leitor lê o conteúdo ao focar.
  t(
    "O LiteZapp existe para você usar o WhatsApp no computador com o teclado e com o que ouve. " &
    "O objetivo é um caminho claro para as conversas do dia a dia, sem depender do mouse e sem depender do aplicativo oficial, que hoje é difícil para quem usa leitor de tela.\n\n" &
    "Cada lista, botão e aviso tem um nome. Quando chega uma mensagem, quando um envio falha ou quando a conexão muda, o programa fala. Você não precisa olhar para a tela para saber o que aconteceu. O leitor de tela lê o controle que está em foco. O LiteZapp anuncia o que mudou.\n\n" &
    "Na tela principal ficam a lista de conversas e a conversa aberta. Você passa de uma para a outra pelo teclado. Dá para ler o histórico, escrever, responder, encaminhar, reagir, apagar, fixar e buscar. Dá para gravar áudio, ouvir mensagens de voz e, se você quiser, pedir a transcrição delas no próprio computador ou por um serviço online. Fotos, vídeos, documentos e links também entram na conversa.\n\n" &
    "Grupos, contatos, chamadas de voz, chamadas de vídeo e os recados de status seguem o mesmo caminho: menu e atalho. A lista de atalhos fica no próprio programa, para você consultar sem sair dele.\n\n" &
    "As configurações guardam o que é seu. Idioma, tema, sons, microfone, pasta das mídias, aviso de mensagem nova e a busca de atualizações. O LiteZapp pode abrir junto com o Windows e ficar na bandeja quando você fecha a janela. Há um atalho para trazer a janela de volta quando ela está escondida.\n\n" &
    "A conexão com o WhatsApp usa uma biblioteca livre. As conversas ficam no seu computador. Este programa não é o WhatsApp oficial e não é feito pela empresa dona do WhatsApp. É um cliente feito para quem precisa de um uso estável e acessível das mesmas conversas.\n\n" &
    "O LiteZapp fala português, inglês e espanhol. O caminho de sempre é Tab para andar, Enter para confirmar, Esc para voltar e a tecla de aplicações para o menu da conversa ou da mensagem.\n\n" &
    "Nada importante depende só de cor ou de um desenho na tela. Se uma mensagem não saiu, você ouve o erro. Se a lista mudou, você ouve o item que ficou em foco. Os sons das configurações avisam mensagem nova, chamada e outros momentos, e cada som pode ser trocado ou desligado.\n\n" &
    "No dia a dia isso significa achar a pessoa ou o grupo, ler o que chegou, responder com texto ou com voz, mandar um arquivo e saber se a mensagem saiu. Em um grupo, significa saber quem falou, mencionar alguém e acompanhar a conversa sem perder o foco. Em uma chamada, significa atender, desligar e ouvir o estado da ligação.\n\n" &
    "Quem já usa leitor de tela não precisa aprender um jeito novo de pensar. A ordem do foco segue a tela de cima para baixo. Os menus abrem no item e fecham sem deixar o foco perdido. Uma atualização do programa avisa e pode ser instalada por ali mesmo.\n\n" &
    "O objetivo, no fim, é este: uma pessoa cega abre o LiteZapp, encontra a conversa, lê, responde, ouve o áudio e segue a conversa com a mesma autonomia de quem enxerga a tela. O programa existe para isso.",
    "LiteZapp exists so you can use WhatsApp on a computer with the keyboard and with what you hear. " &
    "The goal is a clear path through everyday chats, without a mouse and without the official app, which is hard to use with a screen reader today.\n\n" &
    "Every list, button, and notice has a name. When a message arrives, when a send fails, or when the connection changes, the program speaks. You do not need to look at the screen to know what happened. The screen reader reads the control in focus. LiteZapp announces what changed.\n\n" &
    "The main window has the chat list and the open chat. You move between them with the keyboard. You can read the history, write, reply, forward, react, delete, pin, and search. You can record audio, listen to voice messages, and, if you want, ask for a transcript on your own computer or through an online service. Photos, videos, documents, and links also go into the chat.\n\n" &
    "Groups, contacts, voice calls, video calls, and status updates follow the same path: a menu and a shortcut. The shortcut list lives in the program, so you can check it without leaving.\n\n" &
    "Settings keep what is yours. Language, theme, sounds, microphone, the media folder, the new-message notice, and the search for updates. LiteZapp can start with Windows and stay in the tray when you close the window. There is a shortcut to bring the window back when it is hidden.\n\n" &
    "The WhatsApp connection uses a free library. Chats stay on your computer. This program is not official WhatsApp and is not made by the company that owns WhatsApp. It is a client made for people who need a stable, accessible way to use the same chats.\n\n" &
    "LiteZapp speaks Portuguese, English, and Spanish. The usual path is Tab to move, Enter to confirm, Esc to go back, and the applications key for the chat or message menu.\n\n" &
    "Nothing important depends only on color or on a picture on the screen. If a message did not go out, you hear the error. If the list changed, you hear the item in focus. The sounds in settings mark a new message, a call, and other moments, and each sound can be changed or turned off.\n\n" &
    "In daily use that means finding the person or the group, reading what arrived, replying with text or with voice, sending a file, and knowing whether the message went out. In a group, it means knowing who spoke, mentioning someone, and following the chat without losing focus. On a call, it means answering, hanging up, and hearing the state of the call.\n\n" &
    "People who already use a screen reader do not need to learn a new way of thinking. Focus order follows the window from top to bottom. Menus open on the item and close without leaving focus lost. A program update is announced and can be installed from here.\n\n" &
    "The goal, in the end, is this: a blind person opens LiteZapp, finds the chat, reads, replies, hears the audio, and follows the conversation with the same independence as someone who can see the screen. The program exists for that.",
    "LiteZapp existe para que uses WhatsApp en el equipo con el teclado y con lo que oyes. " &
    "El objetivo es un camino claro para las conversaciones de cada día, sin ratón y sin la aplicación oficial, que hoy es difícil para quien usa un lector de pantalla.\n\n" &
    "Cada lista, botón y aviso tiene un nombre. Cuando llega un mensaje, cuando un envío falla o cuando cambia la conexión, el programa habla. No hace falta mirar la pantalla para saber qué pasó. El lector de pantalla lee el control que tiene el foco. LiteZapp anuncia lo que cambió.\n\n" &
    "En la ventana principal están la lista de conversaciones y la conversación abierta. Pasas de una a otra con el teclado. Puedes leer el historial, escribir, responder, reenviar, reaccionar, borrar, fijar y buscar. Puedes grabar audio, oír mensajes de voz y, si quieres, pedir su transcripción en tu propio equipo o por un servicio en línea. Fotos, videos, documentos y enlaces también entran en la conversación.\n\n" &
    "Grupos, contactos, llamadas de voz, llamadas de video y los estados siguen el mismo camino: menú y atajo. La lista de atajos está en el propio programa, para consultarla sin salir.\n\n" &
    "Los ajustes guardan lo que es tuyo. Idioma, tema, sonidos, micrófono, carpeta de archivos, aviso de mensaje nuevo y la búsqueda de actualizaciones. LiteZapp puede abrirse con Windows y quedarse en la bandeja al cerrar la ventana. Hay un atajo para traer la ventana de vuelta cuando está oculta.\n\n" &
    "La conexión con WhatsApp usa una biblioteca libre. Las conversaciones quedan en tu equipo. Este programa no es el WhatsApp oficial y no lo hace la empresa dueña de WhatsApp. Es un cliente hecho para quien necesita un uso estable y accesible de las mismas conversaciones.\n\n" &
    "LiteZapp habla portugués, inglés y español. El camino de siempre es Tab para moverse, Enter para confirmar, Esc para volver y la tecla de aplicaciones para el menú de la conversación o del mensaje.\n\n" &
    "Nada importante depende solo del color o de un dibujo en la pantalla. Si un mensaje no salió, oyes el error. Si la lista cambió, oyes el elemento que tiene el foco. Los sonidos de los ajustes avisan un mensaje nuevo, una llamada y otros momentos, y cada sonido se puede cambiar o apagar.\n\n" &
    "En el día a día eso significa encontrar a la persona o al grupo, leer lo que llegó, responder con texto o con voz, enviar un archivo y saber si el mensaje salió. En un grupo, significa saber quién habló, mencionar a alguien y seguir la conversación sin perder el foco. En una llamada, significa contestar, colgar y oír el estado de la llamada.\n\n" &
    "Quien ya usa un lector de pantalla no necesita aprender otra forma de pensar. El orden del foco sigue la ventana de arriba abajo. Los menús se abren en el elemento y se cierran sin dejar el foco perdido. Una actualización del programa se anuncia y se puede instalar desde aquí.\n\n" &
    "El objetivo, al final, es este: una persona ciega abre LiteZapp, encuentra la conversación, lee, responde, oye el audio y sigue la conversación con la misma autonomía de quien ve la pantalla. El programa existe para eso.")

proc criarAbaSobre(hInst: HINSTANCE, pai: HWND): seq[HWND] =
  let y0 = Y_CONTEUDO
  hwndLblVersao = rotulo(hInst, pai, t("LiteZapp versão ", "LiteZapp version ", "LiteZapp versión ") & VERSAO_APP, 16, y0, 560, 20)
  # Caixa só de leitura, com rolagem e parada de Tab: o leitor lê o texto ao entrar nela.
  hwndLblSobre = CreateWindowExW(WS_EX_CLIENTEDGE, "EDIT", textoSobre(),
    WS_CHILD or WS_TABSTOP or WS_VSCROLL or ES_MULTILINE or ES_READONLY or ES_AUTOVSCROLL,
    16, (y0 + 28).int32, (LARGURA - 48).int32, 280,
    pai, 0, hInst, nil)
  let btnVerificar = CreateWindowW("BUTTON", t("Verificar atualizações agora", "Check for updates now", "Buscar actualizaciones ahora"),
    WS_CHILD or WS_TABSTOP or BS_PUSHBUTTON, 16, (y0 + 320).int32, 240, 28,
    pai, cast[HMENU](ID_BTN_VERIFICAR_AGORA), hInst, nil)
  let quadro = grupo(hInst, pai, gcCreditos, 8, y0 + 358, LARGURA_QUADRO, 30 + DESENVOLVEDORES.len * 34)
  result = @[hwndLblVersao, hwndLblSobre, btnVerificar, quadro]
  for i, dev in DESENVOLVEDORES:
    let btn = CreateWindowW("BUTTON", dev[0] & t(" — abrir GitHub", " — open GitHub", " — abrir GitHub"),
      WS_CHILD or WS_TABSTOP or BS_PUSHBUTTON, 16, (y0 + 380 + i * 34).int32, 320, 28,
      pai, cast[HMENU](ID_BTN_DEV_BASE + i), hInst, nil)
    if i == 0: iniciarGrupo(btn)
    hwndBtnDev[i] = btn
    result.add btn

proc criarAbaGeral(hInst: HINSTANCE, pai: HWND): seq[HWND] =
  let y0 = Y_CONTEUDO
  let quadroAparencia = grupo(hInst, pai, gcAparencia, 8, y0, LARGURA_QUADRO, 84)
  hwndLblIdioma = rotulo(hInst, pai, t("Idioma", "Language", "Idioma"), 16, y0 + 22, 140, 20)
  hwndCbIdioma = comboboxLista(hInst, pai, ID_CB_IDIOMA, 160, y0 + 20, 220, IDIOMAS_TEXTO)
  hwndLblTema = rotulo(hInst, pai, t("Tema", "Theme", "Tema"), 16, y0 + 54, 140, 20)
  hwndCbTema = comboboxLista(hInst, pai, ID_CB_TEMA, 160, y0 + 52, 220, nomesTemas())
  let quadroInicio = grupo(hInst, pai, gcInicio, 8, y0 + 92, LARGURA_QUADRO, 106)
  hwndChkAutostart = checkbox(hInst, pai, t("Abrir o LiteZapp ao iniciar o Windows", "Open LiteZapp when Windows starts", "Abrir LiteZapp al iniciar Windows"), ID_CHK_AUTOSTART, 16, y0 + 112, 440)
  hwndChkMinimizar = checkbox(hInst, pai, t("Minimizar para a bandeja ao fechar", "Minimize to the tray when closing", "Minimizar a la bandeja al cerrar"), ID_CHK_MINIMIZAR, 16, y0 + 140, 440)
  hwndChkConfirmar = checkbox(hInst, pai, t("Confirmar antes de sair do LiteZapp", "Confirm before leaving LiteZapp", "Confirmar antes de salir de LiteZapp"), ID_CHK_CONFIRMAR, 16, y0 + 168, 440)
  let quadroAvisos = grupo(hInst, pai, gcAvisos, 8, y0 + 206, LARGURA_QUADRO, 78)
  hwndChkAutoUpdate = checkbox(hInst, pai, t("Verificar atualizações automaticamente", "Check for updates automatically", "Buscar actualizaciones automáticamente"), ID_CHK_AUTO_UPDATE, 16, y0 + 226, 440)
  hwndChkNotificacao = checkbox(hInst, pai, t("Mostrar notificação ao receber mensagem", "Show a notification when a message arrives", "Mostrar una notificación al recibir un mensaje"), ID_CHK_NOTIFICACAO, 16, y0 + 254, 440)
  let quadroAtalho = grupo(hInst, pai, gcAtalho, 8, y0 + 292, LARGURA_QUADRO, 92)
  hwndLblAtalho = rotulo(hInst, pai, t("Atalho atual", "Current shortcut", "Atajo actual"), 16, y0 + 316, 140, 20)
  hwndEditAtalho = CreateWindowExW(WS_EX_CLIENTEDGE, "EDIT", "",
    WS_CHILD or WS_TABSTOP or ES_READONLY or ES_AUTOHSCROLL,
    160, (y0 + 312).int32, 400, 26, pai, cast[HMENU](ID_EDIT_ATALHO), hInst, nil)
  hwndBtnDefinirAtalho = CreateWindowW("BUTTON", t("Definir atalho", "Set shortcut", "Definir atajo"),
    WS_CHILD or WS_TABSTOP or BS_PUSHBUTTON, 160, (y0 + 346).int32, 140, 28,
    pai, cast[HMENU](ID_BTN_DEFINIR_ATALHO), hInst, nil)
  hwndBtnLimparAtalho = CreateWindowW("BUTTON", t("Limpar atalho", "Clear shortcut", "Quitar atajo"),
    WS_CHILD or WS_TABSTOP or BS_PUSHBUTTON, 308, (y0 + 346).int32, 140, 28,
    pai, cast[HMENU](ID_BTN_LIMPAR_ATALHO), hInst, nil)
  hwndBtnRestaurar = CreateWindowW("BUTTON", t("Restaurar padrões", "Restore defaults", "Restaurar valores"),
    WS_CHILD or WS_TABSTOP or WS_GROUP or BS_PUSHBUTTON, 16, (y0 + 396).int32, 170, 28,
    pai, cast[HMENU](ID_BTN_RESTAURAR), hInst, nil)
  for h in [hwndLblIdioma, hwndChkAutostart, hwndChkAutoUpdate, hwndLblAtalho]: iniciarGrupo(h)
  result = @[quadroAparencia, hwndLblIdioma, hwndCbIdioma, hwndLblTema, hwndCbTema,
             quadroInicio, hwndChkAutostart, hwndChkMinimizar, hwndChkConfirmar,
             quadroAvisos, hwndChkAutoUpdate, hwndChkNotificacao,
             quadroAtalho, hwndLblAtalho, hwndEditAtalho, hwndBtnDefinirAtalho, hwndBtnLimparAtalho, hwndBtnRestaurar]

proc criarControles(hwnd: HWND, hInst: HINSTANCE, hFont: HFONT) =
  initCommonControls()
  hwndTabs = CreateWindowExW(0, "SysTabControl32", t("Categorias de configuração", "Settings categories", "Categorías de ajustes"),
    WS_CHILD or WS_VISIBLE or WS_TABSTOP, 0, 0, 0, 0, hwnd, cast[HMENU](ID_TAB), hInst, nil)
  for i, nomeAba in nomesAbas():
    var w = utf8ToWchar(nomeAba)
    var item: ItemAba
    item.mask = 0x0001   # TCIF_TEXT
    item.pszText = cast[pointer](w[0].addr)
    discard SendMessageW(hwndTabs, TABM_INSERIR, i.WPARAM, cast[LPARAM](item.addr))

  paginas[ABA_GERAL] = criarAbaGeral(hInst, hwnd)
  paginas[ABA_SONS] = criarAbaSons(hInst, hwnd)
  paginas[ABA_DISPOSITIVOS] = criarAbaDispositivos(hInst, hwnd)
  paginas[ABA_MIDIA] = criarAbaMidia(hInst, hwnd)
  paginas[ABA_REPRODUCAO] = criarAbaReproducao(hInst, hwnd)
  paginas[ABA_TRANSCRICAO] = criarAbaTranscricao(hInst, hwnd)
  paginas[ABA_SOBRE] = criarAbaSobre(hInst, hwnd)

  # Rodapé: fora de `paginas`, então fica visível em qualquer aba (mostrarAba não os esconde).
  hwndBtnOk = CreateWindowW("BUTTON", "OK", WS_CHILD or WS_VISIBLE or WS_TABSTOP or WS_GROUP or BS_DEFPUSHBUTTON,
    0, 0, LARGURA_BOTAO_RODAPE.int32, 28, hwnd, cast[HMENU](ID_BTN_OK), hInst, nil)
  hwndBtnCancelar = CreateWindowW("BUTTON", t("Cancelar", "Cancel", "Cancelar"), WS_CHILD or WS_VISIBLE or WS_TABSTOP or BS_PUSHBUTTON,
    0, 0, LARGURA_BOTAO_RODAPE.int32, 28, hwnd, cast[HMENU](ID_BTN_CANCELAR), hInst, nil)

  mostrarAba(ABA_GERAL)
  setFont(hwndTabs, hFont)
  for pagina in paginas:
    for h in pagina: setFont(h, hFont)
  setFont(hwndBtnOk, hFont)
  setFont(hwndBtnCancelar, hFont)
  setFont(hwndCbArquivoSel, hFont)   ## fora de `paginas` (fica escondido até "Alterar som" abrir)
  for h in [hwndGrupo[gcTranscricao], hwndLblTransMotor, hwndCbTransMotor, hwndLblTransQualid, hwndCbTransQualid, hwndBtnTransChave,
            hwndLblTransIdioma, hwndCbTransIdioma, hwndLblTransAuto, hwndCbTransAuto]: setFont(h, hFont)
  atualizarAbaTranscricao()
  recarregarControlesGeral()
  recarregarControlesSons()
  recarregarControlesDispositivos()
  aplicarTextosConfiguracoes()

proc abrirConfiguracoes*(hwndOwner: HWND, hFont: HFONT) =
  if hwndCfg != 0:
    discard SetForegroundWindow(hwndCfg)
    return
  let hInst = cast[HINSTANCE](GetModuleHandle(nil))
  registrarClasse(hInst)
  iniciarTranscricao(hwndOwner)   # lê a transcrição salva e guarda a cópia para o Cancelar
  hwndCfg = CreateWindowExW(WS_EX_DLGMODALFRAME, CLASSE, t("Configurações", "Settings", "Ajustes"),
    WS_POPUP or WS_CAPTION or WS_SYSMENU,
    0, 0, LARGURA, ALTURA, hwndOwner, 0, hInst, nil)
  if hwndCfg == 0: return
  criarControles(hwndCfg, hInst, hFont)
  layout(hwndCfg)   # WM_SIZE já disparou antes dos controles existirem (durante o CreateWindowExW)
  tema.aplicarFundoJanela(hwndCfg)
  centralizar(hwndCfg, hwndOwner, LARGURA, ALTURA)
  snapshotAbertura = capturarSnapshot()   # estado para "Cancelar"/Esc desfazerem, tirado só agora:
                                          # depois de criarControles já ter carregado tudo do disco
  if hwndOwner != 0: discard EnableWindow(hwndOwner, FALSE)
  discard ShowWindow(hwndCfg, SW_SHOW)
  discard SetFocus(hwndTabs)

  var msg: MSG
  while GetMessageW(msg.addr, 0, 0, 0) != 0:
    if consumirTeclaAtalho(msg): continue
    if msg.message == WM_KEYDOWN and msg.wParam == VK_TAB and
       (GetKeyState(VK_CONTROL) and 0x8000) != 0 and (GetKeyState(VK_MENU) and 0x8000) == 0 and
       (msg.lParam and (1 shl 30)) == 0:
      let passo = if (GetKeyState(VK_SHIFT) and 0x8000) != 0: -1 else: 1
      avancarAba(passo)
      continue
    if hwndCfg == 0 or IsDialogMessage(hwndCfg, msg.addr) == 0:
      discard TranslateMessage(msg.addr)
      discard DispatchMessageW(msg.addr)
    if hwndCfg == 0: break

  if hwndOwner != 0:
    discard EnableWindow(hwndOwner, TRUE)
    discard SetForegroundWindow(hwndOwner)
    discard SetFocus(hwndOwner)

proc aplicarIdiomaConfig() =
  aplicarTextosConfiguracoes()
  if hwndListaSons != 0: atualizarPainelSomSelecionado()
  if hwndCbSaida != 0: recarregarControlesDispositivos()

aoMudarIdioma(aplicarIdiomaConfig)
