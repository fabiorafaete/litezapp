## Settings, General page: language, theme, opening and closing, notices and the shortcut that shows the window.

import winim/lean
import accessibility, autostart, config, emojis, i18n, background, question_dialog, semver, settings_controls, theme, winutil

const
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
  ID_CB_UPDATE_CHANNEL  = 211
  MOD_ALT_MOSTRAR = 0x0001
  MOD_CTRL_MOSTRAR = 0x0002
  MOD_SHIFT_MOSTRAR = 0x0004
  MOD_WIN_MOSTRAR = 0x0008
  IDIOMAS_TEXTO = ["Português", "English", "Español"]   # i18n-ok: idiomas pelo nome nativo

var
  hwndCbIdioma, hwndChkAutostart, hwndChkMinimizar, hwndChkConfirmar: HWND
  hwndCbTema, hwndChkAutoUpdate, hwndChkNotificacao, hwndBtnRestaurar: HWND
  hwndLblIdioma, hwndLblTema, hwndLblAtalho, hwndEditAtalho: HWND
  hwndBtnDefinirAtalho, hwndBtnLimparAtalho: HWND
  channelLabel, channelCombo: HWND
  capturandoAtalho = false
  afterDefaults*: proc () {.nimcall.} = nil   ## "Restore defaults" also changed the other pages: the window fills them again

type GeneralSnapshot* = object
  idioma: config.Idioma
  autostart, minimizar, confirmar, autoUpdate, notificacao: bool
  tema: config.Tema
  channel: ReleaseChannel
  atalhoMods, atalhoTecla: int

proc nomesTemas(): array[3, string] =
  [t("Claro", "Light", "Claro"),
   t("Escuro", "Dark", "Oscuro"),
   t("Seguir o sistema", "Match the system", "Seguir el sistema")]

proc channelNames(): array[2, string] =
  [t("Estável", "Stable", "Estable"),
   t("Alfa, com novidades ainda em teste", "Alpha, with features still being tested",
     "Alfa, con novedades todavía en prueba")]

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
  if hwndBtnRestaurar != 0: setWinText(hwndBtnRestaurar, t("Restaurar padrões", "Restore defaults", "Restaurar valores"))
  if hwndLblAtalho != 0: setWinText(hwndLblAtalho, t("Atalho atual", "Current shortcut", "Atajo actual"))
  if hwndEditAtalho != 0: setWinText(hwndEditAtalho, textoCampoAtalho())
  if hwndBtnDefinirAtalho != 0: setWinText(hwndBtnDefinirAtalho, t("Definir atalho", "Set shortcut", "Definir atajo"))
  if hwndBtnLimparAtalho != 0: setWinText(hwndBtnLimparAtalho, t("Limpar atalho", "Clear shortcut", "Quitar atajo"))
  atualizarCampoAtalho()
  definirDica(hwndChkMinimizar, t("O programa continua aberto e avisando as mensagens novas.",
    "The program stays open and keeps telling you about new messages.",
    "El programa sigue abierto y avisando de los mensajes nuevos."))
  definirDica(hwndChkNotificacao, t("Conversas silenciadas não mostram notificação.",
    "Muted chats do not show a notification.", "Los chats silenciados no muestran notificación."))
  definirDica(hwndBtnDefinirAtalho, t("Funciona mesmo com outro programa na frente.",
    "Works even with another program in front.", "Funciona incluso con otro programa delante."))
  definirDica(hwndBtnRestaurar, t("Inclui dispositivos de som e mídia. Sons e transcrições ficam como estão.",
    "Includes sound devices and media. Sounds and transcripts stay as they are.",
    "Incluye dispositivos de sonido y multimedia. Los sonidos y las transcripciones quedan como están."))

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

proc captureShortcutKey*(msg: MSG): bool =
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

proc capturingShortcut*(): bool = capturandoAtalho

