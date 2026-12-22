## Buttons of the focused message, and documents that open.
import std/[strutils, unittest]
import config, media_storage, message_popup, message_status, message_tools

proc message(kind: string, text = "x"): MsgUi = MsgUi(id: "1", tipo: kind, texto: text, hora: "10:00")
proc buttons(m: MsgUi, channel = false): seq[AcaoMsg] = messageButtons(m, group = false, channel = channel)

suite "Buttons of the message":
  setup: idiomaUi = idPt.ord

  test "only what Enter and the shortcuts do not do":
    check buttons(message("document")) == @[amOpenDocument]
    check buttons(message("image")).len == 0                           # Enter shows the photo; Ctrl+S saves
    check buttons(message("video")) == @[amVisualizar]                 # Enter plays the video
    check buttons(message("audio")).len == 0                           # Ctrl+S saves, Ctrl+T transcribes
    check buttons(message("ptt")).len == 0                             # Ctrl+S saves
    check buttons(message("chat")).len == 0

  test "a link has a button only where Enter does something else":
    const LINK = "Veja https://example.com/a"
    check buttons(message("chat", LINK)).len == 0                      # Enter opens it
    check buttons(message("image", LINK)) == @[amAbrirLink]
    check buttons(message("audio", LINK))[0] == amAbrirLink
    check buttons(message("document", LINK)) == @[amOpenDocument]   # Enter opens the link

  test "Muse is a button and is not in the menu":
    let m = message("chat")
    check messageButtons(m, group = false, channel = false, openMuse = true) == @[amOpenMuse]
    check amOpenMuse notin acoesDisponiveis(@[m], false)

  test "a channel has no buttons":
    check buttons(message("document"), channel = true).len == 0

  test "the label has no shortcut":
    for a in BUTTON_ACTIONS:
      let label = buttonLabel(a, message("document"))
      checkpoint $a
      check label.len > 0 and '\t' notin label

suite "Text and info of the message":
  setup: idiomaUi = idPt.ord

  test "every message has it, with the time it arrived":
    check amDados in acoesDisponiveis(@[message("chat")], false)
    check amDados in acoesDisponiveis(@[message("image", "")], false)
    check linhasDados(message("chat"), false)[0] == "Recebida às 10:00"
    check "Enviada às 10:00" in linhasDados(MsgUi(id: "1", tipo: "chat", texto: "x", hora: "10:00", euMesmo: true, ack: ACK_ENTREGUE), false)

suite "Documents that open":
  test "programs ask first, whatever the name looks like":
    for name in ["a.exe", "nota.pdf.EXE", "a.bat ", "a.js.", "x.lnk", "x.ps1"]:
      checkpoint name
      check runsWhenOpened(name)
    for name in ["nota.pdf", "planilha.xlsx", "exe.txt", "README"]:
      checkpoint name
      check not runsWhenOpened(name)
