# meowcaller local do LiteZapp

Histórico das mudanças. Onde fica cada coisa, como atualizar e como compilar: `README_LITEZAPP_DLL.md`.
Desde o item 27 várias funções citadas abaixo estão em arquivos `litezapp_*.go`.

Usado via `replace` em `goneonize/go.mod`. Base: upstream `59cb690` (13/12/2026), que traz a migração de relay da
chamada em grupo (`1714317`), o rekey para quem entra (`834a980`) e o aceite de convite em vídeo (`927f452`).
Sem essas três, quem é adicionado a uma ligação fica só em "conectando".

0. Imports: `github.com/polymorfa/hypermeow` trocado por `go.mau.fi/whatsmeow` em todos os .go
   (o goneonize usa o whatsmeow, via `whatsmeow-lz`). `go.mod`/`go.sum` (raiz e `audio/malgo`) são os do LiteZapp,
   e `audio/malgo/malgo.go` tem o `micMaxBacklog` (descarta o atraso do microfone acumulado enquanto tocava).

Mudanças marcadas com "LiteZapp":

1. `livecall.go`: `Call.SetSendWhileMuted` (campo `sendWhileMuted`) e `sendsPlayerAudio`.
   `engine_media.go`, laço de envio: usa `call.sendsPlayerAudio()` no lugar de `!call.IsMuted()`.
   Com o som do PC compartilhado (`goneonize/litezapp_somdopc.go`), o mudo zera só o microfone dentro da fonte
   e o som do PC continua indo. Desligado por padrão: sem compartilhamento, o mudo envia silêncio como antes.

2. `livecall.go`: `Call.OnParticipantMute` (campo `onParticipantMute`, `onParticipantMuteFn`).
   `engine.go`, tratamento do `mute_v2`: além do `OnMuteState`, repassa quem mudou (atributo `from` do `<call>`),
   para a lista de participantes da chamada em grupo mostrar "Silenciado" por pessoa.

Ao atualizar o meowcaller: reaplique as partes marcadas com "LiteZapp".

3. `engine.go`, `onCallAck`, e `engine_group_control.go` (`answerPendingAckRekey`, `answerAckRekey`, `ownLID`):
   responde ao `rekey="1"` que vem no `group_info` do ACK do convite (`Call.AddParticipant`). O servidor escolhe
   este aparelho para distribuir a chave de mídia da transação; o upstream só respondia em `group_update` e na
   entrada por link, então, depois de adicionar alguém, ninguém recebia a chave e ninguém ouvia ninguém.
   Sem aparelho remoto com PID no ACK, a resposta espera uma atualização da MESMA transação que os traga
   (transação mais nova descarta). Campos `ackRekeyTxID` (engineCall), `ackRekeyHook` e `testOwnLID` (engine,
   só testes). Testes: `litezapp_ack_rekey_test.go`.

4. `engine_group_control.go`, `applyGroupUpdate`: uma transação nova (convite, saída) traz os aparelhos ainda
   conectados SEM o PID. Eles mantêm o PID do roster confirmado (`fillMissingGroupPIDs` com o roster anterior);
   sem isso quem já estava na ligação virava "inativo" e o áudio dele era descartado (o 3º participante mudo).
   Teste: `TestNewTransactionWithoutPIDsKeepsConnectedDevicesPIDs`.

5. Reconexão no padrão do WhatsApp (`litezapp_reconnect.go`, `Call.OnReconnecting`, campo `onReconnecting` em
   `livecall.go`, `relayLink.isClosed` em `engine_group_relay.go`). `engine_media.go`, `runMedia`: contexto próprio
   (`stopLoop`), os laços de envio/keepalive/SRTCP não terminam mais num erro de envio, e o laço de recepção espera
   a reconexão (`reconnector.waitForReconnect`) em vez de sair. Sem pacote do relay por 6 s (ou canal caído),
   redisca o MESMO relay com as mesmas credenciais (`migrateGroupRelay`), mantendo fluxos, chaves e sequências,
   por até 30 s; só então encerra como antes. Testes: `litezapp_reconnect_test.go`.

