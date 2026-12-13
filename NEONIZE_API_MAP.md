# Mapa de Funcionalidades WhatsApp via Neonize (`neonize-windows-amd64.dll`)

> Referência técnica do cliente acessível (LiteZapp / Nim + NVDA).
> **Base:** `goneonize/` (`main.go`, `calls.go`, `contact_store.go`, `chat_settings_store.go`, `litezapp_midia.go`, `litezapp_status.go`) + `meowcaller/` (VoIP) + `malgo` (WASAPI).
> Conferido contra os `//export` do código-fonte em 2026-12-08.

## 0. Como usar este documento (orientação para IA)

1. Procure a funcionalidade do WhatsApp na **seção 6 (Receitas)**. Ela diz qual export chamar e qual campo do protobuf preencher.
2. Confira a assinatura exata na **seção 4 (Catálogo)**. Os tipos estão simplificados: `str` = `*C.char`; `bytes` = par `(*C.uchar, C.int)` (ponteiro + tamanho); `JID` = protobuf `neonize.JID` serializado, passado como `bytes`.
3. Para receber dados do servidor, assine o evento pelo índice na **seção 3**.
4. Chamadas de voz e vídeo têm callback próprio: veja a **seção 5**.
5. Se a funcionalidade não está exportada, veja a **seção 7** (o que existe no whatsmeow/meowcaller mas falta exportar e como adicionar).

---

## 1. Status das DLLs no projeto

| Arquivo | Tamanho | Atualizada (chamadas + `SendNodeJSON`)? | Uso |
| :--- | :--- | :--- | :--- |
| `teste_neonize/neonize-windows-amd64.dll` | 21,6 MB (`21.678.592` B) | **Sim** (Go 1.27 + `meowcaller` + `malgo`/WASAPI) | Usada por `teste_neonize.exe`. Não precisa de `datachannel.dll`. |
| `neonize-windows-amd64.dll` (raiz) | 18,1 MB (`18.171.392` B) | **Não** (versão anterior, sem `CallStart`/`SendNodeJSON`/`UploadFile`) | Usada pelo `main.exe` da raiz. Pode ser substituída pela nova quando quiser atualizar. |

O header C gerado é `goneonize/neonize-windows-amd64.h` (cópia em `neonize/`). Versão reportada por `GetVersion()`: `0.12.4`.

---

## 2. Regras de FFI e acessibilidade

- **Threads:** os callbacks Go (`qrCb`, `logStatus`, `event`, `logCb`, `SetCallCallback`) rodam em goroutines externas. No Nim, copie os dados para `HeapAlloc` e envie com `PostMessageW` para a thread da UI. Nunca aloque no heap ORC dentro de um callback C.
- **Liberação de memória:**
  - Todo `*BytesReturn` (`struct { char* data; size_t size; }`) deve ser liberado com `FreeBytesStruct(ptr)`.
  - Todo `*char` retornado deve ser liberado com `FreeString(ptr)`.
- **Convenção de retorno:**
  - Retorno `str`: `NULL` = sucesso; texto = mensagem de erro. Exceções: `CallStart` (devolve o `callID` ou `"ERR: ..."`), `GenerateMessageID` (devolve o ID) e `GetVersion` (devolve a versão).
  - Retorno `BytesReturn`: é um protobuf `*ReturnFunction` (ex.: `SendMessageReturnFunction`, `GetGroupInfoReturnFunction`) com campo opcional `Error`. Se `Error` vier preenchido, falhou. Os tipos estão em `goneonize/Neonize.proto`.
  - Retorno `void`: `StopAll`, `Stop`, `Disconnect`, `SetForceActiveDeliveryReceipts`, `CancelTransfer`, `SetCallCallback`.
- **`neonize.JID` (proto2):** os 5 campos são `required` (`User=1`, `RawAgent=2`, `Device=3`, `Integrator=4`, `Server=5`). Envie sempre os 5, mesmo vazios ou zero (por exemplo quando `sender` está em branco).
- **Retorno acessível:** toda ação síncrona devolve erro explícito ou payload estruturado para `WM_NEONIZE_ACTION` / `WM_NEONIZE_CALL`. Assim o NVDA pode anunciar sucesso ou falha (`falar(...)`) e o `edtChatInfo` pode ser atualizado.

---

## 3. Eventos recebidos (`subscribes` → `WM_NEONIZE_EVENT`)

Passe em `Neonize(..., subscribes, ...)` a lista de índices (bytes) que quer receber. O callback `event` recebe o protobuf correspondente.

