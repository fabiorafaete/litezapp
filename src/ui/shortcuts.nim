## Ajuda somente leitura com os atalhos de teclado do LiteZapp.
import winim/lean
import std/strutils
import i18n, winutil

proc textoAtalhos(): string =
  t("""
GERAL
F1 — Abre esta lista de atalhos.
Ctrl+, — Abre as configurações do aplicativo.
Atalho para mostrar a janela — definido em Configurações, aba Geral. Com o LiteZapp na bandeja, essa combinação traz a janela principal.
Ctrl+N — Inicia uma nova conversa.
Alt — Abre a barra de menus (Menu, Configurações e Ajuda).
Ctrl+Shift+1 a Ctrl+Shift+9 — Vai para outra conta do WhatsApp, pelo número que aparece ao lado dela em Contas, dentro de Menu. Ali você também adiciona, dá nome e remove contas; todas recebem mensagens ao mesmo tempo.
F5 — Atualiza as conversas (na tela de conversas).
Esc — Volta para a lista de conversas ou cancela a ação atual.

CONVERSAS E MENSAGENS
Ctrl+Tab / Ctrl+Shift+Tab — Com o foco nas guias, nos filtros ou na lista, avança ou volta a guia (Conversas, Arquivadas, Status, Ligações e Canais). Nas configurações, troca a categoria.
Ctrl+1 a Ctrl+5 — Vai direto à lista de uma guia, na mesma ordem. Ctrl+1 abre Conversas no filtro marcado.
Alt+1 — Vai para a lista da guia atual, como a de conversas.
Alt+2 — Vai para a mensagem mais recente da conversa aberta.
Guia Canais — Enter ou Espaço abre o canal como uma conversa: as postagens na lista, a mais nova embaixo. Tecla Aplicação numa postagem copia, abre o link ou reage. Mais opções (Alt+M) mostra os dados do canal, as notificações e deixar de seguir. A última linha segue um canal pelo link. F5 atualiza.
Contatos na conversa — Anexar, Contato envia um ou mais contatos: Espaço marca, Enter envia. Numa mensagem de contato, tecla Aplicação: Conversar ou Adicionar.
Mensagens agendadas — Aparece no menu Anexar só enquanto houver alguma pendente. De 10 minutos a 14 dias à frente, o WhatsApp envia mesmo com o computador desligado; fora disso, o LiteZapp precisa estar aberto.
Enquetes — Anexar, Enquete cria uma (pergunta, de 2 a 12 opções e se aceita várias respostas). Numa mensagem de enquete, tecla Aplicação, Abrir enquete: setas passam pelas opções com os votos, Espaço ou Enter vota ou tira o voto, e Ver quem votou lista os nomes. Só contam os votos que chegam com o LiteZapp aberto.
Filtros (guia Conversas) — Tab cai no filtro marcado (Todas, Não lidas, Grupos ou Comunidades). As setas trocam o filtro.
Alt+letra — Aciona o botão ou vai para o campo com aquela letra sublinhada. O leitor de tela diz a letra ao passar pelo controle. Nos menus, basta a letra.
Ctrl+F — Pesquisa conversas e contatos (fora do campo de mensagem). Seta para baixo vai aos resultados; seta para cima na primeira linha volta à pesquisa.
Enter ou Espaço nas listas — Abre a conversa, a ligação, o canal, o status, a mensagem ou a fixada selecionada.
Enter no campo de mensagem — Envia o texto.
Shift+Enter — Insere uma nova linha no campo de mensagem.
Shift+Tab no campo de mensagem — Volta para as mensagens, na que estava selecionada. Na primeira vez, para na linha que diz quantas não foram lidas; sem não lidas, na mais recente.
Ctrl+R — Inicia a gravação de voz. O botão Enviar entra no Tab para enviar o áudio. De novo, finaliza e envia.
Gravar áudio do sistema — Enter, Espaço ou Ctrl+Shift+R abre o menu (não grava na hora). Setas escolhem, Enter confirma, Esc fecha e volta ao botão. A opção Incluir minha voz vem marcada: a voz entra junto. Desmarcada, fica só o som do computador.
Espaço — Pausa/retoma a gravação de voz.
M — Marca/desmarca a mensagem selecionada. Com alguma marcada ou no modo de seleção, Espaço faz o mesmo.
Ctrl+Espaço — Marca/desmarca a mensagem selecionada.
Ctrl+E — Encaminha as mensagens selecionadas.
Ctrl+T — Transcreve a mensagem de voz ou o áudio selecionado. De novo na mesma mensagem, refaz a transcrição.
Delete — Apaga as mensagens selecionadas.
Ctrl+Home / Ctrl+End — Vai à mensagem mais antiga / mais recente.
V / Shift+V — Aumenta / diminui a velocidade dos áudios e vídeos (1x, 1,25x, 1,5x, 1,75x, 2x). Fica salva para os próximos; a voz tem a sua, e os arquivos de áudio e vídeos, outra.
T — Lê a posição atual do áudio.
R — Responde à mensagem selecionada.
@ no campo — Abre as menções. Setas escolhem, Enter ou Tab confirma, Esc fecha.
Mensagens fixadas — Enter ou Espaço vai até a mensagem; Delete desafixa.
Ctrl+V — Cola texto ou arquivo no campo de mensagem.
1 a 6 — Reage rapidamente (ou remove sua reação) na mensagem selecionada.
Alt+R — Responde a mensagem selecionada. A mensagem continua selecionada na lista.
Alt+Shift+Q — Numa resposta, vai para a mensagem respondida (também na tecla Aplicação).
Ctrl+Shift+R — Abre o menu acessível de reações da mensagem selecionada.
Alt+E — Edita a mensagem selecionada (só as suas de texto, dentro do prazo).
Enter ou Espaço em vídeo ou áudio — Reproduz ou pausa dentro da conversa.
Enter ou Espaço na mensagem com link de vídeo (YouTube, TikTok, Instagram e outros) — Toca ou pausa o vídeo na própria conversa. Shift+Enter abre o link no navegador. Precisa estar ligado em Configurações, categoria Mídia.
Shift+Seta esquerda/direita — Volta/avança 5 segundos no áudio ou vídeo.
Ctrl+Shift+Seta esquerda/direita — Volta/avança 30 segundos no áudio ou vídeo.
Ctrl+Seta cima/baixo — Aumenta/diminui o volume do vídeo ou do áudio tocando.
Tecla Aplicação (ou Shift+F10) — Abre as opções da conversa ou da mensagem selecionada.
Tecla Aplicação numa conversa da lista — A primeira opção é Dados do contato ou Dados do grupo.
Conversas trancadas — Trancar conversa, no menu da conversa (tecla Aplicação) ou em Dados do contato, tira a conversa da lista. Ela fica na linha Conversas trancadas, no topo da guia Conversas: Enter ou Espaço entra, Esc volta.
E (nas mensagens, no nome do contato ou nos botões da conversa) — Vai para o campo de mensagem.
Ctrl+Shift+E — Abre o seletor de emojis na conversa.
Shift+Tab nas mensagens — Vai para a comunidade, as fixadas ou o nome do contato ou do grupo.
Enter ou Espaço no botão com o nome do contato ou do grupo — Abre Dados do contato ou Dados do grupo (Esc fecha).
Em Dados do contato — Nome, número e recado num campo só de leitura, um por linha (setas leem, Ctrl+C copia) e, com Tab, os botões das opções. Enter ou Espaço aciona o botão; Esc fecha.
Em Dados do grupo — Nome e descrição num campo só de leitura, a lista de membros e os botões de Opções (editar, adicionar membros, sair e outras). Tab / Shift+Tab passam para o próximo / anterior; Enter ou Espaço aciona; Enter num membro abre as opções dele.
Seta para cima no aviso "Somente admins podem enviar mensagens" — Volta para as mensagens.
Enter ou Espaço em Mais opções — Abre o menu da conversa (Esc fecha).
Alt+M — Abre Mais opções da conversa aberta, de qualquer ponto da conversa.
Ctrl+I — Abre Dados do contato ou Dados do grupo da conversa aberta.

COMUNIDADES (FILTRO COMUNIDADES, NA GUIA CONVERSAS)
Enter ou Espaço numa comunidade — Abre os avisos dela, com a lista dos grupos.
Ctrl+I ou Enter no nome da comunidade — Abre Dados da comunidade; Tab passa pelas partes: Informação, Grupos de que você participa, Grupos para participar, Membros e Opções.
Enter ou Espaço em Avisos ou num grupo de que participa — Abre a conversa.
Enter ou Espaço num grupo para participar — Pede para entrar (grupo aberto: entra; com aprovação: o pedido vai aos admins).
Opções — Sair da comunidade; para admin também Convidar membros, Adicionar grupos existentes e editar nome e descrição.

NOVO GRUPO E NOVA COMUNIDADE (Mais opções da tela inicial)
Novo grupo — Pesquise e marque os membros com Espaço; Enter avança; depois digite o nome e Enter cria o grupo.
Nova comunidade — Nome e descrição (opcional); Enter avança; marque os grupos de que você é admin (opcional) e Enter cria.
Esc — No primeiro passo cancela; no segundo volta ao anterior.

LIGAÇÕES
Ctrl+L — Faz uma chamada de voz na conversa aberta.
Ctrl+Shift+L — Faz uma chamada de vídeo na conversa aberta.
Ctrl+D — Liga/desliga o microfone durante a ligação.
Ctrl+E — Liga/desliga a câmera durante a ligação (fora da ligação, Ctrl+E encaminha).
Alt+A — Atende uma chamada recebida; atalho global, de qualquer programa.
Alt+R — Recusa a chamada ou encerra a ligação; atalho global, de qualquer programa.
Ctrl+Shift+A — Alternativa para atender, só se Alt+A estiver ocupado por outro programa.
Ctrl+Shift+R — Alternativa para recusar/encerrar, só se Alt+R estiver ocupado.
Ctrl+Shift+D — Liga/desliga o microfone durante a ligação; atalho global, de qualquer programa.
Ctrl+Shift+F11 — Alternativa para o microfone, só se Ctrl+Shift+D estiver ocupado.
Alt+H — Na janela da chamada em grupo, levanta ou abaixa a sua mão.
Ctrl+A — Em qualquer parte da janela da chamada, aprova quem está selecionado em Aguardando aprovação (sem seleção, a primeira pessoa).
Ctrl+R — Do mesmo jeito, recusa. Na própria lista, Delete também recusa.
Ctrl+Shift+A — Na janela da chamada, aprova todos que estão aguardando (até a chamada encher).
Aplicações na lista Aguardando aprovação — Aprovar ou Recusar.
Aplicações num participante — Ver vídeo (só com vídeo na chamada), Silenciar e Remover (se você administra a chamada; vale também para quem entrou pelo navegador), Abrir conversa e Bloquear (não para quem entrou pelo navegador, sem conta). Enter: na chamada de vídeo, mostra o vídeo da pessoa; na de voz, abre este menu.
Criar link de chamada — Botão da guia Ligações: escolha voz ou vídeo e se é preciso aprovar quem entra; o link fica no topo da guia.
Enter ou Espaço num link de chamada — Entra na chamada como host. Aplicações: Entrar na chamada, Copiar link e Remover do registro. Ctrl+C copia o link.
Enter ou Espaço numa mensagem com link do WhatsApp — Convite de grupo, link de chamada ou canal abre uma tela com os detalhes e o botão Entrar no grupo, Pedir para entrar, Entrar na chamada ou Seguir canal. Shift+Enter abre no navegador.
Mais opções > Abrir link do WhatsApp — Abre o link de grupo, chamada ou canal que estiver copiado (ou pede para colar). Links de convite clicados no navegador também chegam ao LiteZapp se você escolher o LiteZapp para abrir links do WhatsApp.

Na janela de chamada, use Tab para alternar os botões, Enter para ativar e Esc para recusar ou cancelar.

STATUS (GUIA STATUS — CTRL+3)
Tab a partir das guias — Vai para o botão Novo status; outro Tab vai para a lista. A pesquisa fica antes das guias.
Shift+Tab na lista — Volta para Novo status. A seta para cima na primeira linha também.
Enter ou Espaço em Novo status — Abre Texto, Foto ou vídeo, ou Voz.
Na voz do status — Mensagem de voz grava o microfone. Gravar áudio do sistema abre o mesmo menu da conversa (Enter, Espaço ou Ctrl+Shift+R; não grava na hora). Setas escolhem, Enter confirma, Esc fecha e volta ao botão. Incluir minha voz vem marcada.
Ctrl+V (ou arrastar e soltar) — Cola imagem ou vídeo no diálogo Novo status (MP4/3GP até 90s; JPG/PNG/WebP).
Ctrl+Shift+E — Abre o seletor de emojis no Texto do status ou na Legenda.
Enter / Ctrl+Enter — Publica o status (Shift+Enter insere nova linha no texto).
R ou Enter (na visualização de status) — Abre a barra para responder ao status.
L — Repete a leitura do status atual.
T (status de texto com vídeo de link tocando) — Lê o tempo do vídeo.
1 a 8 ou Alt+R (na visualização de status) — Reage rapidamente ao status.
Alt+V (no Meu status) — Mostra quem visualizou e reagiu.
Esc — Fecha o diálogo ou volta na navegação de Status (todas as opções também têm botões acessíveis).
""", """
GENERAL
F1 — Opens this shortcut list.
Ctrl+, — Opens the app settings.
Shortcut to show the window — set in Settings, General tab. While LiteZapp is in the tray, that combination brings the main window forward.
Ctrl+N — Starts a new chat.
Alt — Opens the menu bar (Menu, Settings, and Help).
Ctrl+Shift+1 to Ctrl+Shift+9 — Goes to another WhatsApp account, by the number shown beside it in Accounts, inside Menu. There you also add, name and remove accounts; all of them receive messages at the same time.
F5 — Refreshes chats (on the chat screen).
Esc — Goes back to the chat list or cancels the current action.

CHATS AND MESSAGES
Ctrl+Tab / Ctrl+Shift+Tab — With focus on the tabs, filters, or list, moves to the next or previous tab (Chats, Archived, Status, Calls, and Channels). In settings, it changes the category.
Ctrl+1 to Ctrl+5 — Goes straight to the list of a tab, in the same order. Ctrl+1 opens Chats with the selected filter.
Alt+1 — Goes to the list of the current tab, such as the chat list.
Alt+2 — Goes to the latest message of the open chat.
Channels tab — Enter or Space opens the channel like a chat: the posts in the list, newest at the bottom. Applications key on a post copies, opens the link, or reacts. More options (Alt+M) shows the channel details, notifications, and unfollow. The last line follows a channel by link. F5 refreshes.
Contacts in a chat — Attach, Contact sends one or more contacts: Space selects, Enter sends. On a contact message, Applications key: Message or Add.
Scheduled messages — Appears in the Attach menu only while at least one is pending. From 10 minutes to 14 days ahead, WhatsApp sends it even with the computer off; otherwise LiteZapp must be open.
Polls — Attach, Poll creates one (question, 2 to 12 options, and whether it accepts several answers). On a poll message, Applications key, Open poll: arrows move through the options with their votes, Space or Enter votes or removes the vote, and See who voted lists the names. Only votes that arrive while LiteZapp is open are counted.
Filters (Chats tab) — Tab lands on the selected filter (All, Unread, Groups, or Communities). The arrows change the filter.
Alt+letter — Activates the button or goes to the field with that underlined letter. The screen reader says the letter on each control. In menus, the letter alone is enough.
Ctrl+F — Searches chats and contacts (outside the message field). Down arrow goes to the results; up arrow on the first line returns to the search.
Enter or Space in the lists — Opens the selected chat, call, channel, status, message or pinned message.
Enter in the message field — Sends the text.
Shift+Enter — Inserts a new line in the message field.
Shift+Tab in the message field — Returns to the messages, at the one that was selected. The first time, it stops at the row that says how many are unread; with none unread, at the newest.
Ctrl+R — Starts voice recording. The Send button joins the Tab order to send the audio. Press again to finish and send.
Record system audio — Enter, Space, or Ctrl+Shift+R opens the menu (it does not record right away). Arrows choose, Enter confirms, Esc closes and returns to the button. Include my voice starts checked: your voice is recorded too. Unchecked, only the computer sound is kept.
Space — Pauses or resumes voice recording.
M — Checks or unchecks the selected message. With any message checked or in selection mode, Space does the same.
Ctrl+Space — Checks or unchecks the selected message.
Ctrl+E — Forwards the selected messages.
Ctrl+T — Transcribes the selected voice message or audio. Again on the same message, redoes the transcript.
Delete — Deletes the selected messages.
Ctrl+Home / Ctrl+End — Goes to the oldest / newest message.
V / Shift+V — Raises / lowers the speed of audio and videos (1x, 1.25x, 1.5x, 1.75x, 2x). It is saved for the next ones; voice messages have their own speed, and audio files and videos another.
T — Reads the current audio position.
R — Replies to the selected message.
@ in the field — Opens mentions. Arrows choose, Enter or Tab confirms, Esc closes.
Pinned messages — Enter or Space jumps to the message; Delete unpins it.
Ctrl+V — Pastes text or a file into the message field.
1 to 6 — Reacts quickly (or removes your reaction) on the selected message.
Alt+R — Replies to the selected message. The message stays selected in the list.
Alt+Shift+Q — On a reply, goes to the quoted message (also in the Application key menu).
Ctrl+Shift+R — Opens the accessible reaction menu for the selected message.
Alt+E — Edits the selected message (only your own text messages, within the time limit).
Enter or Space on a video or audio — Plays or pauses it inside the chat.
Enter or Space on a message with a video link (YouTube, TikTok, Instagram, and others) — Plays or pauses the video in the chat itself. Shift+Enter opens the link in the browser. Has to be turned on in Settings, Media category.
Shift+Left/Right arrow — Goes back or forward 5 seconds in the audio or video.
Ctrl+Shift+Left/Right arrow — Goes back or forward 30 seconds in the audio or video.
Ctrl+Up/Down arrow — Raises or lowers the volume of the video or audio that is playing.
Application key (or Shift+F10) — Opens options for the chat or the selected message.
Application key on a chat in the list — The first option is Contact info or Group info.
Locked chats — Lock chat, in the chat menu (Applications key) or in Contact info, takes the chat out of the list. It goes to the Locked chats line, at the top of the Chats tab: Enter or Space goes in, Escape goes back.
E (in messages, on the contact name, or on the chat buttons) — Goes to the message field.
Ctrl+Shift+E — Opens the emoji picker in the chat.
Shift+Tab in messages — Goes to the community, the pinned messages, or the contact or group name.
Enter or Space on the button with the contact or group name — Opens Contact info or Group info (Esc closes).
In Contact info — Name, number and about in one read-only field, one per line (arrows read, Ctrl+C copies) and, with Tab, the option buttons. Enter or Space activates the button; Esc closes.
In Group info — Name and description in one read-only field, the member list, and the Options buttons (edit, add members, leave, and others). Tab / Shift+Tab go to the next / previous one; Enter or Space activates; Enter on a member opens that member's options.
Up arrow on the notice "Only admins can send messages" — Goes back to the messages.
Enter or Space on More options — Opens the chat menu (Esc closes).
Alt+M — Opens More options for the open chat, from anywhere in the chat.
Ctrl+I — Opens Contact info or Group info for the open chat.

COMMUNITIES (COMMUNITIES FILTER, IN THE CHATS TAB)
Enter or Space on a community — Opens its announcements, with the list of groups.
Ctrl+I or Enter on the community name — Opens Community info; Tab moves through the parts: Information, Groups you are in, Groups to join, Members, and Options.
Enter or Space on Announcements or a group you are in — Opens the chat.
Enter or Space on a group to join — Asks to join (open group: you join; with approval: the request goes to the admins).
Options — Leave the community; for an admin also Invite members, Add existing groups, and edit the name and description.

NEW GROUP AND NEW COMMUNITY (More options on the home screen)
New group — Search and check members with Space; Enter continues; then type the name and Enter creates the group.
New community — Name and description (optional); Enter continues; check groups you admin (optional) and Enter creates it.
Esc — On the first step, cancels; on the second, goes back.

CALLS
Ctrl+L — Makes a voice call in the open chat.
Ctrl+Shift+L — Makes a video call in the open chat.
Ctrl+D — Turns the microphone on or off during the call.
Ctrl+E — Turns the camera on or off during the call (outside a call, Ctrl+E forwards).
Alt+A — Answers an incoming call; global shortcut, from any program.
Alt+R — Declines the call or ends it; global shortcut, from any program.
Ctrl+Shift+A — Alternative to answer, only if Alt+A is used by another program.
Ctrl+Shift+R — Alternative to decline or end, only if Alt+R is used.
Ctrl+Shift+D — Turns the microphone on or off during the call; global shortcut, from any program.
Ctrl+Shift+F11 — Alternative for the microphone, only if Ctrl+Shift+D is used.
Alt+H — In the group call window, raises or lowers your hand.
Ctrl+A — Anywhere in the call window, approves whoever is selected in Waiting for approval (with no selection, the first person).
Ctrl+R — The same way, declines. In the list itself, Delete also declines.
Ctrl+Shift+A — In the call window, approves everyone waiting (until the call is full).
Applications key in the Waiting for approval list — Approve or Decline.
Applications key on a participant — View video (only with video in the call), Mute and Remove (if you are the call admin; also for someone who joined from a browser), Open chat and Block (not for someone who joined from a browser without an account). Enter: in a video call, shows the person's video; in a voice call, opens this menu.
Create call link — Button on the Calls tab: choose voice or video and whether people need approval to join; the link stays at the top of the tab.
Enter or Space on a call link — Joins the call as host. Applications key: Join call, Copy link and Remove from history. Ctrl+C copies the link.
Enter or Space on a message with a WhatsApp link — A group invite, call link or channel opens a screen with the details and the Join group, Request to join, Join call or Follow channel button. Shift+Enter opens it in the browser.
More options > Open WhatsApp link — Opens the copied group, call or channel link (or asks you to paste it). Invite links clicked in the browser also reach LiteZapp if you choose LiteZapp to open WhatsApp links.

In the call window, use Tab to move between buttons, Enter to activate, and Esc to decline or cancel.

STATUS (STATUS TAB — CTRL+3)
Tab from the tabs — Goes to the New status button; another Tab goes to the list. Search comes before the tabs.
Shift+Tab in the list — Goes back to New status. So does the up arrow on the first line.
Enter or Space on New status — Opens Text, Photo or video, or Voice.
In status voice — Voice message records the microphone. Record system audio opens the same menu as in a chat (Enter, Space, or Ctrl+Shift+R; it does not record right away). Arrows choose, Enter confirms, Esc closes and returns to the button. Include my voice starts checked.
Ctrl+V (or drag and drop) — Pastes an image or video in the New status dialog (MP4/3GP up to 90s; JPG/PNG/WebP).
Ctrl+Shift+E — Opens the emoji picker in the status Text or Caption.
Enter / Ctrl+Enter — Posts the status (Shift+Enter inserts a new line in the text).
R or Enter (while viewing a status) — Opens the bar to reply to the status.
L — Repeats the reading of the current status.
T (text status with a link video playing) — Reads the video time.
1 to 8 or Alt+R (while viewing a status) — Reacts quickly to the status.
Alt+V (on My status) — Shows who viewed and reacted.
Esc — Closes the dialog or goes back in Status navigation (every option also has an accessible button).
""", """
GENERAL
F1 — Abre esta lista de atajos.
Ctrl+, — Abre los ajustes de la app.
Atajo para mostrar la ventana — se define en Ajustes, pestaña General. Con LiteZapp en la bandeja, esa combinación trae la ventana principal.
Ctrl+N — Empieza un chat nuevo.
Alt — Abre la barra de menús (Menú, Ajustes y Ayuda).
Ctrl+Shift+1 a Ctrl+Shift+9 — Va a otra cuenta de WhatsApp, por el número que aparece junto a ella en Cuentas, dentro de Menú. Allí también agregas, nombras y quitas cuentas; todas reciben mensajes al mismo tiempo.
F5 — Actualiza los chats (en la pantalla de chats).
Esc — Vuelve a la lista de chats o cancela la acción actual.

CHATS Y MENSAJES
Ctrl+Tab / Ctrl+Shift+Tab — Con el foco en las pestañas, los filtros o la lista, avanza o retrocede de pestaña (Chats, Archivados, Estados, Llamadas y Canales). En ajustes, cambia la categoría.
Ctrl+1 a Ctrl+5 — Va directo a la lista de una pestaña, en el mismo orden. Ctrl+1 abre Chats con el filtro marcado.
Alt+1 — Va a la lista de la pestaña actual, como la de chats.
Alt+2 — Va al mensaje más reciente del chat abierto.
Pestaña Canales — Enter o Espacio abre el canal como un chat: las publicaciones en la lista, la más nueva abajo. Tecla Aplicaciones en una publicación copia, abre el enlace o reacciona. Más opciones (Alt+M) muestra los datos del canal, las notificaciones y dejar de seguir. La última línea sigue un canal por enlace. F5 actualiza.
Contactos en el chat — Adjuntar, Contacto envía uno o más contactos: Espacio marca, Intro envía. En un mensaje de contacto, tecla Aplicaciones: Enviar mensaje o Añadir.
Mensajes programados — Aparece en el menú Adjuntar solo mientras haya alguno pendiente. De 10 minutos a 14 días de antelación, WhatsApp lo envía aunque la computadora esté apagada; si no, LiteZapp debe estar abierto.
Encuestas — Adjuntar, Encuesta crea una (pregunta, de 2 a 12 opciones y si acepta varias respuestas). En un mensaje de encuesta, tecla Aplicaciones, Abrir encuesta: las flechas recorren las opciones con sus votos, Espacio o Intro vota o quita el voto, y Ver quién votó lista los nombres. Solo cuentan los votos que llegan con LiteZapp abierto.
Filtros (pestaña Chats) — Tab cae en el filtro marcado (Todas, No leídas, Grupos o Comunidades). Las flechas cambian el filtro.
Alt+letra — Activa el botón o va al campo con esa letra subrayada. El lector de pantalla dice la letra en cada control. En los menús, basta la letra.
Ctrl+F — Busca chats y contactos (fuera del campo de mensaje). Flecha abajo va a los resultados; flecha arriba en la primera línea vuelve a la búsqueda.
Enter o Espacio en las listas — Abre el chat, la llamada, el canal, el estado, el mensaje o el fijado seleccionado.
Enter en el campo de mensaje — Envía el texto.
Shift+Enter — Inserta una línea nueva en el campo de mensaje.
Shift+Tab en el campo de mensaje — Vuelve a los mensajes, en el que estaba seleccionado. La primera vez, se detiene en la línea que dice cuántos no se han leído; sin no leídos, en el más reciente.
Ctrl+R — Empieza la grabación de voz. El botón Enviar entra en el Tab para enviar el audio. Otra vez, termina y envía.
Grabar audio del sistema — Enter, Espacio o Ctrl+Shift+R abre el menú (no graba al momento). Las flechas eligen, Enter confirma, Esc cierra y vuelve al botón. Incluir mi voz viene marcada: tu voz entra también. Desmarcada, queda solo el sonido del computador.
Espacio — Pausa o reanuda la grabación de voz.
M — Marca o desmarca el mensaje seleccionado. Con alguno marcado o en el modo de selección, Espacio hace lo mismo.
Ctrl+Espacio — Marca o desmarca el mensaje seleccionado.
Ctrl+E — Reenvía los mensajes seleccionados.
Ctrl+T — Transcribe el mensaje de voz o el audio seleccionado. De nuevo en el mismo mensaje, rehace la transcripción.
Supr — Elimina los mensajes seleccionados.
Ctrl+Inicio / Ctrl+Fin — Va al mensaje más antiguo / más reciente.
V / Shift+V — Aumenta / reduce la velocidad de los audios y videos (1x, 1,25x, 1,5x, 1,75x, 2x). Queda guardada para los siguientes; la voz tiene la suya, y los archivos de audio y videos, otra.
T — Lee la posición actual del audio.
R — Responde al mensaje seleccionado.
@ en el campo — Abre las menciones. Las flechas eligen, Enter o Tab confirma, Esc cierra.
Mensajes fijados — Enter o Espacio va hasta el mensaje; Supr lo desfija.
Ctrl+V — Pega texto o un archivo en el campo de mensaje.
1 a 6 — Reacciona rápido (o quita tu reacción) en el mensaje seleccionado.
Alt+R — Responde el mensaje seleccionado. El mensaje sigue seleccionado en la lista.
Alt+Shift+Q — En una respuesta, va al mensaje respondido (también en la tecla Aplicación).
Ctrl+Shift+R — Abre el menú accesible de reacciones del mensaje seleccionado.
Alt+E — Edita el mensaje seleccionado (solo los tuyos de texto, dentro del plazo).
Enter o Espacio en un video o audio — Reproduce o pausa dentro del chat.
Enter o Espacio en un mensaje con enlace de video (YouTube, TikTok, Instagram y otros) — Reproduce o pausa el video en el propio chat. Shift+Enter abre el enlace en el navegador. Hay que activarlo en Ajustes, categoría Multimedia.
Shift+Flecha izquierda/derecha — Retrocede o avanza 5 segundos en el audio o video.
Ctrl+Shift+Flecha izquierda/derecha — Retrocede o avanza 30 segundos en el audio o video.
Ctrl+Flecha arriba/abajo — Sube o baja el volumen del video o del audio en reproducción.
Tecla Aplicación (o Shift+F10) — Abre las opciones del chat o del mensaje seleccionado.
Tecla Aplicación en un chat de la lista — La primera opción es Datos del contacto o Datos del grupo.
Chats bloqueados — Bloquear chat, en el menú del chat (tecla Aplicación) o en Datos del contacto, saca el chat de la lista. Queda en la línea Chats bloqueados, arriba de la pestaña Chats: Enter o Espacio entra, Esc vuelve.
E (en los mensajes, en el nombre del contacto o en los botones del chat) — Va al campo de mensaje.
Ctrl+Shift+E — Abre el selector de emojis en el chat.
Shift+Tab en los mensajes — Va a la comunidad, los fijados o el nombre del contacto o del grupo.
Enter o Espacio en el botón con el nombre del contacto o del grupo — Abre Datos del contacto o Datos del grupo (Esc cierra).
En Datos del contacto — Nombre, número e info en un campo de solo lectura, uno por línea (las flechas leen, Ctrl+C copia) y, con Tab, los botones de opciones. Enter o Espacio activa el botón; Esc cierra.
En Datos del grupo — Nombre y descripción en un campo de solo lectura, la lista de miembros y los botones de Opciones (editar, añadir miembros, salir y otras). Tab / Shift+Tab pasan al siguiente / anterior; Enter o Espacio activa; Enter en un miembro abre sus opciones.
Flecha arriba en el aviso "Solo los admins pueden enviar mensajes" — Vuelve a los mensajes.
Enter o Espacio en Más opciones — Abre el menú del chat (Esc cierra).
Alt+M — Abre Más opciones del chat abierto, desde cualquier punto del chat.
Ctrl+I — Abre Datos del contacto o Datos del grupo del chat abierto.

COMUNIDADES (FILTRO COMUNIDADES, EN LA PESTAÑA CHATS)
Enter o Espacio en una comunidad — Abre sus avisos, con la lista de los grupos.
Ctrl+I o Enter en el nombre de la comunidad — Abre Datos de la comunidad; Tab pasa por las partes: Información, Grupos en los que participas, Grupos para unirte, Miembros y Opciones.
Enter o Espacio en Avisos o en un grupo en el que participas — Abre el chat.
Enter o Espacio en un grupo para unirte — Pide entrar (grupo abierto: entras; con aprobación: la solicitud va a los admins).
Opciones — Salir de la comunidad; para un admin también Invitar miembros, Añadir grupos existentes y editar nombre y descripción.

NUEVO GRUPO Y NUEVA COMUNIDAD (Más opciones de la pantalla inicial)
Nuevo grupo — Busca y marca los miembros con Espacio; Enter sigue; luego escribe el nombre y Enter crea el grupo.
Nueva comunidad — Nombre y descripción (opcional); Enter sigue; marca los grupos de los que eres admin (opcional) y Enter la crea.
Esc — En el primer paso cancela; en el segundo vuelve al anterior.

LLAMADAS
Ctrl+L — Hace una llamada de voz en el chat abierto.
Ctrl+Shift+L — Hace una llamada de video en el chat abierto.
Ctrl+D — Activa o desactiva el micrófono durante la llamada.
Ctrl+E — Activa o desactiva la cámara durante la llamada (fuera de la llamada, Ctrl+E reenvía).
Alt+A — Contesta una llamada entrante; atajo global, desde cualquier programa.
Alt+R — Rechaza la llamada o la cuelga; atajo global, desde cualquier programa.
Ctrl+Shift+A — Alternativa para contestar, solo si Alt+A está ocupado por otro programa.
Ctrl+Shift+R — Alternativa para rechazar o colgar, solo si Alt+R está ocupado.
Ctrl+Shift+D — Activa o desactiva el micrófono durante la llamada; atajo global, desde cualquier programa.
Ctrl+Shift+F11 — Alternativa para el micrófono, solo si Ctrl+Shift+D está ocupado.
Alt+H — En la ventana de la llamada grupal, levanta o baja tu mano.
Ctrl+A — En cualquier parte de la ventana de la llamada, aprueba a quien está seleccionado en Esperando aprobación (sin selección, la primera persona).
Ctrl+R — Del mismo modo, rechaza. En la propia lista, Supr también rechaza.
Ctrl+Shift+A — En la ventana de la llamada, aprueba a todos los que esperan (hasta que la llamada se llene).
Aplicaciones en la lista Esperando aprobación — Aprobar o Rechazar.
Aplicaciones en un participante — Ver video (solo con video en la llamada), Silenciar y Quitar (si administras la llamada; también para quien entró desde el navegador), Abrir chat y Bloquear (no para quien entró desde el navegador, sin cuenta). Enter: en la videollamada, muestra el video de la persona; en la de voz, abre este menú.
Crear enlace de llamada — Botón de la pestaña Llamadas: elige voz o video y si hay que aprobar a quien entra; el enlace queda arriba en la pestaña.
Enter o Espacio en un enlace de llamada — Entra en la llamada como anfitrión. Aplicaciones: Entrar en la llamada, Copiar enlace y Quitar del registro. Ctrl+C copia el enlace.
Enter o Espacio en un mensaje con enlace de WhatsApp — Una invitación a grupo, enlace de llamada o canal abre una pantalla con los detalles y el botón Unirse al grupo, Solicitar unirse, Entrar en la llamada o Seguir canal. Shift+Enter lo abre en el navegador.
Más opciones > Abrir enlace de WhatsApp — Abre el enlace de grupo, llamada o canal copiado (o pide pegarlo). Los enlaces de invitación pulsados en el navegador también llegan a LiteZapp si eliges LiteZapp para abrir enlaces de WhatsApp.

En la ventana de llamada, usa Tab para cambiar de botón, Enter para activar y Esc para rechazar o cancelar.

ESTADOS (PESTAÑA ESTADOS — CTRL+3)
Tab desde las pestañas — Va al botón Nuevo estado; otro Tab va a la lista. La búsqueda queda antes de las pestañas.
Shift+Tab en la lista — Vuelve a Nuevo estado. La flecha arriba en la primera línea también.
Enter o Espacio en Nuevo estado — Abre Texto, Foto o video, o Voz.
En la voz del estado — Mensaje de voz graba el micrófono. Grabar audio del sistema abre el mismo menú del chat (Enter, Espacio o Ctrl+Shift+R; no graba al momento). Las flechas eligen, Enter confirma, Esc cierra y vuelve al botón. Incluir mi voz viene marcada.
Ctrl+V (o arrastrar y soltar) — Pega imagen o video en el diálogo Nuevo estado (MP4/3GP hasta 90 s; JPG/PNG/WebP).
Ctrl+Shift+E — Abre el selector de emojis en el Texto del estado o en la Leyenda.
Enter / Ctrl+Enter — Publica el estado (Shift+Enter inserta una línea nueva en el texto).
R o Enter (al ver un estado) — Abre la barra para responder al estado.
L — Repite la lectura del estado actual.
T (estado de texto con video de enlace reproduciéndose) — Lee el tiempo del video.
1 a 8 o Alt+R (al ver un estado) — Reacciona rápido al estado.
Alt+V (en Mi estado) — Muestra quién lo vio y reaccionó.
Esc — Cierra el diálogo o vuelve en la navegación de Estados (todas las opciones también tienen botones accesibles).
""")

