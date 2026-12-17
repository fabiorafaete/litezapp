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

Ao atualizar o whatsmeow: copie a versão nova para cá e reaplique as partes marcadas com "LiteZapp".