| Índice | Evento whatsmeow | Uso |
| :--- | :--- | :--- |
| 1 | `QR` | Códigos QR para login |
| 2 | `PairSuccess` / `PairError` | Resultado do pareamento (QR ou código) |
| 3 | `Connected` | Sessão conectada |
| 4 / 5 | `KeepAliveTimeout` / `KeepAliveRestored` | Conexão oscilando / restaurada |
| 6 | `LoggedOut` | Sessão revogada pelo celular |
| 7 | `StreamReplaced` | Outra instância abriu a mesma sessão |
| 8 | `TemporaryBan` | Banimento temporário (traz código e duração) |
| 9 | `ConnectFailure` | Falha ao conectar (motivo) |
| 10 | `ClientOutdated` | Versão do cliente recusada pelo servidor |
| 11 | `StreamError` | Erro de stream |
| 12 | `Disconnected` | Queda de socket (o whatsmeow reconecta sozinho) |
| 13 | `HistorySync` | Conversas antigas, Status (`statusV3Messages`), mapeamento `@lid ↔ @s.whatsapp.net`, contatos |
| 17 | `Message` | Mensagens ao vivo: texto, mídia, `ProtocolMessage` (edição/revogação), `ReactionMessage`, enquete, Status novo |
| 18 | `Receipt` | Entregue (`DELIVERED`), lido (`READ`), reproduzido (`PLAYED`). Inclui vistos de Status repassados por `reciboBruto` |
| 19 | `ChatPresence` | Contato digitando ou gravando áudio |
| 20 | `Presence` | Online / visto por último |
| 21 | `JoinedGroup` | Você entrou ou foi adicionado a um grupo |
| 22 | `GroupInfo` | Mudança no grupo (nome, descrição, participantes, admins, configurações) |
| 23 | `Picture` | Foto de perfil ou de grupo alterada |
| 24 | `IdentityChange` | Chave de segurança do contato mudou |
| 25 | `PrivacySettings` | Configurações de privacidade alteradas |
| 26 | `OfflineSyncPreview` | Início da fila offline (contagens) |
| 27 | `OfflineSyncCompleted` | Fim da fila offline |
| 29 | `MediaRetry` | Resposta a `SendMediaRetryReceipt` (mídia expirada reenviada) |
| 30 / 31 | `Blocklist` / `BlocklistChange` | Lista de bloqueio |
| 32–35 | `NewsletterJoin` / `Leave` / `MuteChange` / `LiveUpdate` | Canais |
| 36–43 | `CallOffer` / `CallAccept` / `CallPreAccept` / `CallTransport` / `CallOfferNotice` / `CallRelayLatency` / `CallTerminate` / `UnknownCallEvent` | Sinalização bruta de chamada. **Para atender ou falar, use a seção 5, não estes eventos.** |
| 44 | `UndecryptableMessage` | Mensagem que não pôde ser decifrada ("Aguardando mensagem") |
| 45 | `RotateADVSecret` | Rotação de segredo do dispositivo |
| 46 | `Archive` | Conversa arquivada/desarquivada (AppState) |
| 47 | `Pin` | Conversa fixada/desafixada |
| 48 | `Mute` | Conversa silenciada |
| 49 | `MarkChatAsRead` | Conversa marcada como lida/não lida em outro dispositivo |
| 51 | `DeleteChat` | Conversa apagada |
| 52 | `DeleteForMe` | Mensagem apagada só para mim |
| 53 | `Star` | Mensagem favoritada |
| 54 | `ClearChat` | Conversa limpa |
| 55 / 56 / 57 | `AppState` / `AppStateSyncComplete` / `AppStateSyncError` | Sincronização de AppState |
| 58 | `Contact` | Contato da agenda alterado |
| 59 | `PushName` | Nome público de um contato mudou |
| 60 | `PushNameSetting` | Seu nome público mudou |
| 61 | `BusinessName` | Nome comercial mudou |
| 62 | `UserAbout` | Recado ("sobre") de um contato mudou |
| 63 | `UserStatusMute` | Status de um contato silenciado |
| 64 | `UnarchiveChatsSetting` | Configuração "manter conversas arquivadas" |
| 65 / 66 / 67 | `LabelEdit` / `LabelAssociationChat` / `LabelAssociationMessage` | Etiquetas (Business) |
| 68 | `CallReject` | Chamada rejeitada |
| 69 | `FBCallEvent` | Evento de chamada do protocolo FB |
| 70 | `NewsletterMilestone` | Marco de canal |
| 71 | `CATRefreshError` | Erro ao renovar token CAT |
| 72 | `ManualLoginReconnect` | Reconexão de login manual |
| 73 | `QRScannedWithoutMultidevice` | QR lido por celular sem multidispositivo |
| 74 | `NotifyAccountReachoutTimelock` | Conta com restrição temporária de contato |
| 75 / 76 | `PairPasskeyConfirmation` / `PairPasskeyError` | Pareamento por passkey |
| *(callback próprio)* | `SetCallCallback` | Chamadas `meowcaller`: `incoming`, `state`, `peer_accept`, `ready`, `mute`, `ended` (seção 5) |

Índices **14, 15, 16, 28 e 50** não são usados.

---

## 4. Catálogo completo de exports

Legenda: **[Integrado]** já funciona no cliente com retorno e NVDA · **[Pronto na DLL]** exportado e pronto para ligar na UI.

