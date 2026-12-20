## First screen, and starting the WhatsApp connection.

import winim/lean
import std/os
import winutil, wppapi, atualizadorapp, dialogoatualizacao, config, i18n, chat_list_state, chat_list_view
import main_screens, main_window_state, notice_screen, sync_progress

proc iniciarServicos*(aposAceite: bool) =
  if servicosIniciados: return
  servicosIniciados = true
  setWinText(hwndLblStatus, if aposAceite:
    t("Preparando o LiteZapp. Aguarde...", "Preparing LiteZapp. Please wait...", "Preparando LiteZapp. Espera...")
    else: t("Aguarde, carregando...", "Please wait, loading...", "Espera, cargando..."))
  if aposAceite:
    mostrarTela(tCarregando, hwndLblStatus,
      t("Aceito. Preparando o LiteZapp. Aguarde.",
        "Accepted. Preparing LiteZapp. Please wait.",
        "Aceptado. Preparando LiteZapp. Espera."))
  else:
    mostrarTela(tCarregando, hwndLblStatus)
    discard SetTimer(hwndMain, TIMER_AVISO_ID, 700, nil)
  let cacheLocal = listaChatsLocal()     # conversas salvas aparecem na hora, sem esperar o servidor
  if cacheLocal.len > 0:
    preencherChats(cacheLocal, true)
    if chats.len > 0:
      offlineCache = true
      mostrarTela(tChat, focoInicialConversas())
  createThread(thrWpp, threadWpp)
  enviarComando(CMD_INICIAR)
  atualizadorapp.definirPerguntaUsuario(dialogoatualizacao.perguntarAtualizacaoDialogo)
  if config.verificarAtualizacoesAuto():
    atualizadorapp.verificarAtualizacoes(hwndMain, false)

proc showFirstScreen*() =
  ## Notice to accept on the first run; otherwise the app connects right away.
  if fileExists(arquivoAceite()):
    aplicarEtapaJanela(ejSync)
    iniciarServicos(false)
  else:
    setWinText(hwndEditAviso, TEXTO_AVISO)
    mostrarTela(tAviso, hwndEditAviso)
    discard SendMessageW(hwndEditAviso, EM_SETSEL, 0, 0)
    discard SetTimer(hwndMain, TIMER_ACEITE_ID, 700, nil)
