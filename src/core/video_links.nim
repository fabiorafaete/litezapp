## Which links are videos, and how each site opens inside a chat.

import std/[strutils, uri, json]

type
  Plataforma* = enum
    platDesconhecida, platYouTube, platTikTok, platInstagram, platFacebook, platKwai, platVimeo, platDailymotion,
    platTwitch, platStreamable, platTwitter, platMidia, platPagina

  Modo* = enum
    modoEmbed, modoMidia, modoPagina

  InfoVideo* = object
    plataforma*: Plataforma
    modo*: Modo          # como abrir se a resolução direta falhar
    leve*: bool          # antes, tentar extrair o arquivo de vídeo direto da página
    wrapper*: string
    url*: string
    urlPagina*: string

const
  CharsIdYt = {'A'..'Z', 'a'..'z', '0'..'9', '-', '_'}
  ExtMidia = [".mp4", ".webm", ".ogg", ".ogv", ".mov", ".m4v", ".mkv",
               ".m3u8", ".mp3", ".m4a", ".wav", ".aac", ".flac", ".opus",
               ".oga"]
  ExtVideo = [".mp4", ".webm", ".ogv", ".mov", ".m4v", ".mkv", ".m3u8"]
  ParamsYt = "autoplay=1&enablejsapi=1&playsinline=1&rel=0"
  ParamsTwitch = "&parent=localhost&autoplay=true&muted=false"

# Utilitários de texto e URL
proc jsStr*(s: string): string =
  escapeJson(s).replace("</", "<\\/")

proc semPrefixos(host: string): string =
  result = host.toLowerAscii()
  for p in ["www.", "m.", "mobile.", "music.", "web."]:
    if result.startsWith(p):
      return result[p.len .. ^1]

proc dominio(host: string, ds: varargs[string]): bool =
  for d in ds:
    if host == d or host.endsWith("." & d): return true

proc segmentos(path: string): seq[string] =
  for s in path.split('/'):
    if s.len > 0: result.add decodeUrl(s)

proc parametro(query, nome: string): string =
  try:
    for k, v in decodeQuery(query):
      if k == nome: return v
  except CatchableError:
    discard

proc numerico(s: string, minimo = 1): bool =
  s.len >= minimo and s.allCharsInSet(Digits)

proc tempoYt(s: string): int =
  var num = 0
  for c in s:
    if c.isDigit:
      num = num * 10 + (ord(c) - ord('0'))
      continue
    case c.toLowerAscii()
    of 'h': result += num * 3600
    of 'm': result += num * 60
    of 's': result += num
    else: return 0
    num = 0
  result += num

# Regras de análise de links por plataforma
proc pagina(plat: Plataforma, url: string): InfoVideo =
  InfoVideo(plataforma: plat, modo: modoPagina, url: url, urlPagina: url)

proc embed(plat: Plataforma, wrapper, url, pagina: string): InfoVideo =
  InfoVideo(plataforma: plat, modo: modoEmbed, wrapper: wrapper, url: url,
            urlPagina: pagina)

proc analisarYouTube(u: Uri, segs: seq[string], original: string): InfoVideo =
  var id = parametro(u.query, "v")
  var ehShort = false
  if dominio(semPrefixos(u.hostname), "youtu.be") and segs.len > 0:
    id = segs[0]
  elif segs.len >= 2 and segs[0] in ["shorts", "live", "embed", "v", "e"]:
    id = segs[1]
    ehShort = segs[0] == "shorts"

  let lista = parametro(u.query, "list")
  var inicio = tempoYt(parametro(u.query, "t"))
  if inicio == 0: inicio = tempoYt(parametro(u.query, "start"))

  if id.len == 11 and id.allCharsInSet(CharsIdYt):
    var e = "https://www.youtube.com/embed/" & id & "?" & ParamsYt & "&fs=1"
    var pag = if ehShort: "https://www.youtube.com/shorts/" & id
              else: "https://www.youtube.com/watch?v=" & id
    if inicio > 0:
      e.add "&start=" & $inicio
      if not ehShort: pag.add "&t=" & $inicio & "s"
    if lista.len > 0: e.add "&list=" & encodeUrl(lista)
    return embed(platYouTube, "youtube", e, pag)

  if lista.len > 0:
    let l = encodeUrl(lista)
    return embed(platYouTube, "youtube",
      "https://www.youtube.com/embed/videoseries?list=" & l & "&" & ParamsYt,
      "https://www.youtube.com/playlist?list=" & l)
  pagina(platYouTube, original)

