## Who may see the locked chats: the PIN of this computer (chat_vault) or, without one, the secret code created in
## WhatsApp. Only this module keeps them. What leaves the screen when they close is in locked_chats_session.

import std/[strutils, times]
import winim/lean
import accessibility, chat_vault, i18n, locked_chats_dialogs, question_dialog
from db_key import conferirSenhaUsuario
from group_details import pedirTextoCurto
from protobuf_mini import decodificarSenhaUsuario

var
  secretCode: string            ## WhatsApp's UserPassword, in bytes; empty = the person has no code
  vault: ChatVault
  vaultLoaded = false
  isOpen = false                ## the PIN was typed and the chats were not closed yet
  closeVaultHook*: proc (focusList: bool) {.nimcall.} = nil    ## takes the locked chats off the screen
  vaultChanged*: proc () {.nimcall.} = nil                      ## the PIN or the options changed

proc loaded(): var ChatVault =
  if not vaultLoaded:
    vaultLoaded = true
    vault = loadVault()
  vault

proc forgetVault*() =
  ## Read again when needed. The file is deleted by the core, together with the chats it protects.
  vaultLoaded = false
  isOpen = false

proc setSecretCode*(hex: string) =
  ## EV_CODIGO_TRANCADAS: the code created in WhatsApp, in hexadecimal ("" = no code).
  secretCode = ""
  if hex.len > 0:
    try: secretCode = parseHexStr(hex)
    except ValueError: discard

proc hasProtection*(): bool = loaded().protects or secretCode.len > 0

proc vaultOpen*(): bool = isOpen

proc mayShowLocked*(): bool =
  ## Whether a locked chat may be on the screen now, outside its own list.
  isOpen or not loaded().protects

proc lockedRowHidden*(): bool = loaded().hideRow

proc minutesToClose*(): int = loaded().autoClose

proc closeVault*(focusList = true) =
  if isOpen and closeVaultHook != nil: closeVaultHook(focusList)

proc setClosed*() = isOpen = false    ## for closeVaultHook

# ------------------------------------------------------------------ the PIN

proc keep(changed: ChatVault): bool =
  ## Only what is in the file counts: a PIN that was not saved would be lost with the program.
  result = changed.save()
  if result: vault = changed
  else: falar(t("Não foi possível salvar.", "Couldn't save.", "No se pudo guardar."))

proc pinField(label: string): FormField = FormField(label: label, password: true, limit: PIN_MAX)

proc newPinFields(): seq[FormField] =
  @[pinField(t("Novo PIN, de 6 a 12 números", "New PIN, 6 to 12 digits", "PIN nuevo, de 6 a 12 números")),
    pinField(t("Repita o novo PIN", "Repeat the new PIN", "Repite el PIN nuevo"))]

proc codeField(): FormField =
  FormField(label: t("Código secreto para a pesquisa, com 4 caracteres ou mais", "Secret code for the search, 4 characters or more",
                     "Código secreto para la búsqueda, con 4 caracteres o más"), limit: CODE_MAX)

proc pinProblem(pin, repeated: string, first: int): FormProblem =
  if not validPin(pin):
    (first, t("O PIN precisa ter de 6 a 12 números.", "The PIN needs 6 to 12 digits.", "El PIN necesita de 6 a 12 números."))
  elif pin != repeated:
    (first + 1, t("Os dois PINs são diferentes.", "The two PINs are different.", "Los dos PIN son diferentes."))
  else: (0, "")

proc newPinProblem(pin, repeated: string, first: int): FormProblem =
  ## Also compares it with the code that is already saved.
  result = pinProblem(pin, repeated, first)
  if result.text.len == 0 and vault.samePinAndCode(pin = pin):
    result = (first, t("O PIN precisa ser diferente do código secreto.", "The PIN must be different from the secret code.",
                       "El PIN tiene que ser diferente del código secreto."))