### A. Sessão, login e banco (`sqlite` / `postgres`)
- **[Integrado]** `Neonize(db, id, JID bytes, newDevice int, logLevel, qrCb, logStatus, event, logCb, subscribes bytes, deviceProps bytes, pairphone bytes, proxy*) → str` — inicia a sessão. Abre/cria o banco, registra os eventos e o cliente VoIP. `newDevice != 0` força um aparelho novo (QR novo) para parear **outra conta**. JID vazio usa o primeiro dispositivo do banco.
- **[Integrado]** `PairPhone(id, pairPhoneParams bytes) → BytesReturn` — pareamento por número com código de 8 dígitos.
- **[Integrado]** `IsConnected(id) → bool`, `IsLoggedIn(id) → bool`, `GetVersion() → str`.
- **[Integrado]** `GetMe(id) → BytesReturn` — JID, LID, PushName da conta.
- **[Integrado]** `Logout(id) → str` (desvincula o aparelho), `Stop(id)` (encerra chamadas VoIP, remove o SPR store e desconecta), `Disconnect(id)`.
- **[Pronto na DLL]**
  - `StopAll()`
  - `GetAllDevices(db, logCb) → str` — lista as contas salvas no banco.
  - `SetProxyAddress(id, proxy*) → str`
  - `AcceptTOSNotice(id, noticeID, stage) → str`
  - `SetPassive(id, bool) → str`
  - `SetForceActiveDeliveryReceipts(id, bool)`
  - `RequestHistorySync(id, chat JID, messageID, fromMe int, timestamp int64, count int) → BytesReturn` — pedido de histórico sob demanda. Usa `enviarPeerLz`.

### B. Mensagens, ações e recibos
- **[Integrado]** `SendMessage(id, to JID, waE2E.Message bytes) → BytesReturn` — envia qualquer `waE2E.Message`: texto, resposta, mídia, enquete, localização, contato, figurinha, edição, reação, revogação, Status.
- **[Integrado]** `BuildEdit(id, chat JID, msgID, newContent waE2E.Message) → BytesReturn` — monta a edição; envie o resultado com `SendMessage`.
- **[Integrado]** `BuildRevoke(id, chat JID, sender JID, msgID) → BytesReturn` — monta "apagar para todos".
- **[Integrado]** `BuildReaction(id, chat JID, sender JID, msgID, emoji) → BytesReturn` — monta a reação. `""` remove a reação.
- **[Integrado]** `PinMessage(id, chat JID, sender JID, msgID, seconds) → BytesReturn` — fixa a mensagem (`86400` = 24 h, `604800` = 7 dias, `2592000` = 30 dias) ou desafixa (`0`).
- **[Integrado]** `MarkRead(id, ids "id1 id2", timestamp, chat JID, sender JID, receiptType) → str` — `receiptType`: `"read"`, `"played"`, `"read-self"`. IDs separados por espaço. Em `status@broadcast` o `sender` (autor) é obrigatório.
- **[Integrado]** `SendChatPresence(id, chat JID, state int, media int) → str` — `state`: `0` = digitando, `1` = pausado. `media`: `0` = texto, `1` = áudio ("gravando áudio").
- **[Pronto na DLL]**
  - `GenerateMessageID(id) → str`
  - `BuildUnavailableMessageRequest(id, chat, sender, msgID) → BytesReturn` — pede ao celular o reenvio de uma mensagem que não foi decifrada (evento 44). Envie com `SendPeerMessage`.
  - `GetMessageForRetry(id, requester JID, to JID, msgID) → BytesReturn`
  - `SendPeerMessage(id, waE2E.Message) → BytesReturn` — mensagem para os seus próprios aparelhos. Usa `enviarPeerLz`.
  - `SendFBMessage(id, to, message, metadata, extra) → BytesReturn`
  - `SendSPRMessage(id, group JID, targets bytes, targetText, decoyText) → BytesReturn`
  - **Enquetes:** `BuildPollVoteCreation(id, name, options bytes, selectableCount) → BytesReturn`, `BuildPollVote(id, pollInfo, optionNames) → BytesReturn`, `DecryptPollVote(id, message) → BytesReturn`, `EncryptPollVote(...)`.
  - **Comentários e reações cifradas:** `EncryptComment`/`DecryptComment`, `EncryptReaction`/`DecryptReaction`.

### C. Mídia e arquivos
- **[Integrado]** `DownloadAnyToFile(id, waE2E.Message, filePath) → str` — baixa e decifra imagem, áudio, vídeo, documento ou figurinha direto para o disco.
- **[Pronto na DLL] Streaming com progresso (`litezapp_midia.go`, recomendado para arquivos grandes, até 2 GB):**
  - `UploadFile(id, path, mediaType int, tag) → BytesReturn (UploadReturnFunction)` — lê o arquivo do disco aos pedaços. Para vídeo, gera o sidecar.
  - `DownloadToPath(id, waE2E.Message, path, tag) → str` — grava direto no disco. Se cancelado ou com erro, o arquivo parcial é apagado.
  - `TransferProgress(tag) → int64` — bytes transferidos até agora (`-1` = tag inexistente ou já terminada). Consulte com um timer da UI.
  - `CancelTransfer(tag)` — cancela na hora.
