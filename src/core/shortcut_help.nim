## Text of the F1 help: short sections with one "keys — what they do" line for each shortcut.
## The keys are the ones of now. A command without a shortcut has no line.

import std/strutils
import i18n, shortcut_names, shortcut_rules

func line(keys, text: string): string =
  if keys.len > 0: keys & " — " & text else: ""

proc keysText(combos: seq[KeyCombo]): string =
  for c in combos:
    if result.len > 0: result.add " / "
    result.add comboText(c)

proc command(all: Shortcuts, a: ShortcutAction): string = line(keysText(all[a]), actionName(a))

proc commands(all: Shortcuts, actions: openArray[ShortcutAction]): string =
  for a in actions:
    let one = all.command(a)
    if one.len > 0: result.add (if result.len > 0: "\n" else: "") & one

func inSequence(all: Shortcuts, actions: openArray[ShortcutAction]): bool =
  ## Ctrl+1, Ctrl+2, Ctrl+3...
  let first = all[actions[0]][0]
  for i, a in actions:
    if all[a][0] != combo(first.mods, first.key + i): return false
  true

proc together(all: Shortcuts, actions: openArray[ShortcutAction], text: string): string =
  ## One line for a pair or for a sequence of keys. After the person changes them, one line for each command when a
  ## single one would not tell which key does what.
  for a in actions:
    if all[a].len != 1: return all.commands(actions)
  let first = comboText(all[actions[0]][0])
  let last = comboText(all[actions[^1]][0])
  if actions.len == 2: line(first & " / " & last, text)
  elif all.inSequence(actions): line(first & t(" a ", " to ", " a ") & last, text)
  else: all.commands(actions)

func section(title: string, lines: varargs[string]): string =
  for l in lines:
    if l.len > 0: result.add "\n" & l
  if result.len > 0: result = title & result & "\n\n"