proc textoAtalhosTela(): string =
  ## O controle EDIT do Windows só quebra linha com \r\n; o texto acima usa só \n.
  result = textoAtalhos().replace("\r\n", "\n").replace("\n", "\r\n")

const ID_AJUDA_FECHAR = 9501
var hwndAjuda, hwndCampoAjuda, hwndBotaoAjuda: HWND

proc ajudaAtalhosAberta*(): bool =
  ## true enquanto a janela de atalhos está aberta: o laço principal deve só despachar as
  ## mensagens (sem os atalhos da tela de chat), senão Esc ali rouba o foco e atalhos somem.
  hwndAjuda != 0 and IsWindowVisible(hwndAjuda) != 0

proc tratarTeclaAjuda*(msg: ptr MSG): bool =
  ## Tab, Enter e Alt+letra dentro da janela de atalhos.
  hwndAjuda != 0 and IsDialogMessage(hwndAjuda, msg) != 0

proc fecharAjudaAtalhos*() =
  if hwndAjuda != 0: discard DestroyWindow(hwndAjuda)

proc moverAjuda(h: HWND, x, y, w, hh: int) =
  discard MoveWindow(h, x.int32, y.int32, max(w, 1).int32, max(hh, 1).int32, TRUE)

proc wndProcAjuda(hwnd: HWND, msg: UINT, wParam: WPARAM, lParam: LPARAM): LRESULT {.stdcall.} =
  case msg
  of WM_SIZE:
    var rc: RECT
    discard GetClientRect(hwnd, rc.addr)
    let w = rc.right.int
    let h = rc.bottom.int
    moverAjuda(hwndCampoAjuda, 12, 12, w - 24, h - 58)
    moverAjuda(hwndBotaoAjuda, w - 128, h - 42, 116, 30)
    return 0
  of WM_NEXTDLGCTL:
    focusNextControl(hwnd, wParam, lParam)
    return 0
  of WM_COMMAND:
    if (wParam and 0xFFFF).int == ID_AJUDA_FECHAR:
      discard DestroyWindow(hwnd)
      return 0
  of WM_KEYDOWN:
    if wParam == VK_ESCAPE:
      discard DestroyWindow(hwnd)
      return 0
  of WM_CLOSE:
    discard DestroyWindow(hwnd)
    return 0
  of WM_DESTROY:
    hwndAjuda = 0
    hwndCampoAjuda = 0
    hwndBotaoAjuda = 0
    return 0
  else: discard
  DefWindowProcW(hwnd, msg, wParam, lParam)

