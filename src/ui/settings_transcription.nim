## Settings, Transcripts page. The choices themselves live in transcription_choices.nim; here are the controls.

import winim/lean
import accessibility, transcription_choices, i18n, question_dialog, settings_controls, winutil

const
  ID_CHK_TRANSCREVER   = 800
  ID_CB_TRANS_MOTOR    = 801
  ID_CB_TRANS_QUALID   = 802   ## no computador; ocupa o mesmo lugar da chave (só um aparece)
  ID_BTN_TRANS_CHAVE   = 803   ## online
  ID_CB_TRANS_IDIOMA   = 804
  ID_CHK_TRANS_AUTO    = 805   ## toda mensagem de voz que chega é transcrita sozinha (as marcadas valem de qualquer jeito)

var
  hwndChkTranscrever, hwndCbTransMotor, hwndCbTransQualid, hwndBtnTransChave, hwndCbTransIdioma: HWND
  hwndLblTransMotor, hwndLblTransQualid, hwndLblTransIdioma: HWND
  hwndChkTransAuto: HWND
  qualidadePendente = false   ## quality changed and the download not asked for yet (it is, when leaving the combo)
  pageVisible = false

proc showChoices*(visible: bool) =
  ## Com a caixa "Transcrever" desmarcada, só ela aparece. Marcada, aparecem as escolhas;
  ## Qualidade (no computador) e Chave (online) ficam no mesmo lugar: só um aparece, conforme onde transcrever.
  pageVisible = visible
  if hwndCbTransQualid == 0: return
  let ligada = visible and transcricaoLigada()
  let vis: int32 = if ligada: SW_SHOW else: SW_HIDE
  for h in [groupWindows[gcTranscricao], hwndLblTransMotor, hwndCbTransMotor, hwndLblTransIdioma, hwndCbTransIdioma,
            hwndChkTransAuto]:
    discard ShowWindow(h, vis)
  let online = transcricaoOnline()
  let noPc: int32 = if ligada and not online: SW_SHOW else: SW_HIDE
  discard ShowWindow(hwndLblTransQualid, noPc)
  discard ShowWindow(hwndCbTransQualid, noPc)
  discard ShowWindow(hwndBtnTransChave, if ligada and online: SW_SHOW else: SW_HIDE)
  if visible: darTeclas(settingsWindow)

proc loadValues*() =
  setChecked(hwndChkTranscrever, transcricaoLigada())
  fillCombo(hwndCbTransMotor, nomesMotorTranscricao(), indiceMotorTranscricao())
  fillCombo(hwndCbTransQualid, nomesQualidadeTranscricao(), indiceQualidadeTranscricao())
  fillCombo(hwndCbTransIdioma, nomesIdiomaTranscricao(), indiceIdiomaTranscricao())
  setWinText(hwndBtnTransChave, textoTranscricaoChave())
  setChecked(hwndChkTransAuto, transcreverTodasSozinho())
  showChoices(pageVisible)

