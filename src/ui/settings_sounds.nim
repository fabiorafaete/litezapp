## Settings, Program sounds page: volumes, and each sound (on or off, and its file).

import winim/lean
import accessibility, i18n, settings_controls, sounds, winutil

const
  # Trackbar (msctls_trackbar32): winim/lean has no commctrl.nim.
  TBS_HORZ      = 0x0
  TBS_AUTOTICKS = 0x1
  TBM_GETPOS    = WM_USER
  TBM_SETPOS    = WM_USER + 5
  TBM_SETRANGE  = WM_USER + 6
  ID_TRACK_VOL_GERAL   = 300
  ID_TRACK_VOL_LIGACAO = 301
  ID_LISTA_SONS        = 340   ## lista única com os sons: setas navega e toca cada um; Tab sai dela
  ID_CHK_SOM_SEL       = 341   ## ativa/desativa o som atualmente selecionado na lista
  ID_CB_ARQUIVO_SEL    = 342   ## combo com os arquivos do som selecionado — só aparece com "Alterar som"
  ID_BTN_ALTERAR_SOM   = 343   ## abre o combo acima para trocar o arquivo do som selecionado na lista

var
  hwndTrackVolGeral, hwndTrackVolLigacao: HWND
  hwndListaSons: HWND                   ## one list with every sound: the arrows move and play
  hwndChkSomSel, hwndCbArquivoSel: HWND ## state and file of the sound selected in the list
  hwndBtnAlterarSom: HWND
  hwndLblVolGeral, hwndLblVolLigacao, hwndLblListaSons: HWND
  arquivosDoComboSel: seq[string]       ## files in the combo (index 0 = default), for the selected sound only
  silenciarListaSons = false

type SoundsSnapshot* = object
  volumeGeral, volumeLigacao: int
  active: array[Som, bool]
  file: array[Som, string]

