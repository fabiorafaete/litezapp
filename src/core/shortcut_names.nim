## Names of the commands that have a shortcut, and how their keys are written and spoken.

import winim/lean
import std/strutils
import config, i18n, shortcut_rules
from winutil import wcharToUtf8

proc keyName(vk: int): string =
  case vk
  of ord('0') .. ord('9'), ord('A') .. ord('Z'): return $chr(vk)
  of VK_F1 .. VK_F24: return "F" & $(vk - VK_F1 + 1)
  of VK_SPACE: return t("Espaço", "Space", "Espacio")
  of VK_RETURN: return "Enter"
  of VK_DELETE: return t("Delete", "Delete", "Supr")
  of VK_BACK: return "Backspace"
  of VK_PAUSE: return "Pause"
  of VK_HOME: return t("Home", "Home", "Inicio")
  of VK_END: return t("End", "End", "Fin")
  of VK_PRIOR: return t("Page Up", "Page Up", "Re Pág")
  of VK_NEXT: return t("Page Down", "Page Down", "Av Pág")
  of VK_LEFT: return t("Seta esquerda", "Left arrow", "Flecha izquierda")
  of VK_RIGHT: return t("Seta direita", "Right arrow", "Flecha derecha")
  of VK_UP: return t("Seta para cima", "Up arrow", "Flecha arriba")
  of VK_DOWN: return t("Seta para baixo", "Down arrow", "Flecha abajo")
  of VK_NUMPAD0 .. VK_NUMPAD9: return t("Numérico ", "Numpad ", "Numérico ") & $(vk - VK_NUMPAD0)
  else: discard
  # Punctuation and ç change place with the keyboard of the person.
  let c = int(MapVirtualKeyW(vk.UINT, 2)) and 0xFFFF   # MAPVK_VK_TO_CHAR
  if c > 32 and vk notin VK_MULTIPLY .. VK_DIVIDE:
    var one = WCHAR(c)
    return wcharToUtf8(one.addr, 1)
  var buffer: array[64, WCHAR]
  let n = GetKeyNameTextW(LONG(MapVirtualKeyW(vk.UINT, 0)) shl 16, buffer[0].addr, buffer.len.int32)
  if n > 0: wcharToUtf8(buffer[0].addr, n) else: t("Tecla ", "Key ", "Tecla ") & $vk

proc comboText*(c: KeyCombo): string =
  ## "Ctrl+Shift+R"
  if (c.mods and MOD_KEY_CTRL) != 0: result.add "Ctrl+"
  if (c.mods and MOD_KEY_ALT) != 0: result.add "Alt+"
  if (c.mods and MOD_KEY_SHIFT) != 0: result.add "Shift+"
  if (c.mods and MOD_KEY_WIN) != 0: result.add "Win+"
  result.add keyName(c.key)

proc comboSpeech*(c: KeyCombo): string =
  ## "Control Shift R", for the announcements of the call.
  comboText(c).replace("Ctrl+", "Control ").replace("Alt+", "Alt ").replace("Shift+", "Shift ").replace("Win+", "Windows ")

proc shortcutText*(a: ShortcutAction): string =
  ## Every shortcut of the command now; empty when it has none.
  for c in config.shortcutsOf(a):
    if result.len > 0: result.add " / "
    result.add comboText(c)

proc menuKeys*(a: ShortcutAction): string =
  ## End of a menu item: the first shortcut of the command.
  let combos = config.shortcutsOf(a)
  if combos.len > 0: "\t" & comboText(combos[0]) else: ""

proc spokenKeys*(a: ShortcutAction): string =
  let combos = config.shortcutsOf(a)
  if combos.len > 0: comboSpeech(combos[0]) else: ""

proc groupName*(g: ShortcutGroup): string =
  case g
  of sgAnywhere: t("Globais, de qualquer programa", "Global, from any program", "Globales, desde cualquier programa")
  of sgProgram: t("Programa", "Program", "Programa")
  of sgLists: t("Listas e guias", "Lists and tabs", "Listas y pestañas")
  of sgChat: t("Conversa aberta", "Open chat", "Chat abierto")
  of sgMessage: t("Mensagem selecionada", "Selected message", "Mensaje seleccionado")
  of sgPlayback: t("Áudios e vídeos", "Audio and videos", "Audios y videos")
  of sgCall: t("Durante a ligação", "During a call", "Durante la llamada")
  of sgStatus: t("Vendo um status", "Viewing a status", "Viendo un estado")
  of sgAccounts: t("Contas", "Accounts", "Cuentas")

