## Order of the automatic downloads. Pure rules: no network, no database.

import std/sets
import media_storage

type
  PendingMedia* = tuple[t: int64, id, chatId: string, cat: CategoriaMidia]

  DownloadPolicy* = object   ## no memory of the GC: the window writes it and the WhatsApp thread reads it
    everything*: bool              ## the setting is on. Off: only voice messages, like WhatsApp
    skip*: set[CategoriaMidia]     ## kinds that the person does not want, when it is on

const DEFAULT_SKIP* = {cmVideo}    ## videos are large: they only download by themselves if the person asks

proc allows*(p: DownloadPolicy, cat: CategoriaMidia): bool =
  if p.everything: cat notin p.skip else: cat == cmVoz

proc withAudioSplit*(skip: set[CategoriaMidia], knowsAudio: bool): set[CategoriaMidia] =
  ## Settings saved when voice messages and audio files were one item: the choice goes on for both.
  if not knowsAudio and cmVoz in skip: skip + {cmAudio} else: skip

proc afterPolicyChange*(queue: seq[PendingMedia], p: DownloadPolicy, openChat: string): seq[PendingMedia] =
  ## What stays in the queue when the setting changes. On: nothing, because the queue is made again from zero.
  ## Off: the voice messages of the open chat.
  if p.everything: return
  for x in queue:
    if p.allows(x.cat) and x.chatId == openChat: result.add x

proc putFirst*(queue: var seq[PendingMedia], items: seq[PendingMedia]) =
  ## The items go to the front, in their order. One that was already waiting only changes place.
  if items.len == 0: return
  var ids: HashSet[string]
  var first: seq[PendingMedia]
  for x in items:
    if not ids.containsOrIncl(x.id): first.add x
  for x in queue:
    if x.id notin ids: first.add x
  queue = first

proc nextDownload*(queue: seq[PendingMedia], voiceBusy, fileBusy: bool): int =
  ## The first one that can start now: voice and files do not wait for each other. -1 = none.
  for i, x in queue:
    if not (if x.cat == cmVoz: voiceBusy else: fileBusy): return i
  -1
