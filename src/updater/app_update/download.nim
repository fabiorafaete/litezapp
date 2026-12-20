## Downloads the files of a new version. The signed list is checked first, and each file only counts when its hash is
## the one in the list. Nothing downloaded runs or replaces anything here (see installer.nim).
import std/[atomics, os]
import app_log, crypto_ffi, github, i18n, minisign, update_manifest, win_http

type
  DownloadPhase* = enum dpDownloading, dpChecking
  OnPhase* = proc(phase: DownloadPhase, received, total: int64) {.gcsafe.}

  DownloadedUpdate* = object
    ok*, canceled*: bool
    files*: seq[tuple[source, target: string]]   ## checked; target is relative to the folder of the app
    error*: string                               ## for the user, when not ok and not canceled

proc stagingFolder*(appFolder: string): string = appFolder / "atualizacoes_tmp"

proc assetNamed(release: ReleaseInfo, name: string): ReleaseAsset =
  for a in release.assets:
    if a.name == name: return a

proc changedFiles*(manifest: Manifest, appFolder, appName: string): seq[ManifestFile] =
  ## Files that are missing or different on this computer. The program goes last: while it is the old one, an
  ## interrupted update can still be undone.
  var program: seq[ManifestFile]
  for f in manifest.files:
    let path = appFolder / (if f.path == APP_FILE: appName else: f.path)
    if fileExists(path) and sha256ArquivoHex(path) == f.hash: continue
    if f.path == APP_FILE: program.add f else: result.add f
  result.add program

proc smallFile(release: ReleaseInfo, name: string): string =
  let asset = assetNamed(release, name)
  if asset.url.len == 0: raise newException(IOError, name & " is not in the release")
  let answer = httpRequest("GET", asset.url)
  if answer.status != 200: raise newException(IOError, name & ": HTTP " & $answer.status)
  answer.body

proc removeFolder(path: string) =
  try: removeDir(path)
  except CatchableError: discard

proc downloadUpdate*(release: ReleaseInfo, appFolder, appName: string, onPhase: OnPhase, canceled: ptr Atomic[bool],
                     publicKey = CHAVE_PUBLICA_MINISIGN): DownloadedUpdate =
  proc refuse(log, error: string): DownloadedUpdate =
    escreverLog("UPDATE " & release.version & ": " & log)
    DownloadedUpdate(error: error)

  var list, signature: string
  try:
    list = smallFile(release, "SHA256SUMS")
    signature = smallFile(release, "SHA256SUMS.minisig")
  except CatchableError as e:
    return refuse(e.msg, t("Não foi possível baixar as informações de verificação. Tente novamente mais tarde.",
      "Couldn't download the verification info. Try again later.",
      "No se pudo descargar la información de verificación. Inténtalo más tarde."))

  onPhase(dpChecking, 0, 0)
  let manifest = parseManifest(list)
  if not verificarAssinaturaMinisign(list, signature, publicKey) or manifest.version != release.version or
     manifest.files.len == 0:
    return refuse("the signature or the version of SHA256SUMS is wrong",
      t("A assinatura da atualização é inválida. Atualização cancelada por segurança.",
        "The update signature is invalid. Update cancelled for safety.",
        "La firma de la actualización no es válida. Actualización cancelada por seguridad."))

  let wanted = changedFiles(manifest, appFolder, appName)
  var total = 0'i64
  for f in wanted: total += assetNamed(release, assetName(f.path)).size

  let staging = stagingFolder(appFolder)
  try:
    removeDir(staging)
    createDir(staging)
  except CatchableError as e:
    return refuse(e.msg, t("Não foi possível gravar na pasta do LiteZapp. Nada foi alterado.",
      "Couldn't write to the LiteZapp folder. Nothing was changed.",
      "No se pudo escribir en la carpeta de LiteZapp. No se cambió nada."))

  var before = 0'i64
  for f in wanted:
    let asset = assetNamed(release, assetName(f.path))
    let path = staging / assetName(f.path)
    let start = before
    try:
      if asset.url.len == 0: raise newException(IOError, "not in the release")
      downloadTo(asset.url, path,
        onProgress = (proc(received, size: int64) {.gcsafe.} = onPhase(dpDownloading, start + received, total)),
        canceled = (proc(): bool {.gcsafe.} = canceled[].load))
    except CatchableError as e:
      removeFolder(staging)
      if canceled[].load: return DownloadedUpdate(canceled: true)
      return refuse(f.path & ": " & e.msg, t("O download não terminou. Tente novamente mais tarde.",
        "The download didn't finish. Try again later.",
        "La descarga no terminó. Inténtalo más tarde."))
    before += asset.size
    if sha256ArquivoHex(path) != f.hash:
      removeFolder(staging)
      return refuse(f.path & ": wrong hash",
        t("Um arquivo baixado não é o esperado. Atualização cancelada por segurança.",
          "A downloaded file isn't the expected one. Update cancelled for safety.",
          "Un archivo descargado no es el esperado. Actualización cancelada por seguridad."))
    result.files.add (path, if f.path == APP_FILE: appName else: f.path)
  if canceled[].load:
    removeFolder(staging)
    return DownloadedUpdate(canceled: true)
  result.ok = true
