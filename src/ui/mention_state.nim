## Mentions (`@`) of the message being written.

import winim/lean
import std/tables
import mentions

var
  activeMentions*: seq[MencaoAtiva]
  draftMentionsBeforeEdit*: seq[MencaoAtiva]
  draftMentions* = initTable[string, seq[MencaoAtiva]]()
  mentionCandidates*: seq[ParticipanteGrupo]
  mentionPickerOpen* = false
  chainedMention* = false
  mentionStartByte* = -1
  mentionCursorByte* = -1
  mentionIndex* = 0
  lastAnnouncedMention* = ""
  ignoreEditChange* = false