- **[Pronto na DLL] Em memória:**
  - `Upload(id, bytes, mediaType) → BytesReturn`
  - `DownloadAny(id, waE2E.Message) → BytesReturn`
  - `DownloadMediaWithPath(id, directPath, encFileHash, fileHash, mediaKey, fileLength, mediaType, mmsType) → BytesReturn`
- **[Pronto na DLL] Outros:**
  - `DeleteMedia(id, mediaType str, directPath, encFileHash, encHandle) → str`
  - `SendMediaRetryReceipt(id, messageInfo, mediaKey) → str` — pede o reenvio de mídia expirada (erro 404/410). A resposta chega no evento 29.
  - `FetchStickerPack(id, packID) → BytesReturn`
- **Valores de `mediaType` (int):** `0` imagem · `1` vídeo · `2` áudio · `3` documento · `4` history · `5` appstate · `6` miniatura de link · `7` pacote de figurinhas.

### D. Contatos, `@lid`, presença, perfil e privacidade
- **[Integrado]** `GetAllContacts(id) → BytesReturn` — agenda salva, para resolver nomes reais.
- **[Integrado]** `GetPNFromLID(id, lid JID) → BytesReturn` — resolve `@lid` para o número `@s.whatsapp.net`.
- **[Integrado]** `IsOnWhatsApp(id, "5511999999999 5521888888888") → BytesReturn` — números separados por espaço.
- **[Integrado]** `SendPresence(id, "available" | "unavailable") → str` — define online/offline.
- **[Integrado]** `PutPinned(id, chat JID, bool) → str` / `PutArchived(id, chat JID, bool) → str` — fixa ou arquiva a conversa **no banco local**. Para sincronizar com o celular, envie também o patch de AppState correspondente com `SendAppState`.
- **[Pronto na DLL] Store local de contatos e conversas:**
  - `GetContact(id, JID) → BytesReturn`
  - `PutContactName(id, JID, fullName, firstName) → str`
  - `PutAllContactNames(id, contacts bytes) → str`
  - `PutPushName(id, JID, name) → BytesReturn`
  - `PutBusinessName(id, JID, name) → BytesReturn`
  - `GetChatSettings(id, JID) → BytesReturn` — mute, pin e archive salvos.
  - `PutMutedUntil(id, JID, float unixTs) → str`
- **[Pronto na DLL] Usuários, LID e presença:**
  - `GetLIDFromPN(id, JID) → BytesReturn`
  - `StoreLIDPNMapping(id, lid, pn) → str`
  - **[Integrado]** `GetUserInfo(id, JIDs bytes) → BytesReturn` — recado (`UserInfo.Status`), foto, aparelhos, conta comercial.
  - `GetUserDevices(id, JIDs) → BytesReturn`
  - `GetBusinessProfile(id, JID) → BytesReturn`
  - `SubscribePresence(id, JID) → str` — obrigatório para receber o evento 20 de um contato.
- **[Pronto na DLL] Perfil:**
  - **[Integrado]** `GetProfilePicture(id, JID, params) → BytesReturn` — "Foto do perfil" em Dados do contato (abre no navegador).
  - `SetProfilePhoto(id, jpeg bytes) → BytesReturn`
  - `SetPushName(id, name) → str`
  - `SetStatusMessage(id, msg, emoji, seconds) → str` — **recado/"sobre" do perfil**, não é Status/Story.
- **[Pronto na DLL] Bloqueio e privacidade:**
  - `GetBlocklist(id, dhash) → BytesReturn`
  - `UpdateBlocklist(id, JID, "block" | "unblock", dhash) → BytesReturn`
  - `GetPrivacySettings(id) → BytesReturn`
  - `TryFetchPrivacySettings(id, ignoreCache) → BytesReturn`
  - `SetPrivacySetting(id, name, value) → BytesReturn` — `name`: `groupadd`, `last`, `status`, `profile`, `readreceipts`, `online`, `calladd`, `messages`, `defense`, `stickers`. `value`: `all`, `contacts`, `contact_blacklist`, `match_last_seen`, `known`, `none`, `on_standard`, `off`.
- **[Pronto na DLL] Links e mensagens temporárias:**
  - `GetContactQRLink(id, revoke) → BytesReturn`
  - `ResolveContactQRLink(id, code) → BytesReturn`
  - `ResolveBusinessMessageLink(id, code) → BytesReturn`
  - `SetDefaultDisappearingTimer(id, seconds) → str` — vale para conversas novas.
  - **[Integrado]** `SetDisappearingTimer(id, chat JID, timer, settingTS) → str` — `timer` é `time.Duration` (**nanossegundos**): segundos × 1e9 para `0`, `86400`, `604800` ou `7776000`.
- **[Pronto na DLL] AppState:**
  - `SendAppState(id, patch bytes) → str`
  - `FetchAppState(id, name, fullSync) → str`
  - `RequestAppStateRecovery(id, name) → str`
  - `MarkNotDirty(id, cleanType, ts) → str`

