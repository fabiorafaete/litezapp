## Order of the automatic downloads, and the partial files left by a download that was interrupted.
import std/[unittest, os]
import media_queue, media_storage

proc item(id: string, cat: CategoriaMidia): PendingMedia = (1'i64, id, "chat", cat)

proc ids(q: seq[PendingMedia]): seq[string] =
  for x in q: result.add x.id

suite "automatic downloads":
  test "what just arrived goes to the front, without repeating":
    var q = @[item("a", cmImagem), item("b", cmVoz)]
    q.putFirst(@[item("c", cmVoz), item("b", cmVoz), item("c", cmVoz)])
    check q.ids == @["c", "b", "a"]
    q.putFirst(@[])
    check q.ids == @["c", "b", "a"]

  test "voice does not wait for a large file":
    let q = @[item("doc", cmDocumento), item("voice", cmVoz)]
    check nextDownload(q, false, false) == 0
    check nextDownload(q, false, true) == 1
    check nextDownload(q, true, false) == 0
    check nextDownload(q, true, true) == -1
    check nextDownload(@[], false, false) == -1

  test "what may download by itself":
    let off = DownloadPolicy(everything: false, skip: {cmVoz})
    check off.allows(cmVoz) and not off.allows(cmImagem) and not off.allows(cmVideo)
    let on = DownloadPolicy(everything: true, skip: {cmVoz, cmVideo})
    check on.allows(cmImagem) and on.allows(cmDocumento)
    check not on.allows(cmVoz) and not on.allows(cmVideo)

  test "changing the setting leaves nothing that is not wanted in the queue":
    let q = @[item("img", cmImagem), item("voice", cmVoz), (1'i64, "other", "chat2", cmVoz)]
    check afterPolicyChange(q, DownloadPolicy(everything: false), "chat").ids == @["voice"]
    check afterPolicyChange(q, DownloadPolicy(everything: true), "chat").len == 0

  test "only partial files are deleted":
    let folder = getTempDir() / "litezapp_partial_test"
    createDir(folder)
    defer: removeDir(folder)
    writeFile(folder / "x.part", "1")
    writeFile(folder / "y.ogg", "1")
    removePartialDownloads(folder)
    check not fileExists(folder / "x.part")
    check fileExists(folder / "y.ogg")
