## The sound choices live in the user's folder, and the ones made before that are kept.
import std/[os, strutils, unittest]
import ../src/core/sounds

suite "sound choices":
  let folder = getTempDir() / "litezapp_test_sound_settings"
  removeDir(folder)
  createDir(folder)
  putEnv("LOCALAPPDATA", folder)

  test "the old choices come once, and never replace the current ones":
    let old = folder / "old.cfg"
    let current = folder / "current.cfg"
    bringOldChoices(old, current)
    check not fileExists(current)
    writeFile(old, "volume=40")
    bringOldChoices(old, current)
    check readFile(current) == "volume=40"
    writeFile(current, "volume=70")
    bringOldChoices(old, current)
    check readFile(current) == "volume=70"

  test "a choice is saved in the user's folder and read again":
    definirVolume(35)
    definirAtivo(sGrupo, false)
    check "volume=35" in readFile(folder / "liteZapp" / "sounds.cfg")
    carregarConfigSons()
    check volumeSons() == 35 and not somAtivo(sGrupo) and somAtivo(sAway)

  removeDir(folder)
