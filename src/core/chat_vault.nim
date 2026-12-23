## Protection of the locked chats, as in WinZapp (github.com/gabrielhhaber/WinZapp_Python, GPL-3.0): a PIN of this
## computer, a recovery key for who forgets it, and a secret code that opens them when their row is hidden.
## No window here. The locked chats themselves are kept by wpp_chat_state: this only says who may see them.
##
## The PIN, the key and the code are never saved, only what is needed to check them. The file is also protected by the
## Windows account (DPAPI). Each WhatsApp account has its own.

import std/[os, strutils, unicode]
import app_data, app_log, db_key, saved_names

const
  PIN_MIN* = 6
  PIN_MAX* = 12
  CODE_MIN* = 4
  CODE_MAX* = 64
  AUTO_CLOSE_MINUTES* = [5, 15, 30, 60, 0]   ## 0 = never
  MAX_TRIES = 3
  WAIT_SECONDS* = 30
  ROUNDS = 210_000
  SALT_BYTES = 16
  HASH_BYTES = 32
  KEY_LETTERS = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"   # 32 letters, without the ones that look or sound alike
  KEY_LENGTH = 20
  KEY_GROUP = 4

type
  Secret = object
    salt, hash: string

  ChatVault* = object
    unreadable*: bool          ## the file is damaged: the chats stay closed, and no PIN opens them
    hideRow*: bool             ## no "Locked chats" row in the list
    autoClose*: int            ## minutes without using the program; one of AUTO_CLOSE_MINUTES
    tries: int                 ## wrong PINs in a row
    waitUntil: int64           ## Unix seconds; until then no PIN is accepted, also after opening the program again
    pin, key, code: Secret

proc newSecret(value: string): Secret =
  result.salt = randomBytes(SALT_BYTES)
  result.hash = pbkdf2("SHA512", value, result.salt, ROUNDS, HASH_BYTES)
  if result.hash.len != HASH_BYTES: raise newException(IOError, "Windows could not derive the key.")

proc matches(s: Secret, value: string): bool =
  value.len > 0 and s.hash.len == HASH_BYTES and
    iguaisTempoConstante(s.hash, pbkdf2("SHA512", value, s.salt, ROUNDS, HASH_BYTES))

# ------------------------------------------------------------------ what can be typed

func validPin*(pin: string): bool = pin.len in PIN_MIN .. PIN_MAX and pin.allCharsInSet(Digits)

proc cleanCode(code: string): string =
  ## Capital letters and spaces around do not matter.
  unicode.toLower(unicode.strip(code))

proc validCode*(code: string): bool = cleanCode(code).runeLen in CODE_MIN .. CODE_MAX

func cleanKey(key: string): string =
  for c in key.toUpperAscii():
    if c in KEY_LETTERS: result.add c

proc newRecoveryKey(): string =
  ## "ABCD-EFGH-JKLM-NPQR-STUV"
  for i, b in randomBytes(KEY_LENGTH):
    if i > 0 and i mod KEY_GROUP == 0: result.add '-'
    result.add KEY_LETTERS[ord(b) mod KEY_LETTERS.len]

# ------------------------------------------------------------------ using it

func configured*(v: ChatVault): bool = v.pin.hash.len > 0

func protects*(v: ChatVault): bool = v.unreadable or v.configured

proc newVault*(pin, code: string, hideRow: bool): tuple[vault: ChatVault, recoveryKey: string] =
  ## The key is shown to the person this once.
  doAssert validPin(pin) and validCode(code)
  result.recoveryKey = newRecoveryKey()
  result.vault = ChatVault(hideRow: hideRow, autoClose: AUTO_CLOSE_MINUTES[0], pin: newSecret(pin),
                           key: newSecret(cleanKey(result.recoveryKey)), code: newSecret(cleanCode(code)))

func secondsToWait*(v: ChatVault, now: int64): int =
  ## Never more than WAIT_SECONDS, also if the clock of the computer goes back.
  int(clamp(v.waitUntil - now, 0, WAIT_SECONDS))

proc tryPin*(v: var ChatVault, pin: string, now: int64): bool =
  ## Counts the wrong ones: after three, WAIT_SECONDS without trying. Save the vault afterwards.
  if v.waitUntil - now > WAIT_SECONDS: v.waitUntil = now + WAIT_SECONDS   # the clock went back: the wait starts over
  if v.secondsToWait(now) > 0: return false
  v.waitUntil = 0
  if v.pin.matches(pin):
    v.tries = 0
    return true
  inc v.tries
  if v.tries >= MAX_TRIES:
    v.tries = 0
    v.waitUntil = now + WAIT_SECONDS

proc isRecoveryKey*(v: ChatVault, key: string): bool =
  let clean = cleanKey(key)
  clean.len == KEY_LENGTH and v.key.matches(clean)

