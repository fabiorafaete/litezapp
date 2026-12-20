## Accounts menu: goes to another account, adds, names and removes. Each account is another copy of the program.

import winim/lean
import accessibility, accounts, app_data, app_log, app_updater, background, i18n, shortcut_names, shortcut_rules, question_dialog, winutil, wppapi
from std/strutils import replace
from call_state import chamadaAtiva
from group_details import pedirTextoCurto

const
  ID_MENU_ACCOUNT = 9020            ## + number of the account, up to 9029
  ID_MENU_ADD_ACCOUNT = 9040
  ID_MENU_NAME_ACCOUNT = 9041
  ID_MENU_REMOVE_ACCOUNT = 9042
  ID_MENU_CLOSE_ALL = 9043
  NAME_LIMIT = 40
  CLOSE_WAIT_MS = 20_000

var
  showAccountInTitle*: proc () {.nimcall.} = nil   ## filled by main_window, which knows the title
  accountsMenu: HMENU = 0
  closingAll* = false               ## "Close all accounts": the others close when this one really does
  removing = false                  ## signing out to remove this account
  closedForUpdate: seq[int]         ## by closeForUpdate: opened again if the update does not go on

proc accountsMenuTitle*(): string = t("Con&tas", "&Accounts", "C&uentas")

proc accountsChanged*() =
  ## An account was added, named or removed, maybe by another copy of the program: the title says the new situation.
  refreshAccounts()
  if showAccountInTitle != nil: showAccountInTitle()

proc fillAccountsMenu*() =
  ## Made again each time it opens: another copy of the program may have added or renamed an account.
  accountsChanged()
  if accountNumber == 1: deleteRemovedAccounts()
  if accountsMenu == 0: return
  while GetMenuItemCount(accountsMenu) > 0: discard DeleteMenu(accountsMenu, 0, MF_BYPOSITION)
  proc add(id: int, label: string, checked = false) =
    discard AppendMenuW(accountsMenu, UINT(if checked: MF_STRING or MF_CHECKED else: MF_STRING), UINT_PTR(id), label)
  for n in accounts():
    var label = "&" & $n & " " & accountName(n).replace("&", "&&")
    if not isPaired(n): label.add t(" (não conectada)", " (not connected)", " (sin conectar)")
    add(ID_MENU_ACCOUNT + n, label & menuKeys(ShortcutAction(saAccount1.ord + n - 1)), checked = n == accountNumber)
  discard AppendMenuW(accountsMenu, MF_SEPARATOR, 0, nil)
  add(ID_MENU_ADD_ACCOUNT, t("&Adicionar conta...", "&Add account...", "&Agregar cuenta..."))
  add(ID_MENU_NAME_ACCOUNT, t("&Nome desta conta...", "&Name of this account...", "&Nombre de esta cuenta..."))
  if accountNumber > 1:
    add(ID_MENU_REMOVE_ACCOUNT, t("&Remover esta conta...", "&Remove this account...", "&Quitar esta cuenta..."))
  if severalAccounts:
    add(ID_MENU_CLOSE_ALL, t("&Fechar todas as contas", "&Close all accounts", "&Cerrar todas las cuentas"))

proc createAccountsMenu*(): HMENU =
  accountsMenu = CreatePopupMenu()
  fillAccountsMenu()
  accountsMenu

proc isAccountsMenu*(menu: HMENU): bool = menu != 0 and menu == accountsMenu

proc startAccount(number: int, hidden: bool): bool =
  let process = startApp(getProgramPath(), accountArguments(number, hidden))
  if process == 0:
    escreverLog("ACCOUNTS: could not open account " & $number)
    return false
  discard CloseHandle(process)
  true

proc openAccount*(number: int) =
  if number notin accounts():
    falar(t("Não há conta ", "There is no account ", "No hay cuenta ") & $number & ".")
  elif number == accountNumber:
    falar(t("Conta já aberta: ", "Account already open: ", "Cuenta ya abierta: ") &
          accountName(number) & ".")
  elif not showAccountWindow(number) and not startAccount(number, hidden = false):
    falar(t("Não foi possível abrir a conta.", "Couldn't open the account.", "No se pudo abrir la cuenta."))

