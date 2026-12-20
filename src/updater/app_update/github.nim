## Reads the releases from GitHub and chooses the one for the update channel.
import std/[json, options]
import app_log, i18n, semver, win_http

type
  ReleaseAsset* = object
    name*, url*: string
    size*: int64

  ReleaseInfo* = object
    version*: string          ## tag without the "v", e.g. "1.2.0"
    notes*: string
    preRelease*: bool
    assets*: seq[ReleaseAsset]

proc parseReleases*(body: string): seq[ReleaseInfo] =
  ## Only published app versions: drafts and other releases, such as "bin-dlls", are left out.
  for j in parseJson(body).getElems():
    let tag = j{"tag_name"}.getStr()
    if j{"draft"}.getBool() or tag.len < 2 or tag[0] != 'v' or not parseVersion(tag).valid: continue
    var release = ReleaseInfo(version: tag[1 .. ^1], notes: j{"body"}.getStr())
    release.preRelease = j{"prerelease"}.getBool() or isPreRelease(release.version)
    for a in j{"assets"}.getElems():
      release.assets.add ReleaseAsset(name: a{"name"}.getStr(), url: a{"browser_download_url"}.getStr(),
                                      size: a{"size"}.getBiggestInt())
    result.add release

proc newestRelease*(releases: seq[ReleaseInfo], channel: ReleaseChannel): Option[ReleaseInfo] =
  ## The highest version, not the last published: a fix for 1.0 can come out after 1.1.
  for r in releases:
    if r.preRelease and channel != rcAlpha: continue
    if result.isNone or isNewer(result.get().version, r.version): result = some(r)

proc localizedNotes*(release: ReleaseInfo): string =
  ## The text of the release is in Portuguese; the other languages are files of it. Without the file, the text.
  let name = t("", "release-notes.en.md", "release-notes.es.md")
  for a in release.assets:
    if name.len == 0 or a.name != name: continue
    try:
      let answer = httpRequest("GET", a.url, timeoutMs = 10_000)
      if answer.status == 200 and answer.body.len > 0: return answer.body
      escreverLog("UPDATE: " & name & ": HTTP " & $answer.status)
    except CatchableError as e: escreverLog("UPDATE: " & name & ": " & e.msg)
  release.notes

proc fetchReleases*(owner, repo: string, timeoutMs = 10_000,
                    baseUrl = "https://api.github.com"): Option[seq[ReleaseInfo]] =
  ## Never raises: none = could not check now. baseUrl only changes in the tests.
  try:
    let answer = httpRequest("GET", baseUrl & "/repos/" & owner & "/" & repo & "/releases?per_page=100",
                             [("Accept", "application/vnd.github+json")], timeoutMs = timeoutMs)
    if answer.status != 200:
      escreverLog("UPDATE: GitHub answered " & $answer.status)
      return none(seq[ReleaseInfo])
    some(parseReleases(answer.body))
  except CatchableError as e:
    escreverLog("UPDATE: could not read the releases: " & e.msg)
    none(seq[ReleaseInfo])
