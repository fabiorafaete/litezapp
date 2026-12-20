## LiteZapp — vídeo da ligação: câmera e palco, dentro da janela da ligação (call_screen_window.nim).
##
## Câmera: o Media Foundation lê a webcam e codifica H.264 Annex-B no codificador da GPU (sem ele, no da
## Microsoft) numa thread própria (utils/camera_h264.c). Cada quadro vai direto para a DLL (CallSendVideo), sem fila.
## Palco: o H.264 do outro lado (SetVideoCallback) e o da câmera local alimentam dois libmpv (a mesma DLL do player
## de Status), que decodificam por hardware e desenham direto nas janelas filhas, mantendo a proporção.
## O callback da DLL roda numa goroutine: só escreve no tubo (memória nativa, em C), nunca no heap do ORC.
##
## Quem usa: call_screen_window.nim (iniciarVideo uma vez; ligarCamera/desligarCamera; mostrarPalcos; pararVideo).
import winim/lean
import std/dynlib
import neonize_ffi, mpv_lib

{.compile: "../utils/camera_h264.c".}
{.passL: "-lmfuuid -lole32 -loleaut32".}

const
  WM_VIDEO_CAMERA* = (WM_APP + 62).UINT   ## a thread da câmera terminou: wParam = código, lParam = geração
  CAM_OK* = 0
  CAM_SEM_CAMERA* = 1
  TUBO_BYTES = 4 * 1024 * 1024
  CAM_FPS = 30
  CAM_KBPS = 1200
  CAM_FPS_SW = 15   ## QL7: sem GPU dedicada (codificação por software), reduz taxa e bitrate para PCs de 4 GB
  CAM_KBPS_SW = 600
  OPCOES_MPV = [
    ("profile", "low-latency"), ("untimed", "yes"), ("demuxer-lavf-format", "h264"),
    ("demuxer-lavf-probesize", "4096"), ("demuxer-lavf-analyzeduration", "0"), ("cache", "no"),
    ("aid", "no"), ("sid", "no"), ("keepaspect", "yes"), ("framedrop", "decoder+vo"),
    ("hwdec", "auto-safe"), ("vd-lavc-check-hw-profile", "no"),   # sem isto o FFmpeg recusa a GPU no perfil Baseline
    ("force-window", "yes"), ("idle", "yes"), ("keep-open", "yes"), ("osc", "no"), ("osd-level", "0"),
    ("terminal", "no"), ("msg-level", "all=no"), ("config", "no"), ("load-scripts", "no"), ("ytdl", "no"),
    ("input-default-bindings", "no"), ("input-vo-keyboard", "no"), ("input-cursor", "no"),
    ("cursor-autohide", "no"), ("d3d11-flip", "no")]

type
  FnQuadro = proc(usuario: pointer, au: pointer, n: cint, idr: cint) {.cdecl, gcsafe.}
  FnAbrirStream = proc(usuario: pointer, uri: cstring, info: pointer): cint {.cdecl, gcsafe.}
  FnStreamCbAdd = proc(ctx: pointer, protocolo: cstring, usuario: pointer, abrir: FnAbrirStream): cint {.cdecl, gcsafe.}

  Palco = object
    hwnd: HWND
    ctx: pointer
    tubo: pointer

  ArgsCam = object
    cam: pointer
    idCham: cstring
    aviso: HWND
    geracao: int

proc camExiste(): cint {.importc: "cam_existe", cdecl.}
proc camTemGpu(): cint {.importc: "cam_tem_gpu", cdecl.}
proc camCriar(fps, kbps: cint): pointer {.importc: "cam_criar", cdecl.}
proc camRodar(c: pointer, cb: FnQuadro, usuario: pointer): cint {.importc: "cam_rodar", cdecl, gcsafe.}
proc camParar(c: pointer) {.importc: "cam_parar", cdecl.}
proc camPedirIdr(c: pointer) {.importc: "cam_pedir_idr", cdecl.}
proc camDestruir(c: pointer) {.importc: "cam_destruir", cdecl.}
proc tuboCriar(cap: cint): pointer {.importc: "tubo_criar", cdecl.}
proc tuboEscrever(t: pointer, d: pointer, n: cint, idr: cint): cint {.importc: "tubo_escrever", cdecl, gcsafe.}
proc tuboFechar(t: pointer) {.importc: "tubo_fechar", cdecl.}
proc tuboReabrir(t: pointer) {.importc: "tubo_reabrir", cdecl.}
proc tuboAbrirMpv(usuario: pointer, uri: cstring, info: pointer): cint {.importc: "tubo_abrir_mpv", cdecl, gcsafe.}

var
  api: ApiMpv
  addStream: FnStreamCbAdd
  palcoRemoto, palcoLocal: Palco
  tuboRemoto, tuboLocal: pointer        ## criados uma vez e nunca liberados: a goroutine pode escrever a qualquer hora
  hwndAviso: HWND
  thrCam: Thread[ptr ArgsCam]
  argsCam: ptr ArgsCam
  geracaoCam = 0

# ------------------------------------------------------------------------------------------------
# Câmera
# ------------------------------------------------------------------------------------------------
proc aoVideoRemoto(uuid, callId: cstring, dados: pointer, n: cint) {.cdecl, gcsafe.} =
  ## Com o quadro descartado, pede outro quadro-chave: sem isso a imagem ficaria parada até ele vir sozinho.
  {.cast(gcsafe).}:
    if tuboEscrever(tuboRemoto, dados, n, -1) != 0: neonizePedirQuadroChave(uuid, callId)

proc aoQuadroLocal(usuario: pointer, au: pointer, n: cint, idr: cint) {.cdecl, gcsafe.} =
  let a = cast[ptr ArgsCam](usuario)
  {.cast(gcsafe).}: discard tuboEscrever(tuboLocal, au, n, idr)
  discard neonizeCallSendVideo(a.idCham, au, n)

