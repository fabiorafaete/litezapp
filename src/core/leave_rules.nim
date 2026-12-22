## What leaving means for each kind of chat: a group, a whole community or a channel.

import std/strutils

type LeaveTarget* = enum
  ltNothing       ## a contact: there is nothing to leave
  ltAlreadyLeft   ## a group that the person is no longer in
  ltGroup
  ltCommunity     ## its announcements chat stands for the community: leaving takes the person out of every group
  ltChannel

func leaveTarget*(id, groupFlags: string, community: bool): LeaveTarget =
  ## `groupFlags` = "0" when the person is not in the group; empty = not known yet, and WhatsApp decides.
  if id.endsWith("@newsletter"): ltChannel
  elif not id.endsWith("@g.us"): ltNothing
  elif groupFlags == "0": ltAlreadyLeft
  elif community: ltCommunity
  else: ltGroup

func canLeave*(t: LeaveTarget): bool = t in {ltGroup, ltCommunity, ltChannel}
