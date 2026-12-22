## Settings, General page: language, theme, opening and closing, and notices.

import winim/lean
import accessibility, autostart, config, emojis, i18n, locked_chats, question_dialog, semver, settings_controls, theme, winutil

const
  ID_CB_IDIOMA        = 200
  ID_CHK_AUTOSTART    = 201
  ID_CHK_MINIMIZAR    = 202
  ID_CHK_CONFIRMAR    = 203
  ID_CB_TEMA          = 204
  ID_CHK_AUTO_UPDATE  = 205
  ID_CHK_NOTIFICACAO  = 206
  ID_BTN_RESTAURAR    = 207
  ID_CB_UPDATE_CHANNEL  = 211
  ID_CB_UNREAD_COUNT = 212
  ID_BTN_LOCKED = 213
  IDIOMAS_TEXTO = ["Português", "English", "Español"]   # i18n-ok: idiomas pelo nome nativo

var
  hwndCbIdioma, hwndChkAutostart, hwndChkMinimizar, hwndChkConfirmar: HWND
  hwndCbTema, hwndChkAutoUpdate, hwndChkNotificacao, hwndBtnRestaurar: HWND
  hwndLblIdioma, hwndLblTema: HWND
  channelLabel, channelCombo: HWND
  unreadLabel, unreadCombo: HWND
  lockedButton: HWND
  afterDefaults*: proc () {.nimcall.} = nil   ## "Restore defaults" also changed the other pages: the window fills them again
  unreadCountChanged*: proc () {.nimcall.} = nil   ## the window title and the tray are written again

type GeneralSnapshot* = object
  idioma: config.Idioma
  autostart, minimizar, confirmar, autoUpdate, notificacao: bool
  tema: config.Tema
  channel: ReleaseChannel
  unread: UnreadCount

proc nomesTemas(): array[3, string] =
  [t("Claro", "Light", "Claro"),
   t("Escuro", "Dark", "Oscuro"),
   t("Seguir o sistema", "Match the system", "Seguir el sistema")]

proc channelNames(): array[2, string] =
  [t("Estável", "Stable", "Estable"),
   t("Alfa, com novidades ainda em teste", "Alpha, with features still being tested",
     "Alfa, con novedades todavía en prueba")]

proc unreadCountNames(): array[2, string] =
  [t("Mensagens", "Messages", "Mensajes"), t("Conversas", "Chats", "Chats")]

