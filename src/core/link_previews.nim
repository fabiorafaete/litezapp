## Preview of a link that the person sends: which link gets one, what the page says about itself and how it travels with
## the message. No network and no windows: the search is in link_preview_fetcher.

import std/[base64, encodings, json, strutils, uri]
from std/unicode import validateUtf8, runeLen, runeSubStr
import link_rules, video_links, video_titles

type
  LinkPreview* = object
    matched*: string        ## the address as it is written in the message: WhatsApp looks for it in the text
    title*, description*: string
    thumbnail*: string      ## JPEG, "" = none

  PageInfo* = object
    title*, description*, image*: string

const
  MAX_TITLE = 200
  MAX_DESCRIPTION = 300

proc isPublicHost(host: string): bool =
  ## Only names of the internet: a message about the router or a computer of the house must not open it.
  let h = host.toLowerAscii().strip(chars = {'.'})
  if '.' notin h or ':' in h or h[^1] in Digits: return false
  for ending in [".local", ".localhost", ".lan", ".internal", ".home.arpa"]:
    if h.endsWith(ending): return false
  true

proc linkToPreview*(text: string): tuple[url, matched: string] =
  ## The first link of the text, as in WhatsApp. Empty when it gets no preview.
  let links = extrairLinks(text)
  if links.len == 0: return
  let address = parseUri(links[0].url)
  if not isPublicHost(address.hostname) or address.username.len > 0: return
  (links[0].url, links[0].original)

proc readableText(raw: string, limit: int): string =
  ## One line of UTF-8. Old pages are still written in Windows-1252.
  result = raw
  if validateUtf8(result) >= 0:
    result = try: convert(raw, "UTF-8", "windows-1252") except CatchableError: ""
  result = withoutEntities(withoutEntities(result))      # many sites escape the text twice
  for c in result.mitems:
    if c < ' ' or c == '\x7f': c = ' '
  result = result.splitWhitespace().join(" ")
  if result.runeLen > limit: result = result.runeSubStr(0, limit).strip() & "..."

proc firstMeta(html: string, names: openArray[string]): string =
  for name in names:
    result = metaContent(html, name).strip()
    if result.len > 0: return

proc imageAddress(page, image: string): string =
  if image.len == 0: return
  let full = combine(parseUri(page), parseUri(withoutEntities(image)))
  if full.scheme in ["http", "https"] and isPublicHost(full.hostname): result = $full

proc readPage*(html, url: string): PageInfo =
  ## What the page says about itself (Open Graph), or its <title>.
  result.title = readableText(firstMeta(html, ["og:title", "twitter:title"]), MAX_TITLE)
  if result.title.len == 0: result.title = readableText(titleOfPage(html), MAX_TITLE)
  result.description = readableText(firstMeta(html, ["og:description", "twitter:description", "description"]), MAX_DESCRIPTION)
  result.image = imageAddress(url, firstMeta(html, ["og:image:secure_url", "og:image", "twitter:image", "twitter:image:src"]))

proc oembedAddress*(url: string): string =
  ## Video sites answer with a short text instead of a page of megabytes. "" = read the page.
  var video: InfoVideo
  if analisarVideo(url, video):
    let question = consultaTitulo(video)
    if question.fonte == ftOEmbed: result = question.url

proc readOembed*(body, url: string): PageInfo =
  try:
    let j = parseJson(body)
    if j.kind != JObject: return
    result.title = readableText(j{"title"}.getStr(), MAX_TITLE)
    result.description = readableText(j{"author_name"}.getStr(), MAX_DESCRIPTION)
    result.image = imageAddress(url, j{"thumbnail_url"}.getStr())
  except CatchableError: discard

proc packPreview*(p: LinkPreview): string =
  ## Goes in the command to send, which is kept in the database until the message leaves. Base64, so it never has a
  ## separator of the command.
  if p.title.len == 0 or p.matched.len == 0: return
  encode($(%*{"matched": p.matched, "title": p.title, "description": p.description, "thumbnail": encode(p.thumbnail)}))

proc unpackPreview*(text: string): LinkPreview =
  if text.len == 0: return
  try:
    let j = parseJson(decode(text))
    result = LinkPreview(matched: j{"matched"}.getStr(), title: j{"title"}.getStr(), description: j{"description"}.getStr(),
                         thumbnail: decode(j{"thumbnail"}.getStr()))
  except CatchableError: result = LinkPreview()
