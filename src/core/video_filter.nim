## What the isolated browser of the video player may load, and the options it starts with.

import std/strutils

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

# Regras de filtragem de rede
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
