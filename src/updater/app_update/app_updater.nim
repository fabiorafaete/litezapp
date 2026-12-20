## Checks for updates and installs them, in a thread of its own. The window calls these procs and handles
## WM_LZ_ATUALIZACAO (update_progress.nim).
import std/[os, strutils, options, atomics]
import winim/lean
import app_log, app_version, config, download, github, i18n, installer, minisign, semver, update_progress

export update_progress
export installer

const
  DONO_REPO = "fabiorafaete"
  NOME_REPO = "litezapp"
  ARQ_VERSAO_PULADA = "atualizacao_versao_pulada.txt"

type
  RespostaUsuario* = enum ruAtualizarAgora, ruLembrarDepois, ruPularVersao
  PerguntarAoUsuario* = proc(hwndOwner: HWND, atual, nova, notas: string): RespostaUsuario

var
  beforeInstall*: proc (): string {.nimcall, gcsafe.} = nil    ## closes what else uses the files. "" = go on; otherwise why not
  afterFailedInstall*: proc () {.nimcall, gcsafe.} = nil       ## nothing was installed: opens again what was closed
  atualizacaoEmAndamentoFlag: Atomic[bool]
  cancelamentoPedidoFlag: Atomic[bool]
  pedidoFechamentoFlag: Atomic[bool]   ## true: instalou com sucesso, main.nim deve fechar esta instância
  perguntarCb: PerguntarAoUsuario
  hwndAtual: HWND = 0

proc atualizacaoEmAndamento*(): bool = atualizacaoEmAndamentoFlag.load

proc definirPerguntaUsuario*(cb: PerguntarAoUsuario) =
  ## main.nim registra aqui a função que mostra o diálogo acessível (ui/update_dialog.nim).
  perguntarCb = cb

proc cancelarDownloadAtualizacao*() =
  cancelamentoPedidoFlag.store(true)

proc consumirPedidoFechamento*(): bool =
  ## true uma única vez, assim que a atualização instala com sucesso e relança uma nova instância
  ## já confirmada: main.nim deve fechar esta (a antiga) para não disputar a porta do servidor local
  ## com a nova. Chamado a partir do laço da GUI ao drenar o WM_LZ_ATUALIZACAO (ver update_progress.nim).
  pedidoFechamentoFlag.exchange(false)

proc versaoPulada(): string =
  try: readFile(getAppDir() / ARQ_VERSAO_PULADA).strip()
  except Exception: ""

proc marcarVersaoPulada(v: string) =
  try: writeFile(getAppDir() / ARQ_VERSAO_PULADA, v)
  except Exception: discard

proc reportDownload(phase: DownloadPhase, received, total: int64) {.gcsafe.} =
  {.cast(gcsafe).}:
    case phase
    of dpDownloading:
      if total <= 0: return
      let detail = $(received div 1_000_000) & t(" de ", " of ", " de ") & $(total div 1_000_000) & " MB"
      update_progress.reportarPercentual(t("Baixando atualização", "Downloading update", "Descargando actualización"),
                                         int(received * 100 div total), detail)
    of dpChecking:
      update_progress.reportarFase(t("Verificando segurança da atualização", "Checking the update security",
                                     "Comprobando la seguridad de la actualización"))

proc upToDateText(channel: ReleaseChannel): string =
  if channel == rcStable and isPreRelease(VERSAO_APP):
    t("Ainda não há uma versão estável mais nova que a sua, que é uma versão alfa.",
      "There is no stable version newer than yours yet, which is an alpha version.",
      "Todavía no hay una versión estable más nueva que la tuya, que es una versión alfa.")
  else:
    t("Você já está na versão mais recente do LiteZapp.", "You already have the latest LiteZapp version.",
      "Ya tienes la versión más reciente de LiteZapp.")

