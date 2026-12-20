## Title of a link video: where to ask for it and how to clean it.

import std/[strutils, uri, json]
import video_links
from std/unicode import validateUtf8, runeLen, runeSubStr, Rune, toUTF8, toLower

# Título do vídeo
type
  FonteTitulo* = enum
    ftNenhuma, ftOEmbed, ftHtml

const
  MaxTitulo = 120
  TitulosGenericos = ["instagram", "tiktok", "tiktok - make your day", "facebook", "facebook watch", "watch",
                      "log in or sign up to view", "log into facebook", "entrar no facebook", "youtube", "- youtube",
                      "twitch", "x", "twitter", "vimeo", "dailymotion", "streamable", "kwai",   # i18n-ok: títulos de sites
                      "make everyone shine", "login • instagram", "video", "vídeo", "reel", "reels"]   # i18n-ok: títulos de sites
  SufixosSite = [" - YouTube", " | Facebook", " on Vimeo", " - Twitch", " | Streamable", " | TikTok",
                 " - Vídeo Dailymotion", " - video Dailymotion"]   # i18n-ok: sufixos de sites

proc consultaTitulo*(info: InfoVideo): tuple[fonte: FonteTitulo, url: string] =
  ## Endereço mais leve que informa o título: oEmbed quando o serviço tem, senão o começo da página.
  let alvo = encodeUrl(info.urlPagina)
  case info.plataforma
  of platYouTube: (ftOEmbed, "https://www.youtube.com/oembed?format=json&url=" & alvo)
  of platTikTok: (ftOEmbed, "https://www.tiktok.com/oembed?url=" & alvo)
  of platVimeo: (ftOEmbed, "https://vimeo.com/api/oembed.json?url=" & alvo)
  of platDailymotion: (ftOEmbed, "https://www.dailymotion.com/services/oembed?format=json&url=" & alvo)
  of platTwitter: (ftOEmbed, "https://publish.twitter.com/oembed?omit_script=1&url=" & alvo)
  of platInstagram, platFacebook, platKwai, platTwitch, platStreamable: (ftHtml, info.urlPagina)
  of platDesconhecida, platMidia, platPagina: (ftNenhuma, "")

proc entidade(nome: string): string =
  ## Só o que aparece em título: as cinco do HTML, o espaço sem quebra e as numéricas.
  case nome
  of "amp": return "&"
  of "lt": return "<"
  of "gt": return ">"
  of "quot": return "\""
  of "apos": return "'"
  of "nbsp": return " "
  of "ndash": return "–"
  of "mdash": return "—"
  of "hellip": return "…"
  of "lsquo": return "‘"
  of "rsquo": return "’"
  of "ldquo": return "“"
  of "rdquo": return "”"
  of "laquo": return "«"
  of "raquo": return "»"
  of "iexcl": return "¡"
  of "iquest": return "¿"
  of "ordf": return "ª"
  of "ordm": return "º"
  of "middot": return "·"
  of "copy": return "©"
  of "reg": return "®"
  of "trade": return "™"
  else: discard
  if nome.len < 2 or nome[0] != '#': return ""
  try:
    let n = if nome[1] in {'x', 'X'}: parseHexInt(nome[2 .. ^1]) else: parseInt(nome[1 .. ^1])
    if n >= 32 and n <= 0x10FFFF and n notin 0xD800 .. 0xDFFF: result = toUTF8(Rune(n))
  except ValueError: discard

proc accentedLetter(name: string): string =
  ## "eacute" -> "é": pages in Portuguese and Spanish still write them this way.
  const LETTERS = [("grave", "AEIOU", "ÀÈÌÒÙ"), ("acute", "AEIOU", "ÁÉÍÓÚ"), ("circ", "AEIOU", "ÂÊÎÔÛ"),   # i18n-ok: letters
                   ("tilde", "ANO", "ÃÑÕ"), ("uml", "AEIOU", "ÄËÏÖÜ"), ("cedil", "C", "Ç")]   # i18n-ok: letters
  if name.len < 4: return
  for (mark, bases, letters) in LETTERS:
    let i = bases.find(strutils.toUpperAscii(name[0]))
    if i < 0 or name[1 .. ^1] != mark: continue
    let letter = letters[2 * i .. 2 * i + 1]          # all of them have two bytes
    return if name[0] in {'a' .. 'z'}: unicode.toLower(letter) else: letter

