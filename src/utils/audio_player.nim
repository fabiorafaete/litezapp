## Plays voice messages and other audio: pause, position, speed and volume.

import std/[os, strutils, base64]
import winim/lean, winutil, app_log, config, i18n, opus_decoder, audio_engine, audio_files, audio_native

var
  tocando* = false
  pausado* = false
  velocidadeAtual*: float32 = 1.0
  soundPtr: ptr ma_sound = nil
  soundAtivo = false
  abufPtr: ptr ma_audio_buffer = nil
  abufAtivo = false
  pcmMemPtr: pointer = nil
  origPtr: pointer = nil
  origFrames: uint64 = 0
  origCanais, origTaxa: uint32 = 0
  fatorBuf: float = 1.0
  filaAudios*: seq[string]
  indiceFilaAtual*: int = -1
  msgIdTocandoAtual*: string = ""
  volumeReproducao*: int = 100  ## 0..100, aplicado a cada novo som (voz, status) ao ser criado

proc esticarVoz(velocidade: float, saida: var pointer, saidaFrames: var uint64): bool

proc montarSomPcm(pcm: pointer, frames: uint64, canais, taxa: uint32, erroOut: var string): bool

proc pararSomAtual*() =
  if soundAtivo and soundPtr != nil:
    discard ma_sound_stop(soundPtr)
    ma_sound_uninit(soundPtr)
    c_free_sound(soundPtr)
    soundPtr = nil
    soundAtivo = false
  if abufAtivo and abufPtr != nil:
    ma_audio_buffer_uninit(abufPtr)
    c_free_abuf(abufPtr)
    abufPtr = nil
    abufAtivo = false
  if pcmMemPtr != nil:
    mf_free_pcm(pcmMemPtr)
  if origPtr != nil and origPtr != pcmMemPtr:
    mf_free_pcm(origPtr)
  pcmMemPtr = nil
  origPtr = nil
  fatorBuf = 1.0
  tocando = false
  pausado = false
  msgIdTocandoAtual = ""

proc pararReproducao*() =
  pararSomAtual()
  filaAudios.setLen(0)
  indiceFilaAtual = -1

proc definirVolumeReproducao*(vol: int): int =
  ## Define o volume (0..100) do som em reprodução agora e dos próximos a serem criados.
  volumeReproducao = max(0, min(100, vol))
  if soundAtivo and soundPtr != nil:
    ma_sound_set_volume(soundPtr, (volumeReproducao.float / 100.0).cfloat)
  volumeReproducao

proc pausarReproducao*(): bool =
  if tocando and not pausado and soundAtivo and soundPtr != nil:
    discard ma_sound_stop(soundPtr)
    pausado = true
    return true
  false

proc retomarReproducao*(): bool =
  if tocando and pausado and soundAtivo and soundPtr != nil:
    if ma_sound_start(soundPtr) == MA_SUCCESS:
      pausado = false
      return true
  false

proc taxaSomAtual(): uint32 =
  var rate: ma_uint32 = 0
  if soundAtivo and soundPtr != nil:
    discard ma_sound_get_data_format(soundPtr, nil, nil, rate.addr, nil, 0)
  rate

proc posicaoAudio*(pos, dur: var float): bool =
  let rate = taxaSomAtual()
  if rate == 0: return false
  var cur, total: ma_uint64 = 0
  if ma_sound_get_cursor_in_pcm_frames(soundPtr, cur.addr) != MA_SUCCESS: return false
  discard ma_sound_get_length_in_pcm_frames(soundPtr, total.addr)
  pos = cur.float / rate.float * fatorBuf
  dur = total.float / rate.float * fatorBuf
  true

proc reconstruirSomVoz() =
  if origPtr == nil or not soundAtivo or soundPtr == nil: return
  var posOrig, dur: float
  discard posicaoAudio(posOrig, dur)
  let estavaPausado = pausado
  discard ma_sound_stop(soundPtr)
  ma_sound_uninit(soundPtr)
  c_free_sound(soundPtr)
  soundPtr = nil
  soundAtivo = false
  if abufPtr != nil:
    ma_audio_buffer_uninit(abufPtr)
    c_free_abuf(abufPtr)
    abufPtr = nil
    abufAtivo = false
  if pcmMemPtr != nil and pcmMemPtr != origPtr:
    mf_free_pcm(pcmMemPtr)
  pcmMemPtr = nil

  var uso = origPtr
  var usoFrames = origFrames
  fatorBuf = 1.0
  var esticado: pointer = nil
  var esticadoFrames: uint64 = 0
  if esticarVoz(velocidadeAtual.float, esticado, esticadoFrames):
    uso = esticado
    usoFrames = esticadoFrames
    fatorBuf = velocidadeAtual.float
  pcmMemPtr = uso
  var erro = ""
  if not montarSomPcm(uso, usoFrames, origCanais, origTaxa, erro):
    pararSomAtual()
    return
  discard ma_sound_seek_to_pcm_frame(soundPtr, (posOrig / fatorBuf * origTaxa.float).uint64)
  if not estavaPausado:
    discard ma_sound_start(soundPtr)

