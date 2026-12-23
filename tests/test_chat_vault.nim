## Protection of the locked chats: the PIN, the recovery key, the secret code, and what stays in the file.
import std/[os, strutils, unittest]
import app_data, chat_vault, saved_names

const
  PIN = "482915"
  CODE = "Maçã Verde"

suite "what can be typed":
  test "the PIN has 6 to 12 digits":
    for pin in ["123456", "123456789012"]: check validPin(pin)
    for pin in ["", "12345", "1234567890123", "12345a", "12 456", "١٢٣٤٥٦"]: check not validPin(pin)

  test "the code has 4 to 64 characters, spaces around do not count":
    check validCode("abcd") and validCode("maçã") and validCode("a".repeat(64))
    check not validCode("  abc  ") and not validCode("a".repeat(65)) and not validCode("")

suite "opening":
  let (created, key) = newVault(PIN, CODE, hideRow = true)

  test "without a PIN nothing is protected":
    check not ChatVault().protects and not ChatVault().isSecretCode("abcd")
    check created.protects and created.hideRow and created.autoClose == 5
    check ChatVault(unreadable: true).protects

  test "three wrong PINs make even the right one wait":
    var v = created
    check v.tryPin(PIN, 1000)
    for _ in 1 .. 2: check not v.tryPin("000000", 1000)
    check v.secondsToWait(1000) == 0
    check not v.tryPin("000000", 1000)
    check v.secondsToWait(1000) == WAIT_SECONDS
    check not v.tryPin(PIN, 1029)
    v = parseVault(v.toText())               # closing the program does not skip the wait
    check v.secondsToWait(1010) == 20
    check v.secondsToWait(5) == WAIT_SECONDS  # the clock went back
    check v.tryPin(PIN, 1030)

  test "a clock that goes back does not stretch the wait":
    var v = created
    for _ in 1 .. 3: check not v.tryPin("000000", 1_000_000)
    check not v.tryPin(PIN, 1000)
    check v.secondsToWait(1010) == 20
    check v.tryPin(PIN, 1030)

  test "the PIN and the code cannot be the same":
    var v = created
    check v.samePinAndCode(code = " " & PIN & " ") and not v.samePinAndCode(code = "outra")
    v.setCode("777777")
    check v.samePinAndCode(pin = "777777") and not v.samePinAndCode(pin = "888888")

  test "a right PIN forgets the wrong ones":
    var v = created
    for _ in 1 .. 2: check not v.tryPin("000000", 1000)
    check v.tryPin(PIN, 1000)
    check not v.tryPin("000000", 1000) and v.secondsToWait(1000) == 0

  test "the code ignores capital letters, and the recovery key serves in its place":
    check created.isSecretCode(" maçã VERDE ")
    check created.isSecretCode(key) and created.isRecoveryKey(key.toLowerAscii().replace("-", " "))
    for wrong in ["maca verde", PIN, "", "maçã"]: check not created.isSecretCode(wrong)

  test "the search hides what may be the PIN, only while the row is hidden":
    for typed in ["4", "48291", PIN, "123456789012"]: check created.mayBePin(typed)
    for typed in ["", "Ana", "48291a", "5511987654321"]: check not created.mayBePin(typed)
    var v = created
    v.hideRow = false
    check not v.mayBePin(PIN) and not ChatVault(hideRow: true).mayBePin(PIN)

  test "a new PIN brings a new recovery key":
    var v = created
    let newKey = v.setPin("777777")
    check newKey != key and v.isRecoveryKey(newKey) and not v.isRecoveryKey(key)
    check v.tryPin("777777", 0) and not v.tryPin(PIN, 0)
    v.setCode("outra")
    check v.isSecretCode("outra") and not v.isSecretCode(CODE)

suite "the file":
  test "keeps everything, and none of the secrets":
    var (v, key) = newVault(PIN, CODE, hideRow = true)
    v.autoClose = 0
    check v.save()
    let raw = readFile(dirDados() / CHAT_VAULT_FILE)
    for secret in [PIN, CODE, key, "version"]: check secret notin raw
    check PIN notin v.toText() and key notin v.toText()
    var again = loadVault()
    check again == v and again.tryPin(PIN, 0)
    check deleteVault() and not loadVault().protects

  test "a file in use no longer counts, and leaves later":
    check newVault(PIN, CODE, hideRow = true).vault.save()
    let held = open(dirDados() / CHAT_VAULT_FILE)        # Windows does not delete an open file
    check deleteVault()
    check fileExists(dirDados() / CHAT_VAULT_FILE) and not loadVault().protects
    held.close()
    check not loadVault().protects and not fileExists(dirDados() / CHAT_VAULT_FILE)
    check newVault(PIN, CODE, hideRow = true).vault.save() and loadVault().protects
    check deleteVault() and not loadVault().protects

  test "a damaged file keeps the chats closed":
    writeFile(dirDados() / CHAT_VAULT_FILE, "damaged")
    var v = loadVault()
    check v.unreadable and v.protects and not v.tryPin(PIN, 0) and not v.isSecretCode(CODE)
    check deleteVault()

  test "a part missing or cut is an error, not an open vault":
    let text = newVault(PIN, CODE, hideRow = false).vault.toText()
    for name in ["version", "pin", "key", "code"]:
      var left: seq[string]
      for line in text.splitLines():
        if not line.startsWith(name & "="): left.add line
      checkpoint name
      expect ValueError: discard parseVault(left.join("\n"))
    expect ValueError: discard parseVault(text[0 .. ^10])
