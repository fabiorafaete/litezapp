## What the call window shows: texts, participants, who waits for approval, and showing or hiding it with
## the focus back where it was.

import winim/lean
import std/[strutils, times]
import accessibility, call_layout, call_state, calls, config, hotkeys, i18n, pc_sound, call_video,
  shortcut_names, shortcut_rules
from winutil import listaAdicionar, listaTexto, listaSubstituir, darTeclas, escaparTecla

const
  TIMER_MS = 250

var
  warnedNoMpv = false

proc reservedLetters(): set[char] =
  ## Letters of the call shortcuts that use Alt, also with Shift or Ctrl: a button with Alt+R or Alt+A of its own would
  ## be taken for answering or ending the call.
  for a in [saAnswerCall, saEndCall, saAnywhereMicrophone, saAnywhereCamera, saMicrophone, saCamera, saRaiseHand,
            saApprove, saDeclineWaiting, saApproveAll]:
    for c in config.shortcutsOf(a):
      if (c.mods and MOD_KEY_ALT) != 0 and c.key in ord('0') .. ord('Z'): result.incl chr(c.key)

proc withKeys(label, keys: string): string =
  ## "Encerrar (Alt+Shift+R)": the button says its shortcut, which follows what the person chose in Settings.
  if keys.len > 0: label & " (" & keys & ")" else: label

proc keysOf(a: ShortcutAction): string =
  let combos = config.shortcutsOf(a)
  if combos.len > 0: comboText(combos[0]) else: ""

proc handLabel*(raised: bool): string = withKeys(rotuloBotaoMao(raised), keysOf(saRaiseHand))

proc hintText(): string =
  var p: seq[string]
  proc add(label, keys: string) =
    if keys.len > 0: p.add label & keys
  if podeAtender(call):
    add(t("Atender: ", "Answer: ", "Contestar: "), hotkeySpeech(saAnswerCall))
    add(t("Recusar: ", "Decline: ", "Rechazar: "), hotkeySpeech(saEndCall))
  elif call.ativa:
    if hasWaiting():
      add(t("Aprovar: ", "Approve: ", "Aprobar: "), spokenKeys(saApprove))
      add(t("Recusar: ", "Decline: ", "Rechazar: "), spokenKeys(saDeclineWaiting))
    if hasParticipants() and hasVideo() and selecionarVideoParticipanteDisponivel(): p.add t("Lista (Enter): Ver vídeo", "List (Enter): View video", "Lista (Enter): Ver video")
    if canRaiseHand(): add(t("Mão: ", "Hand: ", "Mano: "), spokenKeys(saRaiseHand))
    if podeMudo(call): add(t("Microfone: ", "Microphone: ", "Micrófono: "), spokenKeys(saMicrophone))
    if isShown(cameraButton): add(t("Câmera: ", "Camera: ", "Cámara: "), spokenKeys(saCamera))
    add(t("Encerrar: ", "End: ", "Colgar: "), hotkeySpeech(saEndCall))
  p.join(". ")

proc statusText*(): string =
  case call.fase
  of faseRecebendo: (if answering: t("Atendendo...", "Answering...", "Contestando...")
                     else: t("Tocando...", "Ringing...", "Sonando..."))
  of faseChamando: t("Chamando...", "Calling...", "Llamando...")
  of faseTocando: t("Tocando...", "Ringing...", "Sonando...")
  of faseConectando: t("Conectando...", "Connecting...", "Conectando...")
  of faseEmLigacao:
    if call.reconectando: return TEXTO_RECONECTANDO   # padrão do WhatsApp: no lugar do tempo, até voltar
    let s = max(0, int(epochTime() - call.conectouEm))
    let m = s div 60
    let seg = s mod 60
    (if m >= 60: $(m div 60) & ":" & align($(m mod 60), 2, '0') else: $m) & ":" & align($seg, 2, '0') &
      (if call.mudo: t(" — microfone desativado", " — microphone off", " — micrófono desactivado")
       else: t(" — microfone ativado", " — microphone on", " — micrófono activado")) &
      (if call.camera: t(" — câmera ligada", " — camera on", " — cámara activada")
       elif call.video: t(" — câmera desligada", " — camera off", " — cámara desactivada") else: "") &
      (if somPcAtivo(): t(" — som do PC compartilhado", " — PC sound shared", " — sonido del PC compartido") else: "")
  of faseNenhuma: ""