proc applyTexts*() =
  if hwndLblIdioma == 0: return
  if hwndLblIdioma != 0: setWinText(hwndLblIdioma, t("Idioma", "Language", "Idioma"))
  if hwndChkAutostart != 0: setWinText(hwndChkAutostart, t("Abrir o LiteZapp ao iniciar o Windows", "Open LiteZapp when Windows starts", "Abrir LiteZapp al iniciar Windows"))
  if hwndChkMinimizar != 0: setWinText(hwndChkMinimizar, t("Minimizar para a bandeja ao fechar", "Minimize to the tray when closing", "Minimizar a la bandeja al cerrar"))
  if hwndChkConfirmar != 0: setWinText(hwndChkConfirmar, t("Confirmar antes de sair do LiteZapp", "Confirm before leaving LiteZapp", "Confirmar antes de salir de LiteZapp"))
  if hwndLblTema != 0: setWinText(hwndLblTema, t("Tema", "Theme", "Tema"))
  if hwndCbTema != 0: fillCombo(hwndCbTema, nomesTemas(), config.tema().ord)
  if hwndChkAutoUpdate != 0: setWinText(hwndChkAutoUpdate, t("Verificar atualizações automaticamente", "Check for updates automatically", "Buscar actualizaciones automáticamente"))
  if channelLabel != 0: setWinText(channelLabel, t("Canal de atualização", "Update channel", "Canal de actualización"))
  if channelCombo != 0: fillCombo(channelCombo, channelNames(), config.updateChannel().ord)
  if hwndChkNotificacao != 0: setWinText(hwndChkNotificacao, t("Mostrar notificação ao receber mensagem", "Show a notification when a message arrives", "Mostrar una notificación al recibir un mensaje"))
  if unreadLabel != 0: setWinText(unreadLabel, t("Contar não lidas por", "Count unread by", "Contar no leídos por"))
  if unreadCombo != 0: fillCombo(unreadCombo, unreadCountNames(), config.unreadCount().ord)
  if lockedButton != 0: setWinText(lockedButton, t("PIN e ocultação", "PIN and hiding", "PIN y ocultación"))
  if hwndBtnRestaurar != 0: setWinText(hwndBtnRestaurar, t("Restaurar padrões", "Restore defaults", "Restaurar valores"))
  definirDica(hwndChkMinimizar, t("O programa continua aberto e avisando as mensagens novas.",
    "The program stays open and keeps telling you about new messages.",
    "El programa sigue abierto y avisando de los mensajes nuevos."))
  definirDica(hwndChkNotificacao, t("Desmarcada, fora da janela só toca o som, que se desliga em Sons do programa. Conversas silenciadas nunca avisam.",
    "When unchecked, only the sound plays outside the window, and it is turned off in Program sounds. Muted chats never notify.",
    "Desmarcada, fuera de la ventana solo suena el sonido, que se desactiva en Sonidos del programa. Los chats silenciados nunca avisan."))
  definirDica(unreadCombo, t("Vale para o título da janela, o ícone da bandeja e o atalho que diz as não lidas. Silenciadas não contam.",
    "Applies to the window title, the tray icon and the shortcut that says what is unread. Muted chats do not count.",
    "Vale para el título de la ventana, el icono de la bandeja y el atajo que dice lo no leído. Los silenciados no cuentan."))
  definirDica(lockedButton, t("Pede um PIN para abrir as conversas trancadas e pode ocultar a linha delas. Vale na hora, mesmo com Cancelar.",
    "Asks for a PIN to open the locked chats and can hide their row. It applies at once, even with Cancel.",
    "Pide un PIN para abrir los chats bloqueados y puede ocultar su fila. Vale al momento, incluso con Cancelar."))
  definirDica(hwndBtnRestaurar, t("Inclui dispositivos de som e mídia. Sons, atalhos e transcrições ficam como estão.",
    "Includes sound devices and media. Sounds, shortcuts and transcripts stay as they are.",
    "Incluye dispositivos de sonido y multimedia. Los sonidos, los atajos y las transcripciones quedan como están."))

proc loadValues*() =
  ## Lê o estado atual (config.cfg + registro do Windows) e reflete nos controles — usado ao abrir
  ## a janela e depois de "Restaurar padrões".
  discard SendMessageW(hwndCbIdioma, CB_SETCURSEL, config.idioma().ord.WPARAM, 0)
  setChecked(hwndChkAutostart, autostart.autostartAtivo())
  setChecked(hwndChkMinimizar, config.minimizarBandejaAoFechar())
  setChecked(hwndChkConfirmar, config.confirmarAntesSair())
  discard SendMessageW(hwndCbTema, CB_SETCURSEL, config.tema().ord.WPARAM, 0)
  setChecked(hwndChkAutoUpdate, config.verificarAtualizacoesAuto())
  discard SendMessageW(channelCombo, CB_SETCURSEL, config.updateChannel().ord.WPARAM, 0)
  setChecked(hwndChkNotificacao, config.mostrarNotificacaoMensagem())
  discard SendMessageW(unreadCombo, CB_SETCURSEL, config.unreadCount().ord.WPARAM, 0)