proc stopCapture*() =
  ## Closing the window in the middle of "Set shortcut": the next time it opens, the keys work normally.
  capturandoAtalho = false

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
  if not capturandoAtalho:
    atualizarCampoAtalho()
    let at = config.atalhoMostrar()
    if not aplicarAtalhoMostrar(at.mods, at.tecla):
      falar(t("Essa combinação já está em uso por outro programa.",
              "That combination is already in use by another program.",
              "Esa combinación ya está en uso por otro programa."))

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
      if askQuestion(settingsWindow,
          t("Restaurar padrões", "Restore defaults", "Restaurar valores"),
          t("Voltar as opções para o padrão?", "Put the options back to the defaults?",
            "¿Volver las opciones a los valores iniciales?"),
          t("Voltam ao padrão as opções das abas Geral, Dispositivos de som e Mídia.\n\n" &
            "Os sons do programa, as transcrições e as suas conversas não mudam.",
            "The options on the General, Sound devices and Media tabs go back to the defaults.\n\n" &
            "The program sounds, the transcripts and your chats do not change.",
            "Vuelven a los valores iniciales las opciones de las pestañas General, Dispositivos de sonido y Multimedia.\n\n" &
            "Los sonidos del programa, las transcripciones y tus chats no cambian."),
          t("Restaurar", "Restore", "Restaurar"), t("Cancelar", "Cancel", "Cancelar")):
        capturandoAtalho = false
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
  let quadroAvisos = newGroup(hInst, pai, gcAvisos, 8, y0 + 206, GROUP_WIDTH, 110)
  hwndChkAutoUpdate = newCheckbox(hInst, pai, ID_CHK_AUTO_UPDATE, 16, y0 + 226, 440)
  channelLabel = newLabel(hInst, pai, 16, y0 + 256, 140, 20)
  channelCombo = newCombo(hInst, pai, ID_CB_UPDATE_CHANNEL, 160, y0 + 254, 300, channelNames())
  hwndChkNotificacao = newCheckbox(hInst, pai, ID_CHK_NOTIFICACAO, 16, y0 + 286, 440)
  let quadroAtalho = newGroup(hInst, pai, gcAtalho, 8, y0 + 324, GROUP_WIDTH, 92)
  hwndLblAtalho = newLabel(hInst, pai, 16, y0 + 348, 140, 20)
  hwndEditAtalho = CreateWindowExW(WS_EX_CLIENTEDGE, "EDIT", "",
    WS_CHILD or WS_TABSTOP or ES_READONLY or ES_AUTOHSCROLL,
    160, (y0 + 344).int32, 400, 26, pai, cast[HMENU](ID_EDIT_ATALHO), hInst, nil)
  hwndBtnDefinirAtalho = newButton(hInst, pai, ID_BTN_DEFINIR_ATALHO, 160, y0 + 378, 140)
  hwndBtnLimparAtalho = newButton(hInst, pai, ID_BTN_LIMPAR_ATALHO, 308, y0 + 378, 140)
  hwndBtnRestaurar = newButton(hInst, pai, ID_BTN_RESTAURAR, 16, y0 + 428, 170, WS_GROUP)
  for h in [hwndLblIdioma, hwndChkAutostart, hwndChkAutoUpdate, hwndLblAtalho]: startGroup(h)
  result = @[quadroAparencia, hwndLblIdioma, hwndCbIdioma, hwndLblTema, hwndCbTema,
             quadroInicio, hwndChkAutostart, hwndChkMinimizar, hwndChkConfirmar,
             quadroAvisos, hwndChkAutoUpdate, channelLabel, channelCombo, hwndChkNotificacao,
             quadroAtalho, hwndLblAtalho, hwndEditAtalho, hwndBtnDefinirAtalho, hwndBtnLimparAtalho, hwndBtnRestaurar]

proc takeSnapshot*(): GeneralSnapshot =
  let atalho = config.atalhoMostrar()
  GeneralSnapshot(idioma: config.idioma(), autostart: autostart.autostartAtivo(),
    minimizar: config.minimizarBandejaAoFechar(), confirmar: config.confirmarAntesSair(), tema: config.tema(),
    channel: config.updateChannel(),
    autoUpdate: config.verificarAtualizacoesAuto(), notificacao: config.mostrarNotificacaoMensagem(),
    atalhoMods: atalho.mods, atalhoTecla: atalho.tecla)

proc restore*(s: GeneralSnapshot) =
  ## Only what changed: the language writes every text of the program again, and the theme paints every window.
  capturandoAtalho = false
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
  config.definirAtalhoMostrar(s.atalhoMods, s.atalhoTecla)
  loadValues()
