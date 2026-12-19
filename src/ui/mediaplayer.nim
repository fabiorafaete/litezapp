## Player de mídia da conversa: mensagem de áudio (PTT = false) e vídeo, sobre a mesma libmpv do Status.
## A mensagem de voz (PTT) NÃO passa por aqui: continua no player do miniaudio (audio.nim).
##
## - Sem custo parado: a instância `mpv_handle` nasce no play e morre com `mpv_terminate_destroy` no fim,
##   na pausa nada é recriado. A DLL fica carregada (a mesma do Status, carregada só no primeiro uso).
## - Áudio: `vid=no` e `vo=null` (nenhum contexto de vídeo/GPU). Vídeo: `wid` = painel de vídeo da conversa.
## - Fim/erro: o callback de despertar da libmpv (thread da libmpv) só faz PostMessageW(WM_MIDIA_CHAT);
##   a thread da janela lê os eventos com `mpv_wait_event(0)`, sem bloquear.
import winim/lean
import std/[dynlib, atomics, strutils]
import statusplayer, audio, i18n, config

const
  WM_MIDIA_CHAT* = (WM_APP + 43).UINT   ## a libmpv tem eventos: a janela chama processarEventosMidia()

  MPV_FORMAT_FLAG = 3.cint
  MPV_FORMAT_DOUBLE = 5.cint
  MPV_EVENT_NONE = 0.cint
  MPV_EVENT_SHUTDOWN = 1.cint
  MPV_EVENT_END_FILE = 7.cint
  MPV_END_FILE_REASON_EOF = 0.cint
  MPV_END_FILE_REASON_ERROR = 4.cint

type
  EvMpv {.bycopy.} = object
    eventId: cint
    error: cint
    replyUserdata: uint64
    data: pointer

  FimArqMpv {.bycopy.} = object
    reason: cint
    error: cint

  FnWaitEv = proc (ctx: pointer, timeout: cdouble): ptr EvMpv {.cdecl, gcsafe.}
  FnGetProp = proc (ctx: pointer, name: cstring, format: cint, data: pointer): cint {.cdecl, gcsafe.}
  FnWakeupCb = proc (d: pointer) {.cdecl, gcsafe.}
  FnSetWakeup = proc (ctx: pointer, cb: FnWakeupCb, d: pointer) {.cdecl, gcsafe.}

  FimMidia* = enum
    fmNada       ## nada a fazer (ou só eventos sem importância)
    fmTerminou   ## chegou ao fim do arquivo
    fmErro       ## a libmpv não conseguiu tocar o arquivo

var
  api: ApiMpv
  waitEv: FnWaitEv
  getProp: FnGetProp
  setWakeup: FnSetWakeup
  ctx: pointer = nil
  hwndAviso: HWND = 0           ## janela de nível superior que recebe WM_MIDIA_CHAT
  ehVideo = false
  pausado = false
  volume = -1                   ## -1: ainda não ajustado nesta sessão (começa no volume de reprodução do app)
  velocidade = 1.0
  avisoPendente: Atomic[bool]   ## junta vários despertares da libmpv num só PostMessageW

proc aoDespertarMpv(d: pointer) {.cdecl, gcsafe.} =
  ## Roda na thread da libmpv: não pode chamar a libmpv nem mexer na janela, só avisar.
  {.cast(gcsafe).}:
    if hwndAviso != 0 and not avisoPendente.exchange(true):
      discard PostMessageW(hwndAviso, WM_MIDIA_CHAT, 0, 0)

proc carregar(erro: var string): bool =
  if api.lib != nil and waitEv != nil and getProp != nil and setWakeup != nil: return true
  api = obterApiMpv(erro)
  if api.lib == nil: return false
  waitEv = cast[FnWaitEv](symAddr(api.lib, "mpv_wait_event"))
  getProp = cast[FnGetProp](symAddr(api.lib, "mpv_get_property"))
  setWakeup = cast[FnSetWakeup](symAddr(api.lib, "mpv_set_wakeup_callback"))
  if waitEv == nil or getProp == nil or setWakeup == nil:
    erro = t("Componente de vídeo (libmpv) incompatível ou incompleto: símbolos obrigatórios ausentes.", "The video component (libmpv) is incompatible or incomplete: required symbols are missing.", "El componente de video (libmpv) es incompatible o está incompleto: faltan símbolos obligatorios.")
    return false
  true

proc cmd(args: openArray[string]): bool =
  if ctx == nil: return false
  var cs = newSeq[cstring](args.len + 1)
  for i, a in args: cs[i] = a.cstring
  cs[args.len] = nil
  api.cmd(ctx, cast[ptr cstring](cs[0].addr)) >= 0

proc opt(c: pointer, nome, valor: string) {.inline.} =
  discard api.setOptStr(c, nome.cstring, valor.cstring)

proc midiaCarregada*(): bool {.inline.} = ctx != nil
proc midiaPausada*(): bool {.inline.} = ctx != nil and pausado
proc midiaEhVideo*(): bool {.inline.} = ctx != nil and ehVideo

proc stopAndDestroy*() =
  ## Para e libera tudo o que a libmpv alocou para esta mídia (decodificadores, buffers, saída de vídeo).
  if ctx != nil:
    if setWakeup != nil: setWakeup(ctx, nil, nil)
    api.terminate(ctx)
    ctx = nil
  pausado = false
  ehVideo = false
  avisoPendente.store(false)