proc codeProblem(code, pin: string, field: int): FormProblem =
  if not validCode(code):
    (field, t("O código precisa ter 4 caracteres ou mais.", "The code needs 4 characters or more.",
              "El código necesita 4 caracteres o más."))
  elif code.strip() == pin or vault.samePinAndCode(code = code):      # the search field shows what is typed
    (field, t("O código precisa ser diferente do PIN.", "The code must be different from the PIN.",
              "El código tiene que ser diferente del PIN."))
  else: (0, "")

proc currentPinProblem(pin: string): FormProblem =
  ## Tries the PIN and keeps the count of the wrong ones.
  let now = getTime().toUnix()
  let before = loaded()
  let right = vault.tryPin(pin, now)
  if vault != before: discard vault.save()
  if right: return (0, "")
  let seconds = vault.secondsToWait(now)
  if seconds > 0:
    (0, t("Muitas tentativas. Espere ", "Too many tries. Wait ", "Demasiados intentos. Espera ") & $seconds &
        t(" segundos.", " seconds.", " segundos."))
  else: (0, t("PIN incorreto.", "Incorrect PIN.", "PIN incorrecto."))

proc unreadableWarning(): bool =
  ## The way out is the one that also deletes the chats: anything else would open them to anyone.
  if not loaded().unreadable: return false
  falar(t("Não foi possível ler a proteção das conversas trancadas. Para refazer, desconecte este dispositivo e conecte de novo.",
          "The protection of the locked chats could not be read. To start over, disconnect this device and connect again.",
          "No se pudo leer la protección de los chats bloqueados. Para rehacerla, desconecta este dispositivo y vuelve a conectarlo."))
  true

proc useNewPin(parent: HWND, pin: string): bool =
  ## The new PIN only counts after the person keeps the new recovery key.
  var changed = vault
  let key = changed.setPin(pin)
  if not showRecoveryKey(parent, key) or not keep(changed): return false
  falar(t("PIN trocado. A chave de recuperação anterior não vale mais.", "PIN changed. The earlier recovery key no longer works.",
          "PIN cambiado. La clave de recuperación anterior ya no sirve."))
  true

proc recoverPin(parent: HWND): bool =
  var values: seq[string]
  let fields = @[FormField(label: t("Chave de recuperação", "Recovery key", "Clave de recuperación"), limit: 40)] & newPinFields()
  if askForm(parent, t("Esqueci o PIN", "Forgot the PIN", "Olvidé el PIN"),
      t("Digite a chave que você guardou ao criar o PIN e escolha outro PIN.",
        "Type the key you kept when you created the PIN and choose another PIN.",
        "Escribe la clave que guardaste al crear el PIN y elige otro PIN."),
      fields, t("Trocar PIN", "Change PIN", "Cambiar PIN"), values, proc (v: seq[string]): FormProblem =
        if not vault.isRecoveryKey(v[0]):
          return (0, t("Chave de recuperação incorreta.", "Incorrect recovery key.", "Clave de recuperación incorrecta."))
        newPinProblem(v[1], v[2], 1)) != faOk: return false
  useNewPin(parent, values[1])

proc askPin(parent: HWND): bool =
  if unreadableWarning(): return false
  while true:
    var values: seq[string]
    case askForm(parent, t("Conversas trancadas", "Locked chats", "Chats bloqueados"),
        t("Digite o PIN para continuar.", "Type the PIN to continue.", "Escribe el PIN para continuar."),
        @[pinField("PIN")], t("Abrir", "Open", "Abrir"), values,
        proc (v: seq[string]): FormProblem = currentPinProblem(v[0]),
        extraLabel = t("Esqueci o PIN", "Forgot the PIN", "Olvidé el PIN"))
    of faOk: return true
    of faCancel: return false
    of faExtra:
      if recoverPin(parent): return true

proc unlock(parent: HWND): bool =
  if not isOpen: isOpen = askPin(parent)
  isOpen

proc mayOpenLockedChat*(parent: HWND): bool =
  ## Before a locked chat is opened from anywhere but its list. The secret code of WhatsApp only keeps the list.
  mayShowLocked() or unlock(parent)

