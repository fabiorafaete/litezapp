## A muted chat stays muted in every order in which WhatsApp tells about it.
import std/[tables, unittest]
import mute_rules

const NOW = 1000'i64

suite "muted chats":
  var chosen, server: MuteTable
  var phoneOf: Table[string, string]
  setup:
    chosen.clear()
    server.clear()
    phoneOf.clear()
  proc now(id: string): int64 = mutedUntil(chosen, server, phoneOf, id, NOW)

  test "the choice made here counts before the server, and a mute that is over does not":
    server = {"a": -1'i64, "b": 2000'i64, "c": 900'i64}.toTable
    chosen = {"a": 0'i64}.toTable
    check now("a") == 0 and now("b") == 2000 and now("c") == 0 and now("unknown") == 0

  test "muted on the phone before the chat is loaded: kept until the server list has it":
    check noteServerMute(chosen, server, phoneOf, "g@g.us", -1, loaded = false)
    server.clear()                                    # each new list starts empty
    check confirmedByServer(chosen, server, phoneOf, NOW).len == 0
    check now("g@g.us") == -1
    server["g@g.us"] = -1
    check confirmedByServer(chosen, server, phoneOf, NOW) == @["g@g.us"]

  test "a loaded chat follows the phone at once, over an older choice":
    chosen = {"a": -1'i64}.toTable
    check noteServerMute(chosen, server, phoneOf, "a", 0, loaded = true)
    check now("a") == 0 and chosen.len == 0
    check not noteServerMute(chosen, server, phoneOf, "a", 2000, loaded = true)
    check now("a") == 2000 and chosen.len == 0

  test "muted with the @lid before the number was known":
    discard noteServerMute(chosen, server, phoneOf, "1@lid", -1, loaded = false)
    phoneOf["1@lid"] = "55@c.us"
    check now("55@c.us") == -1
    check noteServerMute(chosen, server, phoneOf, "55@c.us", 0, loaded = true)
    check now("55@c.us") == 0 and chosen.len == 0
