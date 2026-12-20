## Percentages spoken during the first sync and the downloads.
import std/unittest
import progress_rules

proc spoken(percents: openArray[int]): seq[int] =
  var lastMilestone, lastPercent = 0
  for p in percents:
    if passedMilestone(p, lastMilestone, lastPercent): result.add lastMilestone

suite "progress milestones":
  test "a whole sync speaks few percentages":
    var all: seq[int]
    for p in 0..100: all.add p
    check spoken(all) == @[1, 2, 3, 4, 5, 10, 15, 20, 30, 40, 50, 60, 70, 80, 90, 100]

  test "the same milestone is spoken once, even when percentages are skipped":
    check spoken([7, 8, 9, 33, 38, 39]) == @[5, 30]

  test "a new sync starts the count again":
    check spoken([50, 100, 1, 2]) == @[50, 100, 1, 2]
