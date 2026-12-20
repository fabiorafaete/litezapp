## System sounds: they play over everything and do not touch the voice message being played.

import std/[os, strutils, tables]
import winim/lean, winutil, app_log, sounds, opus_decoder, audio_engine, audio_files, audio_native, audio_player

type
  PcmEfeito = object
    dados: pointer
    frames: uint64
    canais, taxa: uint32

  EfeitoAtivo = object
    som: ptr ma_sound
    buf: ptr ma_audio_buffer

var
  pcmEfeitos = initTable[string, PcmEfeito]()   ## arquivo -> PCM decodificado (fica na memória, é pequeno)
  efeitosAtivos: seq[EfeitoAtivo]

proc motorAudioEmUso*(): bool =
  ## true se o ma_engine está com algum som ativo agora — mensagem de voz/status (`tocando`) OU
  ## efeito de sistema (notificação, toque de ligação — `efeitosAtivos`). Reinicializar o engine
  ## (troca de dispositivo de saída) com qualquer um dos dois ativo invalidaria o ma_sound em uso.
  tocando or efeitosAtivos.len > 0

proc decodificarEfeito(caminho: string, pe: var PcmEfeito): bool =
  if not fileExists(caminho): return false
  if arquivoEhOggOpus(caminho):
    var bytes = ""
    try: bytes = readFile(caminho)
    except Exception: return false
    var pcm: PcmOpus
    if decodificarOggOpus(bytes, pcm) != 0: return false
    pe = PcmEfeito(dados: pcm.dados, frames: pcm.frames, canais: pcm.canais, taxa: pcm.taxa)
    return pe.dados != nil and pe.frames > 0
  if caminho.toLowerAscii().endsWith(".ogg"):      # OGG que não é Opus: Vorbis
    var bytes = ""
    try: bytes = readFile(caminho)
    except Exception: return false
    if bytes.len > 4 and bytes[0 .. 3] == "OggS":
      var ch, taxa: cint
      var saida: ptr int16 = nil
      let n = stb_vorbis_decode_memory(cast[ptr uint8](bytes[0].addr), bytes.len.cint,
                                       ch.addr, taxa.addr, saida.addr)
      if n > 0 and saida != nil and ch >= 1 and ch <= 2:
        pe = PcmEfeito(dados: saida, frames: n.uint64, canais: ch.uint32, taxa: taxa.uint32)
        return true
      if saida != nil: mf_free_pcm(saida)
      return false
  # Media Foundation escolhe o decodificador pela EXTENSÃO. Se o arquivo tem extensão que não combina
  # com o conteúdo (ex.: m4a chamado .ogg), usa uma cópia com a extensão certa.
  var caminhoMf = caminho
  var cab = ""
  try:
    var f = open(caminho, fmRead)
    defer: f.close()
    cab = newString(12)
    cab.setLen(max(f.readBuffer(addr cab[0], 12), 0))
  except Exception: discard
  var extReal = ""
  if cab.len >= 12 and cab[4 .. 7] == "ftyp": extReal = ".m4a"
  elif cab.len >= 12 and cab[0 .. 3] == "RIFF": extReal = ".wav"
  elif cab.len >= 3 and (cab[0 .. 2] == "ID3" or (cab[0] == '\xFF' and (cab[1].ord and 0xE0) == 0xE0)): extReal = ".mp3"
  if extReal.len > 0 and not caminho.toLowerAscii().endsWith(extReal):
    try:
      let copia = getTempDir() / ("lz_efeito_" & extractFilename(caminho).changeFileExt("") & extReal)
      copyFile(caminho, copia)
      caminhoMf = copia
    except Exception: discard
  var wPath = utf8ToWchar(caminhoMf)
  var pcmPtr: pointer = nil
  var frames: ma_uint64 = 0
  var canais: ma_uint32 = 2
  var taxa: ma_uint32 = 44100
  let r = mf_decode_file_to_pcm(cast[ptr WCHAR](wPath[0].addr), pcmPtr.addr, frames.addr, canais.addr, taxa.addr)
  if r != 0 or pcmPtr == nil or frames == 0:
    if pcmPtr != nil: mf_free_pcm(pcmPtr)
    return false
  pe = PcmEfeito(dados: pcmPtr, frames: frames, canais: canais, taxa: taxa)
  true

proc pcmEfeitoDe(caminho: string, pe: var PcmEfeito): bool =
  if pcmEfeitos.hasKey(caminho):
    pe = pcmEfeitos[caminho]
    return true
  if not decodificarEfeito(caminho, pe): return false
  pcmEfeitos[caminho] = pe
  true

