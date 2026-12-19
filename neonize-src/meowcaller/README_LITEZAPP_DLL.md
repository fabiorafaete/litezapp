# DLL do LiteZapp: guia para programadores

A `neonize-windows-amd64.dll` é o motor de WhatsApp do LiteZapp. O programa (Nim) carrega a DLL, e a DLL junta três bibliotecas Go:

| Pasta | O que é | Oficial de origem |
|---|---|---|
| `goneonize/` | Funções que a DLL oferece ao Nim (Cgo) | `krypton-byte/neonize`, commit `7bf22fc` (0.12.4) |
| `meowcaller/` | Chamadas de voz e vídeo | `purpshell/meowcaller`, commit `59cb690` |
| `whatsmeow-lz/` | Protocolo do WhatsApp | `go.mau.fi/whatsmeow`, versão no `goneonize/go.mod` |

O `goneonize/go.mod` usa `replace` para apontar para as pastas locais. O `meowcaller` é um repositório Git próprio, dentro do Neonize.

## Regra principal

- Código novo vai em arquivo `litezapp_*.go`, no pacote em que é usado.
- Em arquivo oficial, só o gancho: a chamada para a nossa função, marcada com `LiteZapp`.
- Mexeu em arquivo oficial? Rode `python litezapp_patches/litezapp_patches.py exportar`.

Não há um arquivo único para tudo, por dois motivos. Em Go, um método precisa estar no pacote do seu tipo. E as funções exportadas
ao Nim usam os clientes guardados no `goneonize`, que importa o `meowcaller`, e não o contrário.

## Onde está cada coisa

### Funções chamadas pelo Nim (`goneonize/`)

| Arquivo | Funções exportadas |
|---|---|
| `litezapp_chamadas.go` (voz, vídeo, grupo, callbacks) | `SetCallCallback`, `CallStart`, `CallAnswer`, `CallHangup`, `CallSetMute`, `CallJoin`, `CallAddParticipant`, `SetVideoCallback`, `CallStartVideo`, `CallAcceptVideo`, `CallStopVideo`, `CallMostrarVideoDe`, `CallSetVideoEnabled`, `CallSendVideo`, `CallPedirQuadroChave`, `SendNodeJSON` |
| `litezapp_linkchamada.go` (link de chamada, sala de espera, mão levantada, limite do servidor) | `CallLinkCreate`, `CallLinkJoin`, `CallWaitingAdmit`, `CallSetHandRaised` |
| Link de chamada de voz: a meowcaller monta `call.whatsapp.com/audio/TOKEN` (o WhatsApp só abre `/voice/`) e recusa `/voice/` ao entrar. Corrigido na camada LiteZapp, sem mexer na meowcaller: `urlLinkChamada` e `tokenLinkChamada` em `litezapp_linkchamada.go` | (vale avisar o projeto meowcaller) |
| Nomes na chamada: `litezapp_nomeschamada.go` lê o nome que cada pessoa definiu (perfil, ou o digitado por quem entra pelo navegador) das mensagens `<call>` e do PushName guardado; vai no 5º campo da lista (`jid,pn,estado,mão,nome`) e no 4º da sala de espera. Ao entrar por link, manda "disponível" (leva o seu nome de perfil). Também lê o ack de silenciar/remover (`litezapp_moderacao.go`) | |
| `litezapp_convites.go` (links do WhatsApp abertos no programa: prévia do convite de grupo e do link de chamada, entrar no grupo) | `GroupLinkPreview`, `GroupLinkJoin`, `CallLinkPreview` |
| `litezapp_somdopc.go` | `LzSomPcIniciar`, `LzSomPcEnviar`, `LzSomPcParar` |
| `litezapp_midia.go` | `UploadFile`, `DownloadToPath`, `TransferProgress`, `CancelTransfer` |
| `litezapp_meustatus.go` | `LzEnviarStatus`, `LzReagirStatus` |
| `litezapp_contatos.go` (a remoção fica em `whatsmeow-lz/litezapp_contatos.go` e `appstate/litezapp_remover.go`) | `RemoverContato` |
| `litezapp_comunidade.go` | `LzGruposDaComunidade`, `LzEntrarGrupoComunidade`, `LzSairComunidade` |
| `litezapp_status.go`, `litezapp_logchamada.go` | Nenhuma: recibos de Status e log das chamadas (só erros críticos; para investigar, troque `ErrorLevel` por `DebugLevel`) |

### Chamadas (`meowcaller/`)