proc isLockedChatsCode*(typed: string): bool =
  ## Typed in the search of the chats, while the row is hidden.
  loaded().hideRow and vault.isSecretCode(typed)

proc mayBePinInSearch*(typed: string): bool = loaded().mayBePin(typed)

proc openByPin*(typed: string): tuple[opened: bool, wait: string] =
  ## The PIN typed in the search, while the row is hidden: opens without asking for it again. A wrong one counts as in
  ## the PIN window, but says nothing: it may be a phone number. `wait` = what to say after too many wrong ones.
  if not loaded().mayBePin(typed) or not validPin(typed): return
  let problem = currentPinProblem(typed)
  if problem.text.len == 0:
    isOpen = true
    result.opened = true
  elif vault.secondsToWait(getTime().toUnix()) > 0: result.wait = problem.text

proc mayOpenLockedChats*(parent, list: HWND): bool =
  ## Without a PIN nor a code in WhatsApp, goes straight in. The PIN takes the place of the code of WhatsApp.
  ## The focus goes back to the list before anything is said: moving it later could cut the message.
  if loaded().protects:
    result = unlock(parent)
    discard SetFocus(list)
    return
  if secretCode.len == 0: return true
  let stored = decodificarSenhaUsuario(secretCode)
  var typed = ""
  let confirmed = pedirTextoCurto(parent, t("Conversas trancadas", "Locked chats", "Chats bloqueados"),
                         t("Código secreto", "Secret code", "Código secreto"), "", 64, typed,
                         rotuloOk = t("Abrir", "Open", "Abrir"), senha = true)
  discard SetFocus(list)
  if not confirmed: return false
  result = conferirSenhaUsuario(stored.transformador, stored.sal, stored.iteracoes, stored.dado, typed)
  if not result: falar(t("Código secreto incorreto.", "Incorrect secret code.", "Código secreto incorrecto."))

# ------------------------------------------------------------------ Settings

proc createProtection(parent: HWND): bool =
  var values: seq[string]
  var hideRow = true
  let fields = newPinFields() & @[codeField()]
  if askForm(parent, t("Proteger as conversas trancadas", "Protect the locked chats", "Proteger los chats bloqueados"),
      t("Um só PIN abre todas as conversas trancadas, neste computador. Com a linha oculta, digite o PIN ou o código secreto na pesquisa de conversas.",
        "One PIN opens every locked chat, on this computer. With the row hidden, type the PIN or the secret code in the chat search.",
        "Un solo PIN abre todos los chats bloqueados, en este equipo. Con la fila oculta, escribe el PIN o el código secreto en la búsqueda de chats."),
      fields, t("Continuar", "Continue", "Continuar"), values, proc (v: seq[string]): FormProblem =
        result = pinProblem(v[0], v[1], 0)
        if result.text.len == 0: result = codeProblem(v[2], v[0], 2),
      checkLabel = t("Ocultar a linha Conversas trancadas", "Hide the Locked chats row", "Ocultar la fila Chats bloqueados"),
      checked = hideRow.addr) != faOk: return false
  let (created, key) = newVault(values[0], values[2], hideRow)
  if not showRecoveryKey(parent, key) or not keep(created): return false
  isOpen = false
  falar(if hideRow:
          t("Conversas trancadas protegidas e ocultas. Para abrir, digite o PIN ou o código secreto na pesquisa de conversas e pressione Enter.",
            "Locked chats protected and hidden. To open them, type the PIN or the secret code in the chat search and press Enter.",
            "Chats bloqueados protegidos y ocultos. Para abrirlos, escribe el PIN o el código secreto en la búsqueda de chats y pulsa Enter.")
        else: t("Conversas trancadas protegidas.", "Locked chats protected.", "Chats bloqueados protegidos."))
  true

