## Secret code of the locked chats. Only this module keeps the code; chatview.nim asks if the person may go in.

import std/strutils
import winim/lean
import accessibility, i18n
from db_key import conferirSenhaUsuario
from group_details import pedirTextoCurto
from protobuf_mini import decodificarSenhaUsuario

var secretCode: string   ## WhatsApp's UserPassword, in bytes; empty = the person has no code

proc setSecretCode*(hex: string) =
  ## EV_CODIGO_TRANCADAS: the code created in WhatsApp, in hexadecimal ("" = no code).
  secretCode = ""
  if hex.len > 0:
    try: secretCode = parseHexStr(hex)
    except ValueError: discard

proc hasSecretCode*(): bool = secretCode.len > 0

proc mayOpenLockedChats*(parent, list: HWND): bool =
  ## Without a code in WhatsApp, goes straight in. With one, asks for it, as WhatsApp does on linked devices.
  ## The focus goes back to the list before anything is said: moving it later could cut the message.
  if not hasSecretCode(): return true
  let stored = decodificarSenhaUsuario(secretCode)
  var typed = ""
  let confirmed = pedirTextoCurto(parent, t("Conversas trancadas", "Locked chats", "Chats bloqueados"),
                         t("Código secreto", "Secret code", "Código secreto"), "", 64, typed,
                         rotuloOk = t("Abrir", "Open", "Abrir"), senha = true)
  discard SetFocus(list)
  if not confirmed: return false
  result = conferirSenhaUsuario(stored.transformador, stored.sal, stored.iteracoes, stored.dado, typed)
  if not result: falar(t("Código secreto incorreto.", "Incorrect secret code.", "Código secreto incorrecto."))
