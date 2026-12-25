## [Não lançado]

### Adicionado

- **Manual do LiteZapp**, em **Ajuda > Manual**: o passo a passo de cada recurso, separado por assunto, com busca.
- **`Ctrl+S` salva o arquivo** da mensagem selecionada: foto, vídeo, áudio, mensagem de voz ou documento.
- **`Alt+Enter` abre o texto e os dados** da mensagem selecionada numa janela só, mesmo quando ela tem link ou é uma mídia com legenda. O texto vem primeiro, para ler linha por linha e copiar um trecho, e com `Tab` vêm a hora, a entrega, as menções e as reações. No menu da tecla Aplicação, **Ler texto completo** e **Dados da mensagem** viraram **Texto e dados da mensagem**.
- Na guia Ligações, a tecla Delete remove a ligação selecionada do LiteZapp, depois de confirmar, e Ctrl+Shift+Delete limpa todo o registro de ligações do LiteZapp, de qualquer lugar da tela. O botão Criar link de chamada ganhou o atalho Alt+K. No celular as ligações continuam, e a sincronização com o WhatsApp traz o registro de volta, como antes.
- As ligações de duas pessoas feitas ou recebidas no LiteZapp entram no registro de ligações do WhatsApp, no mesmo formato do celular, e aparecem no celular e nos outros aparelhos.
- **Muse (assistente do WhatsApp)** quando habilitado na sua conta: aparece na busca de conversas, recebe mensagens e links completos, e mostra o botão **Começar** na mensagem oficial do WhatsApp que anuncia o recurso.
- **Contar não lidas por mensagens ou por conversas**, em **Configurações > Geral**. Por conversas, 10 mensagens de um grupo contam como uma. Vale para o título da janela, o ícone da bandeja e o atalho global que diz as não lidas.
- **Atalhos para apagar, limpar e sair**. Na lista de conversas, `Delete` apaga a conversa selecionada e `Shift+Delete` limpa as mensagens dela; com várias selecionadas, valem para todas. Dentro da conversa, `Shift+Delete` limpa a conversa aberta. `Alt+S` sai do grupo ou da comunidade, ou deixa de seguir o canal, na lista ou com a conversa aberta. Onde não há do que sair, a tecla faz o de sempre. Tudo pergunta antes, e as teclas podem ser trocadas em **Configurações > Atalhos**.
- **`Alt+M` abre Mais opções da tela inicial**, de qualquer ponto fora da conversa: novo grupo, nova comunidade, mensagens favoritas e as demais. Dentro da conversa, continua abrindo as opções dela. Para a barra de menus, solte o `Alt` e depois pressione `M`.
- **PIN para as conversas trancadas**, em **Configurações > Geral > PIN e ocultação**. O PIN vale neste computador e vem com uma chave de recuperação, para o caso de você esquecer. Dá para ocultar a linha **Conversas trancadas** e abrir digitando o PIN ou um código secreto na pesquisa de conversas. A tela mostra bolinhas no lugar do PIN, e o leitor de tela fala os números. Elas se fecham ao minimizar, ao ir para a bandeja, ao trocar de guia, depois de um tempo sem uso ou na hora, com `Ctrl+Shift+K`.
- **`Ctrl+Backspace` apaga a última palavra** antes do cursor, no campo de mensagem e em qualquer outro campo de texto. `Ctrl+Z` traz de volta.

### Alterado

- **Ajuda de atalhos (`F1`)** mais rápida de ler: uma linha curta para cada atalho, separada por assunto. Os comandos sem atalho não aparecem mais.
- **Menos paradas no `Tab`** depois das mensagens: saíram a lista de links e os botões que repetiam o `Enter` ou um atalho. **Salvar** e **Transcrever** não são mais botões: ficam na tecla Aplicação, no `Ctrl+S` e no `Ctrl+T`. `Shift+Tab` no campo de escrever vai direto para as mensagens. Numa foto, vídeo ou áudio com link na legenda, o link abre pelo botão **Abrir link**.
- **Incluir minha voz**, no menu **Gravar áudio do sistema**, agora é uma caixa de seleção: `Espaço` ou `Enter` marca ou desmarca, e o menu continua aberto para você escolher o que gravar.
- **Levantar ou abaixar a mão** numa chamada em grupo agora é `Ctrl+H`, em vez de `Alt+H`.
- **Os botões da chamada dizem o seu atalho**, como **Encerrar (Alt+Shift+R)** e **Microfone ativado (Ctrl+D)**. Se você trocar um atalho nas Configurações, o botão mostra o novo.