proc playMedia*(path: string, isVideo: bool, hwnd: HWND, erro: var string): bool =
  ## `hwnd` = painel de vídeo da conversa: no vídeo é a saída (`wid`); sempre dá a janela que recebe o aviso de fim.
  erro = ""
  stopAndDestroy()
  if hwnd == 0:
    erro = t("Área de vídeo indisponível.", "Video area unavailable.", "Área de video no disponible.")
    return false
  if not carregar(erro): return false
  let c = api.create()
  if c == nil:
    erro = t("Não consegui criar o reprodutor de mídia.", "Couldn't create the media player.", "No se pudo crear el reproductor.")
    return false
  opt(c, "terminal", "no")
  opt(c, "msg-level", "all=no")
  opt(c, "input-default-bindings", "no")
  opt(c, "input-vo-keyboard", "no")
  opt(c, "osc", "no")
  opt(c, "keep-open", "no")
  opt(c, "cache", "yes")
  opt(c, "demuxer-max-bytes", "8388608")
  opt(c, "demuxer-max-back-bytes", "4194304")
  if isVideo:
    opt(c, "wid", $cast[int64](hwnd))
    opt(c, "hwdec", "auto-safe")
  else:
    opt(c, "vid", "no")            # nem decodifica capa/vídeo embutido
    opt(c, "vo", "null")           # nenhuma saída de vídeo: sem contexto gráfico/GPU
    opt(c, "audio-display", "no")
  if volume < 0: volume = max(0, min(100, volumeReproducao))
  opt(c, "volume", $volume)
  opt(c, "speed", formatFloat(velocidade, ffDecimal, 2))
  if api.init(c) < 0:
    api.terminate(c)
    erro = t("Não consegui inicializar o reprodutor de mídia.", "Couldn't start the media player.", "No se pudo iniciar el reproductor.")
    return false
  ctx = c
  ehVideo = isVideo
  pausado = false
  hwndAviso = GetAncestor(hwnd, GA_ROOT)
  avisoPendente.store(false)
  setWakeup(ctx, aoDespertarMpv, nil)
  if not cmd(["loadfile", path, "replace"]):
    stopAndDestroy()
    erro = t("O reprodutor não conseguiu abrir este arquivo.", "The player couldn't open this file.", "El reproductor no pudo abrir este archivo.")
    return false
  true

proc togglePause*(): bool =
  ## Alterna pausa/continuar. Devolve true se ficou pausado.
  if ctx == nil: return false
  pausado = not pausado
  var f: cint = (if pausado: 1 else: 0)
  discard api.setProp(ctx, "pause", MPV_FORMAT_FLAG, f.addr)
  pausado

proc seekRelative*(seconds: float) =
  if ctx == nil: return
  discard cmd(["seek", formatFloat(seconds, ffDecimal, 1), "relative"])

proc adjustVolume*(delta: int): int =
  ## Sobe/desce o volume (0..100) da mídia atual e das próximas desta sessão. Devolve o novo volume.
  if volume < 0: volume = max(0, min(100, volumeReproducao))
  volume = max(0, min(100, volume + delta))
  if ctx != nil:
    var v = cdouble(volume)
    discard api.setProp(ctx, "volume", MPV_FORMAT_DOUBLE, v.addr)
  volume

proc mudarVelocidadeMidia*(passo: int): string =
  ## Um passo acima ou abaixo, como na mensagem de voz. Fica salva para as próximas mídias.
  let nova = proximaVelocidade(velocidade, passo)
  let mudou = abs(nova - velocidade) >= 0.01
  if mudou:
    velocidade = nova
    if ctx != nil:
      var v = cdouble(velocidade)
      discard api.setProp(ctx, "speed", MPV_FORMAT_DOUBLE, v.addr)
    definirVelocidadeMidia(velocidade)
  anuncioVelocidade(nova, passo, mudou)

proc usarVelocidadeSalva*() = velocidade = velocidadeMidia()
  ## Antes de cada mídia: a última escolhida com V / Shift+V.

proc tempoTexto*(seg: float): string =
  let t = max(0, int(seg + 0.5))
  $(t div 60) & ":" & align($(t mod 60), 2, '0')

proc textoPosicaoMidia*(): string =
  ## "1:05 de 3:20" (ou só a posição se a duração ainda não é conhecida).
  if ctx == nil or getProp == nil: return ""
  var p, d: cdouble
  if getProp(ctx, "time-pos", MPV_FORMAT_DOUBLE, p.addr) < 0: return ""
  if getProp(ctx, "duration", MPV_FORMAT_DOUBLE, d.addr) >= 0 and d > 0:
    tempoTexto(p) & " de " & tempoTexto(d)
  else:
    tempoTexto(p)

proc processarEventosMidia*(): FimMidia =
  ## Chamada na thread da janela ao receber WM_MIDIA_CHAT. Não destrói nada: quem chama decide.
  avisoPendente.store(false)
  if ctx == nil or waitEv == nil: return fmNada
  while true:
    let ev = waitEv(ctx, 0.0)
    if ev == nil or ev.eventId == MPV_EVENT_NONE: break
    case ev.eventId
    of MPV_EVENT_SHUTDOWN:
      return fmErro
    of MPV_EVENT_END_FILE:
      if ev.data != nil:
        let ef = cast[ptr FimArqMpv](ev.data)
        if ef.reason == MPV_END_FILE_REASON_EOF: return fmTerminou
        if ef.reason == MPV_END_FILE_REASON_ERROR: return fmErro
    else: discard
  fmNada
