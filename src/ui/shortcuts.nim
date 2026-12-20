## Ajuda somente leitura com os atalhos de teclado do LiteZapp.
import winim/lean
import std/strutils
import i18n, shortcut_names, winutil

proc textoAtalhos(): string =
  t("""
GERAL
{help} — Abre esta lista de atalhos.
{settings} — Abre as configurações do aplicativo.
Configurações, aba Atalhos — Muda, adiciona ou remove qualquer atalho desta lista, que mostra sempre os de agora. Tab, setas, Enter e Esc não mudam.
Atalhos globais — Funcionam com outro programa na frente. Em Configurações, aba Atalhos, você pode criar os de mostrar ou esconder o LiteZapp, nova conversa, pesquisar, configurações, mensagens não lidas e pausar o áudio.
Mostrar o LiteZapp: {anywhere.show_window}. Esconder: {anywhere.hide_window}. Nova conversa: {anywhere.new_chat}. Pesquisar: {anywhere.search}. Configurações: {anywhere.settings}. Mensagens não lidas: {anywhere.say_unread}. Pausar ou continuar o áudio: {anywhere.play_pause}.
{new_chat} — Inicia uma nova conversa.
Alt — Abre a barra de menus (Menu, Configurações e Ajuda).
{account_1} a {account_9} — Vai para outra conta do WhatsApp, pelo número que aparece ao lado dela em Contas, dentro de Menu. Ali você também adiciona, dá nome e remove contas; todas recebem mensagens ao mesmo tempo.
{refresh} — Atualiza as conversas (na tela de conversas).
Esc — Volta para a lista de conversas ou cancela a ação atual.

CONVERSAS E MENSAGENS
Ctrl+Tab / Ctrl+Shift+Tab — Com o foco nas guias, nos filtros ou na lista, avança ou volta a guia (Conversas, Arquivadas, Status, Ligações e Canais). Nas configurações, troca a categoria.
{tab_1}, {tab_2}, {tab_3}, {tab_4} e {tab_5} — Vai direto à lista de uma guia, na mesma ordem. {tab_1} abre Conversas no filtro marcado.
{go_to_list} — Vai para a lista da guia atual, como a de conversas.
{mark_chat} na lista de conversas — Seleciona ou desmarca a conversa, para agir em várias de uma vez. Com alguma selecionada, Espaço faz o mesmo e Enter continua abrindo.
{mark_all} — Seleciona todas as conversas ou mensagens da lista; de novo, desmarca todas.
Shift+setas, Shift+Home e Shift+End — Na lista de conversas ou de mensagens, selecionam um trecho; voltar com Shift desmarca.
Tecla Aplicação com conversas selecionadas — Arquivar, fixar (até 3), silenciar, marcar como lidas ou não lidas, trancar, limpar e apagar todas elas. Esc desmarca.
{go_to_messages} — Vai para a mensagem mais recente da conversa aberta.
Guia Canais — Enter ou Espaço abre o canal como uma conversa: as postagens na lista, a mais nova embaixo. Tecla Aplicação numa postagem copia, abre o link ou reage. Mais opções ({more_options}) mostra os dados do canal, as notificações e deixar de seguir. A última linha segue um canal pelo link. F5 atualiza.
Contatos na conversa — Anexar, Contato envia um ou mais contatos: Espaço marca, Enter envia. Numa mensagem de contato, tecla Aplicação: Conversar ou Adicionar.
Mensagens agendadas — Aparece no menu Anexar só enquanto houver alguma pendente. De 10 minutos a 14 dias à frente, o WhatsApp envia mesmo com o computador desligado; fora disso, o LiteZapp precisa estar aberto.
Enquetes — Anexar, Enquete cria uma (pergunta, de 2 a 12 opções e se aceita várias respostas). Numa mensagem de enquete, tecla Aplicação, Abrir enquete: setas passam pelas opções com os votos, Espaço ou Enter vota ou tira o voto, e Ver quem votou lista os nomes. Só contam os votos que chegam com o LiteZapp aberto.
Filtros (guia Conversas) — Tab cai no filtro marcado (Todas, Não lidas, Grupos ou Comunidades). As setas trocam o filtro.
Alt+letra — Aciona o botão ou vai para o campo com aquela letra sublinhada. O leitor de tela diz a letra ao passar pelo controle. Nos menus, basta a letra.
{search} — Pesquisa conversas e contatos (fora do campo de mensagem). Seta para baixo vai aos resultados; seta para cima na primeira linha volta à pesquisa.
Enter ou Espaço nas listas — Abre a conversa, a ligação, o canal, o status, a mensagem ou a fixada selecionada.
Enter no campo de mensagem — Envia o texto.
Shift+Enter — Insere uma nova linha no campo de mensagem.
Link no campo de mensagem — O LiteZapp avisa quando a prévia fica pronta, e ela vai junto com a mensagem. O botão Remover prévia do link, no Tab depois do campo, tira. Para desligar: Configurações, categoria Mídia.
Shift+Tab no campo de mensagem — Volta para as mensagens, na que estava selecionada. Na primeira vez, para na linha que diz quantas não foram lidas; sem não lidas, na mais recente.
{record_voice} — Inicia a gravação de voz. O botão Enviar entra no Tab para enviar o áudio. De novo, finaliza e envia.
Gravar áudio do sistema — Enter, Espaço ou {computer_audio} abre o menu (não grava na hora). Setas escolhem, Enter confirma, Esc fecha e volta ao botão. A opção Incluir minha voz vem marcada: a voz entra junto. Desmarcada, fica só o som do computador.
Espaço — Pausa/retoma a gravação de voz.
{mark_message} — Marca/desmarca a mensagem selecionada. Com alguma marcada ou no modo de seleção, Espaço faz o mesmo.
{forward} — Encaminha as mensagens selecionadas.
{transcribe} — Transcreve a mensagem de voz ou o áudio selecionado. De novo na mesma mensagem, refaz a transcrição.
{delete_message} — Apaga as mensagens selecionadas.
{oldest_message} / {newest_message} — Vai à mensagem mais antiga / mais recente.
{faster} / {slower} — Aumenta / diminui a velocidade dos áudios e vídeos (1x, 1,25x, 1,5x, 1,75x, 2x). Fica salva para os próximos; a voz tem a sua, e os arquivos de áudio e vídeos, outra.
{say_position} — Lê a posição atual do áudio.
@ no campo — Abre as menções. Setas escolhem, Enter ou Tab confirma, Esc fecha.
Mensagens fixadas — Enter ou Espaço vai até a mensagem; Delete desafixa.
Ctrl+V — Cola texto ou arquivo no campo de mensagem.
{reaction_1}, {reaction_2}, {reaction_3}, {reaction_4}, {reaction_5}, {reaction_6} — Reage rapidamente (ou remove sua reação) na mensagem selecionada.
{reply} — Responde a mensagem selecionada. A mensagem continua selecionada na lista.
{go_to_replied} — Numa resposta, vai para a mensagem respondida (também na tecla Aplicação).
{reaction_menu} — Abre o menu acessível de reações da mensagem selecionada.
{edit_message} — Edita a mensagem selecionada (só as suas de texto, dentro do prazo).
Enter ou Espaço em vídeo ou áudio — Reproduz ou pausa dentro da conversa.
Enter ou Espaço na mensagem com link de vídeo (YouTube, TikTok, Instagram e outros) — Toca ou pausa o vídeo na própria conversa. Shift+Enter abre o link no navegador. Precisa estar ligado em Configurações, categoria Mídia.
{back_5} / {forward_5} — Volta/avança 5 segundos no áudio ou vídeo.
{back_30} / {forward_30} — Volta/avança 30 segundos no áudio ou vídeo.
{volume_up} / {volume_down} — Aumenta/diminui o volume do vídeo ou do áudio tocando.
Tecla Aplicação (ou Shift+F10) — Abre as opções da conversa ou da mensagem selecionada.
Tab na lista de mensagens — Passa pela lista de links da mensagem selecionada, se ela tiver algum, e pelos botões, como Abrir documento, Salvar como e Transcrever. Depois vai para o campo. Enter ou Espaço abre o link ou aciona o botão.
Tecla Aplicação numa conversa da lista — A primeira opção é Dados do contato ou Dados do grupo.
Conversas trancadas — Trancar conversa, no menu da conversa (tecla Aplicação) ou em Dados do contato, tira a conversa da lista. Ela fica na linha Conversas trancadas, no topo da guia Conversas: Enter ou Espaço entra, Esc volta.
{message_field} (nas mensagens, no nome do contato ou nos botões da conversa) — Vai para o campo de mensagem.
{emojis} — Abre o seletor de emojis na conversa.
Shift+Tab nas mensagens — Vai para a comunidade, as fixadas ou o nome do contato ou do grupo.
Enter ou Espaço no botão com o nome do contato ou do grupo — Abre Dados do contato ou Dados do grupo (Esc fecha).
Em Dados do contato — Nome, número e recado num campo só de leitura, um por linha (setas leem, Ctrl+C copia) e, com Tab, os botões das opções. Enter ou Espaço aciona o botão; Esc fecha.
Em Dados do grupo — Nome e descrição num campo só de leitura, a lista de membros e os botões de Opções (editar, adicionar membros, sair e outras). Tab / Shift+Tab passam para o próximo / anterior; Enter ou Espaço aciona; Enter num membro abre as opções dele.
Seta para cima no aviso "Somente admins podem enviar mensagens" — Volta para as mensagens.
Enter ou Espaço em Mais opções — Abre o menu da conversa (Esc fecha).
{more_options} — Abre Mais opções da conversa aberta, de qualquer ponto da conversa.
{chat_details} — Abre Dados do contato ou Dados do grupo da conversa aberta.

COMUNIDADES (FILTRO COMUNIDADES, NA GUIA CONVERSAS)
Enter ou Espaço numa comunidade — Abre os avisos dela, com a lista dos grupos.
{chat_details} ou Enter no nome da comunidade — Abre Dados da comunidade; Tab passa pelas partes: Informação, Grupos de que você participa, Grupos para participar, Membros e Opções.
Enter ou Espaço em Avisos ou num grupo de que participa — Abre a conversa.
Enter ou Espaço num grupo para participar — Pede para entrar (grupo aberto: entra; com aprovação: o pedido vai aos admins).
Opções — Sair da comunidade; para admin também Convidar membros, Adicionar grupos existentes e editar nome e descrição.

NOVO GRUPO E NOVA COMUNIDADE (Mais opções da tela inicial)
Novo grupo — Pesquise e marque os membros com Espaço; Enter avança; depois digite o nome e Enter cria o grupo.
Nova comunidade — Nome e descrição (opcional); Enter avança; marque os grupos de que você é admin (opcional) e Enter cria.
Esc — No primeiro passo cancela; no segundo volta ao anterior.

LIGAÇÕES
{voice_call} — Faz uma chamada de voz na conversa aberta.
{video_call} — Faz uma chamada de vídeo na conversa aberta.
{microphone} — Liga/desliga o microfone durante a ligação.
{camera} — Liga/desliga a câmera durante a ligação.
{anywhere.answer_call} — Atende uma chamada recebida; atalho global, de qualquer programa.
{anywhere.end_call} — Recusa a chamada ou encerra a ligação; atalho global, de qualquer programa.
{anywhere.call_microphone} — Liga/desliga o microfone durante a ligação; atalho global, de qualquer programa.
{anywhere.call_camera} — Liga/desliga a câmera durante a ligação; atalho global, de qualquer programa.
{raise_hand} — Na janela da chamada em grupo, levanta ou abaixa a sua mão.
{approve} — Em qualquer parte da janela da chamada, aprova quem está selecionado em Aguardando aprovação (sem seleção, a primeira pessoa).
{decline_waiting} — Do mesmo jeito, recusa. Na própria lista, Delete também recusa.
{approve_all} — Na janela da chamada, aprova todos que estão aguardando (até a chamada encher).
Aplicações na lista Aguardando aprovação — Aprovar ou Recusar.
Aplicações num participante — Ver vídeo (só com vídeo na chamada), Silenciar e Remover (se você administra a chamada; vale também para quem entrou pelo navegador), Abrir conversa e Bloquear (não para quem entrou pelo navegador, sem conta). Enter: na chamada de vídeo, mostra o vídeo da pessoa; na de voz, abre este menu.
Criar link de chamada — Botão da guia Ligações: escolha voz ou vídeo e se é preciso aprovar quem entra; o link fica no topo da guia.
Enter ou Espaço num link de chamada — Entra na chamada como host. Aplicações: Entrar na chamada, Copiar link e Remover do registro. {copy_message} copia o link.
Enter ou Espaço numa mensagem com link do WhatsApp — Convite de grupo, link de chamada ou canal abre uma tela com os detalhes e o botão Entrar no grupo, Pedir para entrar, Entrar na chamada ou Seguir canal. Shift+Enter abre no navegador.
Mais opções > Abrir link do WhatsApp — Abre o link de grupo, chamada ou canal que estiver copiado (ou pede para colar). Links de convite clicados no navegador também chegam ao LiteZapp se você escolher o LiteZapp para abrir links do WhatsApp.

Na janela de chamada, use Tab para alternar os botões, Enter para ativar e Esc para recusar ou cancelar.

STATUS (GUIA STATUS)
Tab a partir das guias — Vai para o botão Novo status; outro Tab vai para a lista. A pesquisa fica antes das guias.
Shift+Tab na lista — Volta para Novo status. A seta para cima na primeira linha também.
Enter ou Espaço em Novo status — Abre Texto, Foto ou vídeo, ou Voz.
Na voz do status — Mensagem de voz grava o microfone. Gravar áudio do sistema abre o mesmo menu da conversa (Enter, Espaço ou {computer_audio}; não grava na hora). Setas escolhem, Enter confirma, Esc fecha e volta ao botão. Incluir minha voz vem marcada.
Ctrl+V (ou arrastar e soltar) — Cola imagem ou vídeo no diálogo Novo status (MP4/3GP até 90s; JPG/PNG/WebP).
{emojis} — Abre o seletor de emojis no Texto do status ou na Legenda.
Enter / Ctrl+Enter — Publica o status (Shift+Enter insere nova linha no texto).
{status_reply} ou Enter (na visualização de status) — Abre a barra para responder ao status.
{status_like} — Repete a leitura do status atual.
{say_position} (status de texto com vídeo de link tocando) — Lê o tempo do vídeo.
{reaction_1} a {reaction_8} ou {status_react} (na visualização de status) — Reage rapidamente ao status.
{status_viewers} (no Meu status) — Mostra quem visualizou e reagiu.
{status_next} ou Page Down / {status_previous} ou Page Up (na visualização de status) — Próximo status e status anterior.
Esc — Fecha o diálogo ou volta na navegação de Status (todas as opções também têm botões acessíveis).
""", """
GENERAL
{help} — Opens this shortcut list.
{settings} — Opens the app settings.
Settings, Shortcuts tab — Changes, adds or removes any shortcut of this list, which always shows the current ones. Tab, arrows, Enter and Esc do not change.
Global shortcuts — Work with another program in front. In Settings, Shortcuts tab, you can create the ones that show or hide LiteZapp, start a new chat, search, open settings, say the unread messages and pause the audio.
Show LiteZapp: {anywhere.show_window}. Hide: {anywhere.hide_window}. New chat: {anywhere.new_chat}. Search: {anywhere.search}. Settings: {anywhere.settings}. Unread messages: {anywhere.say_unread}. Pause or resume the audio: {anywhere.play_pause}.
{new_chat} — Starts a new chat.
Alt — Opens the menu bar (Menu, Settings, and Help).
{account_1} to {account_9} — Goes to another WhatsApp account, by the number shown beside it in Accounts, inside Menu. There you also add, name and remove accounts; all of them receive messages at the same time.
{refresh} — Refreshes chats (on the chat screen).
Esc — Goes back to the chat list or cancels the current action.

CHATS AND MESSAGES
Ctrl+Tab / Ctrl+Shift+Tab — With focus on the tabs, filters, or list, moves to the next or previous tab (Chats, Archived, Status, Calls, and Channels). In settings, it changes the category.
{tab_1}, {tab_2}, {tab_3}, {tab_4} and {tab_5} — Goes straight to the list of a tab, in the same order. {tab_1} opens Chats with the selected filter.
{go_to_list} — Goes to the list of the current tab, such as the chat list.
{mark_chat} in the chat list — Selects or unselects the chat, to act on several at once. With any chat selected, Space does the same and Enter still opens it.
{mark_all} — Selects every chat or message in the list; again, unselects them all.
Shift+arrows, Shift+Home and Shift+End — In the chat or message list, select a range; going back with Shift unselects.
Applications key with chats selected — Archive, pin (up to 3), mute, mark as read or unread, lock, clear and delete all of them. Esc unselects.
{go_to_messages} — Goes to the latest message of the open chat.
Channels tab — Enter or Space opens the channel like a chat: the posts in the list, newest at the bottom. Applications key on a post copies, opens the link, or reacts. More options ({more_options}) shows the channel details, notifications, and unfollow. The last line follows a channel by link. F5 refreshes.
Contacts in a chat — Attach, Contact sends one or more contacts: Space selects, Enter sends. On a contact message, Applications key: Message or Add.
Scheduled messages — Appears in the Attach menu only while at least one is pending. From 10 minutes to 14 days ahead, WhatsApp sends it even with the computer off; otherwise LiteZapp must be open.
Polls — Attach, Poll creates one (question, 2 to 12 options, and whether it accepts several answers). On a poll message, Applications key, Open poll: arrows move through the options with their votes, Space or Enter votes or removes the vote, and See who voted lists the names. Only votes that arrive while LiteZapp is open are counted.
Filters (Chats tab) — Tab lands on the selected filter (All, Unread, Groups, or Communities). The arrows change the filter.
Alt+letter — Activates the button or goes to the field with that underlined letter. The screen reader says the letter on each control. In menus, the letter alone is enough.
{search} — Searches chats and contacts (outside the message field). Down arrow goes to the results; up arrow on the first line returns to the search.
Enter or Space in the lists — Opens the selected chat, call, channel, status, message or pinned message.
Enter in the message field — Sends the text.
Shift+Enter — Inserts a new line in the message field.
Link in the message field — LiteZapp says when the preview is ready, and it goes with the message. The Remove link preview button, with Tab after the field, takes it out. To turn it off: Settings, Media category.
Shift+Tab in the message field — Returns to the messages, at the one that was selected. The first time, it stops at the row that says how many are unread; with none unread, at the newest.
{record_voice} — Starts voice recording. The Send button joins the Tab order to send the audio. Press again to finish and send.
Record system audio — Enter, Space, or {computer_audio} opens the menu (it does not record right away). Arrows choose, Enter confirms, Esc closes and returns to the button. Include my voice starts checked: your voice is recorded too. Unchecked, only the computer sound is kept.
Space — Pauses or resumes voice recording.
{mark_message} — Checks or unchecks the selected message. With any message checked or in selection mode, Space does the same.
{forward} — Forwards the selected messages.
{transcribe} — Transcribes the selected voice message or audio. Again on the same message, redoes the transcript.
{delete_message} — Deletes the selected messages.
{oldest_message} / {newest_message} — Goes to the oldest / newest message.
{faster} / {slower} — Raises / lowers the speed of audio and videos (1x, 1.25x, 1.5x, 1.75x, 2x). It is saved for the next ones; voice messages have their own speed, and audio files and videos another.
{say_position} — Reads the current audio position.
@ in the field — Opens mentions. Arrows choose, Enter or Tab confirms, Esc closes.
Pinned messages — Enter or Space jumps to the message; Delete unpins it.
Ctrl+V — Pastes text or a file into the message field.
{reaction_1}, {reaction_2}, {reaction_3}, {reaction_4}, {reaction_5}, {reaction_6} — Reacts quickly (or removes your reaction) on the selected message.
{reply} — Replies to the selected message. The message stays selected in the list.
{go_to_replied} — On a reply, goes to the quoted message (also in the Application key menu).
{reaction_menu} — Opens the accessible reaction menu for the selected message.
{edit_message} — Edits the selected message (only your own text messages, within the time limit).
Enter or Space on a video or audio — Plays or pauses it inside the chat.
Enter or Space on a message with a video link (YouTube, TikTok, Instagram, and others) — Plays or pauses the video in the chat itself. Shift+Enter opens the link in the browser. Has to be turned on in Settings, Media category.
{back_5} / {forward_5} — Goes back or forward 5 seconds in the audio or video.
{back_30} / {forward_30} — Goes back or forward 30 seconds in the audio or video.
{volume_up} / {volume_down} — Raises or lowers the volume of the video or audio that is playing.
Application key (or Shift+F10) — Opens options for the chat or the selected message.
Tab in the message list — Goes through the list of links of the selected message, if it has any, and the buttons, such as Open document, Save as and Transcribe. Then it goes to the field. Enter or Space opens the link or presses the button.
Application key on a chat in the list — The first option is Contact info or Group info.
Locked chats — Lock chat, in the chat menu (Applications key) or in Contact info, takes the chat out of the list. It goes to the Locked chats line, at the top of the Chats tab: Enter or Space goes in, Escape goes back.
{message_field} (in messages, on the contact name, or on the chat buttons) — Goes to the message field.
{emojis} — Opens the emoji picker in the chat.
Shift+Tab in messages — Goes to the community, the pinned messages, or the contact or group name.
Enter or Space on the button with the contact or group name — Opens Contact info or Group info (Esc closes).
In Contact info — Name, number and about in one read-only field, one per line (arrows read, Ctrl+C copies) and, with Tab, the option buttons. Enter or Space activates the button; Esc closes.
In Group info — Name and description in one read-only field, the member list, and the Options buttons (edit, add members, leave, and others). Tab / Shift+Tab go to the next / previous one; Enter or Space activates; Enter on a member opens that member's options.
Up arrow on the notice "Only admins can send messages" — Goes back to the messages.
Enter or Space on More options — Opens the chat menu (Esc closes).
{more_options} — Opens More options for the open chat, from anywhere in the chat.
{chat_details} — Opens Contact info or Group info for the open chat.

COMMUNITIES (COMMUNITIES FILTER, IN THE CHATS TAB)
Enter or Space on a community — Opens its announcements, with the list of groups.
{chat_details} or Enter on the community name — Opens Community info; Tab moves through the parts: Information, Groups you are in, Groups to join, Members, and Options.
Enter or Space on Announcements or a group you are in — Opens the chat.
Enter or Space on a group to join — Asks to join (open group: you join; with approval: the request goes to the admins).
Options — Leave the community; for an admin also Invite members, Add existing groups, and edit the name and description.

NEW GROUP AND NEW COMMUNITY (More options on the home screen)
New group — Search and check members with Space; Enter continues; then type the name and Enter creates the group.
New community — Name and description (optional); Enter continues; check groups you admin (optional) and Enter creates it.
Esc — On the first step, cancels; on the second, goes back.

CALLS
{voice_call} — Makes a voice call in the open chat.
{video_call} — Makes a video call in the open chat.
{microphone} — Turns the microphone on or off during the call.
{camera} — Turns the camera on or off during the call.
{anywhere.answer_call} — Answers an incoming call; global shortcut, from any program.
{anywhere.end_call} — Declines the call or ends it; global shortcut, from any program.
{anywhere.call_microphone} — Turns the microphone on or off during the call; global shortcut, from any program.
{anywhere.call_camera} — Turns the camera on or off during the call; global shortcut, from any program.
{raise_hand} — In the group call window, raises or lowers your hand.
{approve} — Anywhere in the call window, approves whoever is selected in Waiting for approval (with no selection, the first person).
{decline_waiting} — The same way, declines. In the list itself, Delete also declines.
{approve_all} — In the call window, approves everyone waiting (until the call is full).
Applications key in the Waiting for approval list — Approve or Decline.
Applications key on a participant — View video (only with video in the call), Mute and Remove (if you are the call admin; also for someone who joined from a browser), Open chat and Block (not for someone who joined from a browser without an account). Enter: in a video call, shows the person's video; in a voice call, opens this menu.
Create call link — Button on the Calls tab: choose voice or video and whether people need approval to join; the link stays at the top of the tab.
Enter or Space on a call link — Joins the call as host. Applications key: Join call, Copy link and Remove from history. {copy_message} copies the link.
Enter or Space on a message with a WhatsApp link — A group invite, call link or channel opens a screen with the details and the Join group, Request to join, Join call or Follow channel button. Shift+Enter opens it in the browser.
More options > Open WhatsApp link — Opens the copied group, call or channel link (or asks you to paste it). Invite links clicked in the browser also reach LiteZapp if you choose LiteZapp to open WhatsApp links.

In the call window, use Tab to move between buttons, Enter to activate, and Esc to decline or cancel.

STATUS (STATUS TAB)
Tab from the tabs — Goes to the New status button; another Tab goes to the list. Search comes before the tabs.
Shift+Tab in the list — Goes back to New status. So does the up arrow on the first line.
Enter or Space on New status — Opens Text, Photo or video, or Voice.
In status voice — Voice message records the microphone. Record system audio opens the same menu as in a chat (Enter, Space, or {computer_audio}; it does not record right away). Arrows choose, Enter confirms, Esc closes and returns to the button. Include my voice starts checked.
Ctrl+V (or drag and drop) — Pastes an image or video in the New status dialog (MP4/3GP up to 90s; JPG/PNG/WebP).
{emojis} — Opens the emoji picker in the status Text or Caption.
Enter / Ctrl+Enter — Posts the status (Shift+Enter inserts a new line in the text).
{status_reply} or Enter (while viewing a status) — Opens the bar to reply to the status.
{status_like} — Repeats the reading of the current status.
{say_position} (text status with a link video playing) — Reads the video time.
{reaction_1} to {reaction_8} or {status_react} (while viewing a status) — Reacts quickly to the status.
{status_viewers} (on My status) — Shows who viewed and reacted.
{status_next} or Page Down / {status_previous} or Page Up (while viewing a status) — Next and previous status.
Esc — Closes the dialog or goes back in Status navigation (every option also has an accessible button).
""", """
GENERAL
{help} — Abre esta lista de atajos.
{settings} — Abre los ajustes de la app.
Ajustes, pestaña Atajos — Cambia, agrega o quita cualquier atajo de esta lista, que siempre muestra los actuales. Tab, flechas, Enter y Esc no cambian.
Atajos globales — Funcionan con otro programa delante. En Ajustes, pestaña Atajos, puedes crear los de mostrar u ocultar LiteZapp, nuevo chat, buscar, ajustes, mensajes no leídos y pausar el audio.
Mostrar LiteZapp: {anywhere.show_window}. Ocultar: {anywhere.hide_window}. Nuevo chat: {anywhere.new_chat}. Buscar: {anywhere.search}. Ajustes: {anywhere.settings}. Mensajes no leídos: {anywhere.say_unread}. Pausar o reanudar el audio: {anywhere.play_pause}.
{new_chat} — Empieza un chat nuevo.
Alt — Abre la barra de menús (Menú, Ajustes y Ayuda).
{account_1} a {account_9} — Va a otra cuenta de WhatsApp, por el número que aparece junto a ella en Cuentas, dentro de Menú. Allí también agregas, nombras y quitas cuentas; todas reciben mensajes al mismo tiempo.
{refresh} — Actualiza los chats (en la pantalla de chats).
Esc — Vuelve a la lista de chats o cancela la acción actual.

CHATS Y MENSAJES
Ctrl+Tab / Ctrl+Shift+Tab — Con el foco en las pestañas, los filtros o la lista, avanza o retrocede de pestaña (Chats, Archivados, Estados, Llamadas y Canales). En ajustes, cambia la categoría.
{tab_1}, {tab_2}, {tab_3}, {tab_4} y {tab_5} — Va directo a la lista de una pestaña, en el mismo orden. {tab_1} abre Chats con el filtro marcado.
{go_to_list} — Va a la lista de la pestaña actual, como la de chats.
{mark_chat} en la lista de chats — Selecciona o desmarca el chat, para actuar sobre varios a la vez. Con alguno seleccionado, Espacio hace lo mismo y Enter lo sigue abriendo.
{mark_all} — Selecciona todos los chats o mensajes de la lista; otra vez, los desmarca.
Shift+flechas, Shift+Inicio y Shift+Fin — En la lista de chats o de mensajes, seleccionan un tramo; volver con Shift desmarca.
Tecla Aplicaciones con chats seleccionados — Archivar, fijar (hasta 3), silenciar, marcar como leídos o no leídos, bloquear, vaciar y eliminar todos. Esc desmarca.
{go_to_messages} — Va al mensaje más reciente del chat abierto.
Pestaña Canales — Enter o Espacio abre el canal como un chat: las publicaciones en la lista, la más nueva abajo. Tecla Aplicaciones en una publicación copia, abre el enlace o reacciona. Más opciones ({more_options}) muestra los datos del canal, las notificaciones y dejar de seguir. La última línea sigue un canal por enlace. F5 actualiza.
Contactos en el chat — Adjuntar, Contacto envía uno o más contactos: Espacio marca, Intro envía. En un mensaje de contacto, tecla Aplicaciones: Enviar mensaje o Añadir.
Mensajes programados — Aparece en el menú Adjuntar solo mientras haya alguno pendiente. De 10 minutos a 14 días de antelación, WhatsApp lo envía aunque la computadora esté apagada; si no, LiteZapp debe estar abierto.
Encuestas — Adjuntar, Encuesta crea una (pregunta, de 2 a 12 opciones y si acepta varias respuestas). En un mensaje de encuesta, tecla Aplicaciones, Abrir encuesta: las flechas recorren las opciones con sus votos, Espacio o Intro vota o quita el voto, y Ver quién votó lista los nombres. Solo cuentan los votos que llegan con LiteZapp abierto.
Filtros (pestaña Chats) — Tab cae en el filtro marcado (Todas, No leídas, Grupos o Comunidades). Las flechas cambian el filtro.
Alt+letra — Activa el botón o va al campo con esa letra subrayada. El lector de pantalla dice la letra en cada control. En los menús, basta la letra.
{search} — Busca chats y contactos (fuera del campo de mensaje). Flecha abajo va a los resultados; flecha arriba en la primera línea vuelve a la búsqueda.
Enter o Espacio en las listas — Abre el chat, la llamada, el canal, el estado, el mensaje o el fijado seleccionado.
Enter en el campo de mensaje — Envía el texto.
Shift+Enter — Inserta una línea nueva en el campo de mensaje.
Enlace en el campo de mensaje — LiteZapp avisa cuando la vista previa está lista, y va junto con el mensaje. El botón Quitar vista previa del enlace, con Tab después del campo, la quita. Para desactivarla: Ajustes, categoría Multimedia.
Shift+Tab en el campo de mensaje — Vuelve a los mensajes, en el que estaba seleccionado. La primera vez, se detiene en la línea que dice cuántos no se han leído; sin no leídos, en el más reciente.
{record_voice} — Empieza la grabación de voz. El botón Enviar entra en el Tab para enviar el audio. Otra vez, termina y envía.
Grabar audio del sistema — Enter, Espacio o {computer_audio} abre el menú (no graba al momento). Las flechas eligen, Enter confirma, Esc cierra y vuelve al botón. Incluir mi voz viene marcada: tu voz entra también. Desmarcada, queda solo el sonido del computador.
Espacio — Pausa o reanuda la grabación de voz.
{mark_message} — Marca o desmarca el mensaje seleccionado. Con alguno marcado o en el modo de selección, Espacio hace lo mismo.
{forward} — Reenvía los mensajes seleccionados.
{transcribe} — Transcribe el mensaje de voz o el audio seleccionado. De nuevo en el mismo mensaje, rehace la transcripción.
{delete_message} — Elimina los mensajes seleccionados.
{oldest_message} / {newest_message} — Va al mensaje más antiguo / más reciente.
{faster} / {slower} — Aumenta / reduce la velocidad de los audios y videos (1x, 1,25x, 1,5x, 1,75x, 2x). Queda guardada para los siguientes; la voz tiene la suya, y los archivos de audio y videos, otra.
{say_position} — Lee la posición actual del audio.
@ en el campo — Abre las menciones. Las flechas eligen, Enter o Tab confirma, Esc cierra.
Mensajes fijados — Enter o Espacio va hasta el mensaje; Supr lo desfija.
Ctrl+V — Pega texto o un archivo en el campo de mensaje.
{reaction_1}, {reaction_2}, {reaction_3}, {reaction_4}, {reaction_5}, {reaction_6} — Reacciona rápido (o quita tu reacción) en el mensaje seleccionado.
{reply} — Responde el mensaje seleccionado. El mensaje sigue seleccionado en la lista.
{go_to_replied} — En una respuesta, va al mensaje respondido (también en la tecla Aplicación).
{reaction_menu} — Abre el menú accesible de reacciones del mensaje seleccionado.
{edit_message} — Edita el mensaje seleccionado (solo los tuyos de texto, dentro del plazo).
Enter o Espacio en un video o audio — Reproduce o pausa dentro del chat.
Enter o Espacio en un mensaje con enlace de video (YouTube, TikTok, Instagram y otros) — Reproduce o pausa el video en el propio chat. Shift+Enter abre el enlace en el navegador. Hay que activarlo en Ajustes, categoría Multimedia.
{back_5} / {forward_5} — Retrocede o avanza 5 segundos en el audio o video.
{back_30} / {forward_30} — Retrocede o avanza 30 segundos en el audio o video.
{volume_up} / {volume_down} — Sube o baja el volumen del video o del audio en reproducción.
Tecla Aplicación (o Shift+F10) — Abre las opciones del chat o del mensaje seleccionado.
Tab en la lista de mensajes — Pasa por la lista de enlaces del mensaje seleccionado, si tiene alguno, y por los botones, como Abrir documento, Guardar como y Transcribir. Después va al campo. Enter o Espacio abre el enlace o acciona el botón.
Tecla Aplicación en un chat de la lista — La primera opción es Datos del contacto o Datos del grupo.
Chats bloqueados — Bloquear chat, en el menú del chat (tecla Aplicación) o en Datos del contacto, saca el chat de la lista. Queda en la línea Chats bloqueados, arriba de la pestaña Chats: Enter o Espacio entra, Esc vuelve.
{message_field} (en los mensajes, en el nombre del contacto o en los botones del chat) — Va al campo de mensaje.
{emojis} — Abre el selector de emojis en el chat.
Shift+Tab en los mensajes — Va a la comunidad, los fijados o el nombre del contacto o del grupo.
Enter o Espacio en el botón con el nombre del contacto o del grupo — Abre Datos del contacto o Datos del grupo (Esc cierra).
En Datos del contacto — Nombre, número e info en un campo de solo lectura, uno por línea (las flechas leen, Ctrl+C copia) y, con Tab, los botones de opciones. Enter o Espacio activa el botón; Esc cierra.
En Datos del grupo — Nombre y descripción en un campo de solo lectura, la lista de miembros y los botones de Opciones (editar, añadir miembros, salir y otras). Tab / Shift+Tab pasan al siguiente / anterior; Enter o Espacio activa; Enter en un miembro abre sus opciones.
Flecha arriba en el aviso "Solo los admins pueden enviar mensajes" — Vuelve a los mensajes.
Enter o Espacio en Más opciones — Abre el menú del chat (Esc cierra).
{more_options} — Abre Más opciones del chat abierto, desde cualquier punto del chat.
{chat_details} — Abre Datos del contacto o Datos del grupo del chat abierto.

COMUNIDADES (FILTRO COMUNIDADES, EN LA PESTAÑA CHATS)
Enter o Espacio en una comunidad — Abre sus avisos, con la lista de los grupos.
{chat_details} o Enter en el nombre de la comunidad — Abre Datos de la comunidad; Tab pasa por las partes: Información, Grupos en los que participas, Grupos para unirte, Miembros y Opciones.
Enter o Espacio en Avisos o en un grupo en el que participas — Abre el chat.
Enter o Espacio en un grupo para unirte — Pide entrar (grupo abierto: entras; con aprobación: la solicitud va a los admins).
Opciones — Salir de la comunidad; para un admin también Invitar miembros, Añadir grupos existentes y editar nombre y descripción.

NUEVO GRUPO Y NUEVA COMUNIDAD (Más opciones de la pantalla inicial)
Nuevo grupo — Busca y marca los miembros con Espacio; Enter sigue; luego escribe el nombre y Enter crea el grupo.
Nueva comunidad — Nombre y descripción (opcional); Enter sigue; marca los grupos de los que eres admin (opcional) y Enter la crea.
Esc — En el primer paso cancela; en el segundo vuelve al anterior.

LLAMADAS
{voice_call} — Hace una llamada de voz en el chat abierto.
{video_call} — Hace una llamada de video en el chat abierto.
{microphone} — Activa o desactiva el micrófono durante la llamada.
{camera} — Activa o desactiva la cámara durante la llamada.
{anywhere.answer_call} — Contesta una llamada entrante; atajo global, desde cualquier programa.
{anywhere.end_call} — Rechaza la llamada o la cuelga; atajo global, desde cualquier programa.
{anywhere.call_microphone} — Activa o desactiva el micrófono durante la llamada; atajo global, desde cualquier programa.
{anywhere.call_camera} — Activa o desactiva la cámara durante la llamada; atajo global, desde cualquier programa.
{raise_hand} — En la ventana de la llamada grupal, levanta o baja tu mano.
{approve} — En cualquier parte de la ventana de la llamada, aprueba a quien está seleccionado en Esperando aprobación (sin selección, la primera persona).
{decline_waiting} — Del mismo modo, rechaza. En la propia lista, Supr también rechaza.
{approve_all} — En la ventana de la llamada, aprueba a todos los que esperan (hasta que la llamada se llene).
Aplicaciones en la lista Esperando aprobación — Aprobar o Rechazar.
Aplicaciones en un participante — Ver video (solo con video en la llamada), Silenciar y Quitar (si administras la llamada; también para quien entró desde el navegador), Abrir chat y Bloquear (no para quien entró desde el navegador, sin cuenta). Enter: en la videollamada, muestra el video de la persona; en la de voz, abre este menú.
Crear enlace de llamada — Botón de la pestaña Llamadas: elige voz o video y si hay que aprobar a quien entra; el enlace queda arriba en la pestaña.
Enter o Espacio en un enlace de llamada — Entra en la llamada como anfitrión. Aplicaciones: Entrar en la llamada, Copiar enlace y Quitar del registro. {copy_message} copia el enlace.
Enter o Espacio en un mensaje con enlace de WhatsApp — Una invitación a grupo, enlace de llamada o canal abre una pantalla con los detalles y el botón Unirse al grupo, Solicitar unirse, Entrar en la llamada o Seguir canal. Shift+Enter lo abre en el navegador.
Más opciones > Abrir enlace de WhatsApp — Abre el enlace de grupo, llamada o canal copiado (o pide pegarlo). Los enlaces de invitación pulsados en el navegador también llegan a LiteZapp si eliges LiteZapp para abrir enlaces de WhatsApp.

En la ventana de llamada, usa Tab para cambiar de botón, Enter para activar y Esc para rechazar o cancelar.

ESTADOS (PESTAÑA ESTADOS)
Tab desde las pestañas — Va al botón Nuevo estado; otro Tab va a la lista. La búsqueda queda antes de las pestañas.
Shift+Tab en la lista — Vuelve a Nuevo estado. La flecha arriba en la primera línea también.
Enter o Espacio en Nuevo estado — Abre Texto, Foto o video, o Voz.
En la voz del estado — Mensaje de voz graba el micrófono. Grabar audio del sistema abre el mismo menú del chat (Enter, Espacio o {computer_audio}; no graba al momento). Las flechas eligen, Enter confirma, Esc cierra y vuelve al botón. Incluir mi voz viene marcada.
Ctrl+V (o arrastrar y soltar) — Pega imagen o video en el diálogo Nuevo estado (MP4/3GP hasta 90 s; JPG/PNG/WebP).
{emojis} — Abre el selector de emojis en el Texto del estado o en la Leyenda.
Enter / Ctrl+Enter — Publica el estado (Shift+Enter inserta una línea nueva en el texto).
{status_reply} o Enter (al ver un estado) — Abre la barra para responder al estado.
{status_like} — Repite la lectura del estado actual.
{say_position} (estado de texto con video de enlace reproduciéndose) — Lee el tiempo del video.
{reaction_1} a {reaction_8} o {status_react} (al ver un estado) — Reacciona rápido al estado.
{status_viewers} (en Mi estado) — Muestra quién lo vio y reaccionó.
{status_next} o Av Pág / {status_previous} o Re Pág (al ver un estado) — Estado siguiente y estado anterior.
Esc — Cierra el diálogo o vuelve en la navegación de Estados (todas las opciones también tienen botones accesibles).
""")

proc textoAtalhosTela(): string =
  ## O controle EDIT do Windows só quebra linha com \r\n; o texto acima usa só \n.
  result = withShortcuts(textoAtalhos()).replace("\r\n", "\n").replace("\n", "\r\n")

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
