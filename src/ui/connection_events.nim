## Events of the connection and of the chat list.

import winim/lean
import acessibilidade, winutil, qrview, audio, segundoplano, atualizadorapp, i18n, status_player, status_sync,
  chat_list_state, chat_list_view, chat_reset, media_playback, media_state, voice_playback
import incoming_links, login_screen, main_screens, main_window_state, sync_progress, window_return

proc handleError*(s: string) =
  aoErroMidiaChat()
  if msgIdAguardandoDownload.len > 0:
    msgIdAguardandoDownload = ""
    pararReproducao()
    atualizarBotaoReproduzir()
  setWinText(hwndLblStatus, t("Erro: ", "Error: ", "Error: ") & s)
  if telaAtual == tSync:
    mostrarTela(tCarregando, hwndLblStatus)
  falar(t("Erro. ", "Error. ", "Error. ") & s)

proc handleReady*() =
  ## The service is up and there is no session: asks for sign-in.
  atualizadorapp.confirmarInicializacaoOk()
  if telaAtual in {tCarregando, tSync} or (telaAtual == tChat and offlineCache):
    if telaAtual == tChat: limparEstadoChat()
    voltarParaLogin(t("Autenticação necessária. Escolha como conectar ao WhatsApp.",
      "Sign-in required. Choose how to connect to WhatsApp.",
      "Hace falta iniciar sesión. Elige cómo conectarte a WhatsApp."))
    if escondido: reaparecer()      # precisa de login e ninguém está vendo a janela

proc handleConnected*(s: string) =
  aguardandoFone = false
  qrJaMostrado = false
  limparQr()
  offlineCache = false
  iniciarSincronizacaoStatusAoConectar()
  if linkPendente.len > 0: discard PostMessageW(hwndMain, WM_ABRIR_LINK, 0, 0)
  if telaAtual != tChat:
    chatsPrimeiraCarga = true
    aguardandoConversas = true
    bootUltimaFala = 0
    bootUltimoPct = 0

    # Evita o "desconhecido" do leitor de tela numa lista vazia: texto provisório até a lista chegar.
    listaConvProvisoria(t("Carregando...", "Loading...", "Cargando..."))

    setWinText(hwndLblStatus, t("Aguarde...", "Please wait...", "Espera..."))
    mostrarTela(tCarregando, hwndLblStatus, if s == "1": t("Conectado.", "Connected.", "Conectado.") else: "")
    aplicarEtapaJanela(ejSync)
  elif s == "1":
    falar(t("Conectado.", "Connected.", "Conectado."), false)   # lista salva já aberta
  if s == "1":
    retomarStatusSeAguardandoConexao()

proc handleChats*(s: string) =
  preencherChats(s)
  if linkPendente.len > 0: discard PostMessageW(hwndMain, WM_ABRIR_LINK, 0, 0)
  # Atualiza e transiciona a tela mesmo em segundo plano/menu aberto; o foco é restaurado ao reaparecer/sair do menu.
  if aguardandoConversas or telaAtual in {tCarregando, tSync}:
    aguardandoConversas = false
    mostrarTela(tChat, focoInicialConversas())

proc handleCachedChats*(s: string) =
  ## Saved chats, shown while the connection is not ready.
  if telaAtual in {tCarregando, tSync} and not aguardandoConversas:
    preencherChats(s, true)
    if chats.len > 0:
      offlineCache = true
      mostrarTela(tChat, focoInicialConversas())
