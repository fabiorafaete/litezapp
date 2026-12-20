## Rules for voice and video calls: limits, shortcuts, what is allowed, what is spoken and when a call is over.
## They depend on no window and no network, so a change here does not touch wppapi.nim or the call window.
##
## The call itself (signaling and media) belongs to the Neonize DLL (meowcaller + malgo): mono 16 kHz audio in Opus,
## with microphone and speaker open in WASAPI SHARED mode, so other programs keep the microphone, and closed as soon
## as the call ends. Its events ("evento|id|peer|video|mudo|detalhe") become window events in call_translation.nim.
##
## Each subject has its own call_ module. This one gathers them for who needs several.

import call_admission, call_event_codec, call_group_rules, call_model, call_names,
  call_pc_sound, call_start_rules, call_texts, call_translation, ongoing_calls

export call_model, call_start_rules, call_names, call_pc_sound, call_texts, call_admission,
  call_translation, ongoing_calls
export call_event_codec except inteiroEmFaixa
export call_group_rules except ClasseEstado, classeEstado
