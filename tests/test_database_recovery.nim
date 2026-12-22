## A database that does not open is never erased: it is renamed, and only when the file itself is the problem.
import std/[os, strutils, unittest]
import app_data, database, db_key, db_open

let folder = getTempDir() / "litezapp_recovery_" & $getCurrentProcessId()
createDir(folder)
putEnv("LOCALAPPDATA", folder)

proc setAside(): seq[string] =
  for kind, path in walkDir(dirDados()):
    if path.endsWith(".bad"): result.add extractFilename(path)

proc save(id: string) =
  gravarMsgsAlteradas("c@c.us", @[MsgInfo(id: id, remetente: "Ana", texto: "oi", hora: "10:00", t: 1, ack: -1, tipo: "chat")])

suite "database recovery":
  test "a good database opens again with its messages":
    check abrirBanco() == ""
    save("a")
    fecharBanco()
    check abrirBanco() == ""
    check contarMsgsChat("c@c.us") == 1
    check not databaseSetAside
    check setAside().len == 0

  test "another account empties the chats and keeps the file":
    clearLocalData()
    check contarMsgsChat("c@c.us") == 0
    save("b")
    check contarMsgsChat("c@c.us") == 1
    fecharBanco()

  test "a lost key renames the database and starts a new one":
    let key = readFile(arquivoChave())
    writeFile(arquivoChave(), "damaged")
    check abrirBanco() == ""
    check databaseSetAside
    check contarMsgsChat("c@c.us") == 0
    var keys = 0
    for name in setAside():
      if name.startsWith("db.key"): inc keys
      check name.len > 0
    check keys == 1
    check setAside().len >= 2
    check key != readFile(arquivoChave())

  test "leaving the account deletes everything":
    check limparTudoLocal()
    check setAside().len == 0

  test "a database in use by another program is emptied":
    save("c")
    fecharBanco()
    let held = open(dirDados() / "litezapp.db")
    check limparTudoLocal()
    check contarMsgsChat("c@c.us") == 0
    held.close()
    fecharBanco()

  removeDir(folder)
