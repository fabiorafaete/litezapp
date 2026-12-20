## Marking several rows of a list: one, a range with Shift, or all of them. No window here.
## A list is given as the id of each row; a row that cannot be marked (a separator, a message being sent) has "".

type
  MarkRange* = object      ## a range being made with Shift: it grows and shrinks around the row where it started
    anchor, last: string
    before: seq[string]    ## what was marked before it

proc toggleMark*(marks: var seq[string], id: string): bool =
  ## Returns whether it is marked now.
  let i = marks.find(id)
  if i >= 0:
    marks.delete(i)
    return false
  marks.add id
  true

proc extendMarks*(marks: var seq[string], r: var MarkRange, rows: openArray[string], fromRow, toRow: int) =
  ## Shift moved the selection from one row to another. Going back unmarks what this range had marked.
  if fromRow notin 0 .. rows.high or toRow notin 0 .. rows.high: return
  if r.anchor.len == 0 or r.anchor notin rows or r.last != rows[fromRow]:
    r = MarkRange(anchor: (if rows[fromRow].len > 0: rows[fromRow] else: rows[toRow]), before: marks)
  r.last = rows[toRow]
  if r.anchor.len == 0: return
  let start = rows.find(r.anchor)
  marks = r.before
  for i in min(start, toRow) .. max(start, toRow):
    if rows[i].len > 0 and rows[i] notin marks: marks.add rows[i]

proc markAll*(marks: var seq[string], rows: openArray[string]): bool =
  ## Marks every row; when they all were marked, unmarks them and returns false.
  for id in rows:
    if id.len > 0 and id notin marks:
      marks.add id
      result = true
  if not result: marks.setLen(0)

proc keepMarks*(marks: var seq[string], rows: openArray[string]) =
  ## Forgets what is no longer in the list: an action never reaches a row that the person cannot find.
  var kept: seq[string]
  for id in marks:
    if id in rows: kept.add id
  marks = kept

proc rowThatStays*(rows, leaving: openArray[string], current: int): string =
  ## Where the selection goes when `leaving` go away: the same row, the next one that stays or the previous one.
  for i in max(0, current) .. rows.high:
    if rows[i] notin leaving: return rows[i]
  for i in countdown(min(current, rows.high), 0):
    if rows[i] notin leaving: return rows[i]