### E. Grupos e comunidades
- **[Integrado]** `GetJoinedGroups(id) → BytesReturn` — grupos e nomes.
- **[Integrado]** `GetGroupInfo(id, group JID) → BytesReturn` — nome, descrição (`GroupTopic`), participantes, admins, `isLocked`, `isAnnounce` e temporárias (`GroupEphemeral`). Usado para reler só um grupo depois de uma mudança.
- **[Integrado]** (`wpp_grupos.inc` + `grupoacoes.nim`, telas "Dados do grupo" e Alt+M):
  - `SetGroupName(id, JID, name) → str`
  - `SetGroupTopic(id, JID, previousID, newID, topic) → str` — `previousID` = `TopicID` atual (vem no `GroupInfo`).
  - `SetGroupAnnounce(id, JID, bool) → str` — só admins enviam mensagens.
  - `SetGroupLocked(id, JID, bool) → str` — só admins editam os dados do grupo.
  - `SetGroupJoinApprovalMode(id, JID, bool) → str`
  - `SetGroupMemberAddMode(id, JID, "admin_add" | "all_member_add") → str`
  - `UpdateGroupParticipants(id, JID, participants, "add" | "remove" | "promote" | "demote") → BytesReturn`
  - `LeaveGroup(id, JID) → str`
  - `GetGroupInviteLink(id, JID, revoke) → BytesReturn`
  - Observação: o `GroupInfo` do Neonize **não traz** `MemberAddMode` nem `JoinApprovalMode` (só dá para mudar, não para ler).
- **[Pronto na DLL] Criar e configurar:**
  - `CreateGroup(id, ReqCreateGroup bytes) → BytesReturn` — também cria comunidade (`IsParent`).
  - `SetGroupPhoto(id, JID, jpeg) → BytesReturn`
- **[Pronto na DLL] Participantes:**
  - `GetGroupRequestParticipants(id, JID) → BytesReturn`
  - `UpdateGroupRequestParticipants(id, JID, participants, "approve" | "reject") → BytesReturn`
- **[Pronto na DLL] Convites:**
  - `JoinGroupWithLink(id, code) → BytesReturn`
  - `GetGroupInfoFromLink(id, code) → BytesReturn`
  - `JoinGroupWithInvite(id, JID, inviter, code, expiration) → str`
  - `GetGroupInfoFromInvite(...)`
- **[Pronto na DLL] Comunidades:**
  - `LinkGroup(id, parent, child) → str`
  - `UnlinkGroup(id, parent, child) → str`
  - `GetSubGroups(id, JID) → BytesReturn`
  - `GetLinkedGroupsParticipants(id, JID) → BytesReturn`

### F. Canais (newsletters), bots, pedidos e baixo nível
- **[Pronto na DLL] Canais:**
  - `CreateNewsletter(id, params) → BytesReturn`
  - `FollowNewsletter(id, JID) → str` / `UnfollowNewsletter(id, JID) → str`
  - `GetSubscribedNewsletters(id) → BytesReturn`
  - `GetNewsletterInfo(id, JID) → BytesReturn`
  - `GetNewsletterInfoWithInvite(id, key) → BytesReturn`
  - `GetNewsletterMessages(id, JID, count, before) → BytesReturn`
  - `GetNewsletterMessageUpdate(id, JID, count, since, after) → BytesReturn`
  - `NewsletterMarkViewed(id, JID, serverIDs) → str`
  - `NewsletterSendReaction(id, JID, serverID, reaction, messageID) → str`
  - `NewsletterSubscribeLiveUpdates(id, JID) → BytesReturn`
  - `NewsletterToggleMute(id, JID, bool) → str`
  - `UploadNewsletter(id, data, mediaType) → BytesReturn` — mídia de canal vai sem criptografia; use este em vez de `Upload`.
- **[Pronto na DLL] Bots e pedidos:** `GetBotListV2(id)`, `GetBotProfiles(id, botInfo)`, `GetOrderDetails(id, orderID, tokenBase64)`.
- **[Integrado na DLL]** `SendNodeJSON(id, tag, attrsJSON, content bytes) → str` — envia uma stanza binária crua pelo socket do whatsmeow (`DangerousInternals().SendNode`), útil para protocolos novos sem recompilar a DLL.
  - Os atributos `to`, `from`, `jid`, `participant`, `creator` e `call-creator` que contêm `@` viram JID.
  - O conteúdo vai como bytes brutos: não há suporte a nós filhos.
  - Não espera resposta (não é `sendIQ`).
- **Memória:** `FreeBytesStruct(ptr)`, `FreeString(ptr)`.
- **Removido do mapa:** `TestStruct()` é só para testes internos. Não use no cliente.

---

## 5. Chamadas de voz e vídeo (`meowcaller` em Go puro + WASAPI via `malgo`)

