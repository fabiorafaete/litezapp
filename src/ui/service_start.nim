## First screen, and starting the WhatsApp connection.

import winim/lean
import std/os
import app_data, winutil, wppapi, app_updater, update_dialog, config, i18n, chat_list_state, chat_list_view
import account_menu, main_screens, main_window_state, notice_screen, sync_progress

proc startServices*(aposAceite: bool) =
  if servicesStarted: return
  servicesStarted = true
  setWinText(hwndLblStatus, if aposAceite:
    t("Preparando o LiteZapp. Aguarde...", "Preparing LiteZapp. Please wait...", "Preparando LiteZapp. Espera...")
    else: t("Aguarde, carregando...", "Please wait, loading...", "Espera, cargando..."))
  if aposAceite:
    showScreen(tCarregando, hwndLblStatus,
      t("Aceito. Preparando o LiteZapp. Aguarde.",
        "Accepted. Preparing LiteZapp. Please wait.",
        "Aceptado. Preparando LiteZapp. Espera."))
  else:
    showScreen(tCarregando, hwndLblStatus)
    discard SetTimer(hwndMain, TIMER_NOTICE_ID, 700, nil)
  let cacheLocal = listaChatsLocal()     # conversas salvas aparecem na hora, sem esperar o servidor
  if cacheLocal.len > 0:
    fillChats(cacheLocal, true)
    refreshUnreadCount()
    if chats.len > 0:
      offlineCache = true
      showScreen(tChat, initialChatsFocus())
  createThread(whatsAppThread, threadWpp)
  enviarComando(CMD_INICIAR)
  app_updater.setUpdateWindows(update_dialog.askToUpdate, update_dialog.showDownload)
  app_updater.beforeInstall = closeForUpdate
  app_updater.afterFailedInstall = reopenAfterUpdate
  if config.verificarAtualizacoesAuto() and accountNumber == 1:   # one question is enough for all the accounts
    app_updater.verificarAtualizacoes(hwndMain, false)

proc showFirstScreen*() =
  ## Notice to accept on the first run; otherwise the app connects right away.
  if fileExists(acceptanceFile()):
    applyWindowStage(ejSync)
    startServices(false)
  else:
    setWinText(hwndEditNotice, NOTICE_TEXT)
    showScreen(tAviso, hwndEditNotice)
    discard SendMessageW(hwndEditNotice, EM_SETSEL, 0, 0)
    discard SetTimer(hwndMain, TIMER_ACCEPT_ID, 700, nil)
