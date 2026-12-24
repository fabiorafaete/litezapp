## "New status": recording the voice, the sound of the computer or of chosen apps, and listening to it.

import winim/lean
import accessibility, audio, i18n, message_popup, new_status_posting, new_status_state, new_status_controls,
  status_audio_picker, status_rules, winutil

const
  ID_NS_MENU_AUDIO_SISTEMA = 9761
  ID_NS_MENU_AUDIO_APPS    = 9762
  ID_NS_MENU_AUDIO_VOZ     = 9763

var
  includeMyVoice = true

proc enterRecording(d: NewStatusDialog) =
  d.vozEstado = evsGravando
  d.vozPausada = false
  d.vozSegundos = 0
  setWinText(d.ui.btnVozPausar, t("Pausar", "Pause", "Pausar"))
  discard SetTimer(d.dlg, TIMER_VOICE, 1000, nil)
  d.updateScreen(d.ui.btnVozPausar)

proc startVoiceRecording(d: NewStatusDialog): bool =
  if d.vozEstado != evsOcioso or gravando:
    falar(t("Já existe uma gravação em andamento.", "A recording is already in progress.", "Ya hay una grabación en curso."))
    return false
  if iniciarGravacao():
    d.enterRecording()
    return true
  false

proc finishRecording(d: NewStatusDialog): bool =
  discard KillTimer(d.dlg, TIMER_VOICE)
  let arq = pararGravacao(true)
  d.vozPausada = false
  if arq.len > 0:
    d.vozArq = arq
    d.vozEstado = evsPronto
    setWinText(d.ui.btnVozOuvir, t("Ouvir", "Play", "Escuchar"))
    return true
  d.vozEstado = evsOcioso
  d.updateScreen(d.ui.btnVozGravar, t("Gravação muito curta. Descartada.", "Recording too short. Discarded.", "Grabación demasiado corta. Descartada."))
  false

proc toggleRecordingPause*(d: NewStatusDialog) =
  if d.vozEstado == evsGravando and alternarPausaGravacao():
    d.vozPausada = gravacaoPausada
    setWinText(d.ui.btnVozPausar, if d.vozPausada: t("Retomar", "Resume", "Reanudar") else: t("Pausar", "Pause", "Pausar"))

proc toggleRecording*(d: NewStatusDialog) =
  if d.vozEstado == evsOcioso:
    discard d.startVoiceRecording()
  elif d.vozEstado == evsGravando and d.finishRecording():
    d.updateScreen(d.ui.btnVozOuvir, t("Gravação pronta, ", "Recording ready, ", "Grabación lista, ") & formatarDuracaoFalada(d.vozSegundos) & ".")

proc recordingShortcut*(d: NewStatusDialog) =
  ## Ctrl+R igual à conversa: inicia gravação; se gravando, termina e envia já; se pronta, envia.
  case d.vozEstado
  of evsOcioso:
    if d.telaAtual notin [stMenu, stVoz] and d.hasUnpostedContent():
      if not d.confirmDiscard(): return
    let previousScreen = d.telaAtual
    d.telaAtual = stVoz
    if not d.startVoiceRecording():   # nothing is lost: stays where it was
      d.telaAtual = previousScreen
      return
    d.midiaCaminho = ""
    d.midiaVal = ValidacaoMidiaStatus()
    if previousScreen == stTexto: setWinText(d.ui.edTexto, "")
    elif previousScreen == stMidiaPronta: setWinText(d.ui.edLegenda, "")
  of evsGravando:
    if d.finishRecording():
      d.updateScreen(d.ui.btnVozPub)
      d.postNow()
  of evsPronto:
    if d.telaAtual == stVoz:
      d.postNow()

proc togglePreview*(d: NewStatusDialog) =
  if d.vozEstado == evsPronto and d.vozArq.len > 0:
    if d.vozPreviaTocando:
      pararReproducao()
      d.vozPreviaTocando = false
      discard KillTimer(d.dlg, TIMER_PREVIEW)
      setWinText(d.ui.btnVozOuvir, t("Ouvir", "Play", "Escuchar"))
      falar(t("Parado.", "Stopped.", "Detenido."))
    else:
      var err = ""
      if tocarArquivoLocal(d.vozArq, "status_voz_previa", err):
        d.vozPreviaTocando = true
        setWinText(d.ui.btnVozOuvir, t("Parar prévia", "Stop preview", "Detener vista previa"))
        discard SetTimer(d.dlg, TIMER_PREVIEW, 200, nil)
      else:
        falar(t("Não foi possível reproduzir o áudio: ", "Could not play the audio: ", "No se pudo reproducir el audio: ") & err)

