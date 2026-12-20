## Buttons of the focused message, and documents that open.
import std/[strutils, unittest]
import config, media_storage, message_popup, message_tools

proc message(kind: string, text = "x"): MsgUi = MsgUi(id: "1", tipo: kind, texto: text, hora: "10:00")
proc buttons(m: MsgUi, channel = false): seq[AcaoMsg] = messageButtons(m, group = false, channel = channel)

suite "Buttons of the message":
  setup: idiomaUi = idPt.ord

  test "document, photo and text":
    check buttons(message("document")) == @[amOpenDocument, amSalvar]
    check buttons(message("image")) == @[amVisualizar, amSalvar]
    check buttons(message("chat")).len == 0

  test "links go to a list, each one once":
    let m = message("chat", "https://example.com/a and https://example.org and https://example.com/a")
    check buttons(m).len == 0
    check messageLinks(m).len == 2 and "example.com/a" in messageLinks(m)[0]
    check messageLinks(message("chat")).len == 0

  test "a channel has no buttons":
    check buttons(message("document"), channel = true).len == 0

  test "the label has no shortcut":
    for a in BUTTON_ACTIONS:
      let label = buttonLabel(a, message("document"))
      checkpoint $a
      check label.len > 0 and '\t' notin label

suite "Documents that open":
  test "programs ask first, whatever the name looks like":
    for name in ["a.exe", "nota.pdf.EXE", "a.bat ", "a.js.", "x.lnk", "x.ps1"]:
      checkpoint name
      check runsWhenOpened(name)
    for name in ["nota.pdf", "planilha.xlsx", "exe.txt", "README"]:
      checkpoint name
      check not runsWhenOpened(name)