proc shortcutHelp*(all: Shortcuts): string =
  let
    enterOrSpace = t("Enter ou Espaço", "Enter or Space", "Enter o Espacio")
    contextKey = t("Tecla Aplicação ou Shift+F10", "Application key or Shift+F10", "Tecla Aplicación o Shift+F10")

  result.add section(t("Geral", "General", "General"),
    all.commands([saHelp, saSettings, saNewChat, saSearch, saRefresh]),
    all.together([saAccount1, saAccount2, saAccount3, saAccount4, saAccount5, saAccount6, saAccount7, saAccount8, saAccount9],
      t("Ir para outra conta, pelo número dela em Menu > Contas", "Go to another account, by its number in Menu > Accounts",
        "Ir a otra cuenta, por su número en Menú > Cuentas")),
    line("Alt", t("Abrir a barra de menus", "Open the menu bar", "Abrir la barra de menús")),
    line(t("Alt+letra", "Alt+letter", "Alt+letra"), t("Ir para o botão ou campo com essa letra sublinhada",
      "Go to the button or field with that letter underlined", "Ir al botón o campo con esa letra subrayada")),
    line("Esc", t("Voltar, fechar ou cancelar", "Go back, close or cancel", "Volver, cerrar o cancelar")))

  result.add section(t("Listas e guias", "Lists and tabs", "Listas y pestañas"),
    all.together(TABS, t("Guias Conversas, Arquivadas, Status, Ligações e Canais", "Chats, Archived, Status, Calls and Channels tabs",
      "Pestañas Chats, Archivados, Estados, Llamadas y Canales")),
    line("Ctrl+Tab / Ctrl+Shift+Tab", t("Próxima guia ou guia anterior", "Next or previous tab", "Pestaña siguiente o anterior")),
    all.commands([saGoToList, saGoToMessages]),
    line(enterOrSpace, t("Abrir o item selecionado", "Open the selected item", "Abrir el elemento seleccionado")),
    line(contextKey, t("Todas as opções do item ou das conversas selecionadas", "Every option of the item or of the selected chats",
      "Todas las opciones del elemento o de los chats seleccionados")),
    line(keysText(all[saMoreOptions]), t("Mais opções da tela inicial: novo grupo, nova comunidade, mensagens favoritas",
      "More options of the home screen: new group, new community, starred messages",
      "Más opciones de la pantalla inicial: nuevo grupo, nueva comunidad, mensajes destacados")),
    all.commands([saMarkChat, saMarkAll, saDeleteChat, saClearChat, saLeave, saCloseLocked, saDeleteCall, saClearCalls]),
    line(t("Alt+K", "Alt+K", "Alt+C"), t("Criar link de chamada (guia Ligações)", "Create call link (Calls tab)",
      "Crear enlace de llamada (pestaña Llamadas)")),
    line(t("Shift+setas, Shift+Home e Shift+End", "Shift+arrows, Shift+Home and Shift+End", "Shift+flechas, Shift+Inicio y Shift+Fin"),
      t("Selecionar um trecho das conversas ou mensagens", "Select a range of chats or messages",
        "Seleccionar un tramo de chats o mensajes")))

  result.add section(t("Nova conversa, na lista de contatos", "New chat, in the contact list", "Nuevo chat, en la lista de contactos"),
    line("F2", t("Editar o contato", "Edit the contact", "Editar el contacto")),
    line(t("Delete", "Delete", "Supr"), t("Remover o contato", "Remove the contact", "Quitar el contacto")))

  result.add section(t("Campo de mensagem", "Message field", "Campo de mensaje"),
    line("Enter", t("Enviar a mensagem", "Send the message", "Enviar el mensaje")),
    line("Shift+Enter", t("Inserir uma nova linha", "Insert a new line", "Insertar una línea nueva")),
    line("Ctrl+Backspace", t("Apagar a última palavra, em qualquer campo de texto", "Delete the last word, in any text field",
      "Borrar la última palabra, en cualquier campo de texto")),
    line("Ctrl+V", t("Colar texto ou arquivos", "Paste text or files", "Pegar texto o archivos")),
    line(t("Delete, num anexo", "Delete, on an attachment", "Supr, en un adjunto"),
      t("Remover o anexo", "Remove the attachment", "Quitar el adjunto")),
    line("@", t("Mencionar alguém: setas escolhem, Enter ou Tab confirma", "Mention someone: arrows choose, Enter or Tab confirms",
      "Mencionar a alguien: las flechas eligen, Enter o Tab confirma")),
    line("Shift+Tab", t("Voltar para as mensagens", "Go back to the messages", "Volver a los mensajes")))

  result.add section(t("Conversa aberta", "Open chat", "Chat abierto"),
    all.command(saRecordVoice),
    line(t("Espaço", "Space", "Espacio"), t("Pausar ou retomar a gravação de voz", "Pause or resume the voice recording",
      "Pausar o reanudar la grabación de voz")),
    all.commands([saComputerAudio, saEmojis, saMoreOptions, saChatDetails, saVoiceCall, saVideoCall]))

  result.add section(t("Lista de mensagens", "Message list", "Lista de mensajes"),
    line(enterOrSpace, t("Abrir a mensagem; em áudio ou vídeo, tocar ou pausar", "Open the message; on audio or video, play or pause",
      "Abrir el mensaje; en audio o video, reproducir o pausar")),
    line("Shift+Enter", t("Abrir o link da mensagem no navegador", "Open the link of the message in the browser",
      "Abrir el enlace del mensaje en el navegador")),
    line("Tab", t("Passar pelos botões da mensagem, até o campo de mensagem",
      "Go through the buttons of the message, up to the message field",
      "Pasar por los botones del mensaje, hasta el campo de mensaje")),
    line(contextKey, t("Todas as opções da mensagem", "Every option of the message", "Todas las opciones del mensaje")),
    all.commands([saFocusField, saMessageInfo, saReply, saGoToReplied, saEditMessage, saCopyMessage, saForward, saDeleteMessage, saTranscribe, saSaveMedia,
      saMark]),
    all.together([saReact1, saReact2, saReact3, saReact4, saReact5, saReact6], t("Reagir rapidamente; de novo, tirar a reação",
      "React quickly; again, remove the reaction", "Reaccionar rápido; de nuevo, quitar la reacción")),
    all.command(saReactionMenu),
    all.together([saOldest, saNewest], t("Ir para a mensagem mais antiga ou para o fim", "Go to the oldest message or to the end",
      "Ir al mensaje más antiguo o al final")),
    line(t("Delete, nas mensagens fixadas", "Delete, in the pinned messages", "Supr, en los mensajes fijados"),
      t("Desafixar a mensagem", "Unpin the message", "Desfijar el mensaje")))

  result.add section(t("Áudios e vídeos, na lista de mensagens", "Audio and videos, in the message list",
      "Audios y videos, en la lista de mensajes"),
    all.together([saBack5, saForward5], t("Voltar ou avançar 5 segundos", "Go back or forward 5 seconds",
      "Retroceder o avanzar 5 segundos")),
    all.together([saBack30, saForward30], t("Voltar ou avançar 30 segundos", "Go back or forward 30 seconds",
      "Retroceder o avanzar 30 segundos")),
    all.together([saVolumeUp, saVolumeDown], t("Aumentar ou diminuir o volume", "Raise or lower the volume",
      "Subir o bajar el volumen")),
    all.together([saFaster, saSlower], t("Aumentar ou diminuir a velocidade", "Raise or lower the speed",
      "Aumentar o reducir la velocidad")),
    all.command(saSayPosition))

  result.add section(t("Durante a ligação", "During a call", "Durante la llamada"),
    all.commands([saMicrophone, saCamera, saRaiseHand, saApprove, saDeclineWaiting, saApproveAll]),
    line(t("Delete, em Aguardando aprovação", "Delete, in Waiting for approval", "Supr, en Esperando aprobación"),
      t("Recusar a pessoa selecionada", "Decline the selected person", "Rechazar a la persona seleccionada")),
    line(contextKey, t("Opções do participante ou de quem está aguardando", "Options of the participant or of who is waiting",
      "Opciones del participante o de quien espera")))

  result.add section(t("Vendo um status", "Viewing a status", "Viendo un estado"),
    all.together([saStatusNext, saStatusPrevious], t("Próximo status ou status anterior", "Next or previous status",
      "Estado siguiente o anterior")),
    line(t("Page Down / Page Up", "Page Down / Page Up", "Av Pág / Re Pág"), t("O mesmo: próximo ou anterior",
      "The same: next or previous", "Lo mismo: siguiente o anterior")),
    line(t("Ctrl+Seta direita / Ctrl+Seta esquerda", "Ctrl+Right arrow / Ctrl+Left arrow", "Ctrl+Flecha derecha / Ctrl+Flecha izquierda"),
      t("O mesmo: próximo ou anterior", "The same: next or previous", "Lo mismo: siguiente o anterior")),
    line(t("Delete, no seu status", "Delete, on your status", "Supr, en tu estado"),
      t("Apagar o status", "Delete the status", "Eliminar el estado")),
    line(t("Espaço", "Space", "Espacio"), t("Pausar ou continuar", "Pause or resume", "Pausar o reanudar")),
    all.commands([saStatusReply, saStatusLike]),
    all.together(REACTIONS, t("Reagir rapidamente", "React quickly", "Reaccionar rápido")),
    all.commands([saStatusReact, saStatusViewers]))

  result.add section(t("Novo status", "New status", "Nuevo estado"),
    line("Ctrl+V", t("Colar uma imagem ou um vídeo", "Paste an image or a video", "Pegar una imagen o un video")),
    line("Enter / Ctrl+Enter", t("Publicar", "Post", "Publicar")))

  result.add section(t("Atalhos globais, com qualquer programa na frente", "Global shortcuts, with any program in front",
      "Atajos globales, con cualquier programa delante"),
    all.commands([saAnswerCall, saEndCall, saAnywhereMicrophone, saAnywhereCamera, saShowWindow, saHideWindow, saAnywhereNewChat,
      saAnywhereSearch, saAnywhereSettings, saSayUnread, saPlayPause]))

  result.add section(t("Saber mais", "Learn more", "Saber más"),
    line(t("Ajuda > Manual", "Help > Manual", "Ayuda > Manual"),
      t("Ler o passo a passo de cada recurso", "Read how to use each feature, step by step",
        "Leer el paso a paso de cada función")),
    line(t("Configurações > Atalhos", "Settings > Shortcuts", "Ajustes > Atajos"),
      t("Mudar, adicionar ou remover atalhos e criar atalhos globais", "Change, add or remove shortcuts and create global ones",
        "Cambiar, agregar o quitar atajos y crear atajos globales")))
  result = result.strip()
