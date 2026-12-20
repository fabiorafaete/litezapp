## Preview of a link that the person sends: which link, what the page says, the thumbnail and the message that leaves.
import std/[strutils, unittest]
import link_previews, pb_send, pb_wire, thumbnail

proc fields(raw: string): seq[(int, string)] =
  var pos, number, wire = 0
  while lerTag(raw, pos, number, wire):
    if wire == 2: result.add (number, lerSlice(raw, pos))
    else: pularCampo(raw, pos, wire)

proc field(raw: string, number: int): string =
  for (n, value) in fields(raw):
    if n == number: return value

suite "Which link gets a preview":
  test "the first one, as it is written in the text":
    let link = linkToPreview("veja www.example.com/a e https://example.org")
    check link.matched == "www.example.com/a"
    check link.url.startsWith("http") and link.url.endsWith("www.example.com/a")

  test "nothing of the house is opened":
    for text in ["sem link", "http://192.168.0.1/admin", "http://localhost:8080/x", "http://router.lan/", "http://pc.local/a",
                 "http://2130706433/", "https://name:secret@example.com/"]:
      checkpoint text
      check linkToPreview(text).url.len == 0

suite "What the page says":
  test "Open Graph, with entities, a relative image and several lines":
    let page = readPage("""<head><title>Other</title>
      <meta property="og:title" content="P&atilde;o &amp;amp; caf&eacute;">
      <meta property="og:description" content="Uma
        receita&hellip;">
      <meta property="og:image" content="/img/a.jpg?x=1&amp;y=2"></head>""", "https://example.com/blog/post")
    check page.title == "Pão & café"
    check page.description == "Uma receita…"
    check page.image == "https://example.com/img/a.jpg?x=1&y=2"

  test "without Open Graph, the title of the page":
    check readPage("<title>\n Início </title>", "https://example.com").title == "Início"
    check readPage("<p>nothing</p>", "https://example.com").title == ""

  test "a page in Windows-1252 and a title that never ends":
    check readPage("<title>A\xE7\xE3o</title>", "https://example.com").title == "Ação"
    check readPage("<title>" & "á".repeat(500) & "</title>", "https://example.com").title.len < 420

  test "an image of the local network is not opened":
    check readPage("""<meta property="og:image" content="http://192.168.0.1/a.jpg">""", "https://example.com").image == ""

  test "answer of a video site":
    let page = readOembed("""{"title":"Song","author_name":"Band","thumbnail_url":"https://example.com/a.jpg"}""", "https://example.com")
    check page.title == "Song" and page.description == "Band" and page.image.len > 0
    check readOembed("<html>", "https://example.com").title == ""

suite "The message that leaves":
  let preview = LinkPreview(matched: "example.com/a", title: "Title", description: "Text", thumbnail: "\xFF\xD8\x00\x1F|")

  test "packing keeps everything and has no separator":
    let packed = packPreview(preview)
    check unpackPreview(packed) == preview
    check packed.allCharsInSet(Letters + Digits + {'+', '/', '='})
    check packPreview(LinkPreview()) == "" and unpackPreview("broken!").title == ""

  test "the fields of WhatsApp":
    let ext = field(codificarMensagemTexto("see example.com/a", preview = preview), 6)
    check field(ext, 1) == "see example.com/a"
    check field(ext, 2) == "example.com/a" and field(ext, 5) == "Text" and field(ext, 6) == "Title"
    check field(ext, 16) == preview.thumbnail and field(ext, 17) == ""

  test "with a reply the quote goes together":
    let ext = field(codificarMensagemTexto("see example.com/a", quotedId = "Q1", quotedTexto = "x", preview = preview), 6)
    check field(ext, 6) == "Title" and field(field(ext, 17), 1) == "Q1"

  test "a link that is not in the text takes no preview, and a plain text stays plain":
    check field(codificarMensagemTexto("other", preview = preview), 1) == "other"
    check field(codificarMensagemTexto("hello"), 1) == "hello"

suite "Thumbnail":
  proc bitmap(w, h: int): string =
    proc le(v, size: int): string =
      for i in 0 ..< size: result.add chr((v shr (8 * i)) and 0xFF)
    let row = (w * 3 + 3) div 4 * 4
    "BM" & le(54 + row * h, 4) & le(0, 4) & le(54, 4) & le(40, 4) & le(w, 4) & le(h, 4) & le(1, 2) & le(24, 2) & le(0, 24) &
      repeat('\x80', row * h)

  test "a JPEG that keeps the shape":
    let small = makeThumbnail(bitmap(800, 400), 200)
    check small.startsWith("\xFF\xD8\xFF") and small.endsWith("\xFF\xD9")
    let frame = small.find("\xFF\xC0")
    check frame > 0
    check (ord(small[frame + 5]) * 256 + ord(small[frame + 6]), ord(small[frame + 7]) * 256 + ord(small[frame + 8])) == (100, 200)

  test "what is not an image":
    check makeThumbnail("", 200) == "" and makeThumbnail("<html>", 200) == ""
