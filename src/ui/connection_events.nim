## Events of the connection and of the chat list.

import winim/lean
import accessibility, accounts, winutil, qr_view, background, i18n, status_player, status_sync,
  chat_list_state, chat_list_view, chat_reset, community_groups_list
import incoming_links, locked_chats, locked_chats_session, login_screen, main_screens, main_window_state, sync_progress, voice_transcripts, window_return

proc handleError*(s: string) =
  setWinText(hwndLblStatus, t("Erro: ", "Error: ", "Error: ") & s)
  if currentScreen == tSync:
    showScreen(tCarregando, hwndLblStatus)
  falar(t("Erro. ", "Error. ", "Error. ") & s)

proc handleReady*() =
  ## The service is up and there is no session: asks for sign-in.
  if currentScreen in {tCarregando, tSync} or (currentScreen == tChat and offlineCache):
    if currentScreen == tChat:       # the saved chats were on the screen: the session was lost
      clearChatState()
      backToLogin(t("Autenticação necessária. Escolha como conectar ao WhatsApp.",
        "Sign-in required. Choose how to connect to WhatsApp.",
        "Hace falta iniciar sesión. Elige cómo conectarte a WhatsApp."))
    else: backToLogin(WELCOME_TEXT, welcome = true)
    if escondido: restoreFromTray()      # precisa de login e ninguém está vendo a janela

proc handleConnected*(s: string) =
  awaitingPairingCode = false
  qrAlreadyShown = false
  limparQr()
  offlineCache = false
  iniciarSincronizacaoStatusAoConectar()
  resumePendingTranscripts()
  if pendingLink.len > 0: discard PostMessageW(hwndMain, WM_ABRIR_LINK, 0, 0)
  if currentScreen != tChat:
    forgetVault()              # it may be another account, and the core deleted what was of the earlier one
    firstChatsLoad = true
    awaitingChats = true
    bootLastSpeech = 0
    bootLastPercent = 0

    # Evita o "desconhecido" do leitor de tela numa lista vazia: texto provisório até a lista chegar.
    chatListIsProvisional(t("Carregando...", "Loading...", "Cargando..."))

    setWinText(hwndLblStatus, t("Aguarde...", "Please wait...", "Espera..."))
    showScreen(tCarregando, hwndLblStatus, if s == "1": t("Conectado.", "Connected.", "Conectado.") else: "")
    applyWindowStage(ejSync)
  elif s == "1" and not (severalAccounts and escondido):   # several in the tray would say it one after the other
    falar(t("Conectado.", "Connected.", "Conectado."), false)   # lista salva já aberta
  if s == "1":
    retomarStatusSeAguardandoConexao()

proc handleChats*(s: string) =
  fillChats(s)
  hideChatJustLocked()
  refreshCommunityRows()
  refreshUnreadCount()
  if pendingLink.len > 0: discard PostMessageW(hwndMain, WM_ABRIR_LINK, 0, 0)
  # Atualiza e transiciona a tela mesmo em segundo plano/menu aberto; o foco é restaurado ao reaparecer/sair do menu.
  if awaitingChats or currentScreen in {tCarregando, tSync}:
    awaitingChats = false
    showScreen(tChat, initialChatsFocus())

proc handleCachedChats*(s: string) =
  ## Saved chats, shown while the connection is not ready. Empty: they belonged to another account.
  if s.len == 0 and currentScreen == tChat and offlineCache:
    clearChatState()
    offlineCache = false
    showScreen(tCarregando, hwndLblStatus, "")
    return
  if currentScreen in {tCarregando, tSync} and not awaitingChats:
    fillChats(s, true)
    refreshUnreadCount()
    if chats.len > 0:
      offlineCache = true
      showScreen(tChat, initialChatsFocus())