proc handleCommand*(id, code: int) =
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
      let quer = isChecked(hwndChkAutostart)
      if not autostart.definirAutostart(quer):
        setChecked(hwndChkAutostart, not quer)   # falhou: volta ao estado anterior
        falar(t("Não foi possível alterar a inicialização com o Windows.",
                "Could not change the Windows startup setting.",
                "No se pudo cambiar el inicio con Windows."))
  of ID_CHK_MINIMIZAR:
    if code == BN_CLICKED: config.definirMinimizarBandejaAoFechar(isChecked(hwndChkMinimizar))
  of ID_CHK_CONFIRMAR:
    if code == BN_CLICKED: config.definirConfirmarAntesSair(isChecked(hwndChkConfirmar))
  of ID_CB_TEMA:
    if code == CBN_SELCHANGE:
      let i = SendMessageW(hwndCbTema, CB_GETCURSEL, 0, 0).int
      config.definirTema(config.Tema(i))
      theme.recarregar()
  of ID_CHK_AUTO_UPDATE:
    if code == BN_CLICKED: config.definirVerificarAtualizacoesAuto(isChecked(hwndChkAutoUpdate))
  of ID_CB_UPDATE_CHANNEL:
    if code == CBN_SELCHANGE:
      let i = SendMessageW(channelCombo, CB_GETCURSEL, 0, 0).int
      if i in 0 .. ord(high(ReleaseChannel)): config.setUpdateChannel(ReleaseChannel(i))
  of ID_CHK_NOTIFICACAO:
    if code == BN_CLICKED: config.definirMostrarNotificacaoMensagem(isChecked(hwndChkNotificacao))
  of ID_CB_UNREAD_COUNT:
    if code == CBN_SELCHANGE:
      let i = SendMessageW(unreadCombo, CB_GETCURSEL, 0, 0).int
      if i in 0 .. ord(high(UnreadCount)):
        config.setUnreadCount(UnreadCount(i))
        if unreadCountChanged != nil: unreadCountChanged()
  of ID_BTN_LOCKED:
    if code == BN_CLICKED:
      manageProtection(settingsWindow)
      discard SetFocus(lockedButton)
  of ID_BTN_RESTAURAR:
    if code == BN_CLICKED:
      if askQuestion(settingsWindow,
          t("Restaurar padrões", "Restore defaults", "Restaurar valores"),
          t("Voltar as opções para o padrão?", "Put the options back to the defaults?",
            "¿Volver las opciones a los valores iniciales?"),
          t("Voltam ao padrão as opções das abas Geral, Dispositivos de som e Mídia.\n\n" &
            "Os sons do programa, os atalhos, as transcrições e as suas conversas não mudam.",
            "The options on the General, Sound devices and Media tabs go back to the defaults.\n\n" &
            "The program sounds, the shortcuts, the transcripts and your chats do not change.",
            "Vuelven a los valores iniciales las opciones de las pestañas General, Dispositivos de sonido y Multimedia.\n\n" &
            "Los sonidos del programa, los atajos, las transcripciones y tus chats no cambian."),
          t("Restaurar", "Restore", "Restaurar"), t("Cancelar", "Cancel", "Cancelar")):
        config.restaurarPadroes()
        if autostart.autostartAtivo(): discard autostart.definirAutostart(false)
        theme.recarregar()
        definirIdiomaEmojis(config.codigoIdioma())
        notificarIdioma()
        loadValues()
        if afterDefaults != nil: afterDefaults()
  else: discard

