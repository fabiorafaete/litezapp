## Settings, About page: version, what the program is for, update check and who makes it.

import winim/lean
import app_updater, i18n, settings_controls, app_version, winutil

const
  ID_BTN_VERIFICAR_AGORA = 600
  ID_BTN_DEV_BASE        = 610   ## + índice em DESENVOLVEDORES
  DESENVOLVEDORES = [
    ("Fábio Rafaete", "https://github.com/fabiorafaete"),
    ("Paulo Santesso", "https://github.com/paulosantesso1"),
    ("Martim", "https://github.com/martimpcctrl"),
    ("Eduardo Ferreira", "https://github.com/Ed-Fe")]

var
  hwndLblVersao, hwndLblSobre: HWND
  hwndBtnDev: array[DESENVOLVEDORES.len, HWND]

proc textoSobre(): string =
  ## Texto longo da aba Sobre. Caixa só de leitura: o leitor lê o conteúdo ao focar.
  t(
    "O LiteZapp existe para você usar o WhatsApp no computador com o teclado e com o que ouve. " &
    "O objetivo é um caminho claro para as conversas do dia a dia, sem depender do mouse e sem depender do aplicativo oficial, que hoje é difícil para quem usa leitor de tela.\n\n" &
    "Cada lista, botão e aviso tem um nome. Quando chega uma mensagem, quando um envio falha ou quando a conexão muda, o programa fala. Você não precisa olhar para a tela para saber o que aconteceu. O leitor de tela lê o controle que está em foco. O LiteZapp anuncia o que mudou.\n\n" &
    "Na tela principal ficam a lista de conversas e a conversa aberta. Você passa de uma para a outra pelo teclado. Dá para ler o histórico, escrever, responder, encaminhar, reagir, apagar, fixar e buscar. Dá para gravar áudio, ouvir mensagens de voz e, se você quiser, pedir a transcrição delas no próprio computador ou por um serviço online. Fotos, vídeos, documentos e links também entram na conversa.\n\n" &
    "Grupos, contatos, chamadas de voz, chamadas de vídeo e os recados de status seguem o mesmo caminho: menu e atalho. A lista de atalhos fica no próprio programa, para você consultar sem sair dele.\n\n" &
    "As configurações guardam o que é seu. Idioma, tema, sons, microfone, pasta das mídias, aviso de mensagem nova e a busca de atualizações. O LiteZapp pode abrir junto com o Windows e ficar na bandeja quando você fecha a janela. Há um atalho para trazer a janela de volta quando ela está escondida.\n\n" &
    "A conexão com o WhatsApp usa uma biblioteca livre. As conversas ficam no seu computador. Este programa não é o WhatsApp oficial e não é feito pela empresa dona do WhatsApp. É um cliente feito para quem precisa de um uso estável e acessível das mesmas conversas.\n\n" &
    "O LiteZapp fala português, inglês e espanhol. O caminho de sempre é Tab para andar, Enter para confirmar, Esc para voltar e a tecla de aplicações para o menu da conversa ou da mensagem.\n\n" &
    "Nada importante depende só de cor ou de um desenho na tela. Se uma mensagem não saiu, você ouve o erro. Se a lista mudou, você ouve o item que ficou em foco. Os sons das configurações avisam mensagem nova, chamada e outros momentos, e cada som pode ser trocado ou desligado.\n\n" &
    "No dia a dia isso significa achar a pessoa ou o grupo, ler o que chegou, responder com texto ou com voz, mandar um arquivo e saber se a mensagem saiu. Em um grupo, significa saber quem falou, mencionar alguém e acompanhar a conversa sem perder o foco. Em uma chamada, significa atender, desligar e ouvir o estado da ligação.\n\n" &
    "Quem já usa leitor de tela não precisa aprender um jeito novo de pensar. A ordem do foco segue a tela de cima para baixo. Os menus abrem no item e fecham sem deixar o foco perdido. Uma atualização do programa avisa e pode ser instalada por ali mesmo.\n\n" &
    "O objetivo, no fim, é este: uma pessoa cega abre o LiteZapp, encontra a conversa, lê, responde, ouve o áudio e segue a conversa com a mesma autonomia de quem enxerga a tela. O programa existe para isso.",
    "LiteZapp exists so you can use WhatsApp on a computer with the keyboard and with what you hear. " &
    "The goal is a clear path through everyday chats, without a mouse and without the official app, which is hard to use with a screen reader today.\n\n" &
    "Every list, button, and notice has a name. When a message arrives, when a send fails, or when the connection changes, the program speaks. You do not need to look at the screen to know what happened. The screen reader reads the control in focus. LiteZapp announces what changed.\n\n" &
    "The main window has the chat list and the open chat. You move between them with the keyboard. You can read the history, write, reply, forward, react, delete, pin, and search. You can record audio, listen to voice messages, and, if you want, ask for a transcript on your own computer or through an online service. Photos, videos, documents, and links also go into the chat.\n\n" &
    "Groups, contacts, voice calls, video calls, and status updates follow the same path: a menu and a shortcut. The shortcut list lives in the program, so you can check it without leaving.\n\n" &
    "Settings keep what is yours. Language, theme, sounds, microphone, the media folder, the new-message notice, and the search for updates. LiteZapp can start with Windows and stay in the tray when you close the window. There is a shortcut to bring the window back when it is hidden.\n\n" &
    "The WhatsApp connection uses a free library. Chats stay on your computer. This program is not official WhatsApp and is not made by the company that owns WhatsApp. It is a client made for people who need a stable, accessible way to use the same chats.\n\n" &
    "LiteZapp speaks Portuguese, English, and Spanish. The usual path is Tab to move, Enter to confirm, Esc to go back, and the applications key for the chat or message menu.\n\n" &
    "Nothing important depends only on color or on a picture on the screen. If a message did not go out, you hear the error. If the list changed, you hear the item in focus. The sounds in settings mark a new message, a call, and other moments, and each sound can be changed or turned off.\n\n" &
    "In daily use that means finding the person or the group, reading what arrived, replying with text or with voice, sending a file, and knowing whether the message went out. In a group, it means knowing who spoke, mentioning someone, and following the chat without losing focus. On a call, it means answering, hanging up, and hearing the state of the call.\n\n" &
    "People who already use a screen reader do not need to learn a new way of thinking. Focus order follows the window from top to bottom. Menus open on the item and close without leaving focus lost. A program update is announced and can be installed from here.\n\n" &
    "The goal, in the end, is this: a blind person opens LiteZapp, finds the chat, reads, replies, hears the audio, and follows the conversation with the same independence as someone who can see the screen. The program exists for that.",
    "LiteZapp existe para que uses WhatsApp en el equipo con el teclado y con lo que oyes. " &
    "El objetivo es un camino claro para las conversaciones de cada día, sin ratón y sin la aplicación oficial, que hoy es difícil para quien usa un lector de pantalla.\n\n" &
    "Cada lista, botón y aviso tiene un nombre. Cuando llega un mensaje, cuando un envío falla o cuando cambia la conexión, el programa habla. No hace falta mirar la pantalla para saber qué pasó. El lector de pantalla lee el control que tiene el foco. LiteZapp anuncia lo que cambió.\n\n" &
    "En la ventana principal están la lista de conversaciones y la conversación abierta. Pasas de una a otra con el teclado. Puedes leer el historial, escribir, responder, reenviar, reaccionar, borrar, fijar y buscar. Puedes grabar audio, oír mensajes de voz y, si quieres, pedir su transcripción en tu propio equipo o por un servicio en línea. Fotos, videos, documentos y enlaces también entran en la conversación.\n\n" &
    "Grupos, contactos, llamadas de voz, llamadas de video y los estados siguen el mismo camino: menú y atajo. La lista de atajos está en el propio programa, para consultarla sin salir.\n\n" &
    "Los ajustes guardan lo que es tuyo. Idioma, tema, sonidos, micrófono, carpeta de archivos, aviso de mensaje nuevo y la búsqueda de actualizaciones. LiteZapp puede abrirse con Windows y quedarse en la bandeja al cerrar la ventana. Hay un atajo para traer la ventana de vuelta cuando está oculta.\n\n" &
    "La conexión con WhatsApp usa una biblioteca libre. Las conversaciones quedan en tu equipo. Este programa no es el WhatsApp oficial y no lo hace la empresa dueña de WhatsApp. Es un cliente hecho para quien necesita un uso estable y accesible de las mismas conversaciones.\n\n" &
    "LiteZapp habla portugués, inglés y español. El camino de siempre es Tab para moverse, Enter para confirmar, Esc para volver y la tecla de aplicaciones para el menú de la conversación o del mensaje.\n\n" &
    "Nada importante depende solo del color o de un dibujo en la pantalla. Si un mensaje no salió, oyes el error. Si la lista cambió, oyes el elemento que tiene el foco. Los sonidos de los ajustes avisan un mensaje nuevo, una llamada y otros momentos, y cada sonido se puede cambiar o apagar.\n\n" &
    "En el día a día eso significa encontrar a la persona o al grupo, leer lo que llegó, responder con texto o con voz, enviar un archivo y saber si el mensaje salió. En un grupo, significa saber quién habló, mencionar a alguien y seguir la conversación sin perder el foco. En una llamada, significa contestar, colgar y oír el estado de la llamada.\n\n" &
    "Quien ya usa un lector de pantalla no necesita aprender otra forma de pensar. El orden del foco sigue la ventana de arriba abajo. Los menús se abren en el elemento y se cierran sin dejar el foco perdido. Una actualización del programa se anuncia y se puede instalar desde aquí.\n\n" &
    "El objetivo, al final, es este: una persona ciega abre LiteZapp, encuentra la conversación, lee, responde, oye el audio y sigue la conversación con la misma autonomía de quien ve la pantalla. El programa existe para eso.")