proc mostrarAjudaAtalhos*(janelaPai: HWND) =
  if hwndAjuda != 0:
    discard SetWindowTextW(hwndCampoAjuda, textoAtalhosTela())
    discard SetForegroundWindow(hwndAjuda)
    return
  let inst = GetModuleHandle(nil)
  let nomeClasse = "LiteZappAtalhosAjuda"
  var wc = WNDCLASSW(lpfnWndProc: wndProcAjuda, hInstance: inst,
    lpszClassName: nomeClasse, hCursor: LoadCursor(0, IDC_ARROW),
    hbrBackground: cast[HBRUSH](COLOR_WINDOW + 1))
  discard RegisterClassW(wc.addr)
  hwndAjuda = CreateWindowExW(WS_EX_APPWINDOW, nomeClasse, t("Atalhos do LiteZapp", "LiteZapp shortcuts", "Atajos de LiteZapp"),
    WS_OVERLAPPEDWINDOW or WS_VISIBLE, CW_USEDEFAULT, CW_USEDEFAULT, 760, 600,
    janelaPai, 0, inst, nil)
  if hwndAjuda == 0: return
  hwndCampoAjuda = CreateWindowExW(WS_EX_CLIENTEDGE, "EDIT", textoAtalhosTela(),
    WS_CHILD or WS_VISIBLE or WS_TABSTOP or WS_VSCROLL or WS_HSCROLL or ES_MULTILINE or ES_READONLY or ES_AUTOVSCROLL or ES_AUTOHSCROLL,
    12, 12, 720, 500, hwndAjuda, 0, inst, nil)
  hwndBotaoAjuda = CreateWindowExW(0, "BUTTON", t("Fechar", "Close", "Cerrar"),
    WS_CHILD or WS_VISIBLE or WS_TABSTOP or BS_DEFPUSHBUTTON,
    616, 528, 116, 30, hwndAjuda, cast[HMENU](ID_AJUDA_FECHAR), inst, nil)
  definirNomeAcessivel(hwndCampoAjuda, t("Lista de atalhos", "List of shortcuts", "Lista de atajos"))
  darTeclas(hwndAjuda)
  discard SetFocus(hwndCampoAjuda)
  discard ShowWindow(hwndAjuda, SW_SHOW)
  discard UpdateWindow(hwndAjuda)