### 5.1 Exports
| Export | Retorno | Comportamento |
| :--- | :--- | :--- |
| **[Integrado]** `SetCallCallback(cb)` | — | Callback global `cb(uuid, payload)`. Registre **antes** de `Neonize()`. |
| **[Integrado]** `CallStart(id, target, video bool)` | `callID` ou `"ERR: ..."` | Destino: número, `@s.whatsapp.net`, `@lid` ou grupo `@g.us` (chamada em grupo). Abre microfone e alto-falante na hora. Timeout de 20 s. |
| **[Integrado]** `CallAnswer(id, callID)` | `NULL` ou `"ERR: ..."` | Abre o áudio e atende. Com `callID` vazio, usa a chamada mais recente. |
| **[Integrado]** `CallHangup(id, callID)` | `NULL` ou `"ERR: ..."` | Se a chamada recebida ainda está tocando, **rejeita**. Senão, encerra. Libera o áudio. |
| **[Integrado]** `CallSetMute(id, callID, muted)` | `NULL` ou `"ERR: ..."` | Avisa o outro lado pelo protocolo e pausa ou retoma a captura do microfone. |
| **[Pronto na DLL]** `RejectCall(id, from JID, callID)` | `str` | Rejeição legada do whatsmeow, sem sessão `meowcaller`. Prefira `CallHangup`. |

### 5.2 Payload do callback: `"evento|callID|peerJID|video(0/1)|muted(0/1)|detalhe"`
| Evento | Quando | `detalhe` |
| :--- | :--- | :--- |
| `incoming` | Chamada recebida tocando | — |
| `state` | Mudança de fase (também logo após `CallStart`) | `idle`, `calling`, `ringing`, `connecting`, `active`, `waiting_room`, `ended` |
| `peer_accept` | O outro lado atendeu | — |
| `ready` | Mídia de áudio estabelecida (áudio fluindo) | `media` |
| `mute` | Mudança de mute (local ou remoto) | — |
| `ended` | Fim da chamada (o áudio já foi liberado) | motivo |

Os caracteres `|` e as quebras de linha nos campos são trocados por `/` e espaço. **Não existem** eventos `started` nem `error`: erros vêm no retorno dos exports.

### 5.3 Vídeo: limitação atual
`CallStart(video=true)` **anuncia** chamada de vídeo, mas a DLL só liga áudio (`Play(mic)` + `Receive(speaker)`). Nenhum frame é enviado ou recebido. O `meowcaller` só transporta H.264 Annex-B já codificado (não codifica pixels), e o envio de vídeo dele está marcado como **NOT VALIDATED**. Para o cliente acessível, trate vídeo como "não suportado" e use `video=false`.

---

## 6. Receitas: como implementar cada funcionalidade do WhatsApp

Todas as mensagens usam `SendMessage(id, chatJID, waE2E.Message)`. Os campos abaixo são do protobuf `waE2E.Message`.