6. Ligação recebida sem áudio de quem ligou (`litezapp_inbound_relay.go`, `startInboundRelayFallback`; chamada em
   `engine_media.go` depois do `startRelayReconnector`, e `reconnector.observePeerRTP()` no 1º RTP). A recebida 1:1
   aloca no relay FNA da oferta; se em 4 s após atender nenhum RTP chega, tenta os outros relays da oferta (allocate
   novo para cada, `groupRelayAllocateState.replaceDirect`), mantendo fluxos e chaves. `engine.go`, `onOffer`:
   `logRelayEndpoints` registra os relays oferecidos. Teste: `TestFallbackEndpointsOrderAndDedup`.

7. Ligação recebida mais rápida e convite com LIDs.
   - `engine.go`, `getMediaRelayEndpoint`: a regra "FNA primeiro" da recebida vale só para alocação de grupo
     (`relayData.group`, marcado em `groupRelayData`). A 1:1 recebida começa no relay Meta da oferta (onde a mídia de
     quem ligou chegou nos logs); o fallback (item 6, agora em 2,5 s) tenta o FNA por último.
   - `engine_group_api.go`, `groupInviteRoster`: aparelhos e criador do convite sempre por LID (`litezapp_invite.go`,
     `deviceOnLID`, `creatorOnLID`), e `logInviteRoster` registra o convite. `engine_group_control.go`: o log
     "group rekey received" traz quem distribuiu a chave.
   Arquivos LiteZapp: `litezapp_reconnect.go` (reconexão), `litezapp_inbound_relay.go` (relay da recebida),
   `litezapp_invite.go` (convite). Testes em `litezapp_reconnect_test.go` e `litezapp_ack_rekey_test.go`.

8. Ciclo de vida por participante e mixer (`litezapp_participants.go`, `litezapp_mixer.go`).
   - `engine.go`: `CallTerminate` passa por `onTerminateEvent`. Na chamada em grupo, o `<terminate>` de um participante
     (convidado que recusou/não atendeu, ou quem saiu) não encerra a chamada enquanto houver outro conectado.
   - Upgrade 1:1→grupo que não se formou (sem chave de grupo) e recebe `group_call_ended` do servidor volta a ser a
     ligação direta com a primeira pessoa (`directFrom`, roster só com ela).
   - Convite usa o aparelho que atendeu (`preacceptDevices`, `answeringDevice`), não o último que pré-aceitou.
   - `group_audio_mixer.go`: limitador suave (joelho 0,9) no lugar do corte seco; até 0,9 o sinal é idêntico.

9. Pacote de grupo com subtipo novo e chamada em andamento após sair.
   - `relay/group_forwarding.go`: subtipo desconhecido usa cabeçalho de 4 + 2*subtipo bytes (regra dos conhecidos 2/4/7)
     se cair num RTP v2. Com a B voltando pelo celular, todo pacote era descartado e ninguém era ouvido.
     `engine_media.go`: o aviso de pacote inválido mostra o cabeçalho e repete a cada 500.
   - `litezapp_joinable.go`: ao sair (`hangup`, recusa ou queda) de uma chamada em grupo com gente conectada, ela fica
     "joinable"; segue o roster que o servidor continua mandando e sai com `group_call_ended` ou ninguém conectado.
     `Client.OnJoinableCall`, `JoinableCalls`, `RejoinCall` (preaccept de grupo; `Answer` manda o accept).
     Ganchos: `finishCall` (`leftGroupCall`), `applyGroupUpdate` (chamada desconhecida), `onTerminateEvent`, `onGroupOffer`.

10. Diagnóstico e limpeza.
    - `engine_group_control.go`: "group update installed" lista aparelho, estado e PID. `engine_media.go`
      (`logGroupAllocate` em `litezapp_invite.go`): cada alocação de grupo enviada ao relay, com os PIDs assinados.
    - `litezapp_participants.go`: `<terminate>` repetido de chamada já encerrada vira só log de debug.

11. Assinaturas do grupo e estatística de entrada.
    - `engine_group_relay.go` (`ApplyWithSubscriptions`): a alocação de grupo é reenviada também quando o conjunto de
      PIDs conectados muda sob a mesma transação de relay (`samePIDSet` em `litezapp_invite.go`). Antes, quem saía e
      voltava continuava fora das assinaturas de envio/recebimento.
    - `litezapp_inbound_stats.go`: 1º pacote de cada SSRC (via SFU ou ponte 1:1), resumo a cada 10 s e tipos STUN
      recebidos do relay; `logGroupAllocate` mostra self PID, participant UUID e token do relay.

