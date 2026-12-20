## The window comes back from the tray.

import winim/lean
import accessibility, wppapi, background, transcription_choices, i18n, chat_list_view
import main_window_state

proc restoreFromTray*() =
  ## Traz a janela de volta da bandeja. Atualiza a lista mesmo se a janela foi minimizada
  ## durante o carregamento/sincronização inicial e restaura o foco com segurança.
  let estavaEscondida = escondido
  mostrarJanela(hwndMain)
  if estavaEscondida and currentScreen in {tChat, tCarregando, tSync}:
    enviarComando(CMD_ATUALIZAR)
  if configJanelaAberta():
    focarConfig()
  elif currentScreen in {tCarregando, tSync} and bootLastPercent > 0 and bootLastPercent < 100:
    falar(t("Sincronizando conversas ", "Syncing chats ", "Sincronizando chats ") & $bootLastPercent & "%", false)

proc handleShowShortcut*(wParam: WPARAM) =
  if atalhoMostrarDisparado(wParam.int):
    let emSync = currentScreen in {tCarregando, tSync} and bootLastPercent > 0 and bootLastPercent < 100
    restoreFromTray()
    if not emSync and not configJanelaAberta() and currentScreen == tChat:
      prepareUnreadReading()