proc openOtherAccounts*() =
  ## The first account brings the others, in the tray, so that all of them receive messages.
  if accountNumber != 1: return
  for n in accounts():
    if n != 1 and isPaired(n) and accountWindow(n) == 0: discard startAccount(n, hidden = true)

proc addNewAccount(hwnd: HWND) =
  if accounts().len >= MAX_ACCOUNTS:
    falar(t("Este computador já tem o máximo de contas: ", "This computer already has the maximum number of accounts: ",
            "Este equipo ya tiene el máximo de cuentas: ") & $MAX_ACCOUNTS & ".")
    return
  var name = ""
  if not pedirTextoCurto(hwnd, t("Adicionar conta", "Add account", "Agregar cuenta"),
      t("Nome da conta, como Trabalho (opcional)", "Account name, such as Work (optional)",
        "Nombre de la cuenta, como Trabajo (opcional)"), "", NAME_LIMIT, name,
      rotuloOk = t("Adicionar", "Add", "Agregar")): return
  let number = addAccount(name)
  if number == 0:
    falar(t("Não foi possível criar a conta.", "Couldn't create the account.", "No se pudo crear la cuenta."))
  else:
    accountsChanged()
    openAccount(number)

proc nameThisAccount(hwnd: HWND) =
  var name = ""
  if not pedirTextoCurto(hwnd, t("Nome desta conta", "Name of this account", "Nombre de esta cuenta"),
      t("Nome", "Name", "Nombre"), accountName(accountNumber), NAME_LIMIT, name): return
  let saved = nameAccount(accountNumber, name)
  accountsChanged()
  falar(if saved: t("Nome da conta: ", "Account name: ", "Nombre de la cuenta: ") &
          accountName(accountNumber) & "."
        else: t("Não foi possível guardar o nome.", "Couldn't save the name.", "No se pudo guardar el nombre."))

proc leaveRemovedAccount(signedOut: bool) =
  if not markRemoved(accountNumber):
    falar(t("Não foi possível remover a conta.", "Couldn't remove the account.", "No se pudo quitar la cuenta."))
    return
  if signedOut: falar(t("Conta removida.", "Account removed.", "Cuenta quitada."))
  else:       # a window, because the person has something to do about it
    discard MessageBoxW(accountWindow(accountNumber), signedOutOnlyHere(), t("Conta removida", "Account removed", "Cuenta quitada"),
                        MB_OK or MB_ICONWARNING)
  if not showAccountWindow(1): discard startAccount(1, hidden = false)
  discard PostMessageW(accountWindow(accountNumber), WM_CLOSE_ACCOUNT, CLOSE_NOW, 0)

proc finishRemoval*(reason: string): bool =
  ## The session ended. True = it was to remove the account, and this copy of the program is closing.
  if not removing: return false
  removing = false
  leaveRemovedAccount(signedOut = reason != signedOutOnlyHere())
  true

proc removeThisAccount(hwnd: HWND) =
  if accountNumber == 1: return
  if not askQuestion(hwnd, t("Remover conta", "Remove account", "Quitar cuenta"),
      t("Deseja remover esta conta? ", "Do you want to remove this account? ", "¿Quieres quitar esta cuenta? ") &
        accountName(accountNumber),
      t("Este dispositivo será desconectado dessa conta, e as conversas e as mídias dela serão apagadas deste " &
        "computador. No celular, nada é apagado.\n\nAs outras contas não mudam.",
        "This device will be disconnected from that account, and its chats and media will be deleted from this " &
        "computer. Nothing is deleted from the phone.\n\nThe other accounts do not change.",
        "Este dispositivo se desconectará de esa cuenta, y sus chats y archivos se eliminarán de este equipo. " &
        "En el teléfono no se elimina nada.\n\nLas demás cuentas no cambian."),
      t("Remover", "Remove", "Quitar"), t("Cancelar", "Cancel", "Cancelar")): return
  if not isPaired(accountNumber): leaveRemovedAccount(signedOut = true)
  elif whatsAppThreadEnded(): leaveRemovedAccount(signedOut = false)
  else:
    removing = true
    falar(t("Removendo a conta. Aguarde.", "Removing the account. Please wait.", "Quitando la cuenta. Espera."))
    enviarComando(CMD_SAIR)          # goes on in finishRemoval