| Funcionalidade | Como fazer |
| :--- | :--- |
| Texto simples | `Message.conversation = "texto"` |
| Responder (citar) | `extendedTextMessage { text, contextInfo { stanzaID = msgID, participant = autorJID (string), quotedMessage = msg original } }` |
| Mencionar (@) | `extendedTextMessage.text` com `@5511999…` + `contextInfo.mentionedJID = ["5511999…@s.whatsapp.net"]` |
| Link com prévia | `extendedTextMessage { text, matchedText, title, description, jpegThumbnail }` |
| Imagem / vídeo / áudio / documento | 1) `UploadFile(id, path, 0/1/2/3, tag)` (ou `Upload`). 2) Copie `URL`, `DirectPath`, `MediaKey`, `FileEncSHA256`, `FileSHA256`, `FileLength` para `imageMessage` / `videoMessage` / `audioMessage` / `documentMessage`. Preencha também `mimetype`, `caption` e `fileName` (documento). 3) `SendMessage`. |
| Áudio de voz (PTT) | `audioMessage { ..., mimetype = "audio/ogg; codecs=opus", PTT = true, seconds }`. O arquivo precisa ser OGG/Opus. |
| Figurinha | `stickerMessage` com WebP enviado como `mediaType 0` (imagem) |
| Progresso / cancelar envio | Mesma `tag` em `UploadFile`/`DownloadToPath`. Timer chamando `TransferProgress(tag)`. Botão "Cancelar" chama `CancelTransfer(tag)`. |
| Baixar mídia recebida | `DownloadToPath(id, msgProto, destino, tag)`. Se der 404/410 (expirada): `SendMediaRetryReceipt` e aguarde o evento 29. |
| Localização | `locationMessage { degreesLatitude, degreesLongitude, name, address }` |
| Contato (vCard) | `contactMessage { displayName, vcard }` |
| Enquete — criar | `BuildPollVoteCreation(id, pergunta, opções, maxEscolhas)` → `SendMessage` |
| Enquete — votar / ler votos | `BuildPollVote(id, pollInfo, opções)` → `SendMessage`. Para ler os votos recebidos (evento 17, `pollUpdateMessage`): `DecryptPollVote`. |
| Reagir | `BuildReaction(...)` → `SendMessage` |
| Editar | `BuildEdit(...)` → `SendMessage`. Só vale para mensagem própria, até 15 min. |
| Apagar para todos | `BuildRevoke(...)` → `SendMessage` |
| Fixar mensagem | `PinMessage(...)` |
| Encaminhar | Reenvie o mesmo `waE2E.Message` com `contextInfo.isForwarded = true`. Para mídia, os dados já baixados podem ser reaproveitados. |
| Visualização única | Mensagem de mídia dentro de `viewOnceMessage.message` (mídia com `viewOnce = true`) |
| Marcar como lida | `MarkRead(id, "ids", ts, chat, sender, "read")`. Áudio ouvido: `"played"`. |
| Digitando / gravando | `SendChatPresence(id, chat, 0, 0)` = digitando · `(…, 0, 1)` = gravando áudio · `(…, 1, 0)` = parou |
| Online / offline | `SendPresence`. Ver o online de um contato: `SubscribePresence` + evento 20. |
| Mensagens temporárias | `SetDisappearingTimer(id, chat, segundos, 0)` |
| Arquivar / fixar / silenciar conversa | `PutArchived` / `PutPinned` / `PutMutedUntil` (local) + `SendAppState` com o patch (sincroniza com o celular). Eventos 46/47/48 trazem as mudanças feitas no celular. |
| Bloquear | `UpdateBlocklist(id, JID, "block", "")` |
| Foto de perfil | Ler: `GetProfilePicture`. Trocar: `SetProfilePhoto` (JPEG quadrado). |
| Recado ("sobre") | `SetStatusMessage(id, texto, "", 0)` |
| **Status — publicar** | `SendMessage` para `status@broadcast`: texto em `extendedTextMessage { text, backgroundArgb, textArgb, font }`, ou mídia (`imageMessage`/`videoMessage`) após `UploadFile`. Destinatários conforme `GetStatusPrivacy`. *Não testado no LiteZapp.* |
| **Status — ver e marcar visto** | Veja a seção 8. Marcar visto: `MarkRead(id, msgID, ts, status@broadcast, autorJID, "read")`. O autor é obrigatório. |
| Grupo — criar / gerenciar | Seção 4.E |
| Comunidade | `CreateGroup` com `IsParent` + `LinkGroup` |
| Ligar / atender / desligar | Seção 5 |
| Mensagem não decifrada | No evento 44: `BuildUnavailableMessageRequest` → `SendPeerMessage` |
| Multicontas | `GetAllDevices(db)` lista as contas. `Neonize(..., JID da conta, ...)` abre uma específica. `newDevice=1` pareia uma nova. Cada sessão tem seu `id` (uuid). |

---

## 7. Existe no whatsmeow/meowcaller mas **não está exportado**

Para usar, adicione um `//export` em `goneonize/calls.go` (VoIP) ou `main.go`, seguindo o padrão `findManagedCall(uuid, callID)` → método → `"ERR: ..."` ou `NULL`. Depois recompile a DLL.

| Recurso | API Go disponível |
| :--- | :--- |
| Vídeo em chamada | `Call.StartVideo`, `AcceptVideo`, `StopVideo`, `SetVideoEnabled`, `SendVideo(H.264 Annex-B)`, `ReceiveVideo(sink)`, `OnVideoState` (não validado) |
| Adicionar pessoa à chamada | `Call.AddParticipant(ctx, jid)`, `RingParticipant` |
| Reação / mão levantada na chamada | `Call.SendReaction(emoji)`, `SetHandRaised`, `OnReaction`, `OnHandRaise` |
| Compartilhar tela | `Call.StartScreenShare` / `StopScreenShare` |
| Sala de espera (grupo) | `SetApprovalRequired`, `AdmitParticipant`, `DenyParticipant`, `OnWaitingRoomState` |
| Link de chamada | `Client.CreateCallLink`, `PreviewCallLink`, `JoinCallLink` |
| Estado da chamada em grupo | `Call.GroupState`, `OnGroupState` |

---

## 8. Status (Stories) e vistos — registro validado

Log de diagnóstico: `%LOCALAPPDATA%\liteZapp\neonize_status.log` (apagado e recriado ao passar de 2 MB).

### 8.1 Forma correta de sincronizar os Status (confirmada: desconectar e parear de novo traz tudo certo)

