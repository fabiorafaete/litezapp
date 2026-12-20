## Notice the person accepts on the first run.

import winim/lean
import std/os
import i18n
import main_window_state

template NOTICE_TEXT*: string =
  t("LiteZapp é uma alternativa ao WhatsApp oficial, feita para acessibilidade. " &
    "Não é o aplicativo oficial.\r\n\r\n" &
    "Ao aceitar, você confirma que está ciente disso e deseja continuar usando o aplicativo.\r\n\r\n" &
    "Pressione Tab e ative o botão Aceitar. Para recusar, feche a janela.",
    "LiteZapp is an accessible alternative to the official WhatsApp. " &
    "It is not the official app.\r\n\r\n" &
    "By accepting, you confirm that you understand this and want to keep using the app.\r\n\r\n" &
    "Press Tab and activate the Accept button. To decline, close the window.",
    "LiteZapp es una alternativa accesible al WhatsApp oficial. " &
    "No es la aplicación oficial.\r\n\r\n" &
    "Al aceptar, confirmas que lo sabes y quieres seguir usando la aplicación.\r\n\r\n" &
    "Pulsa Tab y activa el botón Aceptar. Para rechazar, cierra la ventana.")

proc acceptanceFile*(): string = getAppDir() / "aceite.ok"

proc handleNoticeKey*(msg: MSG, foco: HWND): bool =
  if currentScreen == tAviso and msg.message == WM_KEYDOWN:
    if msg.wParam == VK_TAB:
      discard SetFocus(if foco == hwndBtnAccept: hwndEditNotice else: hwndBtnAccept)
      return true
    elif msg.wParam == VK_RETURN:
      if foco == hwndBtnAccept: discard SendMessageW(hwndBtnAccept, BM_CLICK, 0, 0)
      return true
