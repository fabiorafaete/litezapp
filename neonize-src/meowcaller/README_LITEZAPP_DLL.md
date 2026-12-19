# LiteZapp DLL: developer guide

`neonize-windows-amd64.dll` is LiteZapp's WhatsApp engine. The app (Nim) loads the DLL, and the DLL joins three Go
libraries:

| Folder | What it is | Official source |
|---|---|---|
| `goneonize/` | Functions the DLL offers to Nim (cgo) | `krypton-byte/neonize` (0.12.4) |
| `meowcaller/` | Voice and video calls | `purpshell/meowcaller` |
| `whatsmeow-lz/` | WhatsApp protocol | `go.mau.fi/whatsmeow`, version in `goneonize/go.mod` |

The exact Neonize and meowcaller commits are in `litezapp_patches/upstream.json`. `goneonize/go.mod` uses `replace` to
point to the local folders. The three are plain folders of the LiteZapp repository, with no Git history of their own.

## Main rule

- New code goes in a `litezapp_*.go` file, in the package where it is used.
- In an official file, add only the hook: the call to our function, marked with `LiteZapp`.
- Changed an official file? Run `python litezapp_patches/litezapp_patches.py export` and commit the `.patch` too.

There is no single file for everything, for two reasons. In Go, a method must be in the package of its type. And the
functions exported to Nim use the clients kept in `goneonize`, which imports `meowcaller`, not the other way around.

## Where things are

### Functions called by Nim (`goneonize/`)

| File | Exported functions |
|---|---|
| `litezapp_chamadas.go` (voice, video, groups, callbacks) | `SetCallCallback`, `CallStart`, `CallAnswer`, `CallHangup`, `CallSetMute`, `CallJoin`, `CallAddParticipant`, `SetVideoCallback`, `CallStartVideo`, `CallAcceptVideo`, `CallStopVideo`, `CallMostrarVideoDe`, `CallSetVideoEnabled`, `CallSendVideo`, `CallPedirQuadroChave`, `SendNodeJSON` |
| `litezapp_linkchamada.go` (call link, waiting room, raised hand, server limit) | `CallLinkCreate`, `CallLinkJoin`, `CallWaitingAdmit`, `CallSetHandRaised` |
| `litezapp_convites.go` (WhatsApp links opened in the app: group invite and call link previews, joining a group) | `GroupLinkPreview`, `GroupLinkJoin`, `CallLinkPreview` |
| `litezapp_moderacao.go` (mute or remove someone, server replies) | `CallModerate` |
| `litezapp_somdopc.go` | `LzSomPcIniciar`, `LzSomPcEnviar`, `LzSomPcParar` |
| `litezapp_midia.go` | `UploadFile`, `DownloadToPath`, `TransferProgress`, `CancelTransfer` |
| `litezapp_meustatus.go` | `LzEnviarStatus`, `LzReagirStatus` |
| `litezapp_contatos.go` (the removal is in `whatsmeow-lz/litezapp_contatos.go` and `appstate/litezapp_remover.go`) | `RemoverContato` |
| `litezapp_comunidade.go` | `LzGruposDaComunidade`, `LzEntrarGrupoComunidade`, `LzSairComunidade` |
| `litezapp_nomeschamada.go`, `litezapp_status.go`, `litezapp_logchamada.go` | None: names in calls, Status receipts and the call log (critical errors only; to investigate, replace `ErrorLevel` with `DebugLevel`) |

Notes:

- **Voice call links:** meowcaller builds `call.whatsapp.com/audio/TOKEN`, but WhatsApp only opens `/voice/`, and
  meowcaller refuses `/voice/` when joining. This is fixed in our layer, without changing meowcaller: `urlLinkChamada`
  and `tokenLinkChamada`, in `litezapp_linkchamada.go`. It is worth reporting to the meowcaller project.
- **Names in calls:** `litezapp_nomeschamada.go` reads the name each person chose (profile, or typed by someone joining
  from a browser) from the `<call>` messages and the stored PushName. It is the 5th field of the list
  (`jid,pn,state,hand,name`) and the 4th of the waiting room. Joining by link sends "available", which carries your
  profile name.

### Calls (`meowcaller/`)

