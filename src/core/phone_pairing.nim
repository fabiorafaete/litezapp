## The number typed to connect with a pairing code, in the form WhatsApp wants: country code and number, digits only,
## with no international prefix and no trunk 0 before the area code. Any country.

import std/strutils
import i18n

const
  KEEPS_ZERO = ["39", "378", "379", "225", "241", "242"]
    ## countries where the 0 after the country code is part of the number (Italy, San Marino, Vatican, Côte d'Ivoire,
    ## Gabon, Congo)
  BRAZIL = "55"

proc isCallingCode(code: string): bool =
  ## Country calling codes in use. They are prefix-free: no code starts with another one.
  case code.len
  of 1: code in ["1", "7"]
  of 2:
    code in ["20", "27", "30", "31", "32", "33", "34", "36", "39", "40", "41", "43", "44", "45", "46", "47", "48", "49",
             "51", "52", "53", "54", "55", "56", "57", "58", "60", "61", "62", "63", "64", "65", "66", "81", "82", "84",
             "86", "90", "91", "92", "93", "94", "95", "98"]
  of 3:
    let n = parseInt(code)
    n in [211, 212, 213, 216, 218, 290, 291, 297, 298, 299, 420, 421, 423, 670, 800, 808, 850, 852, 853, 855, 856,
          870, 878, 880, 881, 882, 883, 886, 888] or
      n in 220 .. 258 or n in 260 .. 269 or n in 350 .. 359 or n in 370 .. 389 or n in 500 .. 509 or
      n in 590 .. 599 or n in 672 .. 692 or n in 960 .. 979 or n in 992 .. 998
  else: false

proc countryCodeOf*(number: string): string =
  ## The country code at the start of an international number, or "" if none is known.
  for size in 1 .. 3:
    if number.len > size and isCallingCode(number[0 ..< size]): return number[0 ..< size]

proc digitsOf(s: string): string =
  for c in s:
    if c in {'0'..'9'}: result.add c

proc withoutTrunkZero(number: string): string =
  ## +55 0 93 ... -> 55 93 ...: the 0 dialed inside the country is not part of the international number.
  let code = countryCodeOf(number)
  if code.len == 0 or code in KEEPS_ZERO: return number
  var rest = number[code.len .. ^1]
  while rest.len > 0 and rest[0] == '0': rest = rest[1 .. ^1]
  code & rest

proc internationalNumber*(typed, homeCode: string): string =
  ## typed: what the person wrote, with any spaces, dashes or brackets. homeCode: the country code of Windows, used
  ## when the number does not say its country ("" = unknown).
  var t = typed.strip()
  var international = t.startsWith("+")
  var d = digitsOf(t)
  let home = digitsOf(homeCode)
  if d.startsWith("00"):              # 00 55 ...: the international prefix dialed in most countries
    d = d[2 .. ^1]
    international = true
  if not international:
    if d.startsWith("0"):             # 0 93 ...: national number with the trunk 0
      if home in KEEPS_ZERO: d = home & d
      else:
        while d.startsWith("0"): d = d[1 .. ^1]
        if home.len > 0: d = home & d
    elif home == BRAZIL:
      # Brazil: 10 or 11 digits are area code and number; with 55 in front they are 12 or 13.
      if d.len in 10 .. 11: d = BRAZIL & d
    elif home.len > 0 and not d.startsWith(home) and not (d.len >= 12 and countryCodeOf(d).len > 0):
      # 12 digits or more that start with a country code already say their country: a number inside a country
      # hardly has more than 11 without its 0.
      d = home & d
  withoutTrunkZero(d)

proc pairingNumbers*(typed, homeCode: string): seq[string] =
  ## The numbers to try, the likeliest first. Empty: too short to be a number.
  ## A Brazilian mobile may be registered in WhatsApp with or without the ninth digit, so both forms are tried.
  let n = internationalNumber(typed, homeCode)
  if n.len < 8: return
  result.add n
  if countryCodeOf(n) == BRAZIL:
    let local = n[2 .. ^1]            # area code and number
    if local.len == 11 and local[2] == '9':
      result.add BRAZIL & local[0 .. 1] & local[3 .. ^1]
    elif local.len == 10 and local[2] in {'6'..'9'}:
      result.add BRAZIL & local[0 .. 1] & "9" & local[2 .. ^1]

proc tooManyTries*(error: string): bool =
  ## WhatsApp refuses new codes for this number for a while ("429 rate-overlimit"). Each new try counts again.
  "status 429" in error or "rate-overlimit" in error.toLowerAscii()

proc triesOtherForm*(error: string): bool =
  ## A refusal that another form of the number may not get. Not after too many tries: it would count again.
  error.len > 0 and not tooManyTries(error)

proc pairingErrorText*(error: string): string =
  if tooManyTries(error):
    t("O WhatsApp recusou novos códigos para este número por um tempo, porque houve muitas tentativas. " &
      "Espere alguns minutos antes de tentar de novo, ou conecte agora por QR Code.",
      "WhatsApp is refusing new codes for this number for a while, because there were too many tries. " &
      "Wait a few minutes before trying again, or connect now with a QR code.",
      "WhatsApp está rechazando nuevos códigos para este número por un tiempo, porque hubo demasiados intentos. " &
      "Espera unos minutos antes de volver a intentarlo, o conéctate ahora con un código QR.")
  elif error.len > 0:
    t("Não foi possível gerar o código: ", "Couldn't generate the code: ", "No se pudo generar el código: ") & error
  else:
    t("Não foi possível gerar o código de pareamento.", "Couldn't generate the pairing code.",
      "No se pudo generar el código de vinculación.")
