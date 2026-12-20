## "Typing" and "recording audio" that the other person sees. As on the phone: it disappears when I stop.
import winim/lean
from std/times import epochTime
from std/strutils import endsWith
import wppapi

type Presence = enum
  prNone, prTyping, prRecording     ## the server gets the position as a number

const
  TYPING_LASTS_S = 5.0
  REPEAT_EVERY_S = 10.0
  CHECK_EVERY_MS = 2000

var
  shownChat = ""          ## chat that got the last notice
  shown = prNone
  sentAt = 0.0
  lastTyping = 0.0

proc noteTyping*() = lastTyping = epochTime()

proc send(chat: string, p: Presence) = enviarComando(CMD_MINHA_PRESENCA, chat & SEP_CAMPO & $ord(p))

proc updateOwnPresence*(timerWindow: HWND, timerId: UINT_PTR, chat: string, recording, hasText: bool) =
  var now = prNone
  if chat.len > 0 and not chat.endsWith("@newsletter"):
    if recording: now = prRecording
    elif epochTime() - lastTyping < TYPING_LASTS_S and hasText: now = prTyping
  if shownChat.len > 0 and shownChat != chat:      # left the chat: the notice there ends
    if shown != prNone: send(shownChat, prNone)
    shownChat = ""
    shown = prNone
  if now != shown or (now != prNone and epochTime() - sentAt >= REPEAT_EVERY_S):
    if now != prNone or shown != prNone: send(chat, now)
    shownChat = if now != prNone: chat else: ""
    shown = now
    sentAt = epochTime()
  if now != prNone: discard SetTimer(timerWindow, timerId, CHECK_EVERY_MS, nil)
  else: discard KillTimer(timerWindow, timerId)
