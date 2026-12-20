## Controls, ids, timers and current screen of the main window.

import winim/lean

const
  ID_BTN_PHONE* = 101
  ID_BTN_QRCODE* = 102
  ID_BTN_BACK* = 103
  ID_BTN_QR_TO_PHONE* = 105
  ID_BTN_GENERATE* = 106
  ID_BTN_REPEAT* = 107
  ID_BTN_ACCEPT* = 910
  ID_EDIT_PHONE* = 301
  ID_EDIT_CODE* = 302
  TIMER_AUDIO_ID* = 1
  TIMER_ACCEPT_ID* = 4  # lê o aviso inicial depois que o leitor de tela terminar de anunciar a janela
  TIMER_NOTICE_ID* = 3   # fala "Aguarde, carregando." depois que o leitor de tela terminar de anunciar a janela
  TIMER_DEVICES_ID* = 5   # verifica se o dispositivo de som escolhido ainda existe (aba Dispositivos de Som)
  TIMER_TRANSCRIPTION_IDLE_ID* = 6

type
  Screen* = enum tCarregando, tLogin, tQr, tNumero, tChat, tAviso, tSync
  WindowStage* = enum ejNormal, ejSync, ejMidias

var
  hwndMain*, hwndLblStatus*: HWND
  hwndLblWelcome*, hwndEditWelcome*: HWND   ## welcome text of the sign-in screen, read-only
  hwndBtnPhone*, hwndBtnQr*: HWND
  hwndQrView*, hwndBtnQrToPhone*: HWND
  hwndLblPhone*, hwndEditPhone*, hwndBtnGenerate*, hwndLblCode*, hwndEditCode*, hwndBtnRepeat*, hwndBtnBack*: HWND
  hFontUI*: HFONT
  currentScreen* = tLogin
  maximizedByQr* = false
  qrAlreadyShown* = false
  awaitingPairingCode* = false
  currentCode* = ""
  whatsAppThread*: Thread[void]
  hwndLblNotice*, hwndEditNotice*, hwndBtnAccept*: HWND
  hwndProgress*: HWND               ## barra de progresso da sincronização inicial
  bootLastSpeech* = 0           ## último marco (1, 5, 10, 20...) anunciado na sincronização inicial
  bootLastPercent* = 0
  progressLastMilestone* = 0          ## idem, para o download em segundo plano ("Baixando conversas 40%")
  progressLastPercent* = 0
  loadingSoundPlayed* = false
  chatsSoundPlayed* = false
  servicesStarted* = false
  lastFocusedControl*: HWND = 0
  lastFocus*: HWND = 0
  offlineCache* = false         ## conversas exibidas a partir da lista salva (ainda reconectando)
  awaitingChats* = false  ## conectou, mas a lista de conversas ainda não chegou
  mainMenuOpen* = false  ## menu nativo (Alt / menu do sistema) aberto no momento
  pendingFocusAfterMenu* = false ## troca de tela ocorreu com menu aberto: restaura foco ao fechar o menu

var windowStage* = ejNormal
