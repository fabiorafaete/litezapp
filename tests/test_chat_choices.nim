## An archived or pinned chat stays as WhatsApp said, in every order in which it tells about it.
import std/[options, tables, unittest]
import chat_choices

suite "archived and pinned chats":
  var choices: ChoiceTable
  var phoneOf: Table[string, string]
  setup:
    choices.clear()
    phoneOf.clear()

  test "nothing known: the history counts":
    check choiceOf(choices, phoneOf, "g@g.us").isNone

  test "archived on the phone before the chat is loaded":
    check noteServerChoice(choices, phoneOf, "g@g.us", true)
    check choiceOf(choices, phoneOf, "g@g.us") == some(true)

  test "unarchived on the phone: it is remembered, over an older choice":
    choices = {"a@c.us": true}.toTable
    check noteServerChoice(choices, phoneOf, "a@c.us", false)
    check choiceOf(choices, phoneOf, "a@c.us") == some(false)

  test "the same state again changes nothing":
    check noteServerChoice(choices, phoneOf, "a@c.us", false)
    check not noteServerChoice(choices, phoneOf, "a@c.us", false)

  test "archived with the @lid before the number was known":
    discard noteServerChoice(choices, phoneOf, "1@lid", true)
    phoneOf["1@lid"] = "55@c.us"
    check choiceOf(choices, phoneOf, "55@c.us") == some(true)
    check noteServerChoice(choices, phoneOf, "55@c.us", false)
    check choiceOf(choices, phoneOf, "55@c.us") == some(false) and choices.len == 1

  test "a deleted chat is forgotten in all its forms":
    choices = {"1@lid": true, "b@c.us": true}.toTable
    check forgetChoice(choices, ["55@c.us", "1@lid"])
    check not forgetChoice(choices, ["55@c.us", "1@lid"])
    check choices.len == 1