proc createPage*(hInst: HINSTANCE, pai: HWND): seq[HWND] =
  let y0 = CONTENT_TOP
  let quadroAparencia = newGroup(hInst, pai, gcAparencia, 8, y0, GROUP_WIDTH, 84)
  hwndLblIdioma = newLabel(hInst, pai, 16, y0 + 22, 140, 20)
  hwndCbIdioma = newCombo(hInst, pai, ID_CB_IDIOMA, 160, y0 + 20, 220, IDIOMAS_TEXTO)
  hwndLblTema = newLabel(hInst, pai, 16, y0 + 54, 140, 20)
  hwndCbTema = newCombo(hInst, pai, ID_CB_TEMA, 160, y0 + 52, 220, nomesTemas())
  let quadroInicio = newGroup(hInst, pai, gcInicio, 8, y0 + 92, GROUP_WIDTH, 106)
  hwndChkAutostart = newCheckbox(hInst, pai, ID_CHK_AUTOSTART, 16, y0 + 112, 440)
  hwndChkMinimizar = newCheckbox(hInst, pai, ID_CHK_MINIMIZAR, 16, y0 + 140, 440)
  hwndChkConfirmar = newCheckbox(hInst, pai, ID_CHK_CONFIRMAR, 16, y0 + 168, 440)
  let quadroAvisos = newGroup(hInst, pai, gcAvisos, 8, y0 + 206, GROUP_WIDTH, 142)
  hwndChkAutoUpdate = newCheckbox(hInst, pai, ID_CHK_AUTO_UPDATE, 16, y0 + 226, 440)
  channelLabel = newLabel(hInst, pai, 16, y0 + 256, 140, 20)
  channelCombo = newCombo(hInst, pai, ID_CB_UPDATE_CHANNEL, 160, y0 + 254, 300, channelNames())
  hwndChkNotificacao = newCheckbox(hInst, pai, ID_CHK_NOTIFICACAO, 16, y0 + 286, 440)
  unreadLabel = newLabel(hInst, pai, 16, y0 + 318, 140, 20)
  unreadCombo = newCombo(hInst, pai, ID_CB_UNREAD_COUNT, 160, y0 + 316, 220, unreadCountNames())
  let lockedGroup = newGroup(hInst, pai, gcLocked, 8, y0 + 356, GROUP_WIDTH, 60)
  lockedButton = newButton(hInst, pai, ID_BTN_LOCKED, 16, y0 + 376, 220)
  hwndBtnRestaurar = newButton(hInst, pai, ID_BTN_RESTAURAR, 16, y0 + 430, 170, WS_GROUP)
  for h in [hwndLblIdioma, hwndChkAutostart, hwndChkAutoUpdate, lockedButton]: startGroup(h)
  result = @[quadroAparencia, hwndLblIdioma, hwndCbIdioma, hwndLblTema, hwndCbTema,
             quadroInicio, hwndChkAutostart, hwndChkMinimizar, hwndChkConfirmar,
             quadroAvisos, hwndChkAutoUpdate, channelLabel, channelCombo, hwndChkNotificacao, unreadLabel, unreadCombo,
             lockedGroup, lockedButton, hwndBtnRestaurar]

proc takeSnapshot*(): GeneralSnapshot =
  GeneralSnapshot(idioma: config.idioma(), autostart: autostart.autostartAtivo(),
    minimizar: config.minimizarBandejaAoFechar(), confirmar: config.confirmarAntesSair(), tema: config.tema(),
    channel: config.updateChannel(), unread: config.unreadCount(),
    autoUpdate: config.verificarAtualizacoesAuto(), notificacao: config.mostrarNotificacaoMensagem())

proc restore*(s: GeneralSnapshot) =
  ## Only what changed: the language writes every text of the program again, and the theme paints every window.
  let now = takeSnapshot()
  if now == s: return
  if now.idioma != s.idioma:
    config.definirIdioma(s.idioma)
    definirIdiomaEmojis(config.codigoIdioma())
    notificarIdioma()
  if now.autostart != s.autostart: discard autostart.definirAutostart(s.autostart)
  config.definirMinimizarBandejaAoFechar(s.minimizar)
  config.definirConfirmarAntesSair(s.confirmar)
  if now.tema != s.tema:
    config.definirTema(s.tema)
    theme.recarregar()
  config.definirVerificarAtualizacoesAuto(s.autoUpdate)
  config.setUpdateChannel(s.channel)
  config.definirMostrarNotificacaoMensagem(s.notificacao)
  if now.unread != s.unread:
    config.setUnreadCount(s.unread)
    if unreadCountChanged != nil: unreadCountChanged()
  loadValues()