12. Relay da chamada em grupo escolhido como na referência whatsapp-rust (`selectGroupRelayEndpoint`,
    `groupRelayMigrationTarget`, `litezapp_reconnect.go` / `engine_group_relay.go`). Todos os participantes escolhem o
    mesmo relay da lista do grupo: nunca FNA, só endpoint com token, porta 3480 primeiro, senão o primeiro utilizável.
    A chamada muda de relay quando o escolhido tem outro endereço, mesmo que o atual ainda esteja na lista (antes ficava
    no relay da 1:1 e quem entrava ia para outro). Reentrada/convite não vão mais para o relay FNA (log 17:29: zero
    pacotes no FNA). Removida a reconexão forçada da versão 17:22. O log do "group update installed" lista os relays.

13. Desempenho (`litezapp_logthrottle.go`, `group_media_receive.go`, `session.go`, `group_audio_mixer.go`,
    `litezapp_inbound_stats.go`). Logs por pacote (participante inativo, falha de autenticação, WARP MI) saem no 1º e
    depois 1 a cada 200, com contagem. O mixer guarda a ordem dos participantes já ordenada (sem alocar e ordenar a
    cada 10 ms) e descarta amostras antigas no próprio buffer. A estatística de entrada não chama time.Now por
    pacote e perdeu os campos sem uso.

14. Contenção de panics e estabilidade de migração/binding (`engine_media.go`, `engine_group_relay.go`,
    `litezapp_reconnect.go`).
    - `C2`: `recoverMediaPanic` com `debug.Stack()` e `stopLoop()` em `maybeStartMedia`, `runMedia`, todas as
      goroutines auxiliares de mídia e `startRelayReconnector` (além de `conterPanico` em todos os exports C de
      `goneonize/litezapp_chamadas.go` e `litezapp_somdopc.go`), evitando derrubar o processo Nim ou o foco do NVDA.
    - `Q3`: `relayLink.moveMu` serializa chamadas concorrentes a `migrateGroupRelay` (keep-alive, reconector e
      fallback) e confere `link.isClosed()` sob o lock antes de discar.
    - `Q4`: falha em `migrateGroupRelay` no keep-alive não fecha mais o canal nem encerra `runMedia`; registra aviso
      e aguarda 5 s (`proximaMigracao`), mantendo o link atual e o `relayReconnector` vivos.
    - `Q5`: erro transitório de envio em `SendBindingSuccess` registra `log.Debug` e continua o laço de recepção.

15. Áudio em C lock-free, PLC, mixer sem alocação e aviso de codec (`audio/malgo/*`, `audio_playout.go`,
    `group_audio_mixer.go`, `livecall.go`, `engine.go`, `goneonize/litezapp_chamadas.go`, `goneonize/litezapp_logchamada.go`).
    - `C1`, `Q7`, `G1`, `Q2`, `Q6c`: `audio/malgo` usa callbacks em C puro (`lz_audio.c`) sobre anel SPSC sem lock
      (`lz_anel.h`), 1 único contexto `miniaudio` por chamada (`Dispositivos`, período de 10 ms, perfil de baixa
      latência e prioridade `realtime`), fechamento protegido por `RWMutex` (`io.ErrClosedPipe`), cancelamento
      imediato do microfone (`done` + `SetEvent`) e teto de atraso de 240 ms encolhendo para 120 ms no trecho de
      menor energia com rampa de 5 ms (80 amostras). Testes: `audio/malgo/malgo_test.go`.
    - `G2`: `audio_playout.go` (`Push`) oculta perda isolada de 1 quadro (`2*FrameSamples <= delta < 3*FrameSamples`)
      repetindo o último quadro atenuado em 50% (`v * 0.5`), sem acrescentar atraso.
    - `Q6b`: `goneonize/litezapp_chamadas.go` (`CallAnswer`) chama `mc.call.Answer()` antes de `mc.attachAudio()`, paralelizando
      o handshake DTLS do relay com a abertura do WASAPI na thread MTA.
    - `G3`: `goneonize/litezapp_chamadas.go` filtra quadros de vídeo em grupo por `videoSSRC` (`OnParticipantVideoFrame`),
      fixando no 1º participante que enviar IDR e trocando no próximo IDR via `CallMostrarVideoDe`.
    - `G4`: `group_audio_mixer.go` (`MixChunk`) reutiliza `m.mixBuf` (`clear(m.mixBuf)`) em vez de alocar a cada 10 ms.
    - `QL1`: `engine.go` (`applyVoipSettingsCodec`) e `livecall.go` (`Call.OnUnsupportedCodec`) registram aviso e
      notificam a UI acessível (`codec_warn`) quando `use_mlow_codec_v1=false`.
    - `QL3` e `QL6`: `zerolog.TimeFieldFormat = time.RFC3339Nano` em `litezapp_logchamada.go` e
      `debug.SetMemoryLimit(384 << 20)` em `goneonize/litezapp_chamadas.go`.