| Subject | File |
|---|---|
| Relay choice in a two-person call | `litezapp_relay_race.go`, `litezapp_inbound_relay.go` |
| Drop and reconnection | `litezapp_reconnect.go` |
| Group call relays | `litezapp_group_links.go` |
| Announcing our relays to the group | `litezapp_group_announce.go`, `signaling/litezapp_group_announce.go` |
| Group heartbeat and invite choice. `Call.KeepGroupCallAlive` sends the heartbeat before media: without it the server ended a link call after about 60 s when its creator was alone | `litezapp_group_heartbeat.go` |
| Muting and removing someone (call admin): `mute_v2 request-state="1"` to the person's device and `remove_user jid` to the call, as in WhatsApp Desktop 2.2647. The server's reply comes back as `moderation_ok` or `moderation_failed` | `litezapp_group_moderation.go`, `signaling/litezapp_group_moderation.go` |
| Group invite | `litezapp_invite.go`, `signaling/litezapp_group_invite.go` |
| Group audio key | `litezapp_group_key.go` |
| Who is in the call | `litezapp_participants.go` |
| Leaving and rejoining | `litezapp_joinable.go`, `signaling/litezapp_group_rejoin.go` |
| `Call` options used by the app | `litezapp_call.go` |
| Receiving media and containing failures | `litezapp_media.go` |
| Packet order, slack and voice mixing | `litezapp_reorder.go`, `litezapp_playout.go`, `litezapp_mixer.go` |
| Received voice path and gap filling | `litezapp_audio_in.go`, `litezapp_conceal.go` |
| Received video recovery, report and sent video timing | `litezapp_video.go`, `rtp/litezapp_h264.go`, `goneonize/litezapp_relogiovideo.go` |
| Phone call log | `goneonize/litezapp_registro.go` |
| MLow codec: several frames per packet, types 121 and 122 | `mlow/litezapp_multiframe.go`, `rtp/litezapp_payload.go` |
| Microphone and speaker (C) | `audio/malgo/lz_audio.c`, `lz_audio.h`, `lz_anel.h` |

Video: the transport is the official `meowcaller`. Our part is in `goneonize/litezapp_chamadas.go`, and the camera is in
Nim.

### What still changes official files

- `litezapp_patches/meowcaller.patch`: hooks. The largest are `engine_media.go` (`runMedia`) and `audio/malgo/malgo.go`
  (rewritten to use the C audio). They are the likeliest conflicts.
- `litezapp_patches/goneonize.patch`: `main.go`, `utils/encoder.go`, `go.mod` and `go.sum`.
- `litezapp_patches/whatsmeow.patch`: `appstate.go`, `appstate/encode.go`, `notification.go`, `send.go` and `upload.go`.

The reason for each change is in `LITEZAPP_PATCH.md` (here) and in `../whatsmeow-lz/LITEZAPP_PATCH.md`, both in
Portuguese.

The official `meowcaller` imports `github.com/polymorfa/hypermeow`; here every import is `go.mau.fi/whatsmeow`. The patch
script does that replacement by itself, so it does not appear in the `.patch`.

## Build

You need Go 1.26 or newer and the 64-bit MinGW-w64 gcc, both in `PATH`. Close LiteZapp first.

```
build_dll.bat                      test, build and copy to bin\
build_dll.bat /notests             only build and copy
build_dll.bat D:\other\litezapp    use another LiteZapp folder
```

The script is in `neonize-src`. It skips one official Neonize test, `TestSPRRetryReturnsTargetAndDecoyAcrossRestart`: it
needs Linux file permissions (`600`) and fails on Windows even with the clean official code. The previous DLL is kept in
`goneonize\neonize-windows-amd64.previous.dll`.

## Update the official base

Start from a clean branch and run `python litezapp_patches/litezapp_patches.py check`. The official code is downloaded to
a cache in the temporary folder, or in `LITEZAPP_UPSTREAM_CACHE` when it is set.

### meowcaller

```
python litezapp_patches/litezapp_patches.py update COMMIT D:\meowcaller-new
```

The script builds the new version with our changes in a new folder, without touching the current one. Then:

1. Resolve the listed conflicts (`<<<<<<<`).
2. Compare `go.mod` and `go.sum`, in the root and in `audio/malgo`, with the new official ones: the script keeps ours.
3. Run `go vet ./...` and `go test ./...` in the new folder.
4. Replace the content of `meowcaller` with the new folder.
5. Put the new commit in `upstream.json`, then run `export` and `check`.

### Neonize

Only four official files change. Clone the official repository in another folder and apply the patch:

```
git clone https://github.com/krypton-byte/neonize.git neonize-new
cd neonize-new
git apply --3way -p1 --directory=goneonize PATH\litezapp_patches\goneonize.patch
```

Copy the new official files over `neonize-src`, keeping `goneonize/litezapp_*.go`, `build_dll.bat`, `meowcaller` and
`whatsmeow-lz`. Update `upstream.json` and run `export` and `check`.

### whatsmeow

Copy the new version to an empty folder, apply `whatsmeow.patch` with `git apply -p1`, copy our `litezapp_*` files and
`LITEZAPP_PATCH.md`, replace `whatsmeow-lz` and set the version in `goneonize/go.mod` and `meowcaller/go.mod`. Run
`export` and `check`.

## Final check

1. `build_dll.bat` ends with "DONE".
2. Real call: voice with one person; add a second one; leave and rejoin; turn the camera on. The automated tests do not
   cover the WhatsApp network or the audio devices.
