## Message rows without a window: reading a record, the kind of the message and the text the screen reader speaks.
import std/[sets, strutils, tables, unittest]
import chat_message, config, message_status, separators

proc record(fields: varargs[string]): string = fields.join($SEP_CAMPO)
let noNames = initTable[string, string]()
let noOne = initHashSet[string]()

proc row(m: MsgUi, s = RowState(chatName: "Ana")): string = messageRowText(m, s, noNames, noOne)

suite "Reading messages":
  test "full record, short record and broken record":
    var names = initTable[string, string]()
    let full = record("id1", "1", "Você", "Áudio", "16:20", "1", "3", "65", "16:21", "a@c.us, b@c.us", "", "Bia", "Oi",
                      "chat", "0", "texto", "👍:1:0", "ptt", "", "a@c.us", "q1")
    let list = parseMessages(full & SEP_REG & record("id2", "0", "Ana", "Oi", "16:22", "0") & SEP_REG & "x", names)
    check list.len == 2
    check list[0].ehAudio and isVoice(list[0]) and list[0].ack == ACK_LIDA and list[0].duracao == 65
    check list[0].mencionados == @["a@c.us", "b@c.us"] and list[0].citId == "q1"
    check list[1].ack == ACK_DESCONHECIDO and ehTexto(list[1]) and list[1].mencionados.len == 0

  test "same message: by id, or by content while there is no id":
    check sameMessage(MsgUi(id: "a", texto: "x"), MsgUi(id: "a", texto: "y"))
    check not sameMessage(MsgUi(id: "a"), MsgUi())
    check sameMessage(MsgUi(hora: "1", texto: "x"), MsgUi(hora: "1", texto: "x"))

suite "Row text":
  setup: idiomaUi = idPt.ord

  test "text with reaction, marks and state":
    let m = MsgUi(id: "1", euMesmo: true, texto: "Oi", tipo: "chat", hora: "15:00", horaAck: "15:03",
                  ack: ACK_ENTREGUE, reacoes: "👍:2:0")
    let text = row(m, RowState(pinned: true, starred: true))
    check text.startsWith("Você: Oi (fixada, favoritada) — reação: 👍 2 — entregue")
    check "15:03" in text

  test "progress replaces the state":
    let m = MsgUi(id: "1", euMesmo: true, texto: "Oi", tipo: "chat", hora: "15:00", ack: ACK_ENVIADA)
    check row(m, RowState(progress: "Enviando, 40%")).endsWith("— Enviando, 40%")

  test "voice message: length and transcript, only with commas":
    var m = MsgUi(id: "1", remetente: "Ana", texto: "Áudio", tipo: "ptt", ehAudio: true, duracao: 5, hora: "10:00")
    check row(m) == "Mensagem de voz, 5 segundos, 10:00"
    check row(m, RowState(group: true)) == "Ana, mensagem de voz, 5 segundos, 10:00"
    m.transcricao = "bom dia"
    check " | Transcrição: bom dia" in row(m)
    m.transcrevendo = true
    check "Transcrevendo" in row(m) and "bom dia" notin row(m)

  test "an audio file is not a voice message":
    let m = MsgUi(id: "1", remetente: "Ana", texto: "Áudio", tipo: "audio", ehAudio: true, duracao: 5, hora: "10:00")
    check not isVoice(m) and row(m) == "Ana: Áudio, 5 segundos [Reproduzir áudio] — 10:00"

  test "what is selected, by type":
    let voice = MsgUi(id: "1", texto: "Mensagem de voz", tipo: "ptt", ehAudio: true)
    let audio = MsgUi(id: "2", texto: "Áudio", tipo: "audio", ehAudio: true)
    let text = MsgUi(id: "3", texto: "Oi", tipo: "chat")
    let photo = MsgUi(id: "4", texto: "Imagem", tipo: "image")
    check selectionText([voice, audio, text, photo]) == "4 itens (1 mensagem de voz, 1 áudio, 1 texto, 1 outro)"
    let song = MsgUi(id: "5", texto: "Documento musica.mp3 (3 MB)", tipo: "document", mime: "audio/mpeg")
    check selectionText([song]) == "1 item (1 áudio)"
    check selectionText([voice, voice]) == "2 itens (2 mensagens de voz)"

  test "video: the button follows what is playing; a channel post has none":
    let m = MsgUi(id: "1", remetente: "Ana", texto: "Vídeo", tipo: "video", hora: "10:00")
    check "[Reproduzir vídeo]" in row(m)
    check "[Pausar vídeo]" in row(m, RowState(playing: true))
    check "[" notin row(m, RowState(channel: true))

  test "links are announced, not while the message is still being sent":
    var m = MsgUi(id: "1", remetente: "Ana", texto: "veja https://example.com", tipo: "chat")
    check linkCount(m) == 1
    m.chave = "local:1"
    check linkCount(m) == 0

  test "link video: the text goes in the row of the message, in place of the link label":
    let m = MsgUi(id: "1", remetente: "Ana", texto: "veja https://youtu.be/abc", tipo: "chat", hora: "10:00")
    let text = row(m, RowState(videos: @["Reproduzir vídeo: Gatos"]))
    check text == "Ana: veja https://youtu.be/abc. Reproduzir vídeo: Gatos — 10:00"

  test "the excerpt never cuts a character in half":
    let text = excerpt(MsgUi(tipo: "chat", texto: repeat("é", 30)))
    check text == repeat("é", 20) & "..."
