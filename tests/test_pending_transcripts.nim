## Transcripts left when the program closed: kept in the local database and resumed the next time.
import std/[unittest, os]
import app_data, database, db_transcripts, message_kinds

proc left(): seq[string] =
  for p in pendingTranscripts(): result.add p.chatId & "/" & p.msgId
  fecharBanco()

suite "transcripts left for the next time":
  let dir = getTempDir() / "litezapp_test_pending_transcripts"
  if dirExists(dir): removeDir(dir)
  createDir(dir)
  putEnv("LOCALAPPDATA", dir)
  fecharBanco()
  check abrirBanco() == ""
  const ana = "5511999990000@c.us"
  gravarMsgsAlteradas(ana, @[MsgInfo(id: "v1", t: 10, texto: "Mensagem de voz", tipo: "ptt", ehAudio: true),
                             MsgInfo(id: "v2", t: 20, texto: "Mensagem de voz", tipo: "ptt", ehAudio: true),
                             MsgInfo(id: "v3", t: 30, texto: "Áudio", tipo: "audio", ehAudio: true)])
  fecharBanco()

  test "the oldest first; a message that no longer exists does not come":
    check savePendingTranscripts(["v3", "v1", "gone"], keepOld = false)
    check left() == @[ana & "/v1", ana & "/v3"]

  test "closed again before resuming: the old list is kept":
    check savePendingTranscripts(["v2"], keepOld = true)
    check left() == @[ana & "/v1", ana & "/v2", ana & "/v3"]

  test "a message that got its transcript leaves the list":
    check salvarTranscricaoBanco("v2", "oi")
    fecharBanco()
    check left() == @[ana & "/v1", ana & "/v3"]

  test "deleted for everyone while the program was closed: its content is not transcribed":
    check abrirBanco() == ""
    gravarMsgsAlteradas(ana, @[MsgInfo(id: "v4", t: 40, texto: DELETED_TEXT, tipo: "ptt", ehAudio: true)])
    fecharBanco()
    check savePendingTranscripts(["v4"], keepOld = true)
    check left() == @[ana & "/v1", ana & "/v3"]

  test "after resuming, only what is left now counts":
    check savePendingTranscripts(["v3"], keepOld = false)
    check left() == @[ana & "/v3"]
    check savePendingTranscripts([], keepOld = false)
    check left().len == 0