proc changePin(parent: HWND) =
  var values: seq[string]
  if askForm(parent, t("Trocar o PIN", "Change the PIN", "Cambiar el PIN"),
      t("O LiteZapp vai criar outra chave de recuperação.", "LiteZapp will create another recovery key.",
        "LiteZapp creará otra clave de recuperación."),
      newPinFields(), t("Trocar PIN", "Change PIN", "Cambiar PIN"), values,
      proc (v: seq[string]): FormProblem = newPinProblem(v[0], v[1], 0)) == faOk:
    discard useNewPin(parent, values[0])

proc changeCode(parent: HWND) =
  var values: seq[string]
  if askForm(parent, t("Trocar o código secreto", "Change the secret code", "Cambiar el código secreto"),
      t("É o que você digita na pesquisa de conversas quando a linha está oculta.",
        "It is what you type in the chat search when the row is hidden.",
        "Es lo que escribes en la búsqueda de chats cuando la fila está oculta."),
      @[codeField()], t("Salvar", "Save", "Guardar"), values,
      proc (v: seq[string]): FormProblem = codeProblem(v[0], "", 0)) != faOk: return
  var changed = vault
  changed.setCode(values[0])
  if keep(changed): falar(t("Código secreto trocado.", "Secret code changed.", "Código secreto cambiado."))

proc removeProtection(parent: HWND): bool =
  if not askQuestion(parent, t("Remover a proteção", "Remove the protection", "Quitar la protección"),
      t("Remover o PIN das conversas trancadas?", "Remove the PIN of the locked chats?", "¿Quitar el PIN de los chats bloqueados?"),
      t("As conversas continuam trancadas, e a linha Conversas trancadas volta para a lista.\n\n" &
        "Se você tem um código secreto no celular, o LiteZapp volta a pedir esse código.",
        "The chats stay locked, and the Locked chats row goes back to the list.\n\n" &
        "If you have a secret code on your phone, LiteZapp asks for that code again.",
        "Los chats siguen bloqueados, y la fila Chats bloqueados vuelve a la lista.\n\n" &
        "Si tienes un código secreto en el teléfono, LiteZapp vuelve a pedir ese código."),
      t("Remover", "Remove", "Quitar"), t("Cancelar", "Cancel", "Cancelar")): return false
  if not deleteVault():
    falar(t("Não foi possível remover.", "Couldn't remove it.", "No se pudo quitar."))
    return false
  forgetVault()
  falar(t("Proteção removida.", "Protection removed.", "Protección quitada."))
  true

proc timeNames(): seq[string] =
  for m in AUTO_CLOSE_MINUTES:
    result.add(if m == 0: t("Nunca", "Never", "Nunca")
               elif m == 60: t("1 hora sem uso", "1 hour without use", "1 hora sin uso")
               else: $m & t(" minutos sem uso", " minutes without use", " minutos sin uso"))

proc manageProtection*(parent: HWND) =
  ## Button in Settings > General. Creates the PIN or, with one, asks for it and shows the options.
  if unreadableWarning(): return
  if not vault.protects:
    if not createProtection(parent): return
  else:
    if not askPin(parent): return
    var options = LockedOptions(hideRow: vault.hideRow, minutes: max(0, AUTO_CLOSE_MINUTES.find(vault.autoClose)))
    let saved = editLockedOptions(parent, options, timeNames(),
      [t("Trocar o PIN", "Change the PIN", "Cambiar el PIN"),
       t("Trocar o código secreto", "Change the secret code", "Cambiar el código secreto"),
       t("Remover a proteção", "Remove the protection", "Quitar la protección")],
      proc (dlg: HWND, action: int): bool =
        case action
        of 0: changePin(dlg)
        of 1: changeCode(dlg)
        else: return removeProtection(dlg))
    if saved:
      var changed = vault
      changed.hideRow = options.hideRow
      changed.autoClose = AUTO_CLOSE_MINUTES[options.minutes]
      if keep(changed): falar(t("Salvo.", "Saved.", "Guardado."))
  if vaultChanged != nil: vaultChanged()