proc analisarTikTok(segs: seq[string], original: string): InfoVideo =
  result = pagina(platTikTok, original)
  for i in 0 ..< segs.len - 1:
    if segs[i] == "photo" and numerico(segs[i + 1], 10):
      return
    if segs[i] == "video" and numerico(segs[i + 1], 10):
      result = embed(platTikTok, "embed", "https://www.tiktok.com/player/v1/" &
        segs[i + 1] & "?autoplay=1&music_info=0&description=0&rel=0",
        original)
  result.leve = true

proc analisarInstagram(segs: seq[string], original: string): InfoVideo =
  result = pagina(platInstagram, original)
  if segs.len > 0 and segs[0] == "share":
    return
  for i in 0 ..< segs.len - 1:
    if segs[i] in ["reel", "reels", "p", "tv"] and segs[i + 1].len > 3:
      let tipo = if segs[i] == "reels": "reel" else: segs[i]
      let pag = "https://www.instagram.com/" & tipo & "/" & segs[i + 1] & "/"
      result = embed(platInstagram, "embed", pag & "embed/", pag)
      break

proc analisarFacebook(u: Uri, segs: seq[string], original: string): InfoVideo =
  let v = parametro(u.query, "v")
  let canonico =
    if segs.len > 0 and segs[0] == "watch" and v.len > 0:
      "https://www.facebook.com/watch/?v=" & v
    elif segs.len >= 2 and segs[0] == "reel":
      "https://www.facebook.com/reel/" & segs[1]
    elif "videos" in segs:
      "https://www.facebook.com" & u.path
    else: ""
  result =
    if canonico.len == 0: pagina(platFacebook, original)
    else: embed(platFacebook, "embed",
      "https://www.facebook.com/plugins/video.php?href=" & encodeUrl(canonico) &
        "&show_text=false&autoplay=true&mute=0&allowfullscreen=true",
      canonico)
  result.urlPagina = original

proc analisarVimeo(u: Uri, segs: seq[string], original: string): InfoVideo =
  for i, s in segs:
    if numerico(s, 5):
      var e = "https://player.vimeo.com/video/" & s &
        "?autoplay=1&api=1&player_id=lz"
      var h = parametro(u.query, "h")
      if h.len == 0 and i + 1 < segs.len and
         segs[i + 1].allCharsInSet(HexDigits):
        h = segs[i + 1]
      if h.len > 0: e.add "&h=" & h
      return embed(platVimeo, "vimeo", e, original)
  pagina(platVimeo, original)

proc analisarDailymotion(u: Uri, segs: seq[string],
                         original: string): InfoVideo =
  var id = ""
  if dominio(semPrefixos(u.hostname), "dai.ly") and segs.len > 0:
    id = segs[0]
  for i in 0 ..< segs.len - 1:
    if segs[i] == "video": id = segs[i + 1].split('_')[0]
  if id.len == 0: return pagina(platDailymotion, original)
  embed(platDailymotion, "embed", "https://www.dailymotion.com/embed/video/" &
        id & "?autoplay=1&mute=0", original)

proc analisarTwitch(u: Uri, segs: seq[string], original: string): InfoVideo =
  let clip = "https://clips.twitch.tv/embed?clip="
  let player = "https://player.twitch.tv/?"
  let url =
    if semPrefixos(u.hostname) == "clips.twitch.tv" and segs.len > 0:
      clip & segs[0]
    elif segs.len >= 3 and segs[1] == "clip": clip & segs[2]
    elif segs.len >= 2 and segs[0] == "videos": player & "video=v" & segs[1]
    elif segs.len == 1: player & "channel=" & segs[0]
    else: ""
  if url.len == 0: return pagina(platTwitch, original)
  embed(platTwitch, "casca", url & ParamsTwitch, original)

proc analisarTwitter(segs: seq[string], original: string): InfoVideo =
  result = pagina(platTwitter, original)
  for i in 0 ..< segs.len - 1:
    if segs[i] == "status" and numerico(segs[i + 1]):
      let id = segs[i + 1]
      result = embed(platTwitter, "embed",
        "https://platform.twitter.com/embed/Tweet.html?id=" & id &
          "&dnt=true&theme=dark&hideThread=true",
        "https://x.com/i/status/" & id)
      break

