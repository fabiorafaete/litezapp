## WhatsApp accounts on this computer. Each one runs in its own copy of the program, with its own data folder, so all
## of them stay connected and one never touches the data of another. The first account uses the main folder, as before.
import std/[os, strutils]
import app_data, saved_names, i18n
from shortcut_rules import LASTING_PREFIX

const
  MAX_ACCOUNTS* = 9                 ## Ctrl+Shift+1 to Ctrl+Shift+9
  ACCOUNT_FLAG* = "--account="
  BACKGROUND_FLAG* = "--background"
  NAME_FILE = "account_name.txt"
  REMOVED_FILE = "account_removed.flag"
  DELETING_EXT = ".deleting"

var
  severalAccounts* = false          ## kept by refreshAccounts; the window title and the notices read it
  ownName = ""

proc accountFromArguments*(args: openArray[string]): tuple[number: int, background: bool] =
  ## Which account this copy of the program opens. Anything strange opens the first one.
  result.number = 1
  for a in args:
    if a == BACKGROUND_FLAG: result.background = true
    elif a.startsWith(ACCOUNT_FLAG):
      let n = try: parseInt(a[ACCOUNT_FLAG.len .. ^1]) except ValueError: 1
      if n in 1 .. MAX_ACCOUNTS: result.number = n

proc accountArguments*(number: int, background = false): string =
  result = ACCOUNT_FLAG & $number
  if background: result.add " " & BACKGROUND_FLAG

proc isRemoved(number: int): bool = fileExists(accountFolder(number) / REMOVED_FILE)

proc accounts*(): seq[int] =
  ## The accounts of this computer, in order. The first one always exists.
  result = @[1]
  for n in 2 .. MAX_ACCOUNTS:
    if dirExists(accountFolder(n)) and not isRemoved(n): result.add n

proc accountName*(number: int): string =
  ## What the person wrote; without it, "Account 2".
  result = try: readFile(accountFolder(number) / NAME_FILE).strip() except CatchableError: ""
  if result.len == 0: result = t("Conta ", "Account ", "Cuenta ") & $number

proc refreshAccounts*() =
  severalAccounts = accounts().len > 1
  ownName = accountName(accountNumber)

proc nameAccount*(number: int, name: string): bool =
  ## An empty name goes back to "Account 2".
  try:
    writeFile(accountFolder(number) / NAME_FILE, name.strip())
    refreshAccounts()
    true
  except CatchableError: false

proc isPaired*(number: int): bool =
  ## Already signed in, so it can connect by itself.
  fileExists(savedPath(savedPath(accountFolder(number), SESSION_FOLDER), SESSION_PAIRED))

proc programTitle*(): string =
  ## "LiteZapp", or "LiteZapp, Work" when there is another account to be told apart from.
  if severalAccounts: "LiteZapp, " & ownName else: "LiteZapp"

proc noticePrefix*(): string =
  ## Before a notice of a new message: which account received it.
  if severalAccounts: ownName & ": " else: ""

proc withoutKeys(text: string, keys: openArray[string]): string =
  ## A key that ends with a dot stands for every key that starts with it.
  for line in text.splitLines():
    let key = line.split('=')[0].strip()
    var leaves = line.len == 0
    for k in keys:
      if key == k or (k.endsWith(".") and key.startsWith(k)): leaves = true
    if not leaves: result.add line & "\n"

proc copySettings(source, target: string) =
  ## The new account starts with the language, theme, sounds and transcripts of the one it was added from. What cannot
  ## serve two accounts stays behind: the shortcuts of the whole computer, and the choices by chat.
  const
    ONLY_ONE = ["show_shortcut", "atalho_mostrar", LASTING_PREFIX]
    BY_CHAT = ["transcription.auto.chats", "transcricao.auto.conversas"]   # i18n-ok: old key
  for file in ["config.cfg", CHAT_SETTINGS_FILE, SOUNDS_FILE, TRANSCRIPTION_KEYS_FILE]:
    try:
      let old = savedPath(source, file)
      if not fileExists(old): continue
      if file == "config.cfg": writeFile(target / file, withoutKeys(readFile(old), ONLY_ONE))
      elif file == CHAT_SETTINGS_FILE: writeFile(target / file, withoutKeys(readFile(old), BY_CHAT))
      else: copyFile(old, target / file)
    except CatchableError: discard     # only preferences: the account works with the defaults

proc addAccount*(name = ""): int =
  ## Number of the new account, 0 = no more places or the folder could not be created.
  for n in 2 .. MAX_ACCOUNTS:
    let folder = accountFolder(n)
    if dirExists(folder): continue
    try:
      createDir(folder)
      copySettings(accountFolder(accountNumber), folder)
      if name.strip().len > 0: writeFile(folder / NAME_FILE, name.strip())
      refreshAccounts()
      return n
    except CatchableError: return 0
  0

proc markRemoved*(number: int): bool =
  ## It leaves the list at once. Its files are in use by its own copy of the program: see deleteRemovedAccounts.
  if number <= 1: return false
  try:
    writeFile(accountFolder(number) / REMOVED_FILE, "")
    true
  except CatchableError: false

proc deleteRemovedAccounts*() =
  ## Deletes what is left of the accounts the person removed. What is still in use goes the next time.
  let folder = dataRoot() / ACCOUNTS_FOLDER
  if not dirExists(folder): return
  for n in 2 .. MAX_ACCOUNTS:
    if not isRemoved(n): continue
    # The new name comes first: with a file still open nothing moves, and the account is not left in half.
    var copy = 1
    while dirExists(accountFolder(n) & DELETING_EXT & $copy): inc copy
    discard renamePath(accountFolder(n), accountFolder(n) & DELETING_EXT & $copy)
  var left: seq[string]
  for kind, path in walkDir(folder):
    if kind == pcDir and DELETING_EXT in extractFilename(path): left.add path
  for path in left:
    try: removeDir(path)
    except CatchableError: discard
