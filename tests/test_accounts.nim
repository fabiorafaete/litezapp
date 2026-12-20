## Several WhatsApp accounts: each one with its own folder, and the first one where it always was.
import std/[os, strutils, unittest]
import accounts, app_data, saved_names

suite "accounts":
  let root = getTempDir() / "litezapp_test_accounts"
  let before = getEnv("LOCALAPPDATA")
  setup:
    removeDir(root)
    putEnv("LOCALAPPDATA", root)
    accountNumber = 1
    createDir(dirDados())
    refreshAccounts()
  teardown:
    accountNumber = 1
    putEnv("LOCALAPPDATA", before)
    removeDir(root)

  test "which account the command line opens":
    check accountFromArguments([]) == (1, false)
    check accountFromArguments(["--account=3", "--background"]) == (3, true)
    check accountFromArguments([accountArguments(2)]) == (2, false)
    for strange in ["--account=", "--account=x", "--account=0", "--account=-1", "--account=10", "--account=../2"]:
      check accountFromArguments([strange]).number == 1

  test "one account: nothing changes":
    check accounts() == @[1] and dirDados() == root / "liteZapp"
    check programTitle() == "LiteZapp" and noticePrefix() == ""

  test "each one has its folder, and the title tells them apart":
    check addAccount(" Work ") == 2
    check accounts() == @[1, 2] and severalAccounts
    accountNumber = 2
    refreshAccounts()
    check dirDados() == root / "liteZapp" / "accounts" / "2"
    check programTitle() == "LiteZapp, Work" and noticePrefix() == "Work: "
    check statusTempFolder().endsWith("Status2")
    check nameAccount(2, "")
    check accountName(2).endsWith(" 2")

  test "a new one copies the choices, but not what serves only one":
    writeFile(dirDados() / "config.cfg", "theme=dark\nshow_shortcut=3,76\nglobal_shortcut.search=3,80\nshortcut.reply=2,75\n")
    writeFile(dirDados() / CHAT_SETTINGS_FILE, "transcription.mode=manual\ntranscription.auto.chats=1@c.us\n")
    writeFile(dirDados() / SOUNDS_FILE, "volume=40\n")
    writeFile(dirDados() / "litezapp.db", "chats")
    check addAccount() == 2
    let folder = accountFolder(2)
    check readFile(folder / "config.cfg") == "theme=dark\nshortcut.reply=2,75\n"
    check readFile(folder / CHAT_SETTINGS_FILE) == "transcription.mode=manual\n"
    check readFile(folder / SOUNDS_FILE) == "volume=40\n"
    check not fileExists(folder / "litezapp.db") and not isPaired(2)

  test "signed in is told by the session of that account":
    check addAccount() == 2
    createDir(accountFolder(2) / SESSION_FOLDER)
    writeFile(accountFolder(2) / SESSION_FOLDER / SESSION_PAIRED, "paired")
    check isPaired(2) and not isPaired(1)

  test "removed: leaves the list at once, and the files go when nothing uses them":
    check addAccount() == 2 and addAccount() == 3
    check not markRemoved(1)
    let inUse = open(accountFolder(2) / "litezapp.db", fmWrite)
    check markRemoved(2) and accounts() == @[1, 3]
    deleteRemovedAccounts()
    check dirExists(accountFolder(2)) and accounts() == @[1, 3]     # still open: not left in half
    inUse.close()
    deleteRemovedAccounts()
    var left: seq[string]
    for _, path in walkDir(root / "liteZapp" / "accounts"): left.add path.extractFilename
    check left == @["3"] and dirExists(dirDados())
    check addAccount() == 2

  test "no more than the limit":
    for n in 2 .. MAX_ACCOUNTS: check addAccount() == n
    check addAccount() == 0 and accounts().len == MAX_ACCOUNTS