proc setAudioButtonName(d: NewStatusDialog, expandido: bool) =
  definirNomeAcessivel(d.ui.btnVozAudioPc, rotuloAudioSistema(expandido))

proc canRecord(d: NewStatusDialog): bool =
  if d.vozEstado != evsOcioso or gravando:
    falar(t("Já existe uma gravação em andamento.", "A recording is already in progress.", "Ya hay una grabación en curso."))
    discard SetFocus(d.ui.btnVozAudioPc)
    return false
  true

proc startComputerRecording(d: NewStatusDialog) =
  if not d.canRecord(): return
  if iniciarGravacaoComputador(includeMyVoice):
    d.enterRecording()
  else:
    discard SetFocus(d.ui.btnVozAudioPc)

proc recordChosenApps(d: NewStatusDialog) =
  let (outcome, pids) = escolherAplicativosAudioStatus(d.dlg, d.hFont)
  if outcome == apoNoApps:
    falar(t("Nenhum aplicativo aberto para gravar.", "No open app to record.", "Ninguna aplicación abierta para grabar."))
    discard SetFocus(d.ui.btnVozAudioPc)
    return
  if outcome == apoNotOpened: return
  d.setAudioButtonName(false)
  if outcome == apoCancelled:
    discard SetFocus(d.ui.btnVozAudioPc)
    falar(t("Recolhido.", "Collapsed.", "Contraído."))
    return
  if pids.len == 0:
    discard SetFocus(d.ui.btnVozAudioPc)
    falar(t("Nenhum aplicativo marcado. Recolhido.", "No app checked. Collapsed.", "Ninguna aplicación marcada. Contraído."))
    return
  if not d.canRecord(): return
  if iniciarGravacaoAplicativos(pids, includeMyVoice):
    d.enterRecording()
  else:
    discard SetFocus(d.ui.btnVozAudioPc)

proc openAudioMenu*(d: NewStatusDialog) =
  ## Enter, Espaço ou Ctrl+Shift+R: abre o menu. Não inicia a gravação.
  if not d.canRecord(): return
  d.setAudioButtonName(true)
  falar(t("Expandido.", "Expanded.", "Expandido."))
  let hMenu = CreatePopupMenu()
  discard AppendMenuW(hMenu, MF_STRING, ID_NS_MENU_AUDIO_SISTEMA.UINT_PTR, t("Gravar todo o áudio do sistema", "Record all system audio", "Grabar todo el audio del sistema"))
  discard AppendMenuW(hMenu, MF_STRING, ID_NS_MENU_AUDIO_APPS.UINT_PTR, t("Selecionar aplicativos para gravar", "Select apps to record", "Seleccionar aplicaciones para grabar"))
  discard AppendMenuW(hMenu, MF_SEPARATOR, 0, "")
  let marcaVoz = UINT(MF_STRING) or UINT(if includeMyVoice: MF_CHECKED else: MF_UNCHECKED)
  discard AppendMenuW(hMenu, marcaVoz, ID_NS_MENU_AUDIO_VOZ.UINT_PTR, t("Incluir minha voz", "Include my voice", "Incluir mi voz"))
  let voice = MenuCheck(id: ID_NS_MENU_AUDIO_VOZ, onChange: proc(checked: bool) =
    includeMyVoice = checked
    falar(if checked: t("Marcado. Minha voz incluída.", "Checked. My voice is included.", "Marcado. Mi voz está incluida.")
          else: t("Desmarcado. Só o áudio do computador, sem a sua voz.", "Unchecked. Only the computer audio, without your voice.", "Desmarcado. Solo el audio del computador, sin tu voz.")))
  let cmd = mostrarPopup(d.dlg, hMenu, d.ui.btnVozAudioPc, semVolta = true, checks = [voice])
  d.setAudioButtonName(false)
  case cmd
  of ID_NS_MENU_AUDIO_SISTEMA:
    d.startComputerRecording()
  of ID_NS_MENU_AUDIO_APPS:
    d.recordChosenApps()
  else:
    falar(t("Recolhido.", "Collapsed.", "Contraído."))
    discard SetFocus(d.ui.btnVozAudioPc)