proc isWatching*(p: ParticipanteChamada): bool =
  videoParticipantId.len > 0 and mesmoParticipante(p, videoParticipantId, "")

proc stageName(): string =
  if videoParticipantId.len > 0:
    let i = acharParticipante(participants, videoParticipantId)
    if i >= 0: return nomeParticipante(participants[i])
  call.nome

proc fillParticipants*() =
  ## Atualiza o texto ao lado de cada nome sem tirar a seleção (o leitor de tela relê só o item que mudou).
  ## Mãos levantadas no topo (ordemExibicao): quando a ordem muda, a seleção continua na mesma pessoa.
  let nova = ordemExibicao(participants)
  let n = int(SendMessageW(participantsList, LB_GETCOUNT, 0, 0))
  let sel = int(SendMessageW(participantsList, LB_GETCURSEL, 0, 0))
  if n != participants.len or nova != rowOrder:
    let mesmo = if n == participants.len: participantAtRow(sel) else: -1
    rowOrder = nova
    discard SendMessageW(participantsList, WM_SETREDRAW, 0, 0)
    discard SendMessageW(participantsList, LB_RESETCONTENT, 0, 0)
    for i in rowOrder:
      let p = participants[i]
      listaAdicionar(participantsList, rotuloParticipante(nomeParticipante(p), p, isWatching(p)))
    if participants.len > 0:
      let linha = if mesmo >= 0: rowOrder.find(mesmo) else: clamp(sel, 0, participants.high)
      discard SendMessageW(participantsList, LB_SETCURSEL, WPARAM(linha), 0)
    discard SendMessageW(participantsList, WM_SETREDRAW, 1, 0)
    discard InvalidateRect(participantsList, nil, TRUE)
    return
  for linha, i in rowOrder:
    let p = participants[i]
    let t = rotuloParticipante(nomeParticipante(p), p, isWatching(p))
    if t != listaTexto(participantsList, linha): listaSubstituir(participantsList, linha, t)
  if sel >= 0: discard SendMessageW(participantsList, LB_SETCURSEL, WPARAM(sel), 0)

proc labelWaitingButtons*() =
  ## "Aprovar Fulano" / "Recusar Fulano": o nome de quem está selecionado na lista (padrão do WhatsApp, um par
  ## de botões por pedido).
  let i = int(SendMessageW(waitingList, LB_GETCURSEL, 0, 0))
  let nome = if i >= 0 and i < waiting.len: " " & escaparTecla(waitingName(waiting[i])) else: ""
  setText(approveButton, withKeys(t("Aprovar", "Approve", "Aprobar") & nome, keysOf(saApprove)))
  setText(declineButton, withKeys(t("Recusar", "Decline", "Rechazar") & nome, keysOf(saDeclineWaiting)))

proc fillWaiting() =
  ## Lista "Aguardando aprovação": um nome por linha, na ordem em que pediram para entrar.
  defer: labelWaitingButtons()
  var linhas: seq[string]
  for p in waiting: linhas.add waitingName(p)
  let n = int(SendMessageW(waitingList, LB_GETCOUNT, 0, 0))
  var igual = n == linhas.len
  if igual:
    for i, l in linhas:
      if listaTexto(waitingList, i) != l: igual = false
  if igual: return
  let sel = int(SendMessageW(waitingList, LB_GETCURSEL, 0, 0))
  discard SendMessageW(waitingList, WM_SETREDRAW, 0, 0)
  discard SendMessageW(waitingList, LB_RESETCONTENT, 0, 0)
  for l in linhas: listaAdicionar(waitingList, l)
  if linhas.len > 0: discard SendMessageW(waitingList, LB_SETCURSEL, WPARAM(clamp(sel, 0, linhas.high)), 0)
  discard SendMessageW(waitingList, WM_SETREDRAW, 1, 0)
  discard InvalidateRect(waitingList, nil, TRUE)