16. Reordenação leve por `SequenceNumber`, pré-carga adaptativa e recuperação `SplitRed` (`audio_late_filter.go`,
    `audio_playout.go`, `group_media_receive.go`, `engine_media.go`, `mlow/decoder.go`).
    - `audio_late_filter.go` (`audioReorderBuffer`): substitui o descarte imediato de pacotes fora de ordem por um
      buffer ordenado de até 3 quadros (180 ms, `audioReorderMaxWait = 185 ms`) por SSRC com wrap-around de 16 bits,
      autenticando SRTP antes de enfileirar (`UnprotectAudioPacket`) e entregando em sequência exata ao decodificador
      stateful MLow (`DecodeOrderedAudio`). Descarta apenas duplicatas e pacotes realmente anteriores ao ponto atual.
    - `audio_playout.go` (`audioPlayoutBuffer`): troca a pré-carga fixa de 2 quadros (120 ms) por alvo adaptativo leve
      que inicia em 1 quadro (60 ms) em rede limpa, sobe para 2 ou 3 quadros (120–180 ms) ao detectar reordenação ou
      perda (`ObserveInstability`) e retorna gradualmente a 1 quadro após 50 quadros limpos (~3 s), ajustando a folga
      ativa apenas em quadros de baixa energia (sem alterar voz ativa e mantendo o teto de 240 ms com rampa de 5 ms).
    - `mlow/decoder.go` (`DecodeRedundant`): recupera até `lostBefore` quadros anteriores redundantes em ordem
      cronológica quando `SetRedundancy(>0)` está ativo (mantendo `redundancy=0` por padrão no fluxo atual do WhatsApp,
      onde quadros MLow puros usam TOC com bit 7 alto como `0x90` e contêineres DTX `0x92` já são expandidos por
      `splitContainer`). Testes: `audio_late_filter_test.go`, `audio_playout_test.go`, `mlow/red_test.go`.

17. Corrida paralela de relays, pré-registro no preaccept, reingresso em grupo (`joinable` + remoto), cleanup idempotente e restauração de foco (`litezapp_relay_race.go`, `engine_media.go`, `engine.go`, `group_media_receive.go`, `engine_group_control.go`, `engine_group_relay.go`, `litezapp_inbound_relay.go`, `litezapp_joinable.go`, `signaling/group.go`, `audio_late_filter.go`, `goneonize/litezapp_chamadas.go`, `src/ui/janelachamada.nim`).
    - `litezapp_relay_race.go` + `engine_media.go`: chamadas 1:1 (entrada e saída) abrem em paralelo todos os relays IPv4/IPv6 oferecidos (respeitando portas `3478`/`3480` e sondando `:3480` em FNA), reenviam `STUN Allocate` a cada 500 ms, elegem imediatamente o menor RTT (`0x0103`), mantêm secundários vivos e promovem na hora qualquer candidato que receber o 1º RTP autenticado, encerrando os perdedores.
    - `group_media_receive.go` (`PreRegisterPeerDevice`) + `engine.go` (`onPreAccept`): pré-deriva chaves SRTP no `<preaccept>` para evitar descarte de ~2 s no `rekey` do atendimento.
    - Reingresso em grupo (`litezapp_joinable.go`, `engine_media.go`, `engine_group_control.go`, `signaling/group.go`, `litezapp_inbound_relay.go`, `engine_group_relay.go`, `audio_late_filter.go`): limpa `Relay` expirado pré-hangup, envia `connectGroupRelay` + `ApplyWithSubscriptions` HBH-FEC como 1º Allocate (sem 1:1 de 9 streams), inclui `<device-identity>` em `pkmsg` `<enc_rekey>`, adiciona `startGroupRelayFallback` com `pinFallback`, preserva `m.groupUpdate.Relay` em `group_update` sem `<relay>` para atualizar `subscribed_pids` na saída/reingresso remoto e limpa `audioReorder` ao mudar o roster (`Retain`).
    - `engine_media.go` (`context.AfterFunc(ctx, ch.Close)`), `goneonize/litezapp_chamadas.go` (`cleanupCallSession` com `sync.Once`) e `src/ui/janelachamada.nim` (`aoNegada`, `salvarFocoAnterior`, `fecharJanela`): teardown imediato/idempotente em todo fim de chamada e restauração explícita de janela e controle com foco Win32 para o NVDA.
    - Testes: `litezapp_relay_race_test.go`, `litezapp_rejoin_test.go`, `goneonize/litezapp_chamadas_test.go`.