proc analisarLink(urlBruta: string): InfoVideo =
  ## Analisa uma URL e retorna a estratégia de reprodução mais leve possível.
  var s = urlBruta.strip()
  if s.len == 0 or ' ' in s: return
  let baixo = s.toLowerAscii()
  if not (baixo.startsWith("http://") or baixo.startsWith("https://")):
    if '.' notin s: return
    s = "https://" & s

  var u: Uri
  try:
    u = parseUri(s)
  except CatchableError:
    return
  let host = semPrefixos(u.hostname)
  if host.len == 0: return
  let segs = segmentos(u.path)

  try:
    if dominio(host, "youtube.com", "youtu.be", "youtube-nocookie.com"):
      return analisarYouTube(u, segs, s)
    if dominio(host, "tiktok.com"):
      return analisarTikTok(segs, s)
    if dominio(host, "instagram.com", "instagr.am"):
      return analisarInstagram(segs, s)
    if dominio(host, "facebook.com", "fb.watch", "fb.com"):
      return analisarFacebook(u, segs, s)
    if dominio(host, "vimeo.com"):
      return analisarVimeo(u, segs, s)
    if dominio(host, "dailymotion.com", "dai.ly"):
      return analisarDailymotion(u, segs, s)
    if dominio(host, "twitch.tv"):
      return analisarTwitch(u, segs, s)
    if dominio(host, "x.com", "twitter.com"):
      return analisarTwitter(segs, s)
    if dominio(host, "kwai.com", "kwai.net", "kwai-video.com", "kw.ai",
               "kwai.app"):
      result = pagina(platKwai, s)
      result.leve = true
      return
    if dominio(host, "streamable.com") and segs.len > 0:
      let id = if segs[0] in ["e", "o"] and segs.len > 1: segs[1]
               else: segs[0]
      result = embed(platStreamable, "embed",
                     "https://streamable.com/e/" & id & "?autoplay=1", s)
      return
  except CatchableError:
    discard

  let caminho = u.path.toLowerAscii()
  for ext in ExtMidia:
    if caminho.endsWith(ext):
      return InfoVideo(plataforma: platMidia, modo: modoMidia, url: s,
                       urlPagina: s)
  pagina(platPagina, s)

proc embedDireto*(info: InfoVideo): bool =
  ## Player oficial aberto sozinho na janela, sem a casca.
  not info.leve and info.modo == modoEmbed and info.wrapper == "embed"

proc alternativa*(info: InfoVideo, enderecoFinal: string, outra: var InfoVideo): bool =
  ## Como abrir quando `info` não tocou: modo leve -> player oficial -> página original. false = não há mais como.
  ## O link curto (vm.tiktok.com...) só tem player oficial depois de aberto, quando se sabe para onde ele leva.
  if info.leve:
    outra = info
    outra.leve = false
    let aberto = analisarLink(enderecoFinal.split('#')[0])
    if info.modo == modoPagina and aberto.plataforma == info.plataforma and aberto.modo == modoEmbed:
      outra = aberto
      outra.leve = false
      outra.urlPagina = info.urlPagina     # continua sendo o endereço da mensagem
  elif embedDireto(info): outra = pagina(info.plataforma, info.urlPagina)
  else: return false
  # A página do TikTok emenda vídeos de outras pessoas: melhor avisar que não deu.
  outra.modo != modoPagina or info.plataforma != platTikTok

# Quais links ganham o botão "Reproduzir vídeo"
proc caminhoDe*(url: string): seq[string] =
  try: segmentos(parseUri(url).path) except CatchableError: @[]

proc ehLinkDeVideo(info: InfoVideo): bool =
  ## Só análise local do endereço (nada de rede): perfil, canal, foto e site comum não são vídeo.
  ## Link curto (vm.tiktok.com, fb.watch, kwai...) conta: ele só existe para um vídeo.
  let segs = caminhoDe(info.urlPagina)
  case info.plataforma
  of platDesconhecida, platPagina: false
  of platMidia:
    let caminho = (try: parseUri(info.url).path except CatchableError: "").toLowerAscii()
    for ext in ExtVideo:
      if caminho.endsWith(ext): return true
    false
  of platTikTok:
    if info.modo == modoEmbed: true
    else: segs.len > 0 and "photo" notin segs and not segs[0].startsWith("@") and
      ((try: semPrefixos(parseUri(info.url).hostname) except CatchableError: "") in ["vm.tiktok.com", "vt.tiktok.com"] or
       (segs.len >= 2 and segs[0] == "t"))
  of platKwai:
    segs.len > 0 and (not segs[0].startsWith("@") or "video" in segs)
  of platFacebook:
    info.modo == modoEmbed or (segs.len >= 3 and segs[0] == "share" and segs[1] in ["v", "r"]) or
      (segs.len > 0 and (try: semPrefixos(parseUri(info.url).hostname) except CatchableError: "") == "fb.watch")
  of platInstagram:
    info.modo == modoEmbed or (segs.len >= 3 and segs[0] == "share" and segs[1] in ["reel", "p", "tv"])
  of platTwitch:
    info.modo == modoEmbed and not (segs.len == 1 and segs[0] in ["directory", "videos", "settings", "downloads", "p"])
  else: info.modo == modoEmbed

proc analisarVideo*(url: string, info: var InfoVideo): bool =
  ## true = o link é de vídeo, e `info` traz como tocar.
  info = analisarLink(url)
  ehLinkDeVideo(info)