proc anuncioVelocidade*(nova: float, passo: int, mudou: bool): string =
  ## O que se fala depois de V / Shift+V; nas pontas, avisa que não há mais para onde ir.
  t("Velocidade ", "Speed ", "Velocidad ") & textoVelocidade(nova) &
    (if mudou: ""
     elif passo > 0: t(", já é a máxima", ", already the fastest", ", ya es la máxima")
     else: t(", já é a mínima", ", already the slowest", ", ya es la mínima"))

proc mudarVelocidade*(passo: int): string =
  ## V sobe e Shift+V desce um passo. Quem chama decide se fica salva (a prévia da gravação não salva).
  let nova = proximaVelocidade(velocidadeAtual.float, passo)
  let mudou = abs(nova - velocidadeAtual.float) >= 0.01
  if mudou:
    velocidadeAtual = nova.float32
    if soundAtivo and origPtr != nil:
      reconstruirSomVoz()
  anuncioVelocidade(nova, passo, mudou)

proc formatarTempo(seg: float): string =
  let t = max(0, int(seg + 0.5))
  $(t div 60) & ":" & align($(t mod 60), 2, '0')

proc textoPosicaoAudio*(): string =
  var p, d: float
  if not posicaoAudio(p, d): return ""
  if d > 0: formatarTempo(p) & t(" de ", " of ", " de ") & formatarTempo(d) else: formatarTempo(p)

proc buscarRelativo*(deltaSeg: float): int =
  if not tocando: return -1
  var p, d: float
  if not posicaoAudio(p, d): return -1
  var novo = p + deltaSeg
  if novo < 0: novo = 0
  if d > 0 and novo >= d: return 1
  discard ma_sound_seek_to_pcm_frame(soundPtr, (novo / fatorBuf * taxaSomAtual().float).uint64)
  0

proc verificarFimDeFaixa*(): bool =
  if not tocando or pausado:
    return false
  if soundAtivo and soundPtr != nil:
    if ma_sound_at_end(soundPtr) != 0:
      pararSomAtual()
      return true
  false

proc montarSomPcm(pcm: pointer, frames: uint64, canais, taxa: uint32, erroOut: var string): bool =
  let bPtr = c_alloc_abuf()
  if bPtr == nil:
    erroOut = t("Memória insuficiente para o áudio.", "Not enough memory for the audio.", "Memoria insuficiente para el audio.")
    return false
  if ma_abuf_init_rate(MA_FORMAT_S16, canais, taxa, frames, pcm, bPtr) != MA_SUCCESS:
    c_free_abuf(bPtr)
    erroOut = t("Falha ao criar buffer de áudio.", "Couldn't create the audio buffer.", "No se pudo crear el búfer de audio.")
    return false
  let sPtr = c_alloc_sound()
  if sPtr == nil:
    ma_audio_buffer_uninit(bPtr)
    c_free_abuf(bPtr)
    erroOut = t("Memória insuficiente para o player.", "Not enough memory for the player.", "Memoria insuficiente para el reproductor.")
    return false
  if ma_sound_init_from_data_source(enginePtr, bPtr, MA_SOUND_FLAG_NO_SPATIALIZATION, nil, sPtr) != MA_SUCCESS:
    c_free_sound(sPtr)
    ma_audio_buffer_uninit(bPtr)
    c_free_abuf(bPtr)
    erroOut = t("Falha ao conectar áudio ao motor de som.", "Couldn't connect audio to the sound engine.", "No se pudo conectar el audio al motor de sonido.")
    return false
  ma_sound_set_pitch(sPtr, 1.0.cfloat)
  ma_sound_set_volume(sPtr, (max(0, min(100, volumeReproducao)).float / 100.0).cfloat)
  abufPtr = bPtr
  abufAtivo = true
  soundPtr = sPtr
  soundAtivo = true
  true

proc esticarVoz(velocidade: float, saida: var pointer, saidaFrames: var uint64): bool =
  if origPtr == nil or velocidade <= 1.01: return false
  var p: pointer = nil
  var f: uint64 = 0
  if pcm_time_stretch(origPtr, origFrames, origCanais, velocidade.cfloat, p.addr, f.addr) == 0 and p != nil:
    saida = p
    saidaFrames = f
    return true
  false

proc tocarPcmEmMemoria(pcmPtr: pointer, frames: uint64, canais, taxa: uint32,
                       msgId: string, voz: bool, erroOut: var string): bool =
  var uso = pcmPtr
  var usoFrames = frames
  fatorBuf = 1.0
  origPtr = nil
  if voz:
    origPtr = pcmPtr
    origFrames = frames
    origCanais = canais
    origTaxa = taxa
    var esticado: pointer = nil
    var esticadoFrames: uint64 = 0
    if esticarVoz(velocidadeAtual.float, esticado, esticadoFrames):
      uso = esticado
      usoFrames = esticadoFrames
      fatorBuf = velocidadeAtual.float
  pcmMemPtr = uso
  if not montarSomPcm(uso, usoFrames, canais, taxa, erroOut):
    pararSomAtual()
    return false
  if ma_sound_start(soundPtr) != MA_SUCCESS:
    erroOut = t("Falha ao iniciar reprodução.", "Couldn't start playback.", "No se pudo iniciar la reproducción.")
    pararSomAtual()
    return false
  tocando = true
  msgIdTocandoAtual = msgId
  true