18. (Substituído pelo item 19.) Fallback de relay em upgrade `1:1 -> grupo` (`litezapp_reconnect.go`, `litezapp_inbound_relay.go`, `engine_media.go`):
    - `relayReconnector` ganha `groupRTPCount` (`observeGroupRTP`), incrementado apenas após entrada em modo grupo (ou pacotes `grupo` encapados), evitando falso-positivo do `peerRTP` da fase 1:1.
    - `keepalive` dispara `startGroupRelayFallback` via `groupFallbackStarted` também na promoção `1:1 -> grupo` (não só no início como grupo), e `groupFallbackEndpoints` prioriza endpoints com `AuthTokenID != 0` quando o primeiro relay (`auth=0`, ex.: `for2c02` no log `00:34:24`) não traz mídia contínua dos participantes conectados.

19. Conexões de relay em reserva na subida para grupo (`litezapp_group_links.go`, `engine_group_relay.go`, `engine_media.go`,
    `litezapp_relay_race.go`, `group_media_receive.go`, `audio_late_filter.go`, `goneonize/litezapp_chamadas.go`). Substitui o item 18
    e o `startGroupRelayFallback`/`pinFallback` do item 17.
    - Logs: a subida 1:1 -> grupo funcionou quando o relay do grupo ainda não tinha sido usado na chamada (13/12 17:29 e
      18:06) e ficou sem nenhum RTP quando a corrida já o tinha usado e fechado (15/12 00:34 `for2c02`, 12:32 `bsb1c01`).
      O fallback do item 18 piorava: saía do relay eleito em 2,5 s e travava até 12 s num redial.
    - Os perdedores da corrida já alocados não são fechados: viram reserva (1 allocate + 1 ping por segundo, sem mídia; no
      máximo 4). `moveGroupRelay` reaproveita a conexão da reserva; só disca se não houver. A eleição da 1:1 não mudou.
    - `relayLink`: um leitor por conexão (`pump`). Mídia de reserva entra no laço de recepção e a nossa é repetida para a
      reserva que entregou mídia autenticada nos últimos 2 s. Só o relay atual conta para detectar queda.
    - Ninguém ouvido por 6 s: renova a alocação e escuta também os outros relays do grupo (`probeGroupRelays`), sem sair do eleito.
    - Quem sai e volta: PID novo recria só o receptor dele (decoder, sequência, ROC); `RetainReceivers` limpa a reordenação
      por participante. `removeManagedCall` só remove a própria sessão (reingresso usa o mesmo call ID).
    - A causa no relay é inferida dos logs; falta confirmar em chamada real. Testes: `litezapp_group_links_test.go`.

20. Ajustes do item 19 após o teste de 15/12 13:08 (`litezapp_group_links.go`, `engine_media.go`, `litezapp_joinable.go`).
    - Subida para grupo: nós ouvíamos A e B, mas B não ouvia A. Hipótese: a reserva no relay da 1:1 mantinha A nele. Com o grupo
      alocado, esse relay fica em silêncio (`releaseDirect`: sem allocate, ping nem mídia), ainda sendo lido; se A não for
      ouvido em nenhum relay por 6 s, volta a ser usado.
    - Reingresso: a lista vinha com outro relay na frente (`gru3c01`) e nada chegava; o grupo estava em `bsb1c01`. Agora entra
      no relay em que o grupo foi ouvido antes de sair (`heardRelay`), se ele ainda estiver na lista; sem áudio em 2 s, escuta
      também os outros.
    - Log: "participant now heard on this relay", "previous 1:1 relay", plataforma dos aparelhos e ações de chamada ignoradas.
    - Falta confirmar em chamada real.

