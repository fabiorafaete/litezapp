## The C side of the audio: miniaudio, WASAPI recording, Media Foundation, Opus and Vorbis.

import winim/lean, opus_decoder

# The folders (-I and -L) are in config.nims.
{.passC: "-DHAVE_CONFIG_H -DMA_NO_WEBAUDIO -DMA_NO_JACK".}
{.passL: "-lole32 -lmfuuid -lmingw32 -lopus".}
{.compile: "audio_native.c".}
{.compile: "audio_decode.c".}
{.compile: "audio_ogg_writer.c".}

# OGG Vorbis decoder (stb_vorbis, public domain), for system sounds in .ogg. WhatsApp voice is Opus.
{.compile: "stb_vorbis.c".}
proc stb_vorbis_decode_memory*(mem: ptr uint8, len: cint, channels: ptr cint, sampleRate: ptr cint,
                               output: ptr ptr int16): cint {.importc, cdecl.}

proc start_miniaudio_capture*(): cint {.importc.}

proc start_miniaudio_loopback*(comMic: cint): cint {.importc.}

proc start_captura_processos*(pids: ptr uint32, n: cint, comMic: cint): cint {.importc.}

proc stop_miniaudio_capture*(outData: ptr pointer): csize_t {.importc.}

proc lz_cap_canais*(): cint {.importc.}

proc pause_miniaudio_capture*(p: cint) {.importc.}

proc lz_audio_listar_dispositivos*(tipoCaptura: cint, outNomes: pointer, maxN: cint): cint {.importc.}

proc lz_audio_definir_entrada_preferida*(nome: cstring) {.importc.}

proc lz_audio_nivel_captura_atual*(): cfloat {.importc.}

proc lz_monitor_microfone_iniciar*(): cint {.importc.}

proc lz_monitor_microfone_parar*() {.importc.}

proc gravar_pcm_para_ogg_opus*(filename: cstring, pcmData: ptr int16, totalSamples: csize_t, sampleRate: cint, channels: cint): cint {.importc.}

type
  ma_result* = cint
  ma_format* = cint
  ma_uint32* = uint32
  ma_uint64* = uint64
  ma_bool32* = uint32
  ma_engine* {.importc: "ma_engine", header: "miniaudio.h", incompleteStruct.} = object
  ma_sound* {.importc: "ma_sound", header: "miniaudio.h", incompleteStruct.} = object
  ma_audio_buffer* {.importc: "ma_audio_buffer", header: "miniaudio.h", incompleteStruct.} = object
  ma_audio_buffer_config* {.importc: "ma_audio_buffer_config", header: "miniaudio.h", bycopy.} = object

const
  MA_SUCCESS* = 0.ma_result
  MA_FORMAT_S16* = 2.ma_format
  MA_SOUND_FLAG_NO_SPATIALIZATION* = 0x00004000'u32

proc ma_engine_init*(pConfig: pointer, pEngine: ptr ma_engine): ma_result {.importc, header: "miniaudio.h".}

proc ma_engine_uninit*(pEngine: ptr ma_engine) {.importc, header: "miniaudio.h".}

proc lz_audio_definir_saida*(engine: ptr ma_engine, nome: cstring): cint {.importc.}

proc ma_sound_init_from_file*(pEngine: ptr ma_engine, pFilePath: cstring, flags: ma_uint32,
                             pGroup: pointer, pFence: pointer, pSound: ptr ma_sound): ma_result {.importc, header: "miniaudio.h".}

proc ma_sound_init_from_data_source*(pEngine: ptr ma_engine, pDataSource: pointer, flags: ma_uint32,
                                    pGroup: pointer, pSound: ptr ma_sound): ma_result {.importc, header: "miniaudio.h".}

proc ma_sound_uninit*(pSound: ptr ma_sound) {.importc, header: "miniaudio.h".}

proc ma_sound_start*(pSound: ptr ma_sound): ma_result {.importc, header: "miniaudio.h".}

proc ma_sound_set_volume*(pSound: ptr ma_sound, volume: cfloat) {.importc, header: "miniaudio.h".}

proc ma_sound_stop*(pSound: ptr ma_sound): ma_result {.importc, header: "miniaudio.h".}

proc ma_sound_at_end*(pSound: ptr ma_sound): ma_bool32 {.importc, header: "miniaudio.h".}

proc ma_sound_set_pitch*(pSound: ptr ma_sound, pitch: cfloat) {.importc, header: "miniaudio.h".}

proc ma_sound_seek_to_pcm_frame*(pSound: ptr ma_sound, frameIndex: ma_uint64): ma_result {.importc, header: "miniaudio.h".}

proc ma_sound_get_cursor_in_pcm_frames*(pSound: ptr ma_sound, pCursor: ptr ma_uint64): ma_result {.importc, header: "miniaudio.h".}

proc ma_sound_get_length_in_pcm_frames*(pSound: ptr ma_sound, pLength: ptr ma_uint64): ma_result {.importc, header: "miniaudio.h".}

proc ma_sound_get_data_format*(pSound: ptr ma_sound, pFormat: pointer, pChannels: pointer,
                              pSampleRate: ptr ma_uint32, pChannelMap: pointer, channelMapCap: csize_t): ma_result {.importc, header: "miniaudio.h".}

proc ma_audio_buffer_config_init(format: ma_format, channels: ma_uint32, sizeInFrames: ma_uint64,
                                  pData: pointer, pAllocationCallbacks: pointer): ma_audio_buffer_config {.importc, header: "miniaudio.h".}

proc ma_audio_buffer_init(pConfig: ptr ma_audio_buffer_config, pAudioBuffer: ptr ma_audio_buffer): ma_result {.importc, header: "miniaudio.h".}

proc ma_audio_buffer_uninit*(pAudioBuffer: ptr ma_audio_buffer) {.importc, header: "miniaudio.h".}

proc ma_abuf_init_rate*(format: ma_format, channels, rate: ma_uint32, frames: ma_uint64,
                       data: pointer, buf: ptr ma_audio_buffer): ma_result
  {.importc: "ma_abuf_init_rate".}

proc c_alloc_engine*(): ptr ma_engine {.importc: "ma_alloc_engine_helper".}

proc c_free_engine*(p: ptr ma_engine) {.importc: "ma_free_engine_helper".}

proc c_alloc_sound*(): ptr ma_sound {.importc: "ma_alloc_sound_helper".}

proc c_free_sound*(p: ptr ma_sound) {.importc: "ma_free_sound_helper".}

proc c_alloc_abuf*(): ptr ma_audio_buffer {.importc: "ma_alloc_abuf_helper".}

proc c_free_abuf*(p: ptr ma_audio_buffer) {.importc: "ma_free_abuf_helper".}

proc mf_decode_file_to_pcm*(pathW: ptr WCHAR, outPcmData: ptr pointer, outFrames: ptr ma_uint64,
                           outChannels: ptr ma_uint32, outSampleRate: ptr ma_uint32): cint {.importc.}

proc mf_free_pcm*(p: pointer) {.importc.}   ## free(): also for the buffer of stop_miniaudio_capture

proc pcm_time_stretch*(inp: pointer, frames: uint64, ch: uint32, rate: cfloat,
                      outPcm: ptr pointer, outFrames: ptr uint64): cint {.importc.}

proc ma_sound_set_looping*(pSound: ptr ma_sound, isLooping: ma_bool32) {.importc, header: "miniaudio.h".}
