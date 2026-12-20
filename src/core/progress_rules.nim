## Which percentages of a sync or download are worth speaking, so the screen reader is not flooded.

proc progressMilestone*(percent: int): int =
  ## 1, 2, 3, 4, 5, 10, 15, 20, 30, 40...
  if percent >= 20: (percent div 10) * 10
  elif percent >= 5: (percent div 5) * 5
  else: percent

proc passedMilestone*(percent: int, lastMilestone, lastPercent: var int): bool =
  ## True when `percent` reached a new milestone. A percentage that went back means another sync started, so the
  ## count starts again.
  if percent < lastPercent: lastMilestone = 0
  lastPercent = percent
  let milestone = progressMilestone(percent)
  if milestone <= lastMilestone: return false
  lastMilestone = milestone
  true