21. Presença em todos os relays do grupo (`litezapp_group_links.go`). Substitui o silenciamento do relay da 1:1 e a sonda por
    silêncio dos itens 19 e 20.
    - Log de 15/12 13:27: A só chegou por `for2c01` e B só por `bsb1c01`, durante toda a chamada. Soltar o `for2c01` (item 20)
      não fez A mudar e tirou dele o nosso áudio; no reingresso, só em `bsb1c01`, ouvíamos só B.
    - `joinGroupRelays`: aloca em todos os relays não FNA da lista do grupo (em paralelo; reaproveita conexões abertas; tenta de
      novo os que faltam a cada 10 s). Áudio e RTCP vão para todos; vídeo, para o principal e onde alguém foi ouvido há 2 s.
    - Reingresso: além da lista nova, reabre com a alocação anterior os relays onde alguém era ouvido e que ela não traz
      (`relaysInUse`). Não se sabe se o servidor aceita essa alocação antiga.
    - 1:1 sem mudança: envia por um relay só.
    - Falta confirmar em chamada real.

22. Correções de grupo a partir do WinZapp, que usa o mesmo neonize/meowcaller (issue #1052 e patches 0019, 0028 e 0037 dele).
    - `litezapp_group_heartbeat.go`: `<heartbeat call-id call-creator/>` para `<id>@call` a cada 10 s enquanto a chamada em grupo
      tem mídia (grupo desde o início, 1:1 que virou grupo e reingresso). Sem ele o WinZapp viu o servidor tirar o participante
      uns 21 s após o início da mídia (`user_invisible`). 1:1 não envia.
    - `rtp/rtp.go`, `group_media_receive.go`, `mlow/decoder.go` (`DecodeRed`): o tipo RTP 121 (`mlow-red`) é sempre SplitRed e
      era lido como quadro simples, o que dá silêncio (no WinZapp, com quem saiu e reingressou); o 122 (`mlow-1`) era descartado.
      Log: "participant audio payload type".
    - `signaling/group.go` (`BuildGroupCallInvite`): adicionar alguém a uma chamada que já é grupo usa o formato do WhatsApp Web
      (endereçado à chamada, só com o convidado). O primeiro convite (1:1 -> grupo) e "chamar de novo" não mudaram.
    - Testes: `litezapp_group_heartbeat_test.go`. Falta confirmar em chamada real.

23. Diagnóstico (`litezapp_inbound_stats.go`): o resumo de 10 s traz `voice`, com quadros decodificados por participante e relay,
    quantos têm som, o pico e quantos o mixer recusou. Log de 15/12 13:55: no reingresso A chegava por `for2c02`, autenticado e
    decodificado, mas o usuário não o ouvia; faltava saber se vinha mudo. Sem mudança de comportamento.

24. Anúncio dos relays do grupo, como o WhatsApp Web (`litezapp_group_announce.go`, `signaling/litezapp_group_announce.go`).
    - Log de 15/12 13:54: A em `for2c02`, B em `bsb1c01`; nenhum chegava pelo relay do outro e os dois não se ouviam. No desenho
      da Meta ("Improving International Calls") cada pessoa pode estar num relay e um relay central repassa a mídia. Na issue
      1098 do whatsapp-rust, sem `<relaylatency>` e `<transport>` (com `id`) o relay não encaminhava a mídia.
    - Ao formar o grupo, a cada alocação nova de relay e a cada pessoa que conecta ou volta: `mute_v2` à chamada, `<transport>`
      tipo 4 a cada pessoa nova, `<relaylatency>` com a latência medida (ping/pong) de cada relay IPv4 e `<transport>` tipo 3 à
      chamada. Formato: captura do WhatsApp Web no patch 0030 do WinZapp.
    - O `<relaylatency>` recebido em grupo só vai para o log; antes era devolvido como se fosse nosso. 1:1 sem mudança.
    - Não confirmado em chamada real que isso faça os relays repassarem a mídia entre si. Testes: `litezapp_group_announce_test.go`.

25. Voz com a câmera ligada (`mlow/litezapp_multiframe.go`, `group_audio_mixer.go`), após o teste de 15/12 14:13 com dois
    celulares Android oficiais.
    - O teste confirmou: relays repassam a mídia entre pessoas (pacotes `grupo`), todos convergem para o mesmo relay, o tipo 121
      é usado, e no reingresso A e B chegam com voz.
    - Com vídeo, o celular junta vários quadros MLow num pacote. `splitContainer` não conhecia tamanho de dois bytes,
      preenchimento (0x40) nem mais de 8 quadros; cortava errado e tocava silêncio (113 quadros em 24 s). Substituído pelo
      formato completo do whatsapp-rust (`multiframe.rs`).
    - Mixer: o limite fixo de 240 ms descartava parte dos pacotes longos; agora acompanha o maior pacote da pessoa (até 480 ms).

26. Troca de relay sem espera ao formar o grupo (`readyGroupTarget` em `litezapp_group_links.go`). No teste de 15/12 14:38 o relay
    eleito não estava aberto e a troca levou 3 s, com o keepalive parado, embora bsb1c01 (da lista) já estivesse conectado. Agora a
    chamada usa na hora o relay da lista já aberto; o eleito abre em segundo plano e a troca final reaproveita a conexão.

27. Organização para atualizações futuras, sem mudança de comportamento (comparação por função: só mudou a posição dos nossos
    campos em `Call`).
    - O que era novo dentro de arquivos oficiais foi para `litezapp_call.go`, `litezapp_group_key.go`, `litezapp_media.go`,
      `litezapp_playout.go`, `litezapp_reorder.go`, `litezapp_mixer.go`, `litezapp_group_links.go`, `mlow/litezapp_multiframe.go`,
      `rtp/litezapp_payload.go` e `signaling/litezapp_group_invite.go`; os testes foram juntos.
    - `audio_late_filter.go` voltou a ser o oficial (sem uso; usamos `litezapp_reorder.go`).
    - `goneonize/calls.go` virou `goneonize/litezapp_chamadas.go`, nome que o Neonize oficial não deve criar.
    - `litezapp_patches/`: o que resta nos arquivos oficiais, em `.patch`, e o script que exporta, confere e atualiza.

28. Reingresso em grupo como o WhatsApp Web (`signaling/litezapp_group_rejoin.go`, `litezapp_joinable.go`, `litezapp_group_links.go`,
    `litezapp_inbound_stats.go`, `engine.go`, `engine_media.go`).
    - Log de 15/12 15:47: a primeira entrada no grupo ouvia os dois; nos três reingressos os relays aceitavam a alocação e não
      entregavam nenhum RTP. Nos testes anteriores só voltou a ter áudio quem reentrou num relay em que o grupo já era ouvido.
    - O WhatsApp Web (captura no patch 0004 do WinZapp) pergunta a sala (`<lobby query="1"/>`) e manda um `<accept>` com
      `<capability>`, sem `<preaccept>`. Mandávamos `<preaccept>` e `<accept>` sem capability, a resposta a um convite tocando.
    - Removido o `relaysInUse`/`returnToUnlistedRelays` do item 21: reabria o relay antigo com a alocação da sessão encerrada,
      com o mesmo PID da nova. Estava ativo nos três reingressos mudos e não no que funcionou às 14:14.
    - Log: a resposta STUN aparece por relay, incluindo os de reserva, e a recusa vira aviso ("relay refused the allocation").
    - Confirmado em chamada real em 15/12 16:08: dois reingressos, e as duas vozes chegaram em ambos.

29. Fim do diagnóstico e ajustes finos. Substitui o que os itens 10 a 13, 23, 24 e 28 dizem sobre log.
    - Removidos `litezapp_inbound_stats.go`, `litezapp_logthrottle.go`, as listas de aparelhos e relays e os avisos informativos
      que só serviam aos testes. `relayLink.markHeard` mantém a parte funcional: saber em que relay há voz.
    - `goneonize/litezapp_logchamada.go`: nível Error. Ligação normal não cria `log/chamada_*.txt`. Viram Error as falhas que
      deixam a ligação sem áudio: chave não decifrada ou não distribuída, ligação recusada pelo servidor, relay que recusa a
      alocação (uma vez por relay), mídia perdida e codec não suportado. `callFailure`: depois de desligar, é só aviso.
    - `litezapp_mixer.go` (`dropOldest`): quando a fila de uma pessoa passa do limite com a voz tocando, a emenda do corte tem
      transição de 5 ms. Antes era seca e podia estalar. Limites e atraso não mudaram.
    - Sem mudança, por medição: o relógio do mixer não perde pulsos (2000 de 2000). Dos pacotes recebidos, 3 a 5% não viram
      quadro novo; a causa provável é chegada atrasada, e esperar por eles aumentaria o atraso da conversa.

30. Entrada mais rápida e registro de ligações. Só código nosso (`goneonize/litezapp_chamadas.go`, `litezapp_registro.go`).
    - `CallJoin`: o pedido ao servidor (consulta da sala e `<accept>`, na mesma ordem) e a abertura do microfone e do
      alto-falante agora correm juntos; antes eram em sequência. O que vai para a rede não mudou.
    - Evento `calllog`: registro de ligações do celular, vindo do `HistorySync`, do `call_log` da sincronização e da
      cópia do servidor (`LerAppState`, uma vez por execução: o whatsmeow não repassa `call_log` na sincronização completa).
    - `CallStart` aceita "a,b,c": ligação em grupo feita só com contatos (`GroupCallWithOptions`, da API oficial).

31. Voz recebida com perda ou oscilação da rede (`litezapp_conceal.go`, `litezapp_audio_in.go`). Só reprodução local, no modelo
    do NetEQ do WebRTC; nada muda nos pacotes enviados, no RTCP, nas chaves nem na sinalização. Substitui o `G2` do item 15.
    - Defeito: um pacote perdido segurava os seguintes até chegarem mais quatro (240 ms), com o alto-falante vazio; ao
      soltá-los juntos, a fila passava do teto e parte da voz era jogada fora. Simulado com 6% de perda: 46 falhas por
      minuto, 13,6% de silêncio e 13% de voz descartada na ligação individual; 46 falhas e 6% de silêncio no grupo.
    - `inboundAudio.Tick` (10 ms): quem está para ficar sem som recebe o que já chegou, depois o que estava retido (desiste
      do pacote que falta) e só então voz criada. `QueuedSamples` do alto-falante diz quanto falta tocar.
    - `voiceConcealer`: repete o último período da voz, baixando até zero em 120 ms, com emenda de 5 ms. Vale também por
      pessoa no mixer, que antes ficava mudo e esperava juntar 120 ms de novo.
    - Depois, na mesma simulação: nenhuma falha até 10% de perda e cerca de 1 por minuto com 20%, sem aumentar o atraso médio
      nem descartar voz recebida (menos de 1% no pior caso, com pacotes fora de ordem).
    - RTCP revisto e sem mudança: perda, jitter e LSR/DLSR já são informados. Não há NACK nem FEC de voz negociados pelo
      WhatsApp neste fluxo; a redundância do tipo 121 continua usada quando vem.
    - Falta confirmar em ligação real.

32. Vídeo que se recupera, tempo do RTP real e microfone limpo ao sair do mudo (`litezapp_video.go`, `rtp/litezapp_h264.go`).
    - PLI: era pedido só no instante da perda. Agora `needsRemoteKeyframe` continua pedindo enquanto não chega um IDR íntegro,
      no limite de sempre (300 ms, `shouldSendVideoPLI`).
    - `Call.RequestRemoteKeyframe(ssrc)`: o programa descartou vídeo já recebido. Usado pela fila do `videoRelay`, pela troca
      de participante (`CallMostrarVideoDe`) e pelo tubo do player, com a função nova da DLL `CallPedirQuadroChave`.
    - `CallSendVideo` usa `SendVideoWithDuration` com o tempo real entre quadros (`goneonize/litezapp_relogiovideo.go`); o
      tempo dos quadros descartados por congestionamento é somado ao próximo (`withSkippedLocked`), até 1 s.
    - Relatório de recepção de vídeo também com a nossa câmera desligada (`videoReportDue`), no mesmo formato de antes.
    - `audio/malgo/malgo.go`, `DiscardCaptured`: ao sair do mudo, a próxima leitura joga fora o que foi captado nele.
    - Falta confirmar em ligação real.
