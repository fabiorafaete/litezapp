## A network failure never takes the program down: fetchReleases answers "none" and does not hang.
import std/[unittest, options, times]
import github

suite "fetchReleases without network":
  test "unreachable host":
    let start = epochTime()
    check fetchReleases("any", "repo", timeoutMs = 2000, baseUrl = "http://10.255.255.1:1").isNone
    check epochTime() - start < 40.0

  test "name that does not exist":
    check fetchReleases("any", "repo", timeoutMs = 2000, baseUrl = "http://host-que-nao-existe.invalido").isNone

  test "invalid address":
    check fetchReleases("any", "repo", baseUrl = "ftp://x").isNone