proc checkAndInstall(manual: bool, channel: ReleaseChannel) =
  proc answer(text: string) =
    if manual: update_progress.enviarProgresso(text, true)

  if manual:
    update_progress.enviarProgresso(t("Verificando atualizações", "Checking for updates", "Buscando actualizaciones"), true)
  let releases = fetchReleases(DONO_REPO, NOME_REPO)
  if releases.isNone:
    answer(t("Não foi possível verificar atualizações agora. Tente novamente mais tarde.",
      "Couldn't check for updates now. Try again later.",
      "No se pudo buscar actualizaciones ahora. Inténtalo más tarde."))
    return
  let newest = newestRelease(releases.get(), channel)
  if newest.isNone or not isNewer(VERSAO_APP, newest.get().version):
    answer(upToDateText(channel))
    return
  let release = newest.get()

  if CHAVE_PUBLICA_MINISIGN.len == 0:
    # Without the public key no download can be verified, so it would always be refused at the end.
    escreverLog("UPDATE: " & release.version & " is available, but this program has no public key.")
    answer(t("Há uma versão nova, ", "There is a new version, ", "Hay una versión nueva, ") & release.version &
      t(", mas esta cópia não consegue se atualizar sozinha. Baixe pela página do LiteZapp no GitHub.",
        ", but this copy can't update itself. Download it from the LiteZapp page on GitHub.",
        ", pero esta copia no puede actualizarse sola. Descárgala de la página de LiteZapp en GitHub."))
    return
  if not manual and release.version == versaoPulada(): return
  if perguntarCb == nil: return
  case perguntarCb(hwndAtual, VERSAO_APP, release.version, release.notes)
  of ruLembrarDepois: return
  of ruPularVersao:
    marcarVersaoPulada(release.version)
    return
  of ruAtualizarAgora: discard

  if not startUpdating():
    update_progress.enviarProgresso(t("Outra conta do LiteZapp já está atualizando o programa.",
      "Another LiteZapp account is already updating the program.",
      "Otra cuenta de LiteZapp ya está actualizando el programa."), true)
    return
  var installed = false
  defer:
    if not installed: stopUpdating()     # installed: kept until this copy closes
  cancelamentoPedidoFlag.store(false)   # an Esc from before the question does not count
  let update = downloadUpdate(release, appFolder(), appName(), reportDownload, addr cancelamentoPedidoFlag)
  if not update.ok:
    update_progress.enviarProgresso(
      if update.canceled: t("Atualização cancelada.", "Update cancelled.", "Actualización cancelada.")
      else: update.error, true)
    return
  update_progress.enviarProgresso(t("Instalando. O LiteZapp vai fechar e abrir de novo.",
    "Installing. LiteZapp will close and open again.",
    "Instalando. LiteZapp se cerrará y se abrirá de nuevo."), true)
  var problem = if beforeInstall != nil: beforeInstall() else: ""
  if problem.len == 0: problem = installAndStart(update.files)
  if problem.len > 0:
    if afterFailedInstall != nil: afterFailedInstall()
    update_progress.enviarProgresso(problem, true)
    return
  # The new version is open and waits for this one to close.
  installed = true
  pedidoFechamentoFlag.store(true)
  update_progress.wakeWindow()

proc executarFluxo(manual: bool, channel: ReleaseChannel) =
  {.cast(gcsafe).}:
    if atualizacaoEmAndamentoFlag.exchange(true): return
    cancelamentoPedidoFlag.store(false)
    try: checkAndInstall(manual, channel)
    except CatchableError: registrarExcecao("UPDATE: unexpected failure")
    finally: atualizacaoEmAndamentoFlag.store(false)

type UpdateCheck = tuple[manual: bool, channel: ReleaseChannel]

proc updateThreadMain(check: UpdateCheck) {.thread.} =
  executarFluxo(check.manual, check.channel)

var updateThread: Thread[UpdateCheck]

proc verificarAtualizacoes*(owner: HWND, manual: bool) =
  ## owner is the window behind the question. The progress goes to the main window (definirJanelaProgresso).
  if atualizacaoEmAndamento() or updateThread.running:
    if manual:
      update_progress.enviarProgresso(t("Já há uma verificação de atualização em andamento.",
        "An update check is already running.", "Ya hay una búsqueda de actualizaciones en curso."), true)
    return
  hwndAtual = owner
  createThread(updateThread, updateThreadMain, (manual, config.updateChannel()))
