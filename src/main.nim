## LiteZapp: starts the program.

import pastadlls  # first: registers bin/ for the DLLs loaded at startup (OpenSSL)
import winim/lean
import std/os
import acessibilidade, qrview, wppapi, audio, segundoplano, sons, setaslistas, config, registro, emojis, startup
import incoming_links, main_timers, main_window, main_window_state, message_loop, service_start, window_closing

proc main() =
  garantirPastaDlls()
  try:
    ## --pos-atualizacao: instalador.nim lança esta cópia nova enquanto a antiga ainda está viva
    ## (esperando a confirmação de que esta iniciou bem, para poder reverter se não iniciar). As
    ## duas coexistem de propósito por alguns segundos, então não trata como "outra cópia rodando".
    let lancadoPosAtualizacao = (paramCount() >= 1 and paramStr(1) == "--pos-atualizacao")
    linkPendente = linkDaLinhaDeComando()
    if not instanciaUnica(esperandoAntigaEncerrar = lancadoPosAtualizacao, link = linkPendente): ExitProcess(0)
    registerWhatsAppLinks()
    semEstrangulamentoEmSegundoPlano()   # na bandeja, eventos e toque de ligação sem atraso do Windows
    inicializarVoz()
    carregarConfig()
    warnAboutRolledBackUpdate()
    iniciarGdiplus()
    hFontUI = CreateFontW(-20, 0, 0, 0, FW_NORMAL, FALSE, FALSE, FALSE, DEFAULT_CHARSET,
      OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, DEFAULT_QUALITY, DEFAULT_PITCH or FF_SWISS, "Segoe UI")
    createMainWindow()
    let atalhoMostrar = config.atalhoMostrar()
    if not aplicarAtalhoMostrar(atalhoMostrar.mods, atalhoMostrar.tecla):
      escreverLog("ATALHO: a combinação para mostrar a janela já está em uso por outro programa")
    carregarConfigSons()
    definirIdiomaEmojis(codigoIdioma())
    preaquecerMotorAudio()   # abre o dispositivo de áudio já na inicialização
    applySavedSoundDevices()
    startMainTimers()
    prepareTranscriptionModel(hwndMain)

    definirJanela(hwndMain)
    discard ShowWindow(hwndMain, SW_SHOW)
    showFirstScreen()

    instalarBloqueioSetasListas()   # listas: só cima e baixo
    runMessageLoop()
    shutDown()
  except Exception:
    registrarExcecao("Erro fatal na main")
  ExitProcess(0)

main()
