import std/unittest
import winutil

suite "Tab order":
  test "Tab goes forward and returns to the first control after the last":
    check nextTabIndex(3, 0, backwards = false) == 1
    check nextTabIndex(3, 2, backwards = false) == 0

  test "Shift+Tab goes back and reaches the last control from the first":
    check nextTabIndex(3, 2, backwards = true) == 1
    check nextTabIndex(3, 0, backwards = true) == 2

  test "a single control keeps the focus":
    check nextTabIndex(1, 0, backwards = false) == 0
    check nextTabIndex(1, 0, backwards = true) == 0

  test "focus outside the order enters at the matching end":
    check nextTabIndex(3, -1, backwards = false) == 0
    check nextTabIndex(3, -1, backwards = true) == 2

  test "no controls":
    check nextTabIndex(0, -1, backwards = false) == -1
