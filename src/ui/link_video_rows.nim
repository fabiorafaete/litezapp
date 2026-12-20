## The videos of the links of a message, and their "Play video" text, which goes in the row of the message.

import winim/lean
import std/[tables, sets]
import message_tools, player_rules, web_video, video_title_fetcher, i18n
import chat_windows, media_state, open_chat_state
from link_rules import extrairLinks
from config import nil
from database import lerTitulosVideo

var
  titlesRead = initHashSet[string]()         ## endereços já procurados no banco

proc videosOfMessage*(m: MsgUi): seq[InfoVideo] =
  ## Só análise local do texto, sem rede. Na ordem do texto, sem repetir o mesmo vídeo. Not in a photo, video or
  ## audio: there Enter already opens or plays the file itself.
  if not config.videoNaConversa() or m.id.len == 0 or '.' notin m.texto or linkCount(m) == 0 or not ehTexto(m): return
  for l in extrairLinks(m.texto):
    var info: InfoVideo
    if not analisarVideo(l.url, info): continue
    var repetido = false
    for v in result:
      if v.urlPagina == info.urlPagina: repetido = true
    if not repetido: result.add info

proc videoLabel*(m: MsgUi, v: InfoVideo): string =
  if webVideoMessageId == m.id and webVideoUrl == v.urlPagina:
    case estadoVideoWeb()
    of vwCarregando: return t("Carregando", "Loading", "Cargando")
    of vwTocando: return t("Pausar", "Pause", "Pausar")
    else: discard
  result = t("Reproduzir vídeo", "Play video", "Reproducir video")
  let titulo = knownTitles.getOrDefault(v.urlPagina, tituloLocal(v))
  if titulo.len > 0: result &= ": " & titulo

proc videoLabels*(m: MsgUi): seq[string] =
  for v in videosOfMessage(m): result.add videoLabel(m, v)

proc loadVideoTitles*(msgs: openArray[MsgUi]) =
  ## Antes de montar a lista: títulos que o banco já tem, numa leitura só.
  var faltam: seq[string]
  for m in msgs:
    for v in videosOfMessage(m):
      if v.urlPagina notin titlesRead:
        titlesRead.incl v.urlPagina
        if not knownTitles.hasKey(v.urlPagina): faltam.add v.urlPagina
  if faltam.len == 0: return
  for (url, titulo) in lerTitulosVideo(faltam): knownTitles[url] = titulo

proc requestMissingTitles*() =
  ## Depois de montar a lista: o que o banco não tinha vai para a fila, a mensagem mais nova primeiro.
  var faltam: seq[InfoVideo]
  for m in shownMessages:
    for v in videosOfMessage(m):
      if not knownTitles.hasKey(v.urlPagina): faltam.add v
  if faltam.len > 0: pedirTitulosVideo(faltam, hwndChatParent)

proc forgetVideoTitles*() =
  ## Saída da conta: os títulos vieram das mensagens dela.
  esquecerPedidosTitulo()
  knownTitles.clear()
  titlesRead.clear()
