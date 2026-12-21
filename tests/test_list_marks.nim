## Marking several rows of a list with Ctrl+Space, Shift and Ctrl+A.
import std/unittest
import list_marks

const ROWS = ["", "ana", "bia", "caio", "duda"]      # the first row cannot be marked

suite "one and all":
  test "marks and unmarks, keeping the others":
    var marks: seq[string]
    check marks.toggleMark("ana") and marks.toggleMark("bia") and not marks.toggleMark("ana")
    check marks == @["bia"]

  test "all of them, and again none":
    var marks = @["bia"]
    check marks.markAll(ROWS) and marks.len == 4 and "" notin marks
    check not marks.markAll(ROWS) and marks.len == 0

suite "range with Shift":
  test "starts at the destination row, grows, and shrinks when going back":
    var marks: seq[string]
    var r: MarkRange
    marks.extendMarks(r, ROWS, 1, 2)
    check marks == @["bia"]
    marks.extendMarks(r, ROWS, 2, 3)
    check marks == @["bia", "caio"]
    marks.extendMarks(r, ROWS, 3, 2)
    check marks == @["bia"]

  test "crosses the row where it started":
    var marks: seq[string]
    var r: MarkRange
    marks.extendMarks(r, ROWS, 2, 4)
    check marks == @["duda"]
    marks.extendMarks(r, ROWS, 4, 1)
    check marks == @["ana", "bia", "caio", "duda"]

  test "keeps what was marked before, and a new one starts elsewhere":
    var marks = @["duda"]
    var r: MarkRange
    marks.extendMarks(r, ROWS, 1, 2)
    check marks == @["duda", "bia"]
    marks.extendMarks(r, ROWS, 3, 4)
    check marks == @["duda", "bia"]

  test "a row that cannot be marked is passed over":
    var marks: seq[string]
    var r: MarkRange
    marks.extendMarks(r, ROWS, 1, 0)
    marks.extendMarks(r, ROWS, 0, 2)
    check marks == @["ana", "bia"]
    marks.extendMarks(r, ROWS, 2, 99)
    check marks == @["ana", "bia"]

suite "when the list changes":
  test "what left the list is no longer marked":
    var marks = @["bia", "gone"]
    marks.keepMarks(ROWS)
    check marks == @["bia"]

  test "the selection goes to a neighbour that stays":
    check rowThatStays(ROWS, ["bia", "caio"], 2) == "duda"
    check rowThatStays(ROWS, ["caio", "duda"], 4) == "bia"
    check rowThatStays(ROWS, ["bia"], 1) == "ana"
    check rowThatStays(["ana"], ["ana"], 0) == ""
    check rowThatStays([], ["ana"], -1) == ""
