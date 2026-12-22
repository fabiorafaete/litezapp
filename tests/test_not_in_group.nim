## The answer of WhatsApp about a group that the person is no longer in.
import std/[os, strutils, unittest]
import pb_groups

suite "not in the group":
  test "only that answer counts, and a real failure stays an error":
    check saysNotInGroup("you're not participating in that group")
    for error in ["", "that group does not exist", "context deadline exceeded", "client not found for the given uuid"]:
      check not saysNotInGroup(error)

  test "a refusal is told apart from a failure":
    check saysForbidden("info query returned status 403: forbidden")
    for error in ["", "info query returned status 400: bad-request", "info query returned status 500: internal-server-error",
                  "info query timed out"]:
      check not saysForbidden(error)

  test "the text is the one of the whatsmeow in use":
    let errors = readFile(currentSourcePath().parentDir.parentDir / "neonize-src" / "whatsmeow-lz" / "errors.go")
    check ("ErrNotInGroup = errors.New(\"" & NOT_IN_GROUP & "\")") in errors
    check "info query returned status %d" in errors
