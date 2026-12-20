## What is playing or downloading in the open chat.

import std/[tables, sets]
import web_video

var
  msgIdAguardandoDownload* = ""
  esperaDesde* = 0'i64
  esperaAnunciada* = true
  aguardandoAudioTranscricao* = initTable[string, string]() ## msgId -> chatId esperando download do áudio para transcrever
  transcricoesAutomaticas* = initHashSet[string]()  ## transcrições pedidas sozinhas (Configurações): erro não é falado
  midiaMsgId* = ""                  ## mensagem de áudio/vídeo carregada na libmpv (tocando ou pausada)
  midiaAguardandoId* = ""           ## mensagem de áudio/vídeo esperando o download para começar
  midiaEsperaDesde* = 0'i64
  midiaEsperaAnunciada* = true
  titulosConhecidos* = initTable[string, string]()   ## endereço do vídeo -> título já conhecido
  videoWebMsgId* = ""                           ## mensagem e endereço do vídeo aberto no player
  videoWebUrl* = ""
  webVideoSpoken* = vwParado                    ## last state told to the person

var audioSelecaoPendente* = ""   ## próximo áudio tocando sozinho: a seleção só vai até ele na próxima seta
