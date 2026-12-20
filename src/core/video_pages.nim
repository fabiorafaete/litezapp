## Minimal HTML pages that hold an embedded player or a media file.

import video_links

# Páginas HTML mínimas (casca para embeds HTTP e mídia direta)
const
  CascaJs = """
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
