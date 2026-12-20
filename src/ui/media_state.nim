## What is playing or downloading in the open chat.

import std/[tables, sets]
import web_video

var
  awaitingDownloadId* = ""
  waitingSince* = 0'i64
  waitAnnounced* = true
  awaitingTranscriptAudio* = initTable[string, string]() ## msgId -> chatId esperando download do áudio para transcrever
  automaticTranscripts* = initHashSet[string]()  ## transcrições pedidas sozinhas (Configurações): erro não é falado
  mediaMessageId* = ""                  ## mensagem de áudio/vídeo carregada na libmpv (tocando ou pausada)
  mediaAwaitingId* = ""           ## mensagem de áudio/vídeo esperando o download para começar
  mediaWaitingSince* = 0'i64
  mediaWaitAnnounced* = true
  knownTitles* = initTable[string, string]()   ## endereço do vídeo -> título já conhecido
  webVideoMessageId* = ""                           ## mensagem e endereço do vídeo aberto no player
  webVideoUrl* = ""
  webVideoSpoken* = vwParado                    ## last state told to the person

var pendingAudioSelection* = ""   ## próximo áudio tocando sozinho: a seleção só vai até ele na próxima seta
