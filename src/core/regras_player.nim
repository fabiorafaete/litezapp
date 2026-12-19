## Regras do vídeo por link tocado dentro da conversa: roteamento, otimização, extração e título.
## Módulo independente de interface gráfica (sem dependências Win32/GUI): quem desenha é
## ui/videoweb.nim (WebView2) e ui/chatview_videoweb.inc (conversa); quem busca o título na rede é
## core/titulosvideo.nim.

import std/[strutils, uri, json]
from std/unicode import validateUtf8, runeLen, runeSubStr, Rune, toUTF8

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
  # Flags aplicadas à instância isolada do Edge/WebView2 do player:
  # sem serviços de fundo, sem processo reserva, sem cache de histórico e
  # com heap JS reduzido.
  ArgsBase* = "--autoplay-policy=no-user-gesture-required " &
    "--disable-background-networking --disable-background-mode " &
    "--disable-component-update --disable-sync --no-first-run " &
    "--disable-extensions --disable-default-apps --no-pings " &
    "--disable-breakpad --disable-domain-reliability " &
    "--disable-notifications --disable-speech-api " &
    "--renderer-process-limit=2 --js-flags=--optimize-for-size " &
    # Nada de vídeo em disco: caches HTTP e de mídia sem espaço, e sem cache de shaders da GPU.
    "--disk-cache-size=1 --media-cache-size=1 --disable-gpu-shader-disk-cache " &
    # A janela do LiteZapp coberta ou minimizada não pausa o vídeo.
    "--disable-renderer-backgrounding --disable-backgrounding-occluded-windows " &
    "--disable-background-timer-throttling " &
    "--disable-features=CalculateNativeWinOcclusion," &
    "msSmartScreenProtection,Translate,OptimizationHints,MediaRouter," &
    "SpareRendererForSitePerProcess,BackForwardCache,AutofillServerCommunication," &
    "msEdgeCollections,msShoppingTrigger,msWebOOUI,msPdfOOUI," &
    "InterestFeedContentSuggestions,msEdgeIdentity,msEdgeAccountConsistency," &
    "msEdgeRewards,msEdgeShopping"

  # Máquinas com até 6 GB de RAM: modo de dispositivo modesto do Chromium
  # (caches menores) e processo único de renderização.
  ArgsPoucaRam* = " --enable-low-end-device-mode --disable-site-isolation-trials " &
    "--renderer-process-limit=1"

  # Domínios de telemetria, anúncios e rastreamento bloqueados globalmente.
  DominiosBloqueados* = [
    "doubleclick.net", "googlesyndication.com", "google-analytics.com",
    "googletagmanager.com", "analytics.tiktok.com", "mon.tiktokv.com",
    "mon-va.tiktokv.com", "mcs-va.tiktokv.com", "log-va.tiktokv.com",
    "sentry.io"
  ]

  CharsIdYt = {'A'..'Z', 'a'..'z', '0'..'9', '-', '_'}
  ExtMidia = [".mp4", ".webm", ".ogg", ".ogv", ".mov", ".m4v", ".mkv",
               ".m3u8", ".mp3", ".m4a", ".wav", ".aac", ".flac", ".opus",
               ".oga"]
  ExtVideo = [".mp4", ".webm", ".ogv", ".mov", ".m4v", ".mkv", ".m3u8"]
  ParamsYt = "autoplay=1&enablejsapi=1&playsinline=1&rel=0"
  ParamsTwitch = "&parent=localhost&autoplay=true&muted=false"

# ---------------------------------------------------------------------------
# Utilitários de texto e URL
# ---------------------------------------------------------------------------

proc jsStr(s: string): string =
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

# ---------------------------------------------------------------------------
# Regras de filtragem de rede
# ---------------------------------------------------------------------------

proc dominioBloqueado*(url: string): bool =
  ## Retorna true se a URL pertencer a algum domínio de telemetria/anúncio.
  let u = url.toLowerAscii()
  for d in DominiosBloqueados:
    if d in u: return true

