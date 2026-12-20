## The window comes back from the tray.

import winim/lean
import accessibility, wppapi, background, transcription_choices, i18n, chat_list_view
import main_window_state

proc reaparecer*() =
  ## Traz a janela de volta da bandeja. Atualiza a lista mesmo se a janela foi minimizada
  ## durante o carregamento/sincronização inicial e restaura o foco com segurança.
  let estavaEscondida = escondido
  mostrarJanela(hwndMain)
  if estavaEscondida and telaAtual in {tChat, tCarregando, tSync}:
    enviarComando(CMD_ATUALIZAR)
  if configJanelaAberta():
    focarConfig()
  elif telaAtual in {tCarregando, tSync} and bootUltimoPct > 0 and bootUltimoPct < 100:
    falar(t("Sincronizando conversas ", "Syncing chats ", "Sincronizando chats ") & $bootUltimoPct & "%", false)

proc handleShowShortcut*(wParam: WPARAM) =
  if atalhoMostrarDisparado(wParam.int):
    let emSync = telaAtual in {tCarregando, tSync} and bootUltimoPct > 0 and bootUltimoPct < 100
    reaparecer()
    if not emSync and not configJanelaAberta() and telaAtual == tChat:
      prepararLeituraNaoLidas()
