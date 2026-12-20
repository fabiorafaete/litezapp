## Order of the automatic downloads, and the partial files left by a download that was interrupted.
import std/[unittest, os, strutils]
import config, media_queue, media_storage, message_kinds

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
    check off.allows(cmVoz) and not off.allows(cmAudio) and not off.allows(cmImagem) and not off.allows(cmVideo)
    let on = DownloadPolicy(everything: true, skip: {cmVoz, cmVideo})
    check on.allows(cmImagem) and on.allows(cmDocumento) and on.allows(cmAudio)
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

suite "voice messages and audio files":
  proc kind(tipo: string, ehAudio = false): string =
    var cat: CategoriaMidia
    if categoriaMidiaDe(tipo, ehAudio, cat): $cat else: ""

  setup:
    let folder = getTempDir() / "litezapp_audio_split_test"
    let before = getEnv("LOCALAPPDATA")
    removeDir(folder)
    createDir(folder)
    putEnv("LOCALAPPDATA", folder)
  teardown:
    putEnv("LOCALAPPDATA", before)
    removeDir(folder)

  test "the type decides; a video is not a voice message":
    check kind("ptt", true) == "cmVoz" and kind("audio", true) == "cmAudio"
    check kind("video", true) == "cmVideo" and kind("document", true) == "cmDocumento"
    check kind("", true) == "cmVoz" and kind("chat") == "" and kind("sticker") == ""

  test "old messages without a type: the label decides":
    check kind(messageKind("", "Vídeo: praia"), true) == "cmVideo"
    check kind(messageKind("chat", "Áudio"), true) == "cmAudio"
    check kind(messageKind("", "Mensagem de voz"), true) == "cmVoz"

  test "an audio file is found in its folder and in the one of old versions":
    let content = repeat('x', 100)
    check cachedAudio("a") == ""
    writeFile(pastaCategoria(cmVoz) / "a.mp3", content)
    writeFile(pastaCategoria(cmAudio) / "b.mp3", content)
    check cachedAudio("a").endsWith("voice" / "a.mp3")
    check cachedAudio("b").endsWith("audio" / "b.mp3")

  test "the old choice goes on for both, and the new one is saved apart":
    let file = folder / "liteZapp" / "config.cfg"
    createDir(file.parentDir)
    writeFile(file, "idioma_escolhido=1\nauto_download_skip=voice,video\n")
    carregarConfig()
    check autoDownloadSkip() == {cmVoz, cmAudio, cmVideo}
    setAutoDownloadSkip({cmVoz})
    carregarConfig()
    check autoDownloadSkip() == {cmVoz}
    setAutoDownloadSkip({cmAudio})
    carregarConfig()
    check autoDownloadSkip() == {cmAudio}