proc applyTexts*() =
  if hwndChkTranscrever != 0:
    setChecked(hwndChkTranscrever, transcricaoLigada())
    setChecked(hwndChkTransAuto, transcreverTodasSozinho())
    setWinText(hwndChkTranscrever, t("Transcrever mensagens de voz e áudios", "Transcribe voice messages and audio", "Transcribir mensajes de voz y audios"))
    setWinText(hwndLblTransMotor, t("Onde transcrever", "Where to transcribe", "Dónde transcribir"))
    setWinText(hwndLblTransQualid, t("Qualidade no computador", "On-computer quality", "Calidad en el equipo"))
    setWinText(hwndLblTransIdioma, t("Idioma da maioria das mensagens que você recebe",
      "Language of most messages you receive", "Idioma de la mayoría de los mensajes que recibes"))
    fillCombo(hwndCbTransMotor, nomesMotorTranscricao(), indiceMotorTranscricao())
    fillCombo(hwndCbTransQualid, nomesQualidadeTranscricao(), indiceQualidadeTranscricao())
    fillCombo(hwndCbTransIdioma, nomesIdiomaTranscricao(), indiceIdiomaTranscricao())
    setWinText(hwndBtnTransChave, textoTranscricaoChave())
    setWinText(hwndChkTransAuto, t("Transcrever automaticamente todas as mensagens de voz",
      "Automatically transcribe all voice messages",
      "Transcribir automáticamente todos los mensajes de voz"))
    definirDica(hwndCbTransMotor, t("No computador, o áudio não sai daqui. Online, ele vai para o serviço escolhido.",
      "On the computer, the audio never leaves it. Online, it goes to the chosen service.",
      "En el equipo, el audio no sale de aquí. En línea, va al servicio elegido."))
    definirDica(hwndCbTransQualid, t("Quanto maior, mais acerta, mais demora e mais espaço ocupa.",
      "The higher it is, the more accurate, the slower and the more space it takes.",
      "Cuanto mayor, más acierta, más tarda y más espacio ocupa."))
    definirDica(hwndChkTransAuto, t("Deixa o computador mais pesado, principalmente com grupos movimentados.",
      "Makes the computer heavier, mostly with busy groups.",
      "Hace más pesado el equipo, sobre todo con grupos con mucho movimiento."))

proc downloadPendingQuality*() =
  ## O download do modelo só começa quando o foco sai da caixa de qualidade (ou no OK),
  ## para as setas poderem andar pela lista sem baixar cada item.
  if not qualidadePendente: return
  qualidadePendente = false
  let aviso = baixarModeloTranscricao()
  if aviso.len > 0: falar(aviso, false)

proc confirmarTranscreverTodas(): bool =
  ## Marcou "Transcrever automaticamente todas as mensagens de voz": avisa que pesa. true = manter marcada.
  askQuestion(settingsWindow,
    t("Transcrição automática", "Automatic transcription", "Transcripción automática"),
    t("Transcrever automaticamente todas as mensagens de voz?", "Transcribe every voice message automatically?",
      "¿Transcribir automáticamente todos los mensajes de voz?"),
    t("Transcrever todas as mensagens de voz deixa o computador mais pesado: cada uma que chegar ocupa o " &
      "processador enquanto é transcrita, e grupos movimentados mandam muitas. Com um serviço online, " &
      "cada uma também gasta da sua cota.\n\n" &
      "Para só algumas conversas, deixe esta caixa desmarcada e marque cada conversa no menu dela " &
      "(tecla Aplicação, \"Transcrever mensagens de voz automaticamente\").",
      "Transcribing every voice message makes the computer heavier: each incoming one keeps the processor " &
      "busy while it is transcribed, and busy groups send many of them. With an online service, each one " &
      "also uses your quota.\n\n" &
      "For just some chats, leave this box unchecked and mark each chat in its menu " &
      "(Applications key, \"Transcribe voice messages automatically\").",
      "Transcribir todos los mensajes de voz hace más pesado el equipo: cada uno que llega ocupa el " &
      "procesador mientras se transcribe, y los grupos con mucho movimiento mandan muchos. Con un " &
      "servicio en línea, cada uno también gasta de tu cuota.\n\n" &
      "Para solo algunos chats, deja esta casilla sin marcar y marca cada chat en su menú " &
      "(tecla Aplicación, \"Transcribir mensajes de voz automáticamente\")."),
    t("Transcrever todas", "Transcribe all", "Transcribir todos"), t("Cancelar", "Cancel", "Cancelar"))

