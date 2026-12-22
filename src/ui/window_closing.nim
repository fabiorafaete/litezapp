## Closing: to the tray or for good, and what is stopped.

import winim/lean
import account_menu, accessibility, qr_view, wppapi, status_playback, web_video, audio, main_menu, background, sounds,
  transcription_model, app_updater, config, i18n, voice_playback
import main_window_state, message_typing, saved_drafts, voice_transcripts, window_return
import kept_outgoing
from pc_sound import pararSomPc

var closingForUpdate = false   ## updating, or closed by another account: the person already agreed, no second question

proc handleUpdateProgress*(hwnd: HWND) =
  var texto = ""
  var deveFalar = false
  while app_updater.proximoProgresso(texto, deveFalar):
    if deveFalar: falar(texto, false)
  if app_updater.consumirPedidoFechamento():
    ## A atualização já relançou uma nova instância confirmada: fecha esta (a antiga) de verdade
    ## (mesmo caminho do item de menu "Fechar") para não disputar a porta do servidor local.
    fecharPausando = true
    closingForUpdate = true
    discard PostMessageW(hwnd, WM_CLOSE, 0, 0)

proc handleTrayClick*(hwnd: HWND, lParam: LPARAM) =
  case tratarBandeja(hwnd, lParam)
  of abAbrir:
    restoreFromTray()
  of abFechar:
    fecharPausando = true         # igual ao item Fechar do menu: sai de vez e derruba o servidor
    discard PostMessageW(hwnd, WM_CLOSE, 0, 0)
  of abNenhuma: discard

proc handleDestroy*(hwnd: HWND) =
  forgetUnsent()
  if closingAll: closeOtherAccounts()
  discard KillTimer(hwndMain, TIMER_AUDIO_ID)
  discard KillTimer(hwndMain, TIMER_DEVICES_ID)
  discard KillTimer(hwndMain, TIMER_TRANSCRIPTION_IDLE_ID)
  removerBandeja(hwnd)
  stopChatMedia()
  saveDraft()
  storeDrafts()
  pararSons()
  pararSomPc()                       # captura do som do PC (se houver ligação compartilhando) antes da DLL parar
  encerrarMotorAudio()
  enviarComando(CMD_ENCERRAR, "1")   # WM_DESTROY so ocorre no fechamento real (Alt+F4 so oculta): sempre derruba o servidor
  PostQuitMessage(0)

proc handleCloseRequest*(hwnd: HWND, step: WPARAM): LRESULT =
  ## WM_CLOSE_ACCOUNT.
  result = answerCloseRequest(step)
  if step == CLOSE_ASK: return
  fecharPausando = true
  if step == CLOSE_NOW: closingForUpdate = true
  discard PostMessageW(hwnd, WM_CLOSE, 0, 0)

proc mayClose*(hwnd: HWND): bool =
  ## False when the window went to the tray or the user decided to stay.
  # Alt+F4 / X com o WhatsApp conectado: não fecha, fica em segundo plano recebendo as mensagens
  # (a menos que o usuário tenha desligado "Minimizar para a bandeja" em Configurações > Geral).
  if config.minimizarBandejaAoFechar() and not fecharPausando and
     currentScreen in {tChat, tSync} and ocultarJanela(hwnd):
    stopChatMedia()   # janela fechada (foi para a bandeja): a mensagem de áudio/vídeo para e libera a libmpv
    return false
  if config.confirmarAntesSair() and not closingForUpdate:
    if MessageBoxW(hwnd,
        t("Tem certeza que deseja sair do LiteZapp?",
          "Are you sure you want to leave LiteZapp?",
          "¿Seguro que quieres salir de LiteZapp?"),
        t("Sair do LiteZapp", "Leave LiteZapp", "Salir de LiteZapp"),
        MB_YESNO or MB_ICONQUESTION or MB_DEFBUTTON2) != IDYES:
      closingAll = false
      fecharPausando = false   # desistiu: o próximo Alt+F4/X volta a só minimizar para a bandeja
      return false
  true

proc shutDown*() =
  encerrarStatusPlayer()
  encerrarVideoWeb()
  encerrarDownloadModelo()
  stopTranscripts()
  aguardarEncerramentoWpp(10.0)   # deixa o thread do backend fechar banco e sessão Neonize
  encerrarGdiplus()
