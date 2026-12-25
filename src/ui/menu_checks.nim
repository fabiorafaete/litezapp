## Check items of a popup menu: they are checked and unchecked with the menu open, so several can be changed at once.
## The keyboard and mouse filter of message_popup.nim calls this module while the menu is open.
import std/macros
import winim/lean
import winim/inc/[objbase, objext]

type MenuCheck* = object
  id*: int
  onChange*: proc(checked: bool)   ## saves and announces the new state

var
  checksMenu: HMENU
  checks: seq[MenuCheck]

const
  ACC_ROLE_SLOT = 13       ## get_accRole in the table of IAccessible
  ACC_SLOTS = 28

type
  Slot = proc(self, a, b, c, d, e, f, g, h: int): int32 {.stdcall.}
    ## Any method of IAccessible. In 64 bits every argument is one word, and the ones that a method does not have
    ## are ignored.
  SlotTable = ptr array[ACC_SLOTS, Slot]

  MenuDescription = object      ## an IAccessible that passes everything to the one of Windows, except the role
    table: SlotTable
    windows: ptr SlotTable
    references: int32

const IID_ACCESSIBLE = GUID(Data1: 0x618736E0'i32, Data2: 0x3C3D, Data3: 0x11CF,
                            Data4: [0x81'u8, 0x0C, 0x00, 0xAA, 0x00, 0x38, 0x9B, 0x71])

var
  menuWindow: HWND
  menuOldProc: WNDPROC
  descriptionTable: array[ACC_SLOTS, Slot]

proc CreateStdAccessibleProxyW(h: HWND, class: LPCWSTR, id: LONG, iid: ptr GUID, obj: ptr pointer): HRESULT
  {.importc, dynlib: "oleacc", stdcall.}
proc LresultFromObject(iid: ptr GUID, wParam: WPARAM, obj: pointer): LRESULT {.importc, dynlib: "oleacc", stdcall.}

proc isCheck(position: int): bool =
  if checksMenu == 0 or position < 0: return false
  let id = GetMenuItemID(checksMenu, position.int32).int
  for c in checks:
    if c.id == id: return true

macro staticFor(name: untyped, first, last: static int, body: untyped) =
  ## The body once for each number, as a constant.
  result = newStmtList()
  for i in first .. last:
    result.add newBlockStmt(newStmtList(newConstStmt(name, newLit(i)), copyNimTree(body)))

proc passOn[slot: static int](self, a, b, c, d, e, f, g, h: int): int32 {.stdcall.} =
  let windows = cast[ptr MenuDescription](self).windows
  windows[][slot](cast[int](windows), a, b, c, d, e, f, g, h)

proc roleOfRow(self, a, b, c, d, e, f, g, h: int): int32 {.stdcall.} =
  result = passOn[ACC_ROLE_SLOT](self, a, b, c, d, e, f, g, h)
  let child = cast[ptr VARIANT](a)            # larger than a word: Windows passes its address
  let role = cast[ptr VARIANT](b)
  if result == S_OK and child[].vt == VT_I4.VARTYPE and isCheck(child[].lVal.int - 1):
    role[].lVal = ROLE_SYSTEM_CHECKBUTTON

proc addReference(self, a, b, c, d, e, f, g, h: int): int32 {.stdcall.} =
  InterlockedIncrement(cast[ptr MenuDescription](self).references.addr)

proc release(self, a, b, c, d, e, f, g, h: int): int32 {.stdcall.} =
  let mine = cast[ptr MenuDescription](self)
  result = InterlockedDecrement(mine.references.addr)
  if result == 0:
    discard mine.windows[][2](cast[int](mine.windows), 0, 0, 0, 0, 0, 0, 0, 0)
    deallocShared(mine)

proc queryInterface(self, a, b, c, d, e, f, g, h: int): int32 {.stdcall.} =
  let wanted = cast[ptr GUID](a)[]
  if wanted == IID_IUnknown or wanted == IID_IDispatch or wanted == IID_ACCESSIBLE:
    cast[ptr int](b)[] = self
    discard addReference(self, 0, 0, 0, 0, 0, 0, 0, 0)
    return S_OK
  passOn[0](self, a, b, c, d, e, f, g, h)

proc describeMenu(window: HWND, wParam: WPARAM): LRESULT =
  ## The description that Windows gives of the menu, with the check items as check boxes. 0 = could not.
  discard CoInitializeEx(nil, COINIT_APARTMENTTHREADED)   # without COM, LresultFromObject fails and the role is lost
  var iid = IID_ACCESSIBLE
  var windows: pointer
  if CreateStdAccessibleProxyW(window, L"#32768", OBJID_CLIENT, iid.addr, windows.addr) != S_OK or
     windows == nil: return 0
  if descriptionTable[0] == nil:
    staticFor(slot, 0, ACC_SLOTS - 1): descriptionTable[slot] = passOn[slot]
    descriptionTable[0] = queryInterface
    descriptionTable[1] = addReference
    descriptionTable[2] = release
    descriptionTable[ACC_ROLE_SLOT] = roleOfRow
  let mine = createShared(MenuDescription)
  mine.table = descriptionTable.addr
  mine.windows = cast[ptr SlotTable](windows)
  mine.references = 1
  result = LresultFromObject(iid.addr, wParam, mine)
  discard release(cast[int](mine), 0, 0, 0, 0, 0, 0, 0, 0)

proc menuWindowProc(window: HWND, msg: UINT, wParam: WPARAM, lParam: LPARAM): LRESULT {.stdcall.} =
  if msg == WM_GETOBJECT and cast[int32](lParam and 0xFFFFFFFF) == OBJID_CLIENT and checksMenu != 0:
    let answer = describeMenu(window, wParam)
    if answer > 0: return answer
  CallWindowProcW(menuOldProc, window, msg, wParam, lParam)

proc tellRole() =
  ## Windows calls every row "menu item", and then the screen reader does not say when one is unchecked. As a check
  ## box, it says both states.
  if menuWindow != 0: return
  let window = FindWindowW("#32768", nil)
  var process: DWORD
  if window == 0 or GetWindowThreadProcessId(window, process.addr) != GetCurrentThreadId(): return
  const MN_GETHMENU = 0x01E1
  if SendMessageW(window, MN_GETHMENU, 0, 0) != checksMenu.LRESULT: return
  menuWindow = window
  menuOldProc = cast[WNDPROC](SetWindowLongPtrW(window, GWLP_WNDPROC, cast[LONG_PTR](menuWindowProc)))

proc useChecks*(menu: HMENU, items: openArray[MenuCheck]) =
  ## Before the menu opens.
  checksMenu = menu
  checks = @items

proc forgetChecks*() =
  ## After the menu closes.
  if menuWindow != 0 and IsWindow(menuWindow) != 0:      # Windows keeps this window for the next menu
    discard SetWindowLongPtrW(menuWindow, GWLP_WNDPROC, cast[LONG_PTR](menuOldProc))
  menuWindow = 0
  checksMenu = 0
  checks.setLen(0)

proc toggleCheck*(position: int): bool =
  ## False when the row is not a check item.
  if checksMenu == 0 or position < 0: return false
  let id = GetMenuItemID(checksMenu, position.int32).int
  for c in checks:
    if c.id != id: continue
    let checked = (GetMenuState(checksMenu, position.UINT, MF_BYPOSITION) and MF_CHECKED) == 0
    discard CheckMenuItem(checksMenu, position.UINT, UINT(MF_BYPOSITION or (if checked: MF_CHECKED else: MF_UNCHECKED)))
    if menuWindow != 0: discard InvalidateRect(menuWindow, nil, TRUE)
    c.onChange(checked)
    return true
  false

proc positionOfLetter(letter: WPARAM): int =
  ## The row whose underlined letter was pressed, or -1.
  for i in 0 ..< GetMenuItemCount(checksMenu).int:
    var text: array[256, WCHAR]
    let n = GetMenuStringW(checksMenu, i.UINT, text[0].addr, text.len.int32, MF_BYPOSITION)
    for k in 0 ..< n - 1:
      if text[k].int == ord('&') and CharUpperW(cast[LPWSTR](text[k + 1].int)) == CharUpperW(cast[LPWSTR](letter.int)):
        return i
  -1

proc consumedByCheck*(m: MSG, highlighted: int): bool =
  ## Enter, Space, the underlined letter or a click on a check item: changes it and keeps the menu open.
  if checksMenu == 0: return false
  tellRole()
  case m.message
  of WM_KEYDOWN:
    if m.wParam notin [VK_RETURN.WPARAM, VK_SPACE.WPARAM] or not isCheck(highlighted): return false
    if (m.lParam and (1 shl 30)) == 0: discard toggleCheck(highlighted)   # held down: changes only once
    true
  of WM_CHAR, WM_SYSCHAR:
    toggleCheck(positionOfLetter(m.wParam))
  of WM_LBUTTONDOWN, WM_LBUTTONDBLCLK, WM_LBUTTONUP, WM_RBUTTONDOWN, WM_RBUTTONUP:
    let position = MenuItemFromPoint(0, checksMenu, m.pt).int
    if not isCheck(position): return false
    if m.message == WM_LBUTTONUP: discard toggleCheck(position)
    true
  else: false
