## Audio of the program. Each subject has its own audio_ module. This one gathers them for who needs several.

import audio_devices, audio_effects, audio_files, audio_native, audio_player, audio_recorder,
  audio_startup

export audio_player, audio_recorder, audio_devices, audio_startup
export audio_files except nomeSeguroId, arquivoEhOggOpus, arquivoEhOgg, decodificarOggVorbis,
  extensaoPorMime
export audio_effects except motorAudioEmUso, pcmEfeitosPreCarregar, liberarEfeitosSistema
export ma_result, ma_format, ma_uint32, ma_uint64, ma_bool32, ma_engine, ma_sound, ma_audio_buffer, ma_audio_buffer_config, MA_SUCCESS, MA_FORMAT_S16, MA_SOUND_FLAG_NO_SPATIALIZATION