| Assunto | Arquivo |
|---|---|
| Escolha do relay na chamada de duas pessoas | `litezapp_relay_race.go`, `litezapp_inbound_relay.go` |
| Queda e reconexão | `litezapp_reconnect.go` |
| Relays da chamada em grupo | `litezapp_group_links.go` |
| Anúncio dos nossos relays ao grupo | `litezapp_group_announce.go`, `signaling/litezapp_group_announce.go` |
| Sinal de presença do grupo e escolha do convite; `Call.KeepGroupCallAlive` manda o sinal antes da mídia (criador sozinho no link: sem isso o servidor encerrava em ~60 s) | `litezapp_group_heartbeat.go` |
| Silenciar e remover alguém (administrador da chamada): `mute_v2 request-state="1"` para o aparelho da pessoa e `remove_user jid` para a chamada, lidos do motor de chamadas do WhatsApp Desktop 2.2647; a resposta do servidor volta como evento `moderation_ok`/`moderation_failed` (`goneonize/litezapp_moderacao.go`, export `CallModerate`) | `litezapp_group_moderation.go`, `signaling/litezapp_group_moderation.go` |
| Convite para o grupo | `litezapp_invite.go`, `signaling/litezapp_group_invite.go` |
| Chave de áudio do grupo | `litezapp_group_key.go` |
| Quem está na chamada | `litezapp_participants.go` |
| Sair e reingressar | `litezapp_joinable.go`, `signaling/litezapp_group_rejoin.go` |
| Opções de `Call` usadas pelo programa | `litezapp_call.go` |
| Recepção de mídia e contenção de falhas | `litezapp_media.go` |
| Ordem dos pacotes, folga e mistura das vozes | `litezapp_reorder.go`, `litezapp_playout.go`, `litezapp_mixer.go` |
| Caminho da voz recebida e preenchimento de falhas | `litezapp_audio_in.go`, `litezapp_conceal.go` |
| Recuperação do vídeo recebido, relatório e tempo do vídeo enviado | `litezapp_video.go`, `rtp/litezapp_h264.go`, `goneonize/litezapp_relogiovideo.go` |
| Registro de ligações do celular | `goneonize/litezapp_registro.go` |
| Codec MLow: vários quadros por pacote, tipos 121 e 122 | `mlow/litezapp_multiframe.go`, `rtp/litezapp_payload.go` |
| Microfone e alto-falante (C) | `audio/malgo/lz_audio.c`, `lz_audio.h`, `lz_anel.h` |

Vídeo: o transporte é do `meowcaller` oficial. A nossa parte está em `goneonize/litezapp_chamadas.go`, e a câmera fica no Nim.

### O que ainda muda arquivos oficiais

- `litezapp_patches/meowcaller.patch`: ganchos. Os maiores são `engine_media.go` (função `runMedia`) e `audio/malgo/malgo.go`
  (reescrito para usar o áudio em C). São os pontos mais prováveis de conflito.
- `litezapp_patches/goneonize.patch`: `main.go`, `utils/encoder.go`, `go.mod` e `go.sum`.
- `litezapp_patches/whatsmeow.patch`: `appstate.go`, `appstate/encode.go`, `notification.go` e `send.go`.

O motivo de cada mudança está em `LITEZAPP_PATCH.md` (aqui) e em `../whatsmeow-lz/LITEZAPP_PATCH.md`.

O `meowcaller` oficial importa `github.com/polymorfa/hypermeow`, e aqui todos os imports são `go.mau.fi/whatsmeow`. O script de
patches faz essa troca sozinho, e por isso ela não aparece no `.patch`.

## Compilar

Precisa de Go 1.26 ou mais novo e gcc do MinGW-w64 (64 bits), os dois no `PATH`. Feche o LiteZapp antes.

```
build_dll.bat                          testa, compila e copia
build_dll.bat /semtestes               só compila e copia
build_dll.bat D:\outra\pasta\litezapp  outra pasta do LiteZapp
```

O script pula um teste oficial do Neonize, `TestSPRRetryReturnsTargetAndDecoyAcrossRestart`: ele exige permissão de arquivo do Linux
(`600`) e falha no Windows mesmo no código oficial limpo.

O script fica na raiz do Neonize, ao lado desta pasta. À mão, dentro de `goneonize`, no Prompt de Comando:

```
set CGO_ENABLED=1
go build -buildmode=c-shared -ldflags=-s -o neonize-windows-amd64.dll .
```

Depois copie a DLL para `bin\` do LiteZapp. O script guarda a anterior em `goneonize\neonize-windows-amd64.anterior.dll`.

## Atualizar a base oficial

Antes de tudo, copie a pasta inteira do Neonize para outro lugar e rode `python litezapp_patches/litezapp_patches.py conferir`.

**Nunca rode `git clean`, `git reset --hard` ou `git checkout .` aqui.** Os nossos arquivos não estão em commit e seriam perdidos.

### meowcaller

```
git fetch origin
python litezapp_patches/litezapp_patches.py atualizar origin/main D:\meowcaller-novo
```

O script monta a versão nova já com as nossas mudanças, em uma pasta nova, sem tocar na atual. Depois:

1. Resolva os conflitos listados (trechos com `<<<<<<<`).
2. Compare `go.mod` e `go.sum`, da raiz e de `audio/malgo`, com os oficiais novos: o script mantém os nossos.
3. Rode `go vet ./...` e `go test ./...` na pasta nova.
4. Guarde a pasta `meowcaller` atual com outro nome e, no lugar dela, faça um clone do oficial no commit novo.
5. Copie o conteúdo da pasta nova por cima do clone, rode `exportar` e `conferir` e corrija o commit no começo deste guia.

### Neonize

Os arquivos `litezapp_*` não existem no oficial. Só 4 arquivos oficiais têm mudanças. Faça em um clone novo:

```
git clone https://github.com/krypton-byte/neonize.git neonize-novo
cd neonize-novo\goneonize
git apply --3way -p1 --directory=goneonize ..\..\neonize-src\meowcaller\litezapp_patches\goneonize.patch
```

Depois copie para o clone os `goneonize/litezapp_*.go`, o `build_dll.bat` e as pastas `meowcaller` e `whatsmeow-lz`. Se o Neonize novo
pedir outro whatsmeow, atualize também o `whatsmeow-lz`.

### whatsmeow

Copie a versão nova para uma pasta vazia, aplique `whatsmeow.patch` nela com `git apply -p1`, copie o `LITEZAPP_PATCH.md`, troque a
pasta `whatsmeow-lz` e ajuste a versão no `goneonize/go.mod` e no `meowcaller/go.mod`.

## Conferência final

1. `build_dll.bat` termina com "PRONTO".
2. Chamada real: voz com uma pessoa; adicionar a segunda; sair e reingressar; ligar a câmera. Os testes automáticos não cobrem a
   rede do WhatsApp nem os aparelhos de áudio.
