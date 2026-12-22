# Logs

The folder is `log`, beside the program: *Help → Open the log folder*. Each other account has its own, `log/account2`.

| File | What it has |
|---|---|
| `litezapp.log` | Start, end, screens, settings and data |
| `errors.log` | A copy of the errors of all the others. Start here |
| `whatsapp.log` | Connection, messages, groups, channels and status |
| `calls.log` | Voice and video calls |
| `media.log` | Sound, recording, files and transcription |
| `update.log` | New versions |
| `events.log` | Every event and command, with its size. Never the content. Off by default: to turn it on for support, open the program with the environment variable `LITEZAPP_EVENTS_LOG=1` |
| `dll.log`, `dll-calls.log` | What the connection DLL writes. The second one only exists after an error in a call |

Each file starts again when it passes 1 MB; the earlier one stays as `.old.log`.

A line has the time, the level, the place in the code and the text:

```
[2026-12-20 11:20:33.123] [ERROR] (wpp_send.inc:83) Envio para <id3>@g.us falhou: timeout
```

`litezapp.log` has a line when the program opens and `===== closed =====` when it ends. Without the second one, the
program was killed or crashed.

## What is hidden

| In the program | In the log |
|---|---|
| Phone number, id of a person, a group or a message, key | `<id3>`, the same one while the program is open. The DLL counts apart: `<dll3>` |
| Link | Only the site |
| File outside the folders of the program | `<file>.pdf` |

It is done when the line is written (`utils/log_privacy.nim`, and `litezapp_log.go` in the DLL), so it also covers the
errors that come from WhatsApp. Names and the text of messages have no shape to recognize. They must never be logged.
