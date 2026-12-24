## Check items of a menu: they change with the menu open, and the screen reader hears a check box.
import std/unittest
import winim/lean
import winim/inc/[objbase, objext]
import menu_checks

proc AccessibleObjectFromWindow(h: HWND, id: DWORD, iid: ptr GUID, obj: ptr pointer): HRESULT {.importc, dynlib: "oleacc", stdcall.}

const
  RECORD = 10
  VOICE = 11

var
  menu: HMENU
  owner: HWND
  hook: HHOOK
  step, role, state: int
  heard: seq[bool]
  openAfterChecks: bool

proc highlighted(): int =
  for i in 0 ..< GetMenuItemCount(menu).int:
    if (GetMenuState(menu, i.UINT, MF_BYPOSITION) and MF_HILITE) != 0: return i
  -1

proc filter(code: cint, w: WPARAM, l: LPARAM): LRESULT {.stdcall.} =
  if code == 2 and consumedByCheck(cast[ptr MSG](l)[], highlighted()): return 1
  CallNextHookEx(hook, code, w, l)

proc readVoiceRow() =
  var iid = GUID(Data1: 0x618736E0'i32, Data2: 0x3C3D, Data3: 0x11CF, Data4: [0x81'u8, 0x0C, 0, 0xAA, 0, 0x38, 0x9B, 0x71])
  var acc: pointer
  if AccessibleObjectFromWindow(FindWindowW("#32768", nil), OBJID_CLIENT, iid.addr, acc.addr) != S_OK: return
  type Get = proc(self: pointer, child: VARIANT, res: ptr VARIANT): HRESULT {.stdcall.}
  let table = cast[ptr UncheckedArray[pointer]](cast[ptr pointer](acc)[])
  var child, value: VARIANT
  child.vt = VT_I4.VARTYPE
  child.lVal = 3                      # the separator is the second
  if cast[Get](table[13])(acc, child, value.addr) == S_OK: role = value.lVal
  if cast[Get](table[14])(acc, child, value.addr) == S_OK: state = value.lVal

proc press(key: int, repeated = false) =
  discard PostMessageW(owner, WM_KEYDOWN, key.WPARAM, if repeated: 1 shl 30 else: 1)

proc tick(h: HWND, m: UINT, id: UINT_PTR, t: DWORD) {.stdcall.} =
  inc step
  case step
  of 1: press(VK_UP)                  # the last row: the voice
  of 2: readVoiceRow(); press(VK_SPACE)
  of 3: press(VK_SPACE, repeated = true)
  of 4: press(VK_RETURN)
  of 5: press(VK_SPACE)
  of 6:
    openAfterChecks = highlighted() == 2
    press(VK_UP)
  of 7: press(VK_RETURN)              # an ordinary row still closes the menu
  of 15: discard EndMenu()            # never hangs
  else: discard

suite "check items":
  test "change without closing the menu":
    owner = CreateWindowExW(0, "STATIC", "", WS_POPUP, 0, 0, 10, 10, 0, 0, 0, nil)
    menu = CreatePopupMenu()
    discard AppendMenuW(menu, MF_STRING, RECORD, "&Gravar")
    discard AppendMenuW(menu, MF_SEPARATOR, 0, "")
    discard AppendMenuW(menu, MF_STRING or MF_CHECKED, VOICE, "&Incluir minha voz")
    useChecks(menu, [MenuCheck(id: VOICE, onChange: proc(checked: bool) = heard.add checked)])
    hook = SetWindowsHookExW(WH_MSGFILTER, cast[HOOKPROC](filter), 0, GetCurrentThreadId())
    discard SetTimer(owner, 1, 60, tick)
    let chosen = TrackPopupMenu(menu, TPM_RETURNCMD or TPM_NONOTIFY, 0, 0, 0, owner, nil).int
    discard KillTimer(owner, 1)
    discard UnhookWindowsHookEx(hook)
    check heard == @[false, true, false]
    check openAfterChecks
    check chosen == RECORD
    check (GetMenuState(menu, VOICE, MF_BYCOMMAND) and MF_CHECKED) == 0
    check role == ROLE_SYSTEM_CHECKBUTTON
    check (state and STATE_SYSTEM_CHECKED) != 0
  test "the letter of the item changes it too, and other letters do not":
    heard.setLen(0)
    check consumedByCheck(MSG(message: WM_CHAR, wParam: ord('i').WPARAM), 0)
    check not consumedByCheck(MSG(message: WM_CHAR, wParam: ord('g').WPARAM), 0)
    check heard == @[true]
    forgetChecks()
    check not consumedByCheck(MSG(message: WM_KEYDOWN, wParam: VK_SPACE), 2)
