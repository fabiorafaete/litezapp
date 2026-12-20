## Controls, ids, timers and current screen of the main window.

import winim/lean

const
  ID_BTN_NUMERO*  = 101
  ID_BTN_QRCODE*  = 102
  ID_BTN_VOLTAR*  = 103
  ID_BTN_QR_NUM*  = 105
  ID_BTN_GERAR*   = 106
  ID_BTN_REPETIR* = 107
  ID_BTN_ACEITAR* = 910
  ID_EDIT_NUM*    = 301
  ID_EDIT_COD*    = 302
  TIMER_AUDIO_ID* = 1
  TIMER_ACEITE_ID* = 4  # lê o aviso inicial depois que o leitor de tela terminar de anunciar a janela
  TIMER_AVISO_ID* = 3   # fala "Aguarde, carregando." depois que o leitor de tela terminar de anunciar a janela
  TIMER_DISPOSITIVOS_ID* = 5   # verifica se o dispositivo de som escolhido ainda existe (aba Dispositivos de Som)
  TIMER_TRANSC_OCIOSA_ID* = 6

type
  Tela* = enum tCarregando, tLogin, tQr, tNumero, tChat, tAviso, tSync
  EtapaJanela* = enum ejNormal, ejSync, ejMidias

var
  hwndMain*, hwndLblStatus*: HWND
  hwndBtnNum*, hwndBtnQr*: HWND
  hwndQrView*, hwndBtnQrNum*: HWND
  hwndLblNum*, hwndEditNum*, hwndBtnGerar*, hwndLblCod*, hwndEditCod*, hwndBtnRepetir*, hwndBtnVoltar*: HWND
  hFontUI*: HFONT
  telaAtual* = tLogin
  maximizadoPeloQr* = false
  qrJaMostrado* = false
  aguardandoFone* = false
  codigoAtual* = ""
  thrWpp*: Thread[void]
  hwndLblAviso*, hwndEditAviso*, hwndBtnAceitar*: HWND
  hwndProg*: HWND               ## barra de progresso da sincronização inicial
  bootUltimaFala* = 0           ## último marco (1, 5, 10, 20...) anunciado na sincronização inicial
  bootUltimoPct* = 0
  progUltimoMarco* = 0          ## idem, para o download em segundo plano ("Baixando conversas 40%")
  progUltimoPct* = 0
  somCarregandoTocado* = false
  somConversasTocado* = false
  servicosIniciados* = false
  ultimoControleFocado*: HWND = 0
  ultimoFoco*: HWND = 0
  offlineCache* = false         ## conversas exibidas a partir da lista salva (ainda reconectando)
  aguardandoConversas* = false  ## conectou, mas a lista de conversas ainda não chegou
  menuPrincipalAberto* = false  ## menu nativo (Alt / menu do sistema) aberto no momento
  focoPendenteAposMenu* = false ## troca de tela ocorreu com menu aberto: restaura foco ao fechar o menu

var etapaJanela* = ejNormal
