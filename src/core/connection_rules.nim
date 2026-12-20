## Why WhatsApp closed the connection, in words for the person, and what to do about it.

import i18n

const
  # ConnectFailureReason of Neonize.proto
  FAIL_LOGGED_OUT = 2
  FAIL_TEMP_BANNED = 3
  FAIL_MAIN_DEVICE_GONE = 4
  FAIL_UNKNOWN_LOGOUT = 5
  FAIL_CLIENT_OUTDATED = 6
  FAIL_BAD_USER_AGENT = 7

proc replacedText*(): string =
  t("O WhatsApp foi aberto com esta mesma sessão em outro lugar. Feche o outro e conecte de novo.",
    "WhatsApp was opened with this same session somewhere else. Close the other one and connect again.",
    "WhatsApp se abrió con esta misma sesión en otro lugar. Cierra el otro y conecta de nuevo.")

proc outdatedText*(): string =
  t("O WhatsApp não aceita mais esta versão do LiteZapp. Atualize o programa para conectar.",
    "WhatsApp no longer accepts this version of LiteZapp. Update the program to connect.",
    "WhatsApp ya no acepta esta versión de LiteZapp. Actualiza el programa para conectar.")

proc durationText(seconds: int64): string =
  let minutes = (seconds + 59) div 60
  let hours = (minutes + 59) div 60
  if minutes < 60:
    if minutes == 1: t("1 minuto", "1 minute", "1 minuto") else: $minutes & t(" minutos", " minutes", " minutos")
  elif hours == 1: t("1 hora", "1 hour", "1 hora")
  else: $hours & t(" horas", " hours", " horas")

proc banText*(code: int, seconds: int64): string =
  ## TemporaryBan: the code is TempBanReason of Neonize.proto.
  result = t("O WhatsApp bloqueou esta conta por um tempo", "WhatsApp blocked this account for a while",
             "WhatsApp bloqueó esta cuenta por un tiempo")
  let why = case code
    of 1: t("mensagens enviadas para muitas pessoas", "messages sent to too many people", "mensajes enviados a demasiadas personas")
    of 2: t("muitas pessoas bloquearam a conta", "too many people blocked the account", "muchas personas bloquearon la cuenta")
    of 3: t("muitos grupos criados", "too many groups created", "demasiados grupos creados")
    of 4: t("a mesma mensagem enviada muitas vezes", "the same message sent too many times", "el mismo mensaje enviado muchas veces")
    of 5: t("muitas mensagens em listas de transmissão", "too many broadcast list messages", "demasiados mensajes en listas de difusión")
    else: ""
  if why.len > 0: result &= ": " & why
  result &= "."
  if seconds > 0:
    result &= t(" Tente de novo em ", " Try again in ", " Inténtalo de nuevo en ") & durationText(seconds) & "."

proc connectFailureText*(reason: int): string =
  ## "" when trying again can work (the server in trouble).
  case reason
  of FAIL_TEMP_BANNED: banText(0, 0)
  of FAIL_LOGGED_OUT, FAIL_MAIN_DEVICE_GONE, FAIL_UNKNOWN_LOGOUT:
    t("O WhatsApp desconectou este dispositivo. Conecte de novo pelo celular.",
      "WhatsApp disconnected this device. Connect it again with the phone.",
      "WhatsApp desconectó este dispositivo. Conéctalo de nuevo con el teléfono.")
  of FAIL_CLIENT_OUTDATED, FAIL_BAD_USER_AGENT: outdatedText()
  else: ""

proc loginFailureText*(name: string, byPhone: bool): string =
  ## Result of the pairing, in the words of the DLL ("timeout", "err-...").
  case name
  of "timeout":
    if byPhone:
      t("O tempo para digitar o código no celular acabou. Gere outro código.",
        "The time to type the code on the phone ran out. Generate another code.",
        "Se acabó el tiempo para escribir el código en el teléfono. Genera otro código.")
    else:
      t("O tempo para ler o código QR acabou. Gere outro código.",
        "The time to scan the QR code ran out. Generate another code.",
        "Se acabó el tiempo para escanear el código QR. Genera otro código.")
  of "err-client-outdated": outdatedText()
  of "err-scanned-without-multidevice":
    t("O celular leu o código, mas não aceita dispositivos conectados. Atualize o WhatsApp do celular.",
      "The phone scanned the code, but it does not accept linked devices. Update WhatsApp on the phone.",
      "El teléfono escaneó el código, pero no acepta dispositivos vinculados. Actualiza WhatsApp en el teléfono.")
  else:
    t("Não foi possível conectar o dispositivo. Tente de novo.", "Couldn't link the device. Try again.",
      "No se pudo vincular el dispositivo. Inténtalo de nuevo.")
