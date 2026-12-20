## Closing: to the tray or for good, and what is stopped.

import winim/lean
import acessibilidade, qrview, wppapi, statusplayer, videoweb, audio, menuprincipal, segundoplano, sons,
  modelo_transcricao, transcricao, atualizadorapp, config, i18n, voice_playback
import main_window_state, window_return
from somdopc import pararSomPc

proc handleUpdateProgress*(hwnd: HWND) =
  var texto = ""
  var deveFalar = false
  while atualizadorapp.proximoProgresso(texto, deveFalar):
    if deveFalar: falar(texto, false)
  if atualizadorapp.consumirPedidoFechamento():
    ## A atualização já relançou uma nova instância confirmada: fecha esta (a antiga) de verdade
    ## (mesmo caminho do item de menu "Fechar") para não disputar a porta do servidor local.
    fecharPausando = true
    discard PostMessageW(hwnd, WM_CLOSE, 0, 0)

proc handleTrayClick*(hwnd: HWND, lParam: LPARAM) =
  case tratarBandeja(hwnd, lParam)
  of abAbrir:
    reaparecer()
  of abFechar:
    fecharPausando = true         # igual ao item Fechar do menu: sai de vez e derruba o servidor
    discard PostMessageW(hwnd, WM_CLOSE, 0, 0)
  of abNenhuma: discard

proc handleDestroy*(hwnd: HWND) =
  discard KillTimer(hwndMain, TIMER_AUDIO_ID)
  discard KillTimer(hwndMain, TIMER_DISPOSITIVOS_ID)
  discard KillTimer(hwndMain, TIMER_TRANSC_OCIOSA_ID)
  removerBandeja(hwnd)
  pararMidiaChat()
  pararSons()
  pararSomPc()                       # captura do som do PC (se houver ligação compartilhando) antes da DLL parar
  encerrarMotorAudio()
  enviarComando(CMD_ENCERRAR, "1")   # WM_DESTROY so ocorre no fechamento real (Alt+F4 so oculta): sempre derruba o servidor
  PostQuitMessage(0)

proc mayClose*(hwnd: HWND): bool =
  ## False when the window went to the tray or the user decided to stay.
  # Alt+F4 / X com o WhatsApp conectado: não fecha, fica em segundo plano recebendo as mensagens
  # (a menos que o usuário tenha desligado "Minimizar para a bandeja" em Configurações > Geral).
  if config.minimizarBandejaAoFechar() and not fecharPausando and
     telaAtual in {tChat, tSync} and ocultarJanela(hwnd):
    pararMidiaChat()   # janela fechada (foi para a bandeja): a mensagem de áudio/vídeo para e libera a libmpv
    return false
  if config.confirmarAntesSair():
    if MessageBoxW(hwnd,
        t("Tem certeza que deseja sair do LiteZapp?",
          "Are you sure you want to leave LiteZapp?",
          "¿Seguro que quieres salir de LiteZapp?"),
        t("Sair do LiteZapp", "Leave LiteZapp", "Salir de LiteZapp"),
        MB_YESNO or MB_ICONQUESTION or MB_DEFBUTTON2) != IDYES:
      fecharPausando = false   # desistiu: o próximo Alt+F4/X volta a só minimizar para a bandeja
      return false
  true

proc shutDown*() =
  encerrarStatusPlayer()
  encerrarVideoWeb()
  encerrarDownloadModelo()
  encerrarTranscricao()
  aguardarEncerramentoWpp(10.0)   # deixa o thread do backend fechar banco e sessão Neonize
  encerrarGdiplus()