### Corrigido

- **Som do computador com qualidade**: ao gravar só alguns programas, o som saía abafado e com chiado, como se estivesse muito comprimido. Agora ele é gravado sem perda na captura e enviado com quatro vezes mais qualidade, também ao gravar todo o áudio do sistema. O arquivo fica maior, com cerca de 2 MB por minuto.
- **Encaminhar áudio, foto, vídeo ou documento** de outra pessoa mandava antes uma mensagem só com o nome dela. Agora vai só o arquivo, como no celular. E, quando o LiteZapp não tem mais os dados do arquivo, ele avisa que não dá para encaminhar, em vez de mandar o texto "Mensagem de voz" ou "Imagem" no lugar.
- **Conversas arquivadas**: uma conversa arquivada no celular podia aparecer entre as outras no LiteZapp, principalmente na primeira sincronização, ou voltar ao estado antigo depois. Agora ela fica em **Arquivadas**, e arquivar ou desarquivar no celular vale também aqui.
- **Arquivar e desarquivar** no LiteZapp agora vale também no celular e nos outros aparelhos. Antes, a mudança ficava só no LiteZapp.
- **Conversas silenciadas**: uma conversa silenciada no celular podia avisar e entrar na contagem de não lidas, principalmente um grupo ainda sem mensagens no LiteZapp ou logo ao abrir o programa.
- **Mostrar notificação ao receber mensagem** desmarcada: o leitor de tela ainda falava as mensagens com outro programa na frente. Agora só toca o som, que se desliga em **Sons do programa**.
- **Status repetido**: quando alguém publicava um vídeo ou uma foto, às vezes aparecia mais um Status logo depois, que repetia o anterior ou dizia que não foi possível baixar a mídia. Era a cópia em alta qualidade que o WhatsApp manda junto. Agora ela não aparece, como no celular.
- Abrir uma conversa logo ao iniciar o LiteZapp, enquanto ele ainda conecta ou sincroniza, travava a janela por cerca de dois segundos. Agora a conversa abre na hora com as mensagens guardadas no computador, e as novas chegam em seguida, como antes.
- Apagar uma conversa no LiteZapp agora apaga também no celular e nos outros aparelhos, inclusive na opção de apagar todas. Uma conversa apagada, ou um grupo de que você saiu e apagou, não volta mais para a lista sozinho. Ela só reaparece com uma mensagem nova, e o grupo, quando você entrar nele de novo.
- Conectar pelo número de telefone voltou a funcionar. Antes aparecia "Não foi possível gerar o código: info query returned status 400: bad-request". O número pode ser digitado com ou sem +55, com 00, com ou sem o 0 antes do DDD, e de qualquer país.
- **Letras dos botões da chamada**: nenhum botão da janela da chamada usa mais `Alt+A` ou `Alt+R`, que lembravam atender e encerrar.
- **Seleção sem querer**: ao voltar para as mensagens com `Shift+Tab` e usar uma seta antes de soltar o `Shift`, a lista começava a selecionar mensagens. Agora ela só anda. E `Shift+setas` marca uma mensagem por vez, sem marcar também aquela em que você estava.
- **Arquivo de áudio enviado** agora vai completo, com a duração e o formato, como o WhatsApp oficial manda. Um `.ogg` em estéreo, que o iPhone não tocava, é convertido para `.m4a` só para o envio, sem perder o estéreo. A gravação do som do computador também, e por isso chega como arquivo de áudio, e não como mensagem de voz. O seu arquivo não muda. Acima de 30 minutos, vai como está.
- **Documento que virava `.bin`**: foto, vídeo ou áudio mandado como documento chegava com o final do nome trocado. Agora chega com o tipo certo, e o documento que você recebe fica guardado com o final do nome original. Encaminhar um documento antigo também corrige o tipo dele. Um áudio antigo seu, que não chegava ou não tocava ao ser encaminhado, é enviado de novo como arquivo, sem a marca de encaminhado.
- **Foto e vídeo enviados** vão com o tamanho e uma miniatura, e o vídeo também com a duração, como no WhatsApp oficial.
- **Duração dos áudios recebidos**: quando quem enviou não manda a duração de um MP3 ou de outro áudio, o LiteZapp lê do próprio arquivo, assim que ele está no computador, e fala na conversa.
