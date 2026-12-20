## LiteZapp: starts the program.

import dll_folder  # first: registers bin/ for the DLLs that depend on others
import winim/lean
from std/os import commandLineParams
import accounts, app_data, saved_names
import accessibility, app_updater, qr_view, wppapi, audio, background, sounds, list_arrows, config, app_log, emojis, startup
import account_menu, incoming_links, main_timers, main_window, main_window_state, message_loop, service_start, window_closing
import crash_report

proc main() =
  instalarRegistroDeFalhas()   # first: a fatal error goes to the log, never to a message box
  garantirPastaDlls()
  try:
    let account = accountFromArguments(commandLineParams())
    accountNumber = account.number
    if not finishUpdateIfStartedByIt(): ExitProcess(1)
    pendingLink = commandLineLink()
    if not instanciaUnica(link = pendingLink, quiet = account.background): ExitProcess(0)
    if accountNumber == 1:             # the others are opened by an account that already did this
      if recoverInterruptedUpdate(): ExitProcess(0)
      registerWhatsAppLinks()
    if not renameSavedFiles(dirDados()): escreverLog("DATA: some saved file kept its old name")
    semEstrangulamentoEmSegundoPlano()   # na bandeja, eventos e toque de ligação sem atraso do Windows
    inicializarVoz()
    carregarConfig()
    refreshAccounts()
    warnAboutRolledBackUpdate()
    iniciarGdiplus()
    hFontUI = CreateFontW(-20, 0, 0, 0, FW_NORMAL, FALSE, FALSE, FALSE, DEFAULT_CHARSET,
      OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, DEFAULT_QUALITY, DEFAULT_PITCH or FF_SWISS, "Segoe UI")
    createMainWindow()
    definirJanelaProgresso(hwndMain)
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
    if account.background and ocultarJanela(hwndMain):
      loadingSoundPlayed = true        # opened together with another account, which already plays them
      chatsSoundPlayed = true
    else: discard ShowWindow(hwndMain, SW_SHOW)
    showFirstScreen()
    openOtherAccounts()

    instalarBloqueioSetasListas()   # listas: só cima e baixo
    runMessageLoop()
    shutDown()
  except Exception:
    registrarExcecao("Erro fatal na main")
  ExitProcess(0)

main()