proc withoutEntities*(s: string): string =
  var i = 0
  while i < s.len:
    if s[i] == '&':
      let f = s.find(';', i + 1, min(i + 12, s.high))
      if f > i + 1:
        var u = entidade(s[i + 1 ..< f])
        if u.len == 0: u = accentedLetter(s[i + 1 ..< f])
        if u.len > 0:
          result.add u
          i = f + 1
          continue
    result.add s[i]
    inc i

proc semTags(s: string): string =
  var dentro = false
  for c in s:
    if c == '<': dentro = true
    elif c == '>' and dentro:
      dentro = false
      result.add ' '
    elif not dentro: result.add c

proc limparTitulo*(bruto: string): string =
  ## Uma linha só, sem entidades HTML nem o nome do site no fim. "" quando o site não disse nada de útil.
  if validateUtf8(bruto) >= 0: return ""
  var plano = withoutEntities(bruto).multiReplace(("\u00A0", " "), ("\u200E", ""), ("\u200F", ""),
    ("\u202A", ""), ("\u202B", ""), ("\u202C", ""), ("\u202D", ""), ("\u202E", ""),
    ("\u2066", ""), ("\u2067", ""), ("\u2068", ""), ("\u2069", ""))
  for c in plano.mitems:
    if c < ' ' or c == '\x7f': c = ' '
  result = plano.splitWhitespace().join(" ")
  for suf in SufixosSite:
    if result.len > suf.len and result.endsWith(suf): result.setLen(result.len - suf.len)
  result = result.strip()
  if strutils.toLowerAscii(result) in TitulosGenericos: return ""
  if result.runeLen > MaxTitulo:
    result = result.runeSubStr(0, MaxTitulo).strip() & "..."

proc tituloDoOEmbed*(corpo: string): string =
  try:
    let j = parseJson(corpo)
    if j.kind != JObject: return ""
    result = limparTitulo(j{"title"}.getStr())
    if result.len == 0:
      # X (Twitter) não tem título: vale o texto da publicação, que vem no primeiro parágrafo.
      let html = j{"html"}.getStr()
      let ini = html.find("<p")
      let fim = html.find("</p>")
      if ini >= 0 and fim > ini: result = limparTitulo(semTags(html[ini ..< fim]))
  except CatchableError:
    result = ""

proc atributo(tag, nome: string): string =
  let baixo = strutils.toLowerAscii(tag)
  var i = 0
  while true:
    i = baixo.find(nome & "=", i)
    if i < 0: return ""
    if i > 0 and baixo[i - 1] in Whitespace: break
    inc i
  i += nome.len + 1
  if i >= tag.len or tag[i] notin {'"', '\''}: return ""
  let f = tag.find(tag[i], i + 1)
  if f > i: result = tag[i + 1 ..< f]

proc metaContent*(html, nome: string): string =
  var i = 0
  while true:
    i = html.find("<meta", i)
    if i < 0: return ""
    let f = html.find('>', i)
    if f < 0: return ""
    let tag = html[i .. f]
    if atributo(tag, "property") == nome or atributo(tag, "name") == nome: return atributo(tag, "content")
    i = f

proc titleOfPage*(html: string): string =
  ## What is inside <title>, as it was written.
  let ini = html.find("<title")
  if ini < 0: return
  let abre = html.find('>', ini)
  let fim = html.find("</title", ini)
  if abre > 0 and fim > abre: result = html[abre + 1 ..< fim]

proc tituloDoHtml*(html: string, plat: Plataforma): string =
  ## Título no começo da página. No Facebook o og:title começa com visualizações e reações: a descrição é melhor.
  let nomes = if plat == platFacebook: @["description", "og:description", "og:title"] else: @["og:title", "twitter:title"]
  for nome in nomes:
    result = limparTitulo(metaContent(html, nome))
    if result.len > 0: return
  result = limparTitulo(titleOfPage(html))

proc tituloLocal*(info: InfoVideo): string =
  ## Arquivo de vídeo direto: o nome do arquivo já serve, sem rede.
  if info.plataforma != platMidia: return ""
  let segs = caminhoDe(info.url)
  if segs.len > 0: result = limparTitulo(segs[^1])
