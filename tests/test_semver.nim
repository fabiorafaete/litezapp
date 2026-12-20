import std/unittest
import semver

suite "compareVersions":
  test "numbers, not text":
    check compareVersions("1.10.0", "1.9.3") == 1
    check compareVersions("1.9.3", "1.10.0") == -1

  test "equal":
    check compareVersions("1.2.3", "1.2.3") == 0
    check compareVersions("v1.2.3", "1.2.3") == 0

  test "a test version is older than the final one":
    check compareVersions("1.2.0-alpha.1", "1.2.0") == -1
    check compareVersions("1.2.0", "1.2.0-alpha.1") == 1

  test "alpha.10 is newer than alpha.9":
    check compareVersions("1.2.0-alpha.10", "1.2.0-alpha.9") == 1
    check compareVersions("1.2.0-alpha", "1.2.0-alpha.1") == -1

  test "missing parts count as zero":
    check compareVersions("1.2", "1.2.0") == 0
    check compareVersions("1.3", "1.2.9") == 1

  test "an invalid version is older than any valid one":
    for bad in ["", "abc", "1.x", "1..2", "1.0.0-", "99999999999999999999"]:
      check compareVersions(bad, "0.0.1") == -1

  test "isNewer":
    check isNewer("0.1.0", "0.2.0")
    check not isNewer("0.2.0", "0.1.0")
    check not isNewer("0.2.0", "0.2.0")
    check not isNewer("1.1.0-alpha.2", "1.0.0")   # alpha that changed to the stable channel: no downgrade