proc updateControls() =
  let a = rotuloBotaoA(call.fase, call.mudo)
  let b = rotuloBotaoB(call.fase, call.direcao)
  let c = showsCamera()
  let d = showsPcSound()
  let e = showsAdd()
  let m = canRaiseHand()
  let l = hasParticipants()
  let ev = hasWaiting()
  if ev: fillWaiting()
  discard ShowWindow(waitingLabel, if ev: SW_SHOW else: SW_HIDE)
  discard ShowWindow(waitingList, if ev: SW_SHOW else: SW_HIDE)
  discard ShowWindow(approveButton, if ev: SW_SHOW else: SW_HIDE)
  discard ShowWindow(declineButton, if ev: SW_SHOW else: SW_HIDE)
  discard ShowWindow(participantsLabel, if l: SW_SHOW else: SW_HIDE)
  discard ShowWindow(participantsList, if l: SW_SHOW else: SW_HIDE)
  if l: fillParticipants()
  discard ShowWindow(addButton, if e: SW_SHOW else: SW_HIDE)
  discard ShowWindow(handButton, if m: SW_SHOW else: SW_HIDE)
  if m: setText(handButton, handLabel(call.minhaMao))
  discard ShowWindow(mainButton, if a.len > 0: SW_SHOW else: SW_HIDE)
  discard ShowWindow(endButton, if b.len > 0: SW_SHOW else: SW_HIDE)
  discard ShowWindow(cameraButton, if c: SW_SHOW else: SW_HIDE)
  discard ShowWindow(pcSoundButton, if d: SW_SHOW else: SW_HIDE)
  if a.len > 0:
    setText(mainButton, withKeys(a, if call.fase == faseRecebendo: hotkeyText(saAnswerCall) else: keysOf(saMicrophone)))
  if b.len > 0: setText(endButton, withKeys(b, hotkeyText(saEndCall)))
  if c: setText(cameraButton, withKeys(rotuloCamera(call.camera or wantsCamera), keysOf(saCamera)))
  if d: setText(pcSoundButton, rotuloSomPc(somPcAtivo()))
  layoutWindow()

proc updateStage*() =
  fitWindowToCall()
  discard ShowWindow(videoPanel, if videoMode: SW_SHOW else: SW_HIDE)
  discard ShowWindow(ownVideoPanel, if videoMode and call.camera: SW_SHOW else: SW_HIDE)
  if videoMode:
    setText(videoPanel, t("Vídeo de ", "Video of ", "Video de ") & stageName())
    if not mostrarPalcos(call.cameraOutro, call.camera) and not warnedNoMpv:
      warnedNoMpv = true
      falar(t("O vídeo não pode ser mostrado: componente libmpv indisponível. A ligação continua.",
              "The video cannot be shown: the libmpv component is unavailable. The call continues.",
              "No se puede mostrar el video: el componente libmpv no está disponible. La llamada sigue."), false)
  else:
    discard mostrarPalcos(false, false)