proc isSecretCode*(v: ChatVault, typed: string): bool =
  ## Also the recovery key, for who forgot the code: it only leads to the question of the PIN.
  v.configured and validCode(typed) and (v.code.matches(cleanCode(typed)) or v.isRecoveryKey(typed))

func mayBePin*(v: ChatVault, typed: string): bool =
  ## Whether the search field shows dots: with the row hidden the PIN opens the chats from there, and it starts with its
  ## first digit. A phone number of up to PIN_MAX digits gets the dots too, and is searched as always.
  v.configured and v.hideRow and typed.len in 1 .. PIN_MAX and typed.allCharsInSet(Digits)

proc samePinAndCode*(v: ChatVault, pin = "", code = ""): bool =
  ## Whether a new PIN is the current code, or a new code the current PIN: the search field shows what is typed.
  (pin.len > 0 and v.code.matches(cleanCode(pin))) or (code.len > 0 and v.pin.matches(cleanCode(code)))

proc setPin*(v: var ChatVault, pin: string): string =
  ## Returns the new recovery key; the earlier one no longer works.
  doAssert validPin(pin)
  result = newRecoveryKey()
  v.pin = newSecret(pin)
  v.key = newSecret(cleanKey(result))
  v.tries = 0
  v.waitUntil = 0

proc setCode*(v: var ChatVault, code: string) =
  doAssert validCode(code)
  v.code = newSecret(cleanCode(code))

# ------------------------------------------------------------------ the file

func toText*(v: ChatVault): string =
  result = "version=1\nhide_row=" & $ord(v.hideRow) & "\nauto_close=" & $v.autoClose & "\ntries=" & $v.tries &
           "\nwait_until=" & $v.waitUntil & "\n"
  for (name, s) in {"pin": v.pin, "key": v.key, "code": v.code}:
    result.add name & "=" & toHex(s.salt) & "," & toHex(s.hash) & "\n"

proc parseVault*(text: string): ChatVault =
  ## Raises ValueError if anything is missing: a half-read vault would leave the chats open.
  var version = ""
  for line in text.splitLines():
    let at = line.find('=')
    if at < 0: continue
    let value = line[at + 1 .. ^1]
    proc secret(): Secret =
      let parts = value.split(',')
      if parts.len != 2: raise newException(ValueError, "Bad secret")
      result = Secret(salt: parseHexStr(parts[0]), hash: parseHexStr(parts[1]))
      if result.salt.len != SALT_BYTES or result.hash.len != HASH_BYTES: raise newException(ValueError, "Bad secret")
    case line[0 ..< at]
    of "version": version = value
    of "hide_row": result.hideRow = value == "1"
    of "auto_close": result.autoClose = parseInt(value)
    of "tries": result.tries = parseInt(value)
    of "wait_until": result.waitUntil = parseBiggestInt(value)
    of "pin": result.pin = secret()
    of "key": result.key = secret()
    of "code": result.code = secret()
    else: discard
  if version != "1" or result.pin.hash.len == 0 or result.key.hash.len == 0 or result.code.hash.len == 0:
    raise newException(ValueError, "Incomplete vault")
  if result.autoClose notin AUTO_CLOSE_MINUTES: result.autoClose = AUTO_CLOSE_MINUTES[0]

proc vaultFile(): string = dirDados() / CHAT_VAULT_FILE

proc deletedMark(): string = dirDados() / CHAT_VAULT_DELETED_FILE

proc finishDeletion(): bool =
  ## Another program may have held the file when it had to go. true = nothing is left to delete.
  if not fileExists(deletedMark()): return true
  tryRemoveFile(vaultFile()) and tryRemoveFile(deletedMark())

proc loadVault*(): ChatVault =
  if not finishDeletion(): return       # it is of an account that left
  if not fileExists(vaultFile()): return
  try: result = parseVault(desprotegerDados(readFile(vaultFile())))
  except CatchableError:
    registrarExcecao("Could not read the protection of the locked chats")
    result = ChatVault(unreadable: true)

proc save*(v: ChatVault): bool =
  ## The new file is ready before the old one leaves: a power cut must not leave the chats without protection.
  let path = vaultFile()
  if not finishDeletion(): return false
  try:
    writeFile(path & ".tmp", protegerDados(v.toText()))
    moveFile(path & ".tmp", path)
    result = true
  except CatchableError: registrarExcecao("Could not save the protection of the locked chats")

proc deleteVault*(): bool =
  ## If the file is in use, a mark says that it no longer counts, and it is deleted later.
  if not fileExists(vaultFile()): return true
  try:
    writeFile(deletedMark(), "")
    discard finishDeletion()
    result = true
  except CatchableError: registrarExcecao("Could not delete the protection of the locked chats")
