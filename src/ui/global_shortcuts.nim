## What the shortcuts that work from any program do. The ones of the call are in the call window.

import winim/lean
from std/times import epochTime
import accessibility, audio, background, chat_list, chat_list_open, chat_list_state, chat_tab_info, chat_windows, hotkeys, i18n,
  main_window_state, media_player, media_state, settings, shortcut_rules, unread_row,
  voice_playback, web_video, window_return
from message_rows import refreshMediaRow

proc startGlobalShortcuts*() =
  for a in LASTING: wantHotkey(a, hwndMain)

proc playOrPause() =
  ## The voice message, the audio or the video that was started in the chat, whatever is in front.
  if tocando:
    if pausado: discard retomarReproducao() else: discard pausarReproducao()
    refreshPlayButton()
    announcePlayback(pausado)
  elif midiaCarregada():
    let paused = togglePause()
    refreshMediaRow(mediaMessageId)
    announcePlayback(paused)
  elif videoWebAtivo() and webVideoUrl.len > 0: alternarVideoWeb()
  else: falar(t("Nada tocando.", "Nothing is playing.", "No hay nada en reproducción."))

proc sayUnread() =
  let unread = unreadTotal(chats, int64(epochTime()))
  falar(if unread > 0: unreadText(unread) & "."
        else: t("Nenhuma mensagem não lida.", "No unread messages.", "Ningún mensaje sin leer."))

proc hideWindow() =
  if not IsWindowEnabled(hwndMain).bool:        # a dialog is open: without the window, it would stay alone
    falar(t("Feche a janela aberta primeiro.", "Close the open window first.", "Cierra primero la ventana abierta."))
    return
  if not ocultarJanela(hwndMain): discard ShowWindow(hwndMain, SW_MINIMIZE)
  falar(t("LiteZapp escondido.", "LiteZapp hidden.", "LiteZapp oculto."))

proc runGlobalShortcut*(id: WPARAM) =
  let action = hotkeyAction(id)
  case action
  of saShowWindow: returnByShortcut()
  of saHideWindow: hideWindow()
  of saSayUnread: sayUnread()
  of saPlayPause: playOrPause()
  of saAnywhereNewChat, saAnywhereSearch, saAnywhereSettings:
    restoreFromTray()
    if not IsWindowEnabled(hwndMain).bool: return      # a dialog waits for an answer: it only comes to the front
    if action == saAnywhereSettings: settings.abrirConfiguracoes(hwndMain, hFontUI)
    elif currentScreen == tChat:
      if action == saAnywhereNewChat: openNewChat()
      else:
        discard SetFocus(hwndEditSearch)
        falar(currentSearchLabel() & ".")
  else: discard