proc actionName*(a: ShortcutAction): string =
  case a
  of saShowWindow: t("Mostrar o LiteZapp", "Show LiteZapp", "Mostrar LiteZapp")
  of saHideWindow: t("Esconder o LiteZapp", "Hide LiteZapp", "Ocultar LiteZapp")
  of saNewChat, saAnywhereNewChat: t("Nova conversa", "New chat", "Nuevo chat")
  of saSearch, saAnywhereSearch: t("Pesquisar conversas", "Search chats", "Buscar chats")
  of saSettings, saAnywhereSettings: t("Abrir as configurações", "Open settings", "Abrir los ajustes")
  of saSayUnread: t("Dizer quantas não lidas há", "Say how many are unread", "Decir cuántos no leídos hay")
  of saPlayPause: t("Pausar ou continuar o áudio ou vídeo", "Pause or resume the audio or video", "Pausar o reanudar el audio o video")
  of saAnswerCall: t("Atender a ligação", "Answer the call", "Contestar la llamada")
  of saEndCall: t("Recusar ou encerrar a ligação", "Decline or end the call", "Rechazar o colgar la llamada")
  of saMicrophone, saAnywhereMicrophone: t("Ligar ou desligar o microfone da ligação", "Turn the call microphone on or off", "Activar o desactivar el micrófono de la llamada")
  of saCamera, saAnywhereCamera: t("Ligar ou desligar a câmera da ligação", "Turn the call camera on or off", "Activar o desactivar la cámara de la llamada")
  of saHelp: t("Abrir a lista de atalhos", "Open the shortcut list", "Abrir la lista de atajos")
  of saRefresh: t("Atualizar a lista", "Refresh the list", "Actualizar la lista")
  of saGoToList: t("Ir para a lista da guia atual", "Go to the list of the current tab", "Ir a la lista de la pestaña actual")
  of saGoToMessages: t("Ir para a mensagem mais recente", "Go to the newest message", "Ir al mensaje más reciente")
  of saTab1: t("Guia Conversas", "Chats tab", "Pestaña Chats")
  of saTab2: t("Guia Arquivadas", "Archived tab", "Pestaña Archivados")
  of saTab3: t("Guia Status", "Status tab", "Pestaña Estados")
  of saTab4: t("Guia Ligações", "Calls tab", "Pestaña Llamadas")
  of saTab5: t("Guia Canais", "Channels tab", "Pestaña Canales")
  of saMarkChat: t("Selecionar ou desmarcar a conversa", "Select or unselect the chat", "Seleccionar o desmarcar el chat")
  of saMarkAll: t("Selecionar todas as conversas ou mensagens da lista", "Select every chat or message in the list", "Seleccionar todos los chats o mensajes de la lista")
  of saDeleteChat: t("Apagar a conversa", "Delete the chat", "Eliminar el chat")
  of saClearChat: t("Limpar a conversa selecionada ou aberta", "Clear the selected or open chat", "Vaciar el chat seleccionado o abierto")
  of saLeave: t("Sair do grupo ou da comunidade, ou deixar de seguir o canal",
                "Leave the group or community, or unfollow the channel",
                "Salir del grupo o de la comunidad, o dejar de seguir el canal")
  of saDeleteCall: t("Remover a ligação do registro (guia Ligações)", "Remove the call from the history (Calls tab)", "Quitar la llamada del registro (pestaña Llamadas)")
  of saClearCalls: t("Limpar todo o registro de ligações (com a guia Ligações aberta)", "Clear the whole call history (with the Calls tab open)", "Vaciar todo el registro de llamadas (con la pestaña Llamadas abierta)")
  of saCloseLocked: t("Fechar as conversas trancadas", "Close the locked chats", "Cerrar los chats bloqueados")
  of saFocusField: t("Ir para o campo de mensagem", "Go to the message field", "Ir al campo de mensaje")
  of saRecordVoice: t("Gravar e enviar mensagem de voz", "Record and send a voice message", "Grabar y enviar un mensaje de voz")
  of saEmojis: t("Abrir o seletor de emojis", "Open the emoji picker", "Abrir el selector de emojis")
  of saComputerAudio: t("Menu do botão Gravar áudio do sistema", "Menu of the Record system audio button", "Menú del botón Grabar audio del sistema")
  of saMoreOptions: t("Mais opções da conversa aberta ou, fora dela, da tela inicial",
                      "More options of the open chat or, outside it, of the home screen",
                      "Más opciones del chat abierto o, fuera de él, de la pantalla inicial")
  of saChatDetails: t("Dados do contato ou do grupo", "Contact or group info", "Datos del contacto o del grupo")
  of saVoiceCall: t("Fazer chamada de voz", "Make a voice call", "Hacer una llamada de voz")
  of saVideoCall: t("Fazer chamada de vídeo", "Make a video call", "Hacer una videollamada")
  of saReply: t("Responder à mensagem", "Reply to the message", "Responder al mensaje")
  of saGoToReplied: t("Ir para a mensagem respondida", "Go to the replied message", "Ir al mensaje respondido")
  of saMessageInfo: t("Ler o texto e os dados da mensagem", "Read the text and the info of the message",
                      "Leer el texto y los datos del mensaje")
  of saEditMessage: t("Editar a mensagem", "Edit the message", "Editar el mensaje")
  of saCopyMessage: t("Copiar a mensagem", "Copy the message", "Copiar el mensaje")
  of saForward: t("Encaminhar a mensagem", "Forward the message", "Reenviar el mensaje")
  of saTranscribe: t("Transcrever o áudio", "Transcribe the audio", "Transcribir el audio")
  of saSaveMedia: t("Salvar o arquivo da mensagem", "Save the file of the message", "Guardar el archivo del mensaje")
  of saMark: t("Marcar ou desmarcar a mensagem", "Check or uncheck the message", "Marcar o desmarcar el mensaje")
  of saDeleteMessage: t("Apagar a mensagem", "Delete the message", "Eliminar el mensaje")
  of saReactionMenu: t("Abrir o menu de reações", "Open the reaction menu", "Abrir el menú de reacciones")
  of saReact1 .. saReact6: t("Reação rápida ", "Quick reaction ", "Reacción rápida ") & $(a.ord - saReact1.ord + 1)
  of saStatusReact7: t("Reação rápida 7", "Quick reaction 7", "Reacción rápida 7")
  of saStatusReact8: t("Reação rápida 8", "Quick reaction 8", "Reacción rápida 8")
  of saOldest: t("Ir para a mensagem mais antiga", "Go to the oldest message", "Ir al mensaje más antiguo")
  of saNewest: t("Ir para o fim das mensagens", "Go to the end of the messages", "Ir al final de los mensajes")
  of saFaster: t("Aumentar a velocidade", "Raise the speed", "Aumentar la velocidad")
  of saSlower: t("Diminuir a velocidade", "Lower the speed", "Reducir la velocidad")
  of saSayPosition: t("Dizer a posição atual", "Say the current position", "Decir la posición actual")
  of saBack5: t("Voltar 5 segundos", "Go back 5 seconds", "Retroceder 5 segundos")
  of saForward5: t("Avançar 5 segundos", "Go forward 5 seconds", "Avanzar 5 segundos")
  of saBack30: t("Voltar 30 segundos", "Go back 30 seconds", "Retroceder 30 segundos")
  of saForward30: t("Avançar 30 segundos", "Go forward 30 seconds", "Avanzar 30 segundos")
  of saVolumeUp: t("Aumentar o volume", "Raise the volume", "Subir el volumen")
  of saVolumeDown: t("Diminuir o volume", "Lower the volume", "Bajar el volumen")
  of saRaiseHand: t("Levantar ou abaixar a mão", "Raise or lower your hand", "Levantar o bajar la mano")
  of saApprove: t("Aprovar quem está aguardando", "Approve who is waiting", "Aprobar a quien espera")
  of saDeclineWaiting: t("Recusar quem está aguardando", "Decline who is waiting", "Rechazar a quien espera")
  of saApproveAll: t("Aprovar todos que estão aguardando", "Approve everyone waiting", "Aprobar a todos los que esperan")
  of saStatusReply: t("Responder ao status", "Reply to the status", "Responder al estado")
  of saStatusReact: t("Escolher uma reação", "Choose a reaction", "Elegir una reacción")
  of saStatusLike: t("Curtir o status; no seu, repetir a leitura", "Like the status; on yours, read it again", "Dar me gusta al estado; en el tuyo, repetir la lectura")
  of saStatusViewers: t("Ver quem viu o seu status", "See who viewed your status", "Ver quién vio tu estado")
  of saStatusNext: t("Próximo status", "Next status", "Estado siguiente")
  of saStatusPrevious: t("Status anterior", "Previous status", "Estado anterior")
  of saAccount1 .. saAccount9: t("Ir para a conta ", "Go to account ", "Ir a la cuenta ") & $(a.ord - saAccount1.ord + 1)