proc pcmEfeitosPreCarregar*() =
  ## Decodifica os sons nativos na abertura: o primeiro toque (ex.: o atalho de gravar) sai sem demora.
  try:
    for c in caminhosSonsNativos():
      var pe: PcmEfeito
      discard pcmEfeitoDe(c, pe)
  except Exception:
    registrarExcecao("Erro ao pré-carregar sons do sistema")

proc liberarEfeito(e: EfeitoAtivo) =
  ma_sound_uninit(e.som)
  c_free_sound(e.som)
  ma_audio_buffer_uninit(e.buf)
  c_free_abuf(e.buf)

proc iniciarEfeito(caminho: string, volume: int, repetir: bool, ef: var EfeitoAtivo, limiteSeg = 0): bool =
  ## Cria e inicia o som a partir do PCM já decodificado (pré-carregado: começa sem atraso).
  ## O motor usa o dispositivo padrão do Windows em modo compartilhado: não toma o áudio de outros programas.
  ## `limiteSeg` > 0: entrega só esse começo do arquivo, e o som acaba ali sozinho.
  if not garantirEngineAudio(): return false
  var pe: PcmEfeito
  if not pcmEfeitoDe(caminho, pe): return false
  if limiteSeg > 0: pe.frames = min(pe.frames, pe.taxa.uint64 * limiteSeg.uint64)
  let bPtr = c_alloc_abuf()
  if bPtr == nil: return false
  if ma_abuf_init_rate(MA_FORMAT_S16, pe.canais, pe.taxa, pe.frames, pe.dados, bPtr) != MA_SUCCESS:
    c_free_abuf(bPtr)
    return false
  let sPtr = c_alloc_sound()
  if sPtr == nil or
     ma_sound_init_from_data_source(enginePtr, bPtr, MA_SOUND_FLAG_NO_SPATIALIZATION, nil, sPtr) != MA_SUCCESS:
    if sPtr != nil: c_free_sound(sPtr)
    ma_audio_buffer_uninit(bPtr)
    c_free_abuf(bPtr)
    return false
  ma_sound_set_volume(sPtr, (max(0, min(100, volume)).float / 100.0).cfloat)
  if repetir: ma_sound_set_looping(sPtr, ma_bool32(1))
  if ma_sound_start(sPtr) != MA_SUCCESS:
    liberarEfeito(EfeitoAtivo(som: sPtr, buf: bPtr))
    return false
  ef = EfeitoAtivo(som: sPtr, buf: bPtr)
  true

proc tocarEfeitoSistema*(caminho: string, volume: int): bool =
  ## Toca o arquivo (m4a, ogg/opus, wav...) em segundo plano e volta na hora. volume: 0..100.
  try:
    var i = 0
    while i < efeitosAtivos.len:          # solta os que já terminaram
      if ma_sound_at_end(efeitosAtivos[i].som) != 0:
        liberarEfeito(efeitosAtivos[i])
        efeitosAtivos.delete(i)
      else: inc i
    var ef: EfeitoAtivo
    result = iniciarEfeito(caminho, volume, false, ef)
    if result: efeitosAtivos.add ef
  except Exception:
    registrarExcecao("Erro ao tocar efeito sonoro")
    result = false

var
  efeitoLoop: EfeitoAtivo   ## toque/tom da ligação em repetição: um por vez

proc pararEfeitoLoop*() =
  if efeitoLoop.som == nil: return
  discard ma_sound_stop(efeitoLoop.som)
  liberarEfeito(efeitoLoop)
  efeitoLoop = EfeitoAtivo()

proc tocarEfeitoLoop*(caminho: string, volume: int): bool =
  ## Repete o arquivo sem emenda (o loop é do próprio miniaudio) até pararEfeitoLoop. Troca o anterior.
  try:
    pararEfeitoLoop()
    result = iniciarEfeito(caminho, volume, true, efeitoLoop)
  except Exception:
    registrarExcecao("Erro ao tocar o som da ligação")
    result = false

var
  efeitoPrevia: EfeitoAtivo   ## prévia das Configurações: uma por vez, fora de efeitosAtivos

proc pararEfeitoPrevia*() =
  if efeitoPrevia.som == nil: return
  discard ma_sound_stop(efeitoPrevia.som)
  liberarEfeito(efeitoPrevia)
  efeitoPrevia = EfeitoAtivo()

proc tocarEfeitoPrevia*(caminho: string, volume, limiteSeg: int): bool =
  ## Toca uma vez, no máximo `limiteSeg` segundos. Corta a prévia anterior.
  try:
    pararEfeitoPrevia()
    result = iniciarEfeito(caminho, volume, false, efeitoPrevia, limiteSeg)
  except Exception:
    registrarExcecao("Erro ao tocar a prévia do som")
    result = false

proc liberarEfeitosSistema*() =
  pararEfeitoLoop()
  pararEfeitoPrevia()
  for e in efeitosAtivos: liberarEfeito(e)
  efeitosAtivos.setLen(0)
