## Enter and Space in the lists, and the key that stays down after it opened something.
import std/unittest
import winim/lean
import key_press

const
  LIST = HWND(1)
  FIELD = HWND(2)

proc press(key: int, focus: HWND, repeated = false, ctrl = false, alt = false, shift = false): KeyPress =
  KeyPress(wParam: key.WPARAM, focus: focus, ctrl: ctrl, alt: alt, shift: shift, repeated: repeated)

suite "Enter and Space in the lists":
  test "both open the item":
    check press(VK_RETURN, LIST).activates
    check press(VK_SPACE, LIST).activates
    check not press(VK_DOWN, LIST).activates

  test "Space with another key keeps its own use":
    check not press(VK_SPACE, LIST, ctrl = true).activates
    check not press(VK_SPACE, LIST, alt = true).activates
    check not press(VK_SPACE, LIST, shift = true).activates
    check press(VK_RETURN, LIST, shift = true).activates

suite "key held down after the focus moved":
  test "does nothing in the control that received the focus":
    for key in [VK_SPACE, VK_RETURN]:
      check not heldAfterFocusMoved(key, LIST, repeated = false, inMenu = false)
      check heldAfterFocusMoved(key, FIELD, repeated = true, inMenu = false)
      check not heldAfterFocusMoved(key, FIELD, repeated = false, inMenu = false)   # released and pressed again

  test "a key pressed in a menu does not go on in the field, even if an older one was pressed there":
    check not heldAfterFocusMoved(VK_SPACE, FIELD, repeated = false, inMenu = false)
    check not heldAfterFocusMoved(VK_RETURN, LIST, repeated = false, inMenu = true)
    check heldAfterFocusMoved(VK_RETURN, FIELD, repeated = true, inMenu = false)

  test "in the same field the repetition goes on":
    check not heldAfterFocusMoved(VK_SPACE, FIELD, repeated = false, inMenu = false)
    check not heldAfterFocusMoved(VK_SPACE, FIELD, repeated = true, inMenu = false)

  test "other keys are never stopped":
    check not heldAfterFocusMoved(VK_DOWN, FIELD, repeated = true, inMenu = false)
