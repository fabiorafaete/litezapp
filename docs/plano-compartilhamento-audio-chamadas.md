# Plano: compartilhar áudio e janela nas chamadas

## Objetivo

Nas chamadas de voz e vídeo, permitir enviar o áudio do microfone junto com o áudio de um aplicativo escolhido. Em chamadas de vídeo, permitir também transmitir uma janela. O usuário decide se o áudio do leitor de tela entra no compartilhamento.

## Referência de interface

- Na janela da chamada, adicionar **Compartilhar áudio da área de trabalho…**.
- Abrir um diálogo acessível com fonte de áudio, opção **Incluir áudio do NVDA**, volume do compartilhamento e botões **OK** e **Cancelar**.
- Oferecer uma lista de aplicativos/janelas disponíveis e permitir parar ou trocar a fonte durante a chamada.
- Em chamadas de vídeo, incluir a seleção da janela cuja imagem será transmitida. Em chamadas de voz, compartilhar somente áudio.
- Usar controles nomeados, ordem de tabulação lógica, atalhos e anúncios de estado por `falar()`.

## Plano de implementação

### 1. Prova de viabilidade — em andamento

- [x] Mapear `utils/audio.nim`: já usa miniaudio/WASAPI para o microfone.
- [x] ~~Usar o loopback por processo do miniaudio.~~ Testado: o miniaudio 0.11.25 incluído só ativa `VAD\Process_Loopback` pelo caminho UWP; em build Desktop falha com "Failed to retrieve IMMDevice". A captura foi feita à parte em `utils/loopback_processo.c` (WASAPI + `ActivateAudioInterfaceAsync` carregado de `mmdevapi.dll`), sem alterar o `miniaudio.h`.
- [x] Criar e compilar uma captura PCM contínua em memória (s16 estéreo 48 kHz, fila circular de 3 s por slot: 0 = aplicativo, 1 = leitor de tela), sem arquivo. Prova: `tests/test_captura_compartilhada.nim`.
  - Processo tocando WAV: capturado (pico ~11.000). Processo mudo, ao mesmo tempo: pico 1 (isolamento ok).
  - Fonte que fecha durante a captura: detectada (`fonteCompartilhadaFechou`). PID já encerrado: recusado (0x80070490).
- [x] Ponte do PCM até a ligação (feita em `updater/patchchamadas.nim`, marca `chamadaV24`; `wppconnect-server/src/lzChamadas.ts` é a cópia formatada):
  - Nim → Node: `POST call-share-audio` com blocos de ~50 ms de PCM s16 mono 48 kHz (`capturaprocesso.lerBlocoMisturado`, que já soma aplicativo + leitor de tela com volume). A rota não toca na página: só enche uma fila de no máximo 0,5 s.
  - Node → página: `page.exposeFunction('lzPuxarAudio')`, puxado a cada 40 ms. Sem porta nova e sem a página do WhatsApp acessar a rede local.
  - Página: com `audio.misturar` (enviado em call-offer/call-accept quando o Windows suporta e `COMPARTILHAR_AUDIO_NA_CHAMADA` é true), o `getUserMedia` interceptado devolve microfone + compartilhado num `AudioContext`. Sem áudio compartilhado só o microfone passa; qualquer falha devolve o stream original.
  - Testado num Chrome 158 com microfone falso: o tom compartilhado chega na trilha mista; o mudo da trilha do microfone não cala o compartilhado; parar a trilha mista solta o microfone; o fim da ligação fecha o `AudioContext`.
  - Limitação: a mistura é preparada ao ligar/atender. Uma ligação iniciada antes desta versão do servidor não recebe o áudio (a resposta traz `ouvindo: false`).
- [ ] Testar numa ligação real se o WhatsApp Web aceita a trilha mista (`tests/test_enviar_audio_chamada.nim <aplicativo.exe> 30`) e se o outro lado ouve o aplicativo e o microfone. Verificar também se o mudo do WhatsApp (`W.call.setMute`) cala o compartilhado junto.
- [ ] Testar se é possível incluir/excluir o NVDA sem capturar a conversa recebida e sem eco (o áudio recebido sai pelo processo do Chrome, que não é capturado).
- [ ] Verificar como o WhatsApp Web aceita a captura de uma janela e a troca da trilha de vídeo durante uma chamada (o `getDisplayMedia` abre o seletor do Chrome, que não é acessível).

**Compatibilidade:** loopback por processo exige Windows build 20348 ou posterior, ou seja, Windows 11 (o Windows 10 22H2 é build 19045). Em versões anteriores a opção deve ficar indisponível, com a explicação lida pelo leitor de tela. Capturar o áudio de um processo inclui sua árvore de processos; o leitor de tela é uma fonte separada (PID do `nvda.exe`); sintetizadores que tocam fora desse processo ainda precisam ser testados.

### 2. Modelo de compartilhamento

- Manter microfone e áudio do aplicativo como fontes separadas, com volume e mudo independentes.
- Capturar apenas a fonte escolhida; não gravar áudio em arquivo.
- Deixar **Incluir áudio do NVDA** desmarcado por padrão. Se o Windows não permitir separar essa fonte, explicar a limitação antes de iniciar.
- Se uma janela ou aplicativo fechar, avisar e manter a chamada ativa.

### 3. Interface e integração

- Adicionar o diálogo de compartilhamento à janela de chamada em `ui/janelachamada.nim`.
- Representar fonte, volume e estado de compartilhamento no modelo de chamada em `core/chamadas.nim`.
- Integrar captura e mistura com o fluxo existente de microfone no servidor, sem alterar a lógica de sinalização da chamada.
- Na chamada de vídeo, iniciar/encerrar a transmissão da janela; na de voz, não transmitir imagem.
- Parar e liberar todos os capturadores ao descompartilhar, encerrar a ligação, perder a sessão ou fechar a janela escolhida.

### 4. Verificação

- Testar chamadas de voz e vídeo, seleção/troca/fechamento de fonte, volume e mudo independente do microfone.
- Validar NVDA incluído e excluído, teclado e anúncios de estado com leitor de tela.
- Verificar que o áudio remoto não volta para a chamada, que não há gravação local e que falhas de captura não derrubam a ligação.
- Registrar versões e limitações do Windows/Chrome caso a captura por aplicativo dependa delas.

## Critério para avançar

Só implementar o diálogo final depois de a prova de viabilidade confirmar captura da fonte selecionada, mistura com o microfone e controle confiável sobre o áudio do leitor de tela.
