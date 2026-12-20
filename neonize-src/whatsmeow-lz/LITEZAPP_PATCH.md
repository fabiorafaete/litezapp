# whatsmeow local do LiteZapp

Cópia de `go.mau.fi/whatsmeow v0.0.0-20261202155347-f9f3b1a41006`, usada via `replace` em `goneonize/go.mod`.

Mudanças (todas marcadas com "LiteZapp"):

1. send.go: `SendRequestExtra.BroadcastRecipients`. Num envio a `status@broadcast`, cifra só para esses usuários
   (e os próprios aparelhos) em vez de toda a lista de privacidade do Status. É assim que a curtida (reação ❤️) de
   um Status chega só ao autor, como no app oficial. (Duas partes.)
2. appstate.go, `handleAppStateRecovery`: aceita a cópia do celular (recuperação de AppState) também quando a
   versão é igual à da base (`>` no lugar de `>=`). O pacote "critical_unblock_low" do servidor chega com a mesma
   versão e só parte da agenda; sem isso a cópia completa pedida pelo LiteZapp era descartada.
3. `litezapp_leitura.go` e `appstate/litezapp_leitura.go` (arquivos nossos): `LerAppState` lê a cópia completa de uma
   coleção no servidor sem gravar versão nem MACs. Usado para o registro de ligações (`call_log`, coleção "regular").
4. notification.go, `handleMexNotification`: repassa o aviso de que uma mensagem agendada saiu ou foi recusada, e a chave das
   que outras pessoas agendaram para cá (`litezapp_agendada.go` e `types/events/litezapp_agendada.go`, arquivos nossos).

5. upload.go, `rawUpload`: até 3 tentativas quando a rede falha antes da resposta, só com corpo que dá para reler
   (`io.Seeker`). Resposta de erro do servidor não é repetida.
6. `appstate/litezapp_snapshot.go` (arquivo nosso) e `decodeSnapshot`, em appstate/decode.go: depois de uma troca de chave, o
   servidor pode mandar o registro antigo e o novo da mesma conversa. Se a soma de todos não bate com a assinatura, soma um por
   conversa. Só aceita se a assinatura bater; senão, o erro leva a quantidade de registros, nomes e chaves.
7. appstate.go, `handleAppStateRecovery`: a cópia da coleção "regular_low" mandada pelo celular emite os eventos de cada item
   (conversas fixadas e trancadas).

Ao atualizar o whatsmeow: copie a versão nova para cá e reaplique as partes marcadas com "LiteZapp".