proc threadCamera(a: ptr ArgsCam) {.thread.} =
  let r = camRodar(a.cam, aoQuadroLocal, a)
  discard PostMessageW(a.aviso, WM_VIDEO_CAMERA, WPARAM(r), LPARAM(a.geracao))

proc existeCamera*(): bool = camExiste() > 0
proc videoDisponivel*(): bool = neonizeVideoDisponivel()
proc cameraLigada*(): bool = argsCam != nil
proc geracaoCamera*(): int = geracaoCam

proc ligarCamera*(callId: string): bool =
  ## Abre a câmera e passa a enviar para a ligação `callId`. O fim (pedido ou falha) chega como WM_VIDEO_CAMERA.
  ## QL7: sem codificador H.264 de hardware na GPU, opera automaticamente em 15 fps e 600 kbps.
  if argsCam != nil: return true
  let temGpu = camTemGpu() != 0
  let fps = if temGpu: CAM_FPS else: CAM_FPS_SW
  let kbps = if temGpu: CAM_KBPS else: CAM_KBPS_SW
  let cam = camCriar(cint(fps), cint(kbps))
  if cam == nil: return false
  inc geracaoCam
  argsCam = createShared(ArgsCam)
  argsCam.cam = cam
  argsCam.aviso = hwndAviso
  argsCam.geracao = geracaoCam
  argsCam.idCham = cast[cstring](allocShared0(callId.len + 1))
  if callId.len > 0: copyMem(argsCam.idCham, unsafeAddr callId[0], callId.len)
  createThread(thrCam, threadCamera, argsCam)
  true

proc desligarCamera*() =
  if argsCam == nil: return
  camParar(argsCam.cam)
  joinThread(thrCam)
  camDestruir(argsCam.cam)
  deallocShared(argsCam.idCham)
  freeShared(argsCam)
  argsCam = nil

proc pedirQuadroChave*() =
  if argsCam != nil: camPedirIdr(argsCam.cam)

# ------------------------------------------------------------------------------------------------
# Palco (libmpv)
# ------------------------------------------------------------------------------------------------
proc comandoMpv(ctx: pointer, args: openArray[string]) =
  if ctx == nil: return
  var c = newSeq[cstring](args.len + 1)
  for i, a in args: c[i] = cstring(a)
  discard api.cmd(ctx, addr c[0])

proc carregarMpv(): bool =
  if api.lib != nil: return addStream != nil
  var erro = ""
  api = mpvFunctions(erro)
  if api.lib == nil: return false
  addStream = cast[FnStreamCbAdd](symAddr(api.lib, "mpv_stream_cb_add_ro"))
  addStream != nil

proc abrirPalco(p: var Palco): bool =
  if p.ctx != nil: return true
  if p.hwnd == 0 or not carregarMpv(): return false
  let ctx = api.create()
  if ctx == nil: return false
  for (k, v) in OPCOES_MPV: discard api.setOptStr(ctx, cstring(k), cstring(v))
  discard api.setOptStr(ctx, "wid", cstring($cast[int](p.hwnd)))
  if api.init(ctx) < 0 or addStream(ctx, "litezapp", p.tubo, tuboAbrirMpv) < 0:
    api.terminate(ctx)
    return false
  comandoMpv(ctx, ["loadfile", "litezapp://video"])
  p.ctx = ctx
  true

proc fecharPalco(p: var Palco) =
  if p.ctx == nil: return
  tuboFechar(p.tubo)          # solta a leitura do mpv, que pode estar esperando dados
  api.terminate(p.ctx)
  p.ctx = nil
  tuboReabrir(p.tubo)

proc iniciarVideo*(aviso, hwndRemoto, hwndLocal: HWND) =
  ## Uma vez, na thread da interface, depois de criar as janelas filhas do palco.
  hwndAviso = aviso
  palcoRemoto.hwnd = hwndRemoto
  palcoLocal.hwnd = hwndLocal
  if tuboRemoto == nil: tuboRemoto = tuboCriar(TUBO_BYTES)
  if tuboLocal == nil: tuboLocal = tuboCriar(TUBO_BYTES)
  palcoRemoto.tubo = tuboRemoto
  palcoLocal.tubo = tuboLocal
  definirReceptorVideo(aoVideoRemoto)

proc mostrarPalcos*(remoto, local: bool): bool =
  ## Liga o desenho de cada lado. O do outro lado fica aberto até o fim da ligação (só some da tela): reabrir
  ## esperaria um novo quadro-chave. false = libmpv indisponível.
  result = true
  if remoto and not abrirPalco(palcoRemoto): result = false
  if local:
    if palcoLocal.ctx == nil:
      if not abrirPalco(palcoLocal): result = false
      pedirQuadroChave()
  else:
    fecharPalco(palcoLocal)

proc girarRemoto*(quartos: int) =
  comandoMpv(palcoRemoto.ctx, ["set", "video-rotate", $((quartos mod 4) * 90)])

proc selecionarVideoParticipanteDisponivel*(): bool = neonizeSelecionarVideoDisponivel()

proc mostrarVideoDe*(callId, participante: string): string =
  ## G3: troca o participante cujo H.264 é entregue ao palco remoto e reinicia o tubo para esperar o próximo IDR.
  result = neonizeCallMostrarVideoDe(callId, participante)
  if result.len == 0 and tuboRemoto != nil:
    tuboReabrir(tuboRemoto)

proc pararVideo*() =
  ## Fim da ligação: câmera e os dois palcos.
  desligarCamera()
  fecharPalco(palcoLocal)
  fecharPalco(palcoRemoto)
  if tuboRemoto != nil: tuboReabrir(tuboRemoto)
