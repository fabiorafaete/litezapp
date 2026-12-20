## Windows of an update: the notice of the new version, with what changed in it, and the progress of the download.
## Both run in the update thread, with their own message loops, and do not touch the one of the main window.

import winim/lean
import winim/inc/commctrl
import app_updater, changelog, i18n, question_dialog, semver, topic_dialog, winutil

const
  PROGRESS_TIMER = 1
  PROGRESS_INTERVAL = 150       ## ms
  BAR_RANGE = 1000

proc askToUpdate*(owner: HWND, current, newVersion, notes: string): RespostaUsuario =
  var summary = t("Versão nova: ", "New version: ", "Versión nueva: ") & newVersion &
    t(". A sua: ", ". Yours: ", ". La tuya: ") & current & "."
  if isPreRelease(newVersion):
    summary.add "\n" & t("É uma versão alfa, de testes, e pode ter erros.", "It is an alpha version, for testing, and may have errors.",
                         "Es una versión alfa, de pruebas, y puede tener errores.")
  let topic = parseTopics(notes, t("O que mudou nesta versão", "What changed in this version", "Qué cambió en esta versión"))
  let topics = if topic.isEmpty: @[] else: @[topic]
  case readTopics(owner, t("Atualização disponível", "Update available", "Actualización disponible"), summary, topics,
      t("As notas desta versão não foram publicadas.", "The notes of this version were not published.",
        "Las notas de esta versión no se publicaron."),
      [t("Baixar e instalar", "Download and install", "Descargar e instalar"),
       t("Pular esta versão", "Skip this version", "Omitir esta versión"),
       t("Agora não", "Not now", "Ahora no")])
  of 0: ruAtualizarAgora
  of 1: ruPularVersao
  else: ruLembrarDepois

proc megabytes(bytes: int64): string =
  let tenths = bytes div 100_000
  $(tenths div 10) & t(",", ".", ",") & $(tenths mod 10) & " MB"

proc showDownload*(owner: HWND, version: string) =
  ## Stays open until the download ends, well or not. Esc, Alt+F4 and Cancel ask it to stop and wait for it.
  const
    WIDTH = 480
    HEIGHT = 210
    MARGIN = QUESTION_MARGIN
  let dlg = criarDialogoModal(owner, t("Baixando atualização", "Downloading update", "Descargando actualización"), WIDTH, HEIGHT)
  if dlg == 0: return           # without the window, the main one speaks the progress
  discard SetWindowPos(dlg, HWND_NOTOPMOST, 0, 0, 0, 0, SWP_NOMOVE or SWP_NOSIZE or SWP_NOACTIVATE)
  var rc: RECT
  discard GetClientRect(dlg, rc.addr)
  let font = fontePadraoDialogo()
  let width = rc.right.int - 2 * MARGIN
  let status = criarControleDlg(dlg, "STATIC", t("Preparando o download da versão ", "Preparing the download of version ",
    "Preparando la descarga de la versión ") & version & ".", SS_NOPREFIX, MARGIN, MARGIN, width, 20, 0, font)
  let bar = criarControleDlg(dlg, "msctls_progress32", "", 0, MARGIN, MARGIN + 28, width, 22, 0, font)
  definirNomeAcessivel(bar, t("Progresso do download", "Download progress", "Progreso de la descarga"))
  discard SendMessageW(bar, PBM_SETRANGE32, 0, BAR_RANGE)
  let detail = criarControleDlg(dlg, "STATIC", t("Aguardando o servidor.", "Waiting for the server.", "Esperando al servidor."),
    SS_NOPREFIX, MARGIN, MARGIN + 60, width, 20, 0, font)
  let cancel = criarControleDlg(dlg, "BUTTON", t("Cancelar", "Cancel", "Cancelar"), WS_TABSTOP or BS_PUSHBUTTON,
    rc.right.int - MARGIN - 130, rc.bottom.int - MARGIN - 32, 130, 32, 0, font)
  discard EnableWindow(owner, FALSE)
  discard SetForegroundWindow(dlg)
  discard SetFocus(cancel)
  darTeclas(dlg)
  discard SetTimer(dlg, PROGRESS_TIMER, PROGRESS_INTERVAL, nil)

  var canceling = false
  proc stop() =
    if canceling: return
    canceling = true
    cancelarDownloadAtualizacao()
    setWinText(status, t("Cancelando...", "Canceling...", "Cancelando..."))
    setWinText(detail, t("Aguarde um momento.", "Wait a moment.", "Espera un momento."))

  proc refresh() =
    let now = downloadState()
    downloadInFront(GetForegroundWindow() == dlg)
    if canceling or now.total <= 0: return
    let percent = int(now.received * 100 div now.total)
    discard SendMessageW(bar, PBM_SETPOS, WPARAM(now.received * BAR_RANGE div now.total), 0)
    let texts = [t("Baixando a versão ", "Downloading version ", "Descargando la versión ") & version & ".",
      megabytes(now.received) & t(" de ", " of ", " de ") & megabytes(now.total) & " (" & $percent & "%)"]
    for i, field in [status, detail]:
      if getWinText(field) != texts[i]: setWinText(field, texts[i])

  refresh()
  var msg: MSG
  while IsWindow(dlg) != 0 and not downloadState().finished and nextModalMessage(msg):
    traduzirTeclaAcesso(dlg, msg)
    if msg.hwnd == dlg and msg.message == WM_TIMER:
      refresh()
      continue
    if msg.message == WM_KEYDOWN or msg.message == WM_SYSKEYDOWN:
      let key = msg.wParam
      if key == VK_ESCAPE or (msg.message == WM_SYSKEYDOWN and key == VK_F4) or key == VK_RETURN or key == VK_SPACE:
        # The Enter that chose "Download and install" may still be held down.
        if (msg.lParam and (1 shl 30)) == 0: stop()
        continue
    if (msg.message == WM_COMMAND and msg.hwnd == dlg and LOWORD(msg.wParam.DWORD).int == IDCANCEL) or
       (msg.message == WM_LBUTTONUP and msg.hwnd == cancel):
      stop()
    if IsDialogMessage(dlg, msg.addr) == 0:
      discard TranslateMessage(msg.addr)
      discard DispatchMessage(msg.addr)
  downloadInFront(false)
  closeQuestion(owner, dlg)