proc handleCommand*(id, code: int) =
  case id
  of ID_CHK_TRANSCREVER:
    if code == BN_CLICKED:
      definirTranscricaoLigada(isChecked(hwndChkTranscrever))
      showChoices(true)
  of ID_CB_TRANS_MOTOR:
    if code == CBN_SELCHANGE:
      definirMotorTranscricao(SendMessageW(hwndCbTransMotor, CB_GETCURSEL, 0, 0).int)
      setWinText(hwndBtnTransChave, textoTranscricaoChave())
      showChoices(true)
  of ID_CB_TRANS_QUALID:
    if code == CBN_SELCHANGE:
      definirQualidadeTranscricao(SendMessageW(hwndCbTransQualid, CB_GETCURSEL, 0, 0).int)
      qualidadePendente = true
    elif code == CBN_KILLFOCUS:
      downloadPendingQuality()
  of ID_CB_TRANS_IDIOMA:
    if code == CBN_SELCHANGE:
      definirIdiomaTranscricao(SendMessageW(hwndCbTransIdioma, CB_GETCURSEL, 0, 0).int)
  of ID_CHK_TRANS_AUTO:
    if code == BN_CLICKED:
      var marcada = isChecked(hwndChkTransAuto)
      if marcada and not confirmarTranscreverTodas():
        marcada = false
        setChecked(hwndChkTransAuto, false)
        discard SetFocus(hwndChkTransAuto)
        # Com leitor, a volta do foco já diz "não marcado"; sem ele, a voz do app avisa.
        if not leitorDeTelaAtivo(): falar(t("Desmarcada.", "Unchecked.", "Desmarcada."), false)
      definirTranscreverTodasSozinho(marcada)
  of ID_BTN_TRANS_CHAVE:
    if code == BN_CLICKED:
      pedirChaveTranscricao(settingsWindow)
      loadValues()          # o nome do serviço mostra "chave salva" ou "sem chave"
      discard SetFocus(hwndBtnTransChave)
      if not leitorDeTelaAtivo(): falar(getWinText(hwndBtnTransChave))
  else: discard

proc createPage*(hInst: HINSTANCE, pai: HWND): seq[HWND] =
  let y0 = CONTENT_TOP
  let larg = WINDOW_WIDTH - 48
  hwndChkTranscrever = newCheckbox(hInst, pai, ID_CHK_TRANSCREVER, 16, y0, 440)
  discard newGroup(hInst, pai, gcTranscricao, 8, y0 + 30, GROUP_WIDTH, 228)   # até a caixa "Transcrever automaticamente"
  hwndLblTransMotor = newLabel(hInst, pai, 16, y0 + 50, larg, 20)
  startGroup(hwndLblTransMotor)
  hwndCbTransMotor = newCombo(hInst, pai, ID_CB_TRANS_MOTOR, 16, y0 + 72, larg, newSeq[string]())
  hwndLblTransQualid = newLabel(hInst, pai, 16, y0 + 106, larg, 20)
  hwndCbTransQualid = newCombo(hInst, pai, ID_CB_TRANS_QUALID, 16, y0 + 128, larg, newSeq[string]())
  hwndBtnTransChave = CreateWindowW("BUTTON", "", WS_CHILD or WS_TABSTOP or BS_PUSHBUTTON or BS_LEFT,
    16, (y0 + 122).int32, larg.int32, 30, pai, cast[HMENU](ID_BTN_TRANS_CHAVE), hInst, nil)
  hwndLblTransIdioma = newLabel(hInst, pai, 16, y0 + 164, larg, 20)
  hwndCbTransIdioma = newCombo(hInst, pai, ID_CB_TRANS_IDIOMA, 16, y0 + 186, larg, newSeq[string]())
  hwndChkTransAuto = newCheckbox(hInst, pai, ID_CHK_TRANS_AUTO, 16, y0 + 224, larg)
  # Só a caixa "Transcrever" fica em `paginas`: as escolhas dependem dela (showChoices).
  result = @[hwndChkTranscrever]

proc extraControls*(): seq[HWND] =
  ## Controls that depend on the first checkbox (showChoices), so they are not in the list of the page.
  @[groupWindows[gcTranscricao], hwndLblTransMotor, hwndCbTransMotor, hwndLblTransQualid, hwndCbTransQualid,
    hwndBtnTransChave, hwndLblTransIdioma, hwndCbTransIdioma, hwndChkTransAuto]

proc undo*() =
  qualidadePendente = false
  desfazerTranscricao()   # only writes what changed
