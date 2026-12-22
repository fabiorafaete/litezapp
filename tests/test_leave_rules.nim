## What the leave command does on each kind of chat.
import std/unittest
import leave_rules

suite "leaving":
  test "groups, communities and channels can be left, contacts cannot":
    check leaveTarget("1@g.us", "1", false) == ltGroup
    check leaveTarget("1@g.us", "2", false) == ltGroup
    check leaveTarget("1@g.us", "1", true) == ltCommunity
    check leaveTarget("1@newsletter", "", false) == ltChannel
    check leaveTarget("55@c.us", "", false) == ltNothing
    check leaveTarget("", "", false) == ltNothing

  test "nothing to leave twice, and an unknown state is left to WhatsApp":
    check leaveTarget("1@g.us", "0", false) == ltAlreadyLeft
    check leaveTarget("1@g.us", "0", true) == ltAlreadyLeft
    check leaveTarget("1@g.us", "", false) == ltGroup

  test "the shortcut only exists where there is something to leave":
    for t in [ltGroup, ltCommunity, ltChannel]: check canLeave(t)
    for t in [ltNothing, ltAlreadyLeft]: check not canLeave(t)
