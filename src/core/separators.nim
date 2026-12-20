## Separators of the text records exchanged by the connection thread, the screen and the saved lists.
## Saved lists on disk use them too: never change the values.

const
  SEP_GRUPO* = '\x1d'   ## between blocks of records
  SEP_REG*   = '\x1e'   ## between records
  SEP_CAMPO* = '\x1f'   ## between the fields of a record