proc tocarArquivoLocal*(caminho: string, msgId: string = "", erroOut: var string): bool =
  pararSomAtual()
  erroOut = ""
  if not fileExists(caminho):
    erroOut = t("Arquivo não encontrado.", "File not found.", "Archivo no encontrado.")
    return false

  if not garantirEngineAudio():
    erroOut = t("Dispositivo de áudio indisponível.", "Audio device unavailable.", "Dispositivo de audio no disponible.")
    return false

  if arquivoEhOggOpus(caminho):
    var bytes = ""
    try:
      bytes = readFile(caminho)
    except Exception:
      erroOut = t("Não foi possível ler o arquivo de áudio.", "Couldn't read the audio file.", "No se pudo leer el archivo de audio.")
      return false
    var pcm: PcmOpus
    let r = decodificarOggOpus(bytes, pcm)
    if r != 0:
      erroOut = mensagemErroOpus(r)
      return false
    return tocarPcmEmMemoria(pcm.dados, pcm.frames, pcm.canais, pcm.taxa, msgId, true, erroOut)

  # OGG que não é Opus = Vorbis (alguns apps/clientes mandam voz assim). O miniaudio daqui não traz
  # decodificador Vorbis e o Media Foundation também não, então decodifica com o stb_vorbis.
  # Vai como voz (true): velocidade 1.5x/2x, posição e avançar/voltar funcionam igual ao Opus.
  if arquivoEhOgg(caminho):
    var bytesV = ""
    try:
      bytesV = readFile(caminho)
    except Exception:
      erroOut = t("Não foi possível ler o arquivo de áudio.", "Couldn't read the audio file.", "No se pudo leer el archivo de audio.")
      return false
    var pcmV: pointer = nil
    var framesV: uint64 = 0
    var canaisV, taxaV: uint32 = 0
    if decodificarOggVorbis(bytesV, pcmV, framesV, canaisV, taxaV):
      return tocarPcmEmMemoria(pcmV, framesV, canaisV, taxaV, msgId, true, erroOut)
    escreverLog("Áudio: OGG não-Opus não decodificou como Vorbis: " & caminho)

  let sPtr = c_alloc_sound()
  if sPtr != nil:
    if ma_sound_init_from_file(enginePtr, caminho.cstring, MA_SOUND_FLAG_NO_SPATIALIZATION,
                               nil, nil, sPtr) == MA_SUCCESS:
      ma_sound_set_pitch(sPtr, 1.0.cfloat)
      ma_sound_set_volume(sPtr, (max(0, min(100, volumeReproducao)).float / 100.0).cfloat)
      if ma_sound_start(sPtr) == MA_SUCCESS:
        soundPtr = sPtr
        soundAtivo = true
        tocando = true
        msgIdTocandoAtual = msgId
        return true
      ma_sound_uninit(sPtr)
    c_free_sound(sPtr)

  var wPath = utf8ToWchar(caminho)
  var pcmPtr: pointer = nil
  var frames: ma_uint64 = 0
  var channels: ma_uint32 = 2
  var sampleRate: ma_uint32 = 44100

  let mfRes = mf_decode_file_to_pcm(cast[ptr WCHAR](wPath[0].addr), pcmPtr.addr,
                                    frames.addr, channels.addr, sampleRate.addr)
  if mfRes != 0 or pcmPtr == nil or frames == 0:
    if pcmPtr != nil: mf_free_pcm(pcmPtr)
    erroOut = t("Formato de áudio não suportado (código ", "Unsupported audio format (code ", "Formato de audio no compatible (código ") & $mfRes & ")."
    return false

  tocarPcmEmMemoria(pcmPtr, frames, channels, sampleRate, msgId, false, erroOut)

proc salvarNoCacheETocar*(msgId, dadosBase64, mime: string, apenasCache: bool, erroOut: var string): bool =
  erroOut = ""
  var limpo = dadosBase64.strip()
  let idx = limpo.find("base64,")
  if idx >= 0:
    limpo = limpo[idx + 7 .. ^1]
  limpo = limpo.replace("\r", "").replace("\n", "").strip()

  var bytes: string
  try:
    bytes = decode(limpo)
  except Exception:
    erroOut = t("Áudio inválido.", "Invalid audio.", "Audio no válido.")
    return false

  if bytes.len < 32:
    erroOut = t("Áudio vazio ou inválido.", "Empty or invalid audio.", "Audio vacío o no válido.")
    return false

  let ext = extensaoPorMime(mime)
  let destino = pastaCacheMidia() / (nomeSeguroId(msgId) & ext)
  try:
    writeFile(destino, bytes)
  except Exception:
    erroOut = t("Não foi possível salvar o áudio no computador.", "Couldn't save the audio on this computer.", "No se pudo guardar el audio en el equipo.")
    return false

  if apenasCache:
    return true

  tocarArquivoLocal(destino, msgId, erroOut)