proc answerCloseRequest*(step: WPARAM): LRESULT =
  ## Another copy asks this one to close: first whether it can, and only then to do it.
  if step == CLOSE_ASK and chamadaAtiva(): CLOSE_IN_CALL else: CLOSE_ACCEPTED

proc askToClose(number: int, step: WPARAM): LRESULT =
  ## 0 = it did not answer.
  let window = accountWindow(number)
  if window == 0: return CLOSE_ACCEPTED
  var answer: DWORD_PTR
  if SendMessageTimeoutW(window, WM_CLOSE_ACCOUNT, step, 0, SMTO_ABORTIFHUNG, 5000, addr answer) == 0: return 0
  cast[LRESULT](answer)

proc closeOtherAccounts*() =
  for n in 1 .. MAX_ACCOUNTS:
    if n != accountNumber: discard askToClose(n, CLOSE_NOW)

proc closeForUpdate*(): string {.nimcall, gcsafe.} =
  ## Before the files of the program change: the other copies use the same files. "" = all closed; otherwise why not.
  ## Runs in the thread of the update.
  {.cast(gcsafe).}:
    for n in 1 .. MAX_ACCOUNTS:
      if n != accountNumber and askToClose(n, CLOSE_ASK) == CLOSE_IN_CALL:
        return t("Há uma ligação em andamento em outra conta: ", "There is a call in progress in another account: ",
                 "Hay una llamada en curso en otra cuenta: ") & accountName(n) &
               t(". Atualize quando ela terminar.", ". Update when it ends.", ". Actualiza cuando termine.")
    closedForUpdate.setLen(0)
    var waiting: seq[HANDLE]
    defer:
      for h in waiting: discard CloseHandle(h)
    for n in 1 .. MAX_ACCOUNTS:
      let window = accountWindow(n)
      if n == accountNumber or window == 0: continue
      var pid: DWORD
      discard GetWindowThreadProcessId(window, addr pid)
      let process = OpenProcess(SYNCHRONIZE, FALSE, pid)
      if process != 0: waiting.add process
      closedForUpdate.add n
      discard askToClose(n, CLOSE_NOW)
    for h in waiting:
      if WaitForSingleObject(h, CLOSE_WAIT_MS) != WAIT_OBJECT_0:
        return t("Outra conta do LiteZapp não fechou. Feche-a e tente atualizar de novo.",
                 "Another LiteZapp account didn't close. Close it and try to update again.",
                 "Otra cuenta de LiteZapp no se cerró. Ciérrala e intenta actualizar de nuevo.")
  ""

proc reopenAfterUpdate*() {.nimcall, gcsafe.} =
  ## The update did not go on: the accounts it closed come back, in the tray.
  {.cast(gcsafe).}:
    for n in closedForUpdate: discard startAccount(n, hidden = true)
    closedForUpdate.setLen(0)

proc handleAccountCommand*(hwnd: HWND, id: int): bool =
  case id
  of ID_MENU_ACCOUNT + 1 .. ID_MENU_ACCOUNT + MAX_ACCOUNTS: openAccount(id - ID_MENU_ACCOUNT)
  of ID_MENU_ADD_ACCOUNT: addNewAccount(hwnd)
  of ID_MENU_NAME_ACCOUNT: nameThisAccount(hwnd)
  of ID_MENU_REMOVE_ACCOUNT: removeThisAccount(hwnd)
  of ID_MENU_CLOSE_ALL:
    closingAll = true
    discard PostMessageW(hwnd, WM_CLOSE_ACCOUNT, CLOSE_ALL, 0)
  else: return false
  true