proc applyTexts*() =
  if hwndLblVersao != 0: setWinText(hwndLblVersao, t("LiteZapp versão ", "LiteZapp version ", "LiteZapp versión ") & VERSAO_APP)
  if hwndLblSobre != 0: setWinText(hwndLblSobre, comQuebras(textoSobre()))
  let btnVer = GetDlgItem(settingsWindow, ID_BTN_VERIFICAR_AGORA)
  if btnVer != 0: setWinText(btnVer, t("Verificar atualizações agora", "Check for updates now", "Buscar actualizaciones ahora"))
  for i, dev in DESENVOLVEDORES:
    if hwndBtnDev[i] != 0:
      setWinText(hwndBtnDev[i], dev[0] & t(" — abrir GitHub", " — open GitHub", " — abrir GitHub"))

proc handleCommand*(id, code: int) =
  if id == ID_BTN_VERIFICAR_AGORA:
    if code == BN_CLICKED: app_updater.verificarAtualizacoes(settingsWindow, true)
    return
  if id >= ID_BTN_DEV_BASE and id < ID_BTN_DEV_BASE + DESENVOLVEDORES.len and code == BN_CLICKED:
    openWithWindows(DESENVOLVEDORES[id - ID_BTN_DEV_BASE][1])

proc createPage*(hInst: HINSTANCE, pai: HWND): seq[HWND] =
  let y0 = CONTENT_TOP
  hwndLblVersao = newLabel(hInst, pai, 16, y0, 560, 20)
  # Caixa só de leitura, com rolagem e parada de Tab: o leitor lê o texto ao entrar nela.
  hwndLblSobre = CreateWindowExW(WS_EX_CLIENTEDGE, "EDIT", "",
    WS_CHILD or WS_TABSTOP or WS_VSCROLL or WS_HSCROLL or ES_MULTILINE or ES_READONLY or ES_AUTOVSCROLL or ES_AUTOHSCROLL,
    16, (y0 + 28).int32, (WINDOW_WIDTH - 48).int32, 280,
    pai, 0, hInst, nil)
  let btnVerificar = newButton(hInst, pai, ID_BTN_VERIFICAR_AGORA, 16, y0 + 320, 240)
  let quadro = newGroup(hInst, pai, gcCreditos, 8, y0 + 358, GROUP_WIDTH, 30 + DESENVOLVEDORES.len * 34)
  result = @[hwndLblVersao, hwndLblSobre, btnVerificar, quadro]
  for i, dev in DESENVOLVEDORES:
    let btn = newButton(hInst, pai, ID_BTN_DEV_BASE + i, 16, y0 + 380 + i * 34, 320)
    if i == 0: startGroup(btn)
    hwndBtnDev[i] = btn
    result.add btn
