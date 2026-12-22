## What the log hides, and in which file each module writes.
import std/[os, strutils, unittest]
import app_log, log_privacy

suite "what identifies a person is hidden":
  var ids: HiddenIds
  proc hide(s: string): string = ids.hideSensitive(s, [("C:\\App", "<program>"), ("C:\\Users\\ana\\AppData\\Local\\liteZapp", "<data>")])

  test "phones and ids, the same name every time":
    check hide("MARK_READ (5551999990000@s.whatsapp.net): timeout") == "MARK_READ (<id1>@s.whatsapp.net): timeout"
    check hide("120363000000000001@g.us, 5551999990000:12@lid") == "<id2>@g.us, <id1>:12@lid"
    check hide("+55 (51) 99999-0000.") == "<id1>."
    check hide("jid5551999990000x") == "jid<id1>x"

  test "small numbers, codes and names of the program stay":
    for s in ["comando CMD_PARTICIPANTES_GRUPO (1234567 bytes)", "HTTP 404 in 12.5 s", "evento 2026-12-20 11:20:33.123",
              "ggml-large-v3-turbo-q5_0.bin", "0x80070005", "ligação não gravada", "1.0.0-alpha.1", "a+1"]:
      check hide(s) == s

  test "ids of messages, invites and keys":
    for s in ["3EB0C767D097E9B7A1F2", "AC1D6B2F9E8A47C0B35D", "gsk_a1B2c3D4e5F6g7H8i9J0k1L2m3N4", "Bearer sk-proj-a1B2c3D4e5F6g7H8i9J0k1L2"]:
      check "<id" in hide(s) and s[^8 .. ^1] notin hide(s)

  test "links keep only the site":
    check hide("Get \"https://mmg.whatsapp.net/v/t62?ccb=11&oh=01_Q5\": EOF") == "Get \"https://mmg.whatsapp.net/...\": EOF"
    check hide("chat.whatsapp.com/AbCdEfGhIjKlMnOpQrStUv failed") == "chat.whatsapp.com/... failed"
    check hide("https://api.github.com") == "https://api.github.com"

  test "files of the program keep the name, the others only the extension":
    check hide("cannot open: C:\\App\\bin\\whisper.dll") == "cannot open: <program>\\bin\\whisper.dll"
    check hide("c:\\users\\ANA\\appdata\\local\\litezapp\\config.cfg") == "<data>\\config.cfg"
    check hide("cannot open: D:\\Contratos\\João, Maria (2) final.pdf") == "cannot open: <file>.pdf"
    check hide("C:\\Apple\\x.txt") == "<file>.txt"
    check hide("\\\\server\\ana\\foto.jpg") == "<file>.jpg"

  test "hiding twice changes nothing":
    let once = hide("5551999990000@lid https://a.b/c D:\\x.pdf 3EB0C767D097E9B7A1F2")
    check hide(once) == once

suite "files":
  test "each subject in its own":
    check logFileOf("wpp_send.inc") == lfWhatsApp and logFileOf("wpp_calls.inc") == lfCalls and logFileOf("call_events.nim") == lfCalls
    check logFileOf("transcription.nim") == lfMedia and logFileOf("wpp_download.inc") == lfMedia and logFileOf("installer.nim") == lfUpdate
    check logFileOf("config.nim") == lfProgram and logFileOf("main.nim") == lfProgram

  test "an error goes to its file and to errors.log, without the number and with the place in the code":
    # A folder of its own: the other tests run at the same time and write in the one of the first account.
    startLog("1.2.3", 901)
    removeDir(logFolder())
    startLog("1.2.3", 901)
    escreverLog("failed for 5551999990000")
    logInfo("only here")
    registrarEvento("step")   # events.log is off by default
    try: discard parseInt("text of a message")
    except ValueError: registrarExcecao("Reading")
    let program = readFile(logFolder() / "litezapp.log")
    let errors = readFile(logFolder() / "errors.log")
    for text in [program, errors]:
      check "LiteZapp 1.2.3 opened, account 901" in text and "[ERROR] (test_log_privacy.nim:" in text
      check "failed for <id" in text and "5551999990000" notin text
      check "Reading: [ValueError]" in text and "text of a message" notin text
    check "only here" in program and "only here" notin errors and "step" notin program
    check not fileExists(logFolder() / "events.log")
    eventsLogOn = true
    registrarEvento("step")
    check "step" in readFile(logFolder() / "events.log")
    writeFile(logFolder() / "events.log", repeat('x', 1024 * 1024))
    registrarEvento("after")
    check getFileSize(logFolder() / "events.old.log") == 1024 * 1024 and "after" in readFile(logFolder() / "events.log")
    check logFolder().endsWith("account901") and getEnv("LITEZAPP_LOG_FOLDER") == logFolder()
    endLog()   # closes events.log, which stays open while the program runs
    removeDir(logFolder())