proc nomesSons(): array[Som, string] =
  [t("Mensagem", "Message", "Mensaje"),
   t("Grupo", "Group", "Grupo"),
   t("Mensagem com o LiteZapp fora da tela", "Message while LiteZapp is in the background", "Mensaje con LiteZapp en segundo plano"),
   t("Ligação recebida", "Incoming call", "Llamada entrante"),
   t("Mensagem enviada", "Message sent", "Mensaje enviado"),
   t("Início da gravação", "Recording started", "Inicio de la grabación"),
   t("Envio da gravação", "Recording sent", "Envío de la grabación"),
   t("Nova mensagem na conversa aberta", "New message in the open chat", "Mensaje nuevo en el chat abierto"),
   t("Chamando (ligação feita)", "Calling (outgoing call)", "Llamando (llamada hecha)"),
   t("Ligação encerrada", "Call ended", "Llamada finalizada"),
   t("Carregando conversas", "Loading chats", "Cargando chats"),
   t("Conversas carregadas", "Chats loaded", "Chats cargados"),
   t("Próxima mensagem de voz", "Next voice message", "Siguiente mensaje de voz"),
   t("Fim das mensagens de voz", "End of voice messages", "Fin de los mensajes de voz"),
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

proc somSelecionado(): Som =
  ## Som da linha atualmente selecionada na lista (nunca -1: a lista sempre tem seleção após criada).
  let i = SendMessageW(hwndListaSons, LB_GETCURSEL, 0, 0).int
  Som(max(0, min(Som.high.ord, i)))

proc atualizarPainelSomSelecionado() =
  ## Reflete na checkbox lateral e no combo escondido (hwndCbArquivoSel) o som atualmente selecionado
  ## na lista — chamado sempre que a seleção muda, para o painel nunca mostrar o estado do som errado.
  let s = somSelecionado()
  setChecked(hwndChkSomSel, sounds.somAtivo(s))
  let trocavel = sounds.somEhTrocavel(s)
  if trocavel:
    let arquivos = sounds.listarArquivosSons()
    arquivosDoComboSel = @[""] & arquivos   # índice 0 = "" (volta ao arquivo padrão)
    discard SendMessageW(hwndCbArquivoSel, CB_RESETCONTENT, 0, 0)
    for item in @[textoArquivoPadrao()] & arquivos:
      var w = utf8ToWchar(item)
      discard SendMessageW(hwndCbArquivoSel, CB_ADDSTRING, 0, cast[LPARAM](w[0].addr))
    let arquivoAtual = sounds.arquivoDoSom(s)
    var idx = 0
    for i, nome in arquivosDoComboSel:
      if i > 0 and nome == arquivoAtual: idx = i
    discard SendMessageW(hwndCbArquivoSel, CB_SETCURSEL, idx.WPARAM, 0)
  else:
    arquivosDoComboSel = @[]
    discard SendMessageW(hwndCbArquivoSel, CB_RESETCONTENT, 0, 0)
  discard EnableWindow(hwndBtnAlterarSom, if trocavel: TRUE else: FALSE)

proc applyTexts*() =
  if hwndListaSons == 0: return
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
  if hwndCbArquivoSel != 0: definirNomeAcessivel(hwndCbArquivoSel, t("Arquivo do som", "Sound file", "Archivo del sonido"))
  atualizarPainelSomSelecionado()

proc loadValues*() =
  discard SendMessageW(hwndTrackVolGeral, TBM_SETPOS, 1.WPARAM, sounds.volumeSons().LPARAM)
  discard SendMessageW(hwndTrackVolLigacao, TBM_SETPOS, 1.WPARAM, sounds.volumeLigacao().LPARAM)
  if SendMessageW(hwndListaSons, LB_GETCURSEL, 0, 0).int < 0:
    discard SendMessageW(hwndListaSons, LB_SETCURSEL, 0.WPARAM, 0)
  atualizarPainelSomSelecionado()

proc hideFilePicker*() =
  ## The file combo is not one of the controls of the page: only "Change sound" shows it.
  if hwndCbArquivoSel != 0: discard ShowWindow(hwndCbArquivoSel, SW_HIDE)

proc handleScroll*(control: HWND) =
  if control == hwndTrackVolGeral: sounds.definirVolume(SendMessageW(control, TBM_GETPOS, 0, 0).int)
  elif control == hwndTrackVolLigacao: sounds.definirVolumeLigacao(SendMessageW(control, TBM_GETPOS, 0, 0).int)

proc extraControls*(): seq[HWND] = @[hwndCbArquivoSel]   ## outside the page (see hideFilePicker), still need the font

proc handleCommand*(id, code: int) =
  case id
  of ID_LISTA_SONS:
    # LBN_SELCHANGE: usuário moveu a seleção com as setas (ou clicou) — toca o som na hora.
    if code == LBN_SELCHANGE:
      if silenciarListaSons: return
      let i = SendMessageW(hwndListaSons, LB_GETCURSEL, 0, 0).int
      if i >= 0:
        atualizarPainelSomSelecionado()
        sounds.tocarPrevia(Som(i))   # corta a prévia anterior
  of ID_CHK_SOM_SEL:
    if code == BN_CLICKED:
      sounds.definirAtivo(somSelecionado(), isChecked(hwndChkSomSel))
      if not isChecked(hwndChkSomSel): sounds.pararPrevia()
  of ID_BTN_ALTERAR_SOM:
    # Tab a partir da lista chega aqui. O combo de arquivos fica escondido o resto do tempo; o botão
    # só o mostra e já abre o menu, para o usuário escolher na hora sem precisar de mais um Tab.
    if code == BN_CLICKED:
      if sounds.somEhTrocavel(somSelecionado()):
        discard ShowWindow(hwndCbArquivoSel, SW_SHOW)
        discard SetFocus(hwndCbArquivoSel)
        discard SendMessageW(hwndCbArquivoSel, CB_SHOWDROPDOWN, TRUE.WPARAM, 0)
      else:
        falar(t("Esse som é do próprio aplicativo e não pode ser trocado.", "This sound belongs to the app and can't be changed.", "Este sonido es propio de la aplicación y no se puede cambiar."))
  of ID_CB_ARQUIVO_SEL:
    if code == CBN_SELCHANGE:
      let i = SendMessageW(hwndCbArquivoSel, CB_GETCURSEL, 0, 0).int
      if i >= 0 and i < arquivosDoComboSel.len:
        discard sounds.definirSom(somSelecionado(), arquivosDoComboSel[i])   # índice 0 = volta ao padrão
    elif code == CBN_CLOSEUP:
      # Dropdown fechado (com ou sem escolha nova): esconde o combo de novo e devolve o foco ao botão,
      # assim ele só aparece durante a escolha, igual um menu.
      discard ShowWindow(hwndCbArquivoSel, SW_HIDE)
      discard SetFocus(hwndBtnAlterarSom)
  else: discard

proc trackbarVolume(hwnd: HINSTANCE, pai: HWND, id, x, y, w: int): HWND =
  result = CreateWindowW("msctls_trackbar32", "",
    WS_CHILD or WS_TABSTOP or TBS_HORZ or TBS_AUTOTICKS, x.int32, y.int32, w.int32, 28,
    pai, cast[HMENU](id), hwnd, nil)
  discard SendMessageW(result, TBM_SETRANGE, 1.WPARAM, MAKELONG(0, 100).LPARAM)

proc createPage*(hInst: HINSTANCE, pai: HWND): seq[HWND] =
  let y0 = CONTENT_TOP
  result = @[newGroup(hInst, pai, gcVolumes, 8, y0, GROUP_WIDTH, 96)]
  hwndLblVolGeral = newLabel(hInst, pai, 16, y0 + 24, 150, 20)
  hwndTrackVolGeral = trackbarVolume(hInst, pai, ID_TRACK_VOL_GERAL, 170, y0 + 20, 280)
  hwndLblVolLigacao = newLabel(hInst, pai, 16, y0 + 56, 150, 34)
  hwndTrackVolLigacao = trackbarVolume(hInst, pai, ID_TRACK_VOL_LIGACAO, 170, y0 + 56, 280)
  startGroup(hwndLblVolGeral)
  result.add [hwndLblVolGeral, hwndTrackVolGeral, hwndLblVolLigacao, hwndTrackVolLigacao]

  # Lista única dos sons: setas (ou clique) andam item a item e tocam cada um na hora (LBN_SELCHANGE
  # em handleCommand). Tab sai da lista normalmente — vai para a checkbox e depois "Alterar som".
  let yLista = y0 + 124
  result.add newGroup(hInst, pai, gcSons, 8, y0 + 104, GROUP_WIDTH, 230)
  hwndLblListaSons = newLabel(hInst, pai, 16, yLista, 250, 20)
  hwndListaSons = CreateWindowW("LISTBOX", "",
    WS_CHILD or WS_TABSTOP or WS_VSCROLL or WS_BORDER or LBS_NOTIFY or LBS_HASSTRINGS,
    16.int32, (yLista + 22).int32, 260, 180, pai, cast[HMENU](ID_LISTA_SONS), hInst, nil)
  for nome in nomesSons():
    var w = utf8ToWchar(nome)
    discard SendMessageW(hwndListaSons, LB_ADDSTRING, 0, cast[LPARAM](w[0].addr))
  discard SendMessageW(hwndListaSons, LB_SETCURSEL, 0.WPARAM, 0)

  # Painel lateral do som selecionado: checkbox "ativado" e botão "Alterar som" (handleCommand).
  # O combo de arquivos fica escondido (SW_HIDE) — "Alterar som" é quem mostra e abre, como um menu;
  # ele próprio não é tabstop, então não ocupa um Tab extra enquanto está escondido.
  let xPainel = 296
  hwndChkSomSel = newCheckbox(hInst, pai, ID_CHK_SOM_SEL, xPainel, yLista + 22, 220)
  hwndBtnAlterarSom = newButton(hInst, pai, ID_BTN_ALTERAR_SOM, xPainel, yLista + 54, 160)
  hwndCbArquivoSel = CreateWindowW("COMBOBOX", "", WS_CHILD or WS_VSCROLL or CBS_DROPDOWNLIST,
    xPainel.int32, (yLista + 54).int32, 220, 200, pai, cast[HMENU](ID_CB_ARQUIVO_SEL), hInst, nil)
  discard ShowWindow(hwndCbArquivoSel, SW_HIDE)
  # hwndCbArquivoSel não entra em `result`: mostrarAba troca de aba com ShowWindow incondicional, e
  # ele só deve aparecer quando "Alterar som" o abre (CBN_CLOSEUP, em handleCommand, escondendo-o
  # de novo) — nunca por troca de aba.
  startGroup(hwndLblListaSons)
  result.add [hwndLblListaSons, hwndListaSons, hwndChkSomSel, hwndBtnAlterarSom]

proc takeSnapshot*(): SoundsSnapshot =
  result.volumeGeral = sounds.volumeSons()
  result.volumeLigacao = sounds.volumeLigacao()
  for s in Som:
    result.active[s] = sounds.somAtivo(s)
    if sounds.somEhTrocavel(s): result.file[s] = sounds.arquivoDoSom(s)

proc restore*(s: SoundsSnapshot) =
  if takeSnapshot() == s: return
  sounds.definirVolume(s.volumeGeral)
  sounds.definirVolumeLigacao(s.volumeLigacao)
  let files = sounds.listarArquivosSons()
  for sound in Som:
    sounds.definirAtivo(sound, s.active[sound])
    if sounds.somEhTrocavel(sound):
      discard sounds.definirSom(sound, (if s.file[sound] in files: s.file[sound] else: ""))
  loadValues()
