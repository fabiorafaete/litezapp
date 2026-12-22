## Timers of the main window.

import winim/lean
import std/strutils
import accessibility, background, winutil, audio, transcription, i18n, status_player, status_reply, chat_search,
  voice_playback
import locked_chats_session, main_window_state, notice_screen

proc handleTimer*(wParam: WPARAM) =
  if wParam == TIMER_AUDIO_ID:
    checkDownloadWait()
    # Captura ANTES de verificarFimDeFaixa(): ela já chama pararSomAtual() (que zera
    # `tocando`) quando a faixa termina, então checar statusEstaTocando() depois sempre
    # dava falso e esse ramo nunca era tomado (Status de áudio não avançava sozinho, e o
    # botão Pausar/Reproduzir ficava com o texto desatualizado ao terminar).
    let eraStatus = statusEstaTocando()
    if verificarFimDeFaixa():
      if eraStatus:
        avancarStatus()
        atualizarBotoesPlayerStatus()
      else: advanceAudioQueue()
  elif wParam == TIMER_ACCEPT_ID:
    discard KillTimer(hwndMain, TIMER_ACCEPT_ID)
    if currentScreen == tAviso and leitorDeTelaAtivo():
      falar(t("Termo de aceite. ", "Acceptance notice. ", "Término de aceptación. ") & NOTICE_TEXT.replace("\r\n", " "))
  elif wParam == TIMER_NOTICE_ID:
    discard KillTimer(hwndMain, TIMER_NOTICE_ID)
    if currentScreen == tCarregando and not awaitingChats and not escondido:
      falar(t("Aguarde.", "Please wait.", "Espera."), false)
  elif wParam == TIMER_DEVICES_ID:
    verificarDispositivosDesconectados()
    checkLockedChats()
  elif wParam == TIMER_TRANSCRIPTION_IDLE_ID:
    verificarOciosidadeTranscricao()
  else:
    discard handleChatTimer(wParam.int)   # pesquisa de conversas (espera de 0,6 s)

proc startMainTimers*() =
  discard SetTimer(hwndMain, TIMER_AUDIO_ID, 120, nil)
  discard SetTimer(hwndMain, TIMER_DEVICES_ID, 5000, nil)
  discard SetTimer(hwndMain, TIMER_TRANSCRIPTION_IDLE_ID, 30_000, nil)
