## Scripts placed in the WebView2 page: playback control and light extraction.

import std/strutils
import video_links

# Scripts injetados no WebView2 (controle de vídeo e extração leve)
const
  ScriptFrames* = """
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
  ScriptLeve* = """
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