proc deveBloquearRecurso*(ctx: int32, emDireto, leveOk: bool): bool =
  ## Decide pelo contexto do WebView2 se o recurso deve ser bloqueado no modo leve:
  ## 2=Stylesheet, 3=Image, 5=Font; 6=Script, 7=XHR, 8=Fetch.
  (emDireto and ctx in [2'i32, 3, 5]) or
    (emDireto and leveOk and ctx in [6'i32, 7, 8])

# ---------------------------------------------------------------------------
# Regras de análise de links por plataforma
# ---------------------------------------------------------------------------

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

# ---------------------------------------------------------------------------
# Páginas HTML mínimas (casca para embeds HTTP e mídia direta)
# ---------------------------------------------------------------------------

const CascaJs = """
(function () {
  var api = { ultimo: 0, tempo: 0, pronto: false, foi: false };
  function nativo(s) {
    try { window.chrome.webview.postMessage(s); } catch (e) {}
  }
  function recente(ms) {
    return window.__lzStatusTs && (Date.now() - window.__lzStatusTs < ms);
  }
  function irFallback() {
    if (api.foi || !FALLBACK || FALLBACK === ALVO) return;
    api.foi = true;
    nativo('fb');
    location.replace(FALLBACK);
  }

  var f = document.getElementById('lzFrame');
  function post(m) {
    try { f.contentWindow.postMessage(m, '*'); } catch (e) {}
  }
  function yt(func, args) {
    post(JSON.stringify({ event: 'command', func: func, args: args || [],
                          id: 'lz', channel: 'widget' }));
  }
  function vm(method, value) {
    var m = { method: method };
    if (value !== undefined) m.value = value;
    post(m);
  }
  var comandos = {
    youtube: {
      play: function () { yt('unMute'); yt('playVideo'); },
      pause: function () { yt('pauseVideo'); },
      seek: function (t) { yt('seekTo', [t, true]); },
      volume: function (n) { yt('setVolume', [n]); }
    },
    vimeo: {
      play: function () { vm('play'); },
      pause: function () { vm('pause'); },
      seek: function (t) { vm('setCurrentTime', t); },
      volume: function (n) { vm('setVolume', n / 100); }
    }
  };
  var cmd = comandos[TIPO];
  function volumeAtual() {
    return typeof window.__lzVolume === 'number' ? window.__lzVolume : 100;
  }

  var src = ALVO;
  if (TIPO === 'youtube') {
    src += (src.indexOf('?') < 0 ? '?' : '&') +
      'origin=' + encodeURIComponent(location.origin) +
      '&widget_referrer=' + encodeURIComponent(location.href);
  }
  f.src = src;

  f.addEventListener('load', function () {
    if (TIPO !== 'youtube') return;
    var n = 0;
    var t = setInterval(function () {
      if (api.ultimo || ++n > 30) { clearInterval(t); return; }
      post(JSON.stringify({ event: 'listening', id: 'lz', channel: 'widget' }));
    }, 500);
  });

  window.addEventListener('message', function (e) {
    if (e.source !== f.contentWindow) return;
    var d = e.data;
    if (typeof d === 'string') {
      try { d = JSON.parse(d); } catch (x) { return; }
    }
    if (!d || typeof d !== 'object' || d.__lzStatus) return;

    if (TIPO === 'youtube' && d.event) {
      api.ultimo = Date.now();
      if (d.event === 'onReady' || d.event === 'initialDelivery') {
        if (!api.pronto) {
          api.pronto = true;
          cmd.volume(volumeAtual());
          cmd.play();
        }
      } else if (d.event === 'infoDelivery' && d.info &&
                 typeof d.info.currentTime === 'number') {
        api.tempo = d.info.currentTime;
      } else if (d.event === 'onError') {
        irFallback();
      }
    } else if (TIPO === 'vimeo' && (d.event || d.method)) {
      api.ultimo = Date.now();
      if (d.event === 'ready') {
        vm('addEventListener', 'timeupdate');
        cmd.volume(volumeAtual());
        cmd.play();
      } else if (d.event === 'timeupdate' && d.data) {
        api.tempo = d.data.seconds;
      } else if (d.event === 'error') {
        irFallback();
      }
    }
  });

  setTimeout(function () {
    if (!recente(10000) && !api.ultimo) irFallback();
  }, cmd ? 15000 : 20000);

  window.__lzApi = function (m) {
    if (!cmd) return;
    if (m.acao === 'play' || m.acao === 'pause') {
      cmd[m.acao]();
    } else if (m.acao === 'volume') {
      cmd.volume(m.volume);
    } else if (m.acao === 'seek' && (!recente(3000) || TIPO === 'vimeo')) {
      var base = (typeof m.tempo === 'number' && m.tempo >= 0) ?
        m.tempo : (api.tempo || 0);
      api.tempo = Math.max(0, base + m.delta);
      cmd.seek(api.tempo);
    }
  };
})();
"""

proc paginaCasca*(tipo, alvo, fallback: string): string =
  """<!DOCTYPE html>
<html lang="pt-BR"><head><meta charset="utf-8">
<meta name="referrer" content="strict-origin-when-cross-origin">
<title>Player</title>
<style>html,body{margin:0;width:100%;height:100%;background:#000;overflow:hidden}
iframe{width:100%;height:100%;border:0;display:block;background:#000}</style>
</head><body>
<iframe id="lzFrame" allowfullscreen referrerpolicy="strict-origin-when-cross-origin"
 allow="autoplay *; encrypted-media *; fullscreen *; picture-in-picture *"></iframe>
<script>var TIPO = """ & jsStr(tipo) & ", ALVO = " & jsStr(alvo) &
    ", FALLBACK = " & jsStr(fallback) & ";\n" & CascaJs &
    "</script></body></html>"

proc paginaMidia*(alvo: string): string =
  """<!DOCTYPE html>
<html lang="pt-BR"><head><meta charset="utf-8">
<meta name="referrer" content="no-referrer"><title>Vídeo</title>
<style>html,body{margin:0;width:100%;height:100%;background:#000;overflow:hidden}
video{width:100%;height:100%;display:block;object-fit:contain}</style>
</head><body><video id="v" controls autoplay playsinline preload="auto"></video>
<script>var v=document.getElementById('v');
v.addEventListener('error',function(){try{chrome.webview.postMessage('mf');}catch(e){}});
v.src=""" & jsStr(alvo) & ";</script></body></html>"

# ---------------------------------------------------------------------------
# Scripts injetados no WebView2 (controle de vídeo e extração leve)
# ---------------------------------------------------------------------------

const ScriptFrames* = """
(function () {
  if (window.__lzInjetado) return;
  window.__lzInjetado = true;

  var TOPO = false;
  try { TOPO = (window.top === window); } catch (e) {}
  var inicio = Date.now();
  var pausadoPeloUsuario = false;
  var vistos = new WeakSet();
  var iniciados = new WeakSet();
  var clicouPlay = false;
  var ultimaBuscaSombra = 0;
  var cacheSombra = [];
  var SEEK_POR_API = /(^|\.)vimeo\.com$/.test(location.hostname);

  function coletarSombra(raiz, lista, prof) {
    if (!raiz || prof > 5) return;
    var todos = raiz.querySelectorAll('*');
    for (var i = 0; i < todos.length; i++) {
      var sr = todos[i].shadowRoot;
      if (!sr) continue;
      lista.push.apply(lista, sr.querySelectorAll('video'));
      coletarSombra(sr, lista, prof + 1);
    }
  }

  function videos() {
    var lista = document.getElementsByTagName('video');
    if (lista.length) return Array.prototype.slice.call(lista);
    var dt = Date.now() - inicio;
    if (dt < 30000 && Date.now() - ultimaBuscaSombra > 3000) {
      ultimaBuscaSombra = Date.now();
      cacheSombra = [];
      coletarSombra(document, cacheSombra, 0);
    }
    return cacheSombra.filter(function (v) { return v.isConnected; });
  }

  // Escolhido o vídeo, continua nele: com outros na página, o estado ficaria pulando de um para o outro.
  var fixo = null;
  function principal() {
    if (fixo && fixo.isConnected && !fixo.ended &&
        (!fixo.paused || pausadoPeloUsuario)) return fixo;
    var v = maior();
    if (v && !v.paused) fixo = v;
    return v;
  }

  function maior() {
    var lista = videos(), melhor = null, melhorPeso = -1;
    if (lista.length === 1) return lista[0];
    var vw = window.innerWidth || 1, vh = window.innerHeight || 1;
    lista.forEach(function (v) {
      var r = v.getBoundingClientRect();
      var w = Math.max(0, Math.min(r.right, vw) - Math.max(r.left, 0));
      var h = Math.max(0, Math.min(r.bottom, vh) - Math.max(r.top, 0));
      var peso = v.paused ? w * h : w * h * 2 + 1;
      if (v.readyState > 0 || v.currentSrc) peso += 1;
      if (peso > melhorPeso) { melhorPeso = peso; melhor = v; }
    });
    return melhor;
  }

  function preparar(v) {
    if (vistos.has(v)) return;
    vistos.add(v);
    try {
      v.muted = false;
      if (typeof window.__lzVolume === 'number') v.volume = window.__lzVolume / 100;
      else if (v.volume === 0) v.volume = 1;
    } catch (e) {}
    v.addEventListener('ended', function () { v.__lzFim = true; });
    v.addEventListener('play', function () { v.__lzFim = false; });
  }

  function tentarPlay(v) {
    try {
      var p = v.play();
      if (p && p.catch) p.catch(function () {
        try { v.muted = true; v.play().catch(function () {}); } catch (e) {}
      });
    } catch (e) {}
  }

  var estados = TOPO ? new Map() : null;
  function enviarAoApp() {
    var agora = Date.now(), m = null;
    estados.forEach(function (s, k) {
      if (agora - s.ts > 3000) { estados.delete(k); return; }
      if (!m || s.p < m.p || (s.p === m.p && s.a > m.a)) m = s;
    });
    if (!m) return;
    try {
      window.chrome.webview.postMessage('st|' + m.p + '|' + m.t.toFixed(2) +
        '|' + m.d.toFixed(2) + '|' + m.e);
    } catch (e) {}
  }
  function receberStatus(origem, s) {
    s.ts = Date.now();
    estados.set(origem, s);
    window.__lzStatusTs = s.ts;
    if (s.i) enviarAoApp();
  }
  if (TOPO) setInterval(enviarAoApp, 1000);

  function relatar(v, imediato) {
    var precisaArea = !TOPO || estados.size > 1;
    var r = precisaArea ? v.getBoundingClientRect() : null;
    var s = {
      p: v.paused ? 1 : 0,
      e: (v.ended || (v.__lzFim && v.paused)) ? 1 : 0,
      t: v.currentTime || 0,
      d: isFinite(v.duration) ? v.duration : 0,
      a: r ? Math.round(r.width * r.height) : 1,
      i: imediato ? 1 : 0
    };
    if (TOPO) receberStatus(window, s);
    else {
      try { window.top.postMessage({ __lzStatus: s }, '*'); } catch (e) {}
    }
  }

  document.addEventListener('playing', function (e) {
    if (!e.target || e.target.tagName !== 'VIDEO') return;
    if (pausadoPeloUsuario) e.target.pause();   // a página não retoma nem passa para outro sozinha
    else relatar(e.target, true);
  }, true);

  setInterval(function () {
    var v = principal();
    var dt = Date.now() - inicio;
    if (v) {
      preparar(v);
      if (v.loop) v.loop = false;   // sem repetir sozinho: o fim do vídeo chega ao aplicativo
      if (!v.paused) {
        if (!iniciados.has(v)) {
          iniciados.add(v);
          try { v.muted = false; } catch (e) {}
          relatar(v, true);
        }
      } else if (!pausadoPeloUsuario && !iniciados.has(v) && !v.ended &&
                 dt < 30000) {
        tentarPlay(v);
      }
      relatar(v, false);
    } else if (!clicouPlay && dt > 2500 && dt < 30000) {
      var b = document.querySelector(
        '.ytp-large-play-button, [aria-label="Play"], ' +
        '[aria-label="Play video"], [aria-label="Reproduzir"], ' +
        '[aria-label="Reproduzir vídeo"], [aria-label="Assistir"], ' +
        '[data-testid="playButton"], .vjs-big-play-button, .play-button');
      if (b) { clicouPlay = true; try { b.click(); } catch (e) {} }
    }
  }, 1000);

  function aplicar(m) {
    if (m.acao === 'volume') window.__lzVolume = m.volume;
    if (m.acao === 'pause') pausadoPeloUsuario = true;
    if (m.acao === 'play') pausadoPeloUsuario = false;
    var v = principal();
    if (!v) return;
    try {
      if (m.acao === 'play') {
        v.muted = false;
        if (v.ended || v.__lzFim) v.currentTime = 0;
        tentarPlay(v);
      } else if (m.acao === 'pause') {
        videos().forEach(function (x) { x.pause(); });
      } else if (m.acao === 'volume') {
        v.muted = false;
        v.volume = Math.max(0, Math.min(1, m.volume / 100));
      } else if (m.acao === 'seek' && !SEEK_POR_API) {
        var fim = isFinite(v.duration) ? v.duration : Infinity;
        v.currentTime = Math.max(0, Math.min(fim, v.currentTime + m.delta));
      }
    } catch (e) {}
    setTimeout(function () { relatar(v, true); }, 150);
  }

  window.addEventListener('message', function (e) {
    var d = e.data;
    if (!d || typeof d !== 'object') return;
    if (d.alvo === 'litezapp_cmd') {
      aplicar(d);
      for (var i = 0; i < window.frames.length; i++) {
        try { window.frames[i].postMessage(d, '*'); } catch (x) {}
      }
    } else if (TOPO && d.__lzStatus) {
      receberStatus(e.source, d.__lzStatus);
    }
  });
})();
"""

const ScriptLeve* = """
(function () {
  try { if (window.top !== window) return; } catch (e) { return; }
  function enviar(s) { try { chrome.webview.postMessage(s); } catch (e) {} }

  if (/(^|\.)instagram\.com$/.test(location.hostname) &&
      /\/embed\/?$/.test(location.pathname)) {
    var igTries = 0, igViuAviso = false, igTimer = null;
    function checarIgEmbed() {
      if (document.querySelector('video')) {
        if (igTimer) clearInterval(igTimer);
        return;
      }
      var t = (document.body && document.body.innerText) || '';
      if (/quebrado|removido|may be broken|been removed/i.test(t)) {
        if (igTimer) clearInterval(igTimer);
        enviar('mf');
        return;
      }
      if (/watch on instagram|assistir no instagram|ver no instagram|abrir no app|open app/i.test(t)) {
        if (igViuAviso) {
          if (igTimer) clearInterval(igTimer);
          enviar('eb');
          return;
        }
        igViuAviso = true;
      }
      if (++igTries >= 16) {
        if (igTimer) clearInterval(igTimer);
        enviar('eb');
      }
    }
    function iniciarChecagemIg() {
      if (igTimer) return;
      checarIgEmbed();
      igTimer = setInterval(checarIgEmbed, 250);
    }
    if (document.readyState === 'loading')
      document.addEventListener('DOMContentLoaded', iniciarChecagemIg);
    else
      iniciarChecagemIg();
    return;
  }

  if (location.hash.indexOf('lz-leve') < 0) return;
  // Publicação de fotos: só o endereço /video/ dela traz os dados.
  if (/(^|\.)tiktok\.com$/.test(location.hostname) && /\/photo\/\d+/.test(location.pathname)) {
    location.replace(location.pathname.replace('/photo/', '/video/') + '#lz-leve');
    return;
  }
  enviar('lv|em|' + location.href);   // link curto: agora se sabe para onde ele leva
  var feito = false;
  var KWAI = /(^|\.)(kwai\.com|kwai\.net|kwai-video\.com|kw\.ai|kwai\.app)$/
    .test(location.hostname);

  function addUrls(dst, val) {
    if (!val) return;
    if (typeof val === 'string') {
      if (val.indexOf('http') === 0 && dst.indexOf(val) < 0) dst.push(val);
    } else if (Array.isArray(val.UrlList)) {
      for (var i = 0; i < val.UrlList.length; i++) {
        var u = val.UrlList[i];
        if (u && dst.indexOf(u) < 0) dst.push(u);
      }
    }
  }

  function tiktok() {
    var el = document.getElementById('__UNIVERSAL_DATA_FOR_REHYDRATION__');
    if (!el || (!el.nextSibling && document.readyState === 'loading'))
      return null;
    var d;
    try { d = JSON.parse(el.textContent); } catch (e) { return null; }
    var det = (d.__DEFAULT_SCOPE__ || {})['webapp.video-detail'] || {};
    if (det.statusCode) return { fim: true };   // privado ou removido: a página tocaria outros vídeos
    var item = (det.itemInfo || {}).itemStruct, v = item && item.video;
    if (!v) return {};
    if (item.desc) enviar('tl|' + item.desc);   // a página já trouxe a legenda: vira o título
    if (item.imagePost) {   // publicação de fotos: não há vídeo, toca a música dela
      var musica = item.music && item.music.playUrl;
      return musica ? { urls: [musica] } : { fim: true };
    }

    var candH264 = [], candOutro = [];
    (v.bitrateInfo || []).forEach(function (b) {
      if (!b || !b.PlayAddr) return;
      var pa = b.PlayAddr, lado = Math.min(pa.Width || 0, pa.Height || 0);
      var urls = [];
      addUrls(urls, pa);
      if (!urls.length || lado <= 0) return;
      var nota = lado <= 720 ? lado : 720 - lado;
      var itemCand = { nota: nota, urls: urls };
      if (b.CodecType === 'h264') candH264.push(itemCand);
      else candOutro.push(itemCand);
    });
    var lista = candH264.length ? candH264 : candOutro;
    lista.sort(function (a, b) { return b.nota - a.nota; });

    var urlsFinais = [];
    for (var i = 0; i < lista.length; i++) {
      for (var j = 0; j < lista[i].urls.length; j++) {
        if (urlsFinais.indexOf(lista[i].urls[j]) < 0)
          urlsFinais.push(lista[i].urls[j]);
      }
    }
    addUrls(urlsFinais, v.playAddr);
    addUrls(urlsFinais, v.PlayAddr);
    return { urls: urlsFinais };
  }

  function kwai() {
    var el = document.querySelector('a-video-player[src], video[src^="http"]');
    if (el) return { urls: [el.getAttribute('src')] };
    if (document.readyState === 'loading') return null;
    var m = document.documentElement.innerHTML.replace(/\\u002F/g, '/')
      .match(/https?:[^"'\s]+?\.mp4[^"'\s]*/);
    if (m) return { urls: [m[0].replace(/&amp;/g, '&')] };
    return {};
  }

  function tentar() {
    if (feito) return;
    var r = KWAI ? kwai() : tiktok();
    if (!r) return;
    feito = true;
    obs.disconnect();
    if (r.fim) { enviar('mf'); return; }
    if (!r.urls || !r.urls.length) { enviar('lv|er'); return; }
    enviar('lv|ok');
    window.stop();
    document.documentElement.innerHTML = '<head><meta charset="utf-8">' +
      '<title>Vídeo</title><style>html,body{margin:0;width:100%;' +
      'height:100%;background:#000;overflow:hidden}video{width:100%;' +
      'height:100%;display:block;object-fit:contain}</style></head><body>' +
      '<video controls autoplay playsinline preload="auto"></video></body>';
    var vid = document.querySelector('video');
    var idx = 0;
    vid.addEventListener('error', function () {
      if (++idx < r.urls.length) {
        vid.src = r.urls[idx];
      } else {
        enviar('lv|er');
      }
    });
    vid.src = r.urls[0];
  }
  var obs = new MutationObserver(tentar);
  obs.observe(document, { childList: true, subtree: true });
  document.addEventListener('DOMContentLoaded', tentar);
})();
"""

proc scriptVolume*(volume: int): string =
  ## Volume com que os vídeos nascem em cada página e quadro (0 a 100).
  "window.__lzVolume = " & $volume & ";"

proc scriptComando*(acao: string, delta = 0, tempo = -1.0, volume = 100): string =
  ## Comando para a página: "play", "pause", "seek" (delta em segundos) ou "volume" (0 a 100).
  "(function(){var m={alvo:'litezapp_cmd',acao:" & jsStr(acao) & ",delta:" & $delta & ",tempo:" &
    formatFloat(tempo, ffDecimal, 2) & ",volume:" & $volume & "};" &
    "try{window.postMessage(m,'*');}catch(e){}" &
    "try{if(window.__lzApi)window.__lzApi(m);}catch(e){}})();"

# ---------------------------------------------------------------------------
# Quais links ganham o botão "Reproduzir vídeo"
# ---------------------------------------------------------------------------

proc caminhoDe(url: string): seq[string] =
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

# ---------------------------------------------------------------------------
# Título do vídeo
# ---------------------------------------------------------------------------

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
  else: discard
  if nome.len < 2 or nome[0] != '#': return ""
  try:
    let n = if nome[1] in {'x', 'X'}: parseHexInt(nome[2 .. ^1]) else: parseInt(nome[1 .. ^1])
    if n >= 32 and n <= 0x10FFFF and n notin 0xD800 .. 0xDFFF: result = toUTF8(Rune(n))
  except ValueError: discard

proc semEntidades(s: string): string =
  var i = 0
  while i < s.len:
    if s[i] == '&':
      let f = s.find(';', i + 1, min(i + 12, s.high))
      if f > i + 1:
        let u = entidade(s[i + 1 ..< f])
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
  var plano = semEntidades(bruto).multiReplace(("\u00A0", " "), ("\u200E", ""), ("\u200F", ""),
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

proc metaDoHtml(html, nome: string): string =
  var i = 0
  while true:
    i = html.find("<meta", i)
    if i < 0: return ""
    let f = html.find('>', i)
    if f < 0: return ""
    let tag = html[i .. f]
    if atributo(tag, "property") == nome or atributo(tag, "name") == nome: return atributo(tag, "content")
    i = f

proc tituloDoHtml*(html: string, plat: Plataforma): string =
  ## Título no começo da página. No Facebook o og:title começa com visualizações e reações: a descrição é melhor.
  let nomes = if plat == platFacebook: @["description", "og:description", "og:title"] else: @["og:title", "twitter:title"]
  for nome in nomes:
    result = limparTitulo(metaDoHtml(html, nome))
    if result.len > 0: return
  let ini = html.find("<title")
  if ini < 0: return
  let abre = html.find('>', ini)
  let fim = html.find("</title", ini)
  if abre > 0 and fim > abre: result = limparTitulo(html[abre + 1 ..< fim])

proc tituloLocal*(info: InfoVideo): string =
  ## Arquivo de vídeo direto: o nome do arquivo já serve, sem rede.
  if info.plataforma != platMidia: return ""
  let segs = caminhoDe(info.url)
  if segs.len > 0: result = limparTitulo(segs[^1])
