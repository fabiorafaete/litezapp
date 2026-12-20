## The sound engine shared by voice messages and system sounds.

import winim/lean, opus_decoder, audio_native

var
  enginePtr*: ptr ma_engine = nil
  engineOk* = false

proc garantirEngineAudio*(): bool =
  if engineOk and enginePtr != nil:
    return true
  enginePtr = c_alloc_engine()
  if enginePtr == nil:
    return false
  if ma_engine_init(nil, enginePtr) == MA_SUCCESS:
    engineOk = true
    return true
  c_free_engine(enginePtr)
  enginePtr = nil
  false