| Passo | Função | O que faz |
| :--- | :--- | :--- |
| Pareamento | whatsmeow → `events.HistorySync` tipo `INITIAL_STATUS_V3` → índice 13 → `concluiHistorySyncContato` → `tratarStatusHistorico` (`wpp_status.inc`) | Traz todos os Status ativos, vistos e não vistos. É o **único** momento em que os Status antigos chegam. |
| Visto do histórico | `decodificarWebMessage` (`protobuf_mini.nim`), campo **16 (`ignore`) = 1** → `statusVisto` | É assim que o celular marca o Status já visto. Os campos 4, 40 e 48 não vêm. |
| Gravação | `registrarStatus` → `salvarStatusMetasBanco` (`is_viewed = MAX(...)`) | Um Status visto nunca volta a não visto. |
| Tempo real | Status novo: índice 17 → `tratarStatusNeonize`. Visto no celular: `reciboBruto` (Go) → índice 18 → `tratarReciboStatus`. | Mantém a lista e os vistos em dia com o app conectado. |
| Visto no LiteZapp | `MarkRead(chat=status@broadcast, sender=<autor>)` | Sem o autor, retorna erro em vez de mandar um recibo inútil. |
| Reconexão | Fila offline do servidor, pelos mesmos índices 17 e 18. Fim em `OfflineSyncCompleted` (27). | Recupera o que aconteceu com o app fechado. Nada descarta recibos antes do fim da fila. |

- `RequestHistorySync` para `status@broadcast` volta sempre vazio (`ON_DEMAND status=0`). **Não use para Status.**
- Depois de parear, deixe o app aberto até o lote `INITIAL_STATUS_V3` ser gravado. O que não for gravado antes de `Stop` se perde.
- `SetForceActiveDeliveryReceipts`: o Go não chama sozinho (padrão `false`). Só muda se o Nim chamar.

### 8.2 Alterações no goneonize que sustentam isso

| Arquivo / função | O que faz | Situação |
| :--- | :--- | :--- |
| `litezapp_status.go` — `novoLogStatusLz` / `reciboBruto` | Logger que envolve o do cliente e intercepta `<receipt>` brutos. Recibos de `status@broadcast` sem `participant`, que o whatsmeow descartaria, viram `events.Receipt` e são despachados pelo handler principal (índice 18). | **Manter** (base dos vistos em tempo real) |
| `main.go` — `Neonize()` | Cria o cliente com `novoLogStatusLz(...)` e aponta `despacharReciboStatus` para o `eventHandler` principal. | Manter |
| `main.go` — `MarkRead` | Em `status@broadcast` sem autor, devolve erro. | Manter |
| `litezapp_status.go` — `identidadePeerLz` | Calcula o JID da criptografia peer (LID do device 0, ou PN se não houver mapeamento). Grava o mapeamento PN→LID próprio se faltar. | **Manter** |
| `litezapp_status.go` — `garantirSessaoPeerLz` | Sem sessão Signal com `<LID>:0`: busca as pre-keys do primário (`DangerousInternals().FetchPreKeysNoError`) e cria a sessão (`session.ProcessBundle`). | **Manter** (correção real) |
| `litezapp_status.go` — `enviarPeerLz` | Garante a sessão, envia a mensagem peer e repete uma vez se der `no signal session`. Usado por `RequestHistorySync` e `SendPeerMessage`. | **Manter** |
| `litezapp_status.go` — `diagHistorySyncLz` | Conta quantos Status do HistorySync trazem os campos 4, 40 e 48. | Só diagnóstico: pode remover |
| `litezapp_status.go` — `diagAppStateLz` | Registra eventos AppState com "status" no `Index`. | Só diagnóstico: pode remover |
| `litezapp_status.go` — `ressincronizarAppStateLz` | fullSync de `regular_low`, `regular`, `regular_high` e `critical_unblock_low` 10 s após conectar (uma vez por `Neonize()`, timeout de 60 s por patch). | **Remover depois:** reenvia mute, pin, arquivo e contatos (`FromFullSync=true`) ao Nim. Para tirar, apague o `case *events.Connected` em `registrarDiagStatusLz`. |
| `go.mod` | `go.mau.fi/libsignal v0.2.3` passou de indireto a direto. | — |

Não foi feito `replace` do whatsmeow nem fallback de envio para PN. O `preparePeerMessageNode` sempre converte PN→LID antes de cifrar, então a correção é criar a sessão LID antes do envio. Se o `ProcessBundle` der "identidade não confiável", isso não é limpo automaticamente: só aparece no log.

### 8.3 Como ler o `neonize_status.log`

| Prefixo | Significado |
| :--- | :--- |
| `PEER ... estabelecida` + `enviado id=` | A correção da sessão peer funcionou. |
| `PEER ... ERRO` | Falha. A mensagem diz se foi no pre-key, no bundle ou na identidade. |
| `HISTSYNC tipo=INITIAL_STATUS_V3` | Lote de Status do pareamento (o que importa). |
| `HISTSYNC tipo=ON_DEMAND` com todos os campos 0 | Esperado. O celular não manda vistos sob demanda. |
| `RECIBO bruto` / `RECIBO de Status repassado` | Visto em tempo real chegou e foi repassado ao índice 18. |
| `RECIBO bruto` antes de `OFFLINE sync completo` | Os vistos offline chegaram pela fila. |
| `APPSTATE fullSync <patch>: ERRO` logo após parear | Normal: as chaves de AppState ainda não chegaram do celular. |
| nenhuma linha `APPSTATE index` com status | Confirmado: o visto de Status não passa por AppState. |
