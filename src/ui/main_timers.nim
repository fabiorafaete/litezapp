## Timers of the main window.

import winim/lean
import std/strutils
import accessibility, winutil, audio, transcription, i18n, status_player, status_reply, chat_search,
  voice_playback
import main_window_state, notice_screen

proc handleTimer*(wParam: WPARAM) =
  if wParam == TIMER_AUDIO_ID:
    verificarEsperaDownload()
    # Captura ANTES de verificarFimDeFaixa(): ela já chama pararSomAtual() (que zera
    # `tocando`) quando a faixa termina, então checar statusEstaTocando() depois sempre
    # dava falso e esse ramo nunca era tomado (Status de áudio não avançava sozinho, e o
    # botão Pausar/Reproduzir ficava com o texto desatualizado ao terminar).
    let eraStatus = statusEstaTocando()
    if verificarFimDeFaixa():
      if eraStatus:
        avancarStatus()
        atualizarBotoesPlayerStatus()
      else: avancarFilaAudio()
  elif wParam == TIMER_ACEITE_ID:
    discard KillTimer(hwndMain, TIMER_ACEITE_ID)
    if telaAtual == tAviso and leitorDeTelaAtivo():
      falar(t("Termo de aceite. ", "Acceptance notice. ", "Término de aceptación. ") & TEXTO_AVISO.replace("\r\n", " "))
  elif wParam == TIMER_AVISO_ID:
    discard KillTimer(hwndMain, TIMER_AVISO_ID)
    if telaAtual == tCarregando and not aguardandoConversas:
      falar(t("Aguarde.", "Please wait.", "Espera."), false)
  elif wParam == TIMER_DISPOSITIVOS_ID:
    verificarDispositivosDesconectados()
  elif wParam == TIMER_TRANSC_OCIOSA_ID:
    verificarOciosidadeTranscricao()
  else:
    discard tratarTimerChat(wParam.int)   # pesquisa de conversas (espera de 0,6 s)

proc startMainTimers*() =
  discard SetTimer(hwndMain, TIMER_AUDIO_ID, 120, nil)
  discard SetTimer(hwndMain, TIMER_DISPOSITIVOS_ID, 5000, nil)
  discard SetTimer(hwndMain, TIMER_TRANSC_OCIOSA_ID, 30_000, nil)