proc updateScreen*() =
  if not windowCreated: return
  var nomesGrupo: seq[string]
  for p in participants: nomesGrupo.add nomeParticipante(p)
  let titulo = if nomesGrupo.len >= 2: tituloChamadaGrupo(nomesGrupo)
               elif call.porLink and nomesGrupo.len == 0 and call.fase == faseEmLigacao:
                 t("Chamada do link: aguardando outras pessoas entrarem", "Call link: waiting for others to join", "Llamada del enlace: esperando a que otros entren")
               elif call.grupo and call.fase == faseEmLigacao: tituloChamadaGrupo([nomeExibido(call)])
               elif call.fase == faseEmLigacao: t("Ligação com ", "Call with ", "Llamada con ") & nomeExibido(call)
               elif call.porLink and call.naEspera: t("Aguardando aprovação para entrar na chamada", "Waiting for approval to join the call", "Esperando aprobación para entrar en la llamada")
               elif call.porLink: t("Entrando na chamada do link", "Joining the call link", "Entrando en la llamada del enlace")
               elif call.reentrada: t("Entrando na ligação com ", "Joining the call with ", "Entrando en la llamada con ") & nomeExibido(call)
               else: tituloLigacao(nomeExibido(call), call.direcao, call.video, call.grupo)
  setText(callWindow, titulo)
  setText(titleLabel, titulo)
  setText(statusLabel, statusText())
  updateStage()
  updateControls()
  darTeclas(callWindow, reservedLetters())
  setText(hintLabel, hintText())
  shownSecond = -1
  if GetActiveWindow() == callWindow:
    let f = GetFocus()
    if ((f in [waitingList, approveButton, declineButton, participantsList] or f in allButtons()) and not isShown(f)) or
       f == 0 or f == callWindow:
      discard SetFocus(if isShown(mainButton): mainButton else: endButton)

proc rememberFocus() =
  ## Guarda a janela e o controle com foco antes de ativar a janela da chamada.
  let fg = GetForegroundWindow()
  if fg != 0 and fg != callWindow and IsChild(callWindow, fg) == 0:
    previousWindow = fg
    previousControl = GetFocus()

proc userIsInLiteZapp*(): bool =
  ## A janela em primeiro plano é deste programa (a principal, um diálogo ou a da chamada).
  let fg = GetForegroundWindow()
  if fg == 0: return false
  var pid: DWORD
  discard GetWindowThreadProcessId(fg, addr pid)
  pid == GetCurrentProcessId()

proc showCallWindow*(comFoco: bool) =
  ## Com foco: ligação feita aqui, ou recebida/atendida com o usuário no LiteZapp. Sem foco: recebida com outro
  ## programa em primeiro plano (não atrapalha jogo nem o que ele está fazendo; atende pelo atalho global).
  if not windowCreated: return
  if comFoco: rememberFocus()
  var rc: RECT
  discard GetWindowRect(callWindow, addr rc)
  let (x, y) = cornerPosition(rc.right - rc.left, rc.bottom - rc.top)
  discard SetWindowPos(callWindow, HWND_TOPMOST, x, y, 0, 0, SWP_NOSIZE or SWP_NOACTIVATE)
  if comFoco:
    discard ShowWindow(callWindow, SW_SHOW)
    discard SetForegroundWindow(callWindow)
    discard SetFocus(if isShown(mainButton): mainButton else: endButton)
  else:
    discard ShowWindow(callWindow, SW_SHOWNOACTIVATE)

proc hideCallWindow*() =
  ## Se o usuário estava na janela da ligação, restaura explicitamente a janela e o controle com foco para o NVDA.
  if not windowCreated: return
  let fg = GetForegroundWindow()
  let estavaNela = fg == callWindow or (fg != 0 and IsChild(callWindow, fg) != 0)
  discard KillTimer(callWindow, ID_TIMER)
  discard SetWindowPos(callWindow, HWND_NOTOPMOST, 0, 0, 0, 0, SWP_NOMOVE or SWP_NOSIZE or SWP_NOACTIVATE)
  discard ShowWindow(callWindow, SW_HIDE)
  if estavaNela:
    let alvoJan = if previousWindow != 0 and IsWindow(previousWindow) != 0 and IsWindowVisible(previousWindow) != 0:
                    previousWindow
                  else:
                    mainWindow
    if alvoJan != 0:
      discard SetForegroundWindow(alvoJan)
      if previousControl != 0 and IsWindow(previousControl) != 0 and IsWindowVisible(previousControl) != 0 and
         (previousControl == alvoJan or IsChild(alvoJan, previousControl) != 0):
        discard SetFocus(previousControl)
  previousWindow = 0
  previousControl = 0

proc startTimer*() =
  if windowCreated: discard SetTimer(callWindow, ID_TIMER, TIMER_MS.UINT, nil)
