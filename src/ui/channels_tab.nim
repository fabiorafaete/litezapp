## Channels tab: the list and what the server answers.

import winim/lean
import std/strutils
import accessibility, winutil, wppapi, status_data, chat_list, i18n
import chat_controls, chat_list_state, chat_tab_info, chat_windows
from std/algorithm import sort
from std/unicode import runeOffset

const FOLLOW_LINK_ROW* = -1        ## em visibleChannels: a linha "Seguir um canal pelo link"

type
  ChannelUi* = object
    id*, nome*, descricao*, convite*: string
    seguidores*: int64
    verificado*, silenciado*: bool
    suspended*: bool                 ## WhatsApp blocked it: it opens, but there are no posts
    papel*: int                      ## 3 admin, 4 dono
    ultTipo*, ultTexto*, ultArquivo*: string   ## a atualização mais recente (prévia da lista)
  ChannelPostUi* = object
    serverId*: int64
    tipo*, texto*, arquivo*: string
    time*: string            ## as a message shows it ("" = not informed)
    visualizacoes*: int64
    reacoes*: seq[tuple[emoji: string, quantos: int64]]

var
  channelList*: seq[ChannelUi]
  visibleChannels*: seq[int]          ## linha da lista -> índice em channelList (ou FOLLOW_LINK_ROW)
  loadingChannels, channelsLoaded: bool
  channelsError: string
  channelsVersion*: int                 ## sobe a cada EV_CANAIS (a tela do canal aberta se atualiza)

proc spokenNumber*(n: int64): string =
  ## 12345 -> "12.345" (o leitor de tela lê o número inteiro).
  let s = $n
  var grupos: seq[string]
  var i = s.len
  while i > 3:
    grupos.insert(s[i - 3 ..< i], 0)
    i -= 3
  grupos.insert(s[0 ..< i], 0)
  grupos.join(".")

proc followersText*(n: int64): string =
  if n == 1: t("1 seguidor", "1 follower", "1 seguidor")
  else: spokenNumber(n) & t(" seguidores", " followers", " seguidores")

proc shortPostText*(tipo, texto, arquivo: string): string =
  ## O conteúdo da atualização em palavras: o texto, ou o tipo (foto, vídeo...) e a legenda.
  case tipo
  of "image": t("Foto", "Photo", "Foto") & (if texto.len > 0: ". " & texto else: "")
  of "video": t("Vídeo", "Video", "Video") & (if texto.len > 0: ". " & texto else: "")
  of "ptt": t("Mensagem de voz", "Voice message", "Mensaje de voz") & (if texto.len > 0: ". " & texto else: "")
  of "audio": t("Áudio", "Audio", "Audio") & (if texto.len > 0: ". " & texto else: "")
  of "document": t("Documento", "Document", "Documento") & (if arquivo.len > 0: " " & arquivo else: "") &
                 (if texto.len > 0: ". " & texto else: "")
  of "sticker": t("Figurinha", "Sticker", "Sticker")
  of "poll": t("Enquete", "Poll", "Encuesta") & (if texto.len > 0: ": " & texto else: "")
  else: (if texto.len > 0: texto else: t("Atualização sem texto", "Update with no text", "Actualización sin texto"))

proc channelPreview(c: ChannelUi): string =
  if c.ultTipo.len == 0 and c.ultTexto.len == 0: return ""
  result = shortPostText(c.ultTipo, c.ultTexto, c.ultArquivo)
  let corte = result.runeOffset(110)   # prévia curta: o resto se lê abrindo o canal
  if corte > 0: result = result[0 ..< corte] & "…"

proc channelRowText(c: ChannelUi): string =
  result = c.nome
  if c.verificado: result &= t(", verificado", ", verified", ", verificado")
  if c.seguidores > 0: result &= ", " & followersText(c.seguidores)   # 0: the server did not send the count
  if c.suspended: result &= t(", suspenso pelo WhatsApp", ", suspended by WhatsApp", ", suspendido por WhatsApp")
  if c.silenciado: result &= t(", silenciado", ", muted", ", silenciado")
  if c.papel == 4: result &= t(", você é o dono", ", you are the owner", ", eres el dueño")
  elif c.papel == 3: result &= t(", você é admin", ", you are an admin", ", eres admin")
  let p = channelPreview(c)
  if p.len > 0: result &= ". " & p

proc channelCountText*(): string =
  var n = 0
  for ix in visibleChannels:
    if ix >= 0: inc n
  if n == 0:
    if loadingChannels: t("Carregando canais...", "Loading channels...", "Cargando canales...")
    elif channelsError.len > 0: t("Não foi possível carregar os canais.", "Could not load the channels.", "No se pudieron cargar los canales.")
    else: t("Você não segue nenhum canal.", "You do not follow any channel.", "No sigues ningún canal.")
  elif n == 1: t("1 canal.", "1 channel.", "1 canal.")
  else: $n & t(" canais.", " channels.", " canales.")

proc renderChannels*() =
  ## Mostra os canais na lista principal quando a guia Canais está ativa. A última linha segue um canal pelo link.
  if hwndChatHeader != 0: setWinText(hwndChatHeader, tabNames()[TAB_CHANNELS])
  setSearchLabel(t("Pesquisar canais", "Search channels", "Buscar canales"))
  if hwndChatList == 0: return
  let q = normalizarBusca(getWinText(hwndEditSearch).strip())
  let selAntes = SendMessageW(hwndChatList, LB_GETCURSEL, 0, 0).int
  let idAntes =
    if selAntes >= 0 and selAntes < visibleChannels.len and visibleChannels[selAntes] >= 0: channelList[visibleChannels[selAntes]].id
    else: ""
  # That row has no id: without this, a refresh of the list took the person back to the first channel. While
  # searching, the focus is in the field and the first result is the one that matters.
  let wasOnLinkRow = GetFocus() == hwndChatList and selAntes >= 0 and selAntes < visibleChannels.len and
                     visibleChannels[selAntes] == FOLLOW_LINK_ROW
  visibleChats.setLen(0)
  statusGruposVisiveis.setLen(0)
  chatRowIds.setLen(0)
  chatRowTexts.setLen(0)
  visibleChannels.setLen(0)
  var linhas: seq[string]
  var pos = 0
  for ix, c in channelList:
    if q.len > 0 and q notin normalizarBusca(c.nome): continue
    if c.id == idAntes: pos = linhas.len
    visibleChannels.add ix
    linhas.add channelRowText(c)
  if linhas.len == 0: linhas.add channelCountText()   # linha informativa (não abre nada)
  linhas.add t("Seguir um canal pelo link", "Follow a channel by link", "Seguir un canal por enlace")
  if visibleChannels.len < linhas.len - 1: visibleChannels.add -2   # a linha informativa
  visibleChannels.add FOLLOW_LINK_ROW
  if wasOnLinkRow: pos = linhas.high
  discard SendMessageW(hwndChatList, WM_SETREDRAW, 0, 0)
  try:
    replaceListRows(hwndChatList, linhas, pos)
    discard SendMessageW(hwndChatList, LB_SETCARETINDEX, pos.WPARAM, 0)
  finally:
    discard SendMessageW(hwndChatList, WM_SETREDRAW, 1, 0)
    discard InvalidateRect(hwndChatList, nil, TRUE)
  if GetFocus() == hwndChatList:
    notifyWinEvent(EVENT_OBJECT_NAMECHANGE, hwndChatList, OBJID_CLIENT, int32(pos + 1))

proc postsErrorText*(error: string): string =
  ## Why the posts of a channel did not come, in plain words. The text of the server goes only to the log.
  if "404" in error or "item-not-found" in error:
    t("Este canal não existe mais ou não está disponível.", "This channel no longer exists or is not available.",
      "Este canal ya no existe o no está disponible.")
  else:
    t("Não foi possível carregar as postagens. Verifique a conexão e tente de novo.",
      "Could not load the posts. Check the connection and try again.",
      "No se pudieron cargar las publicaciones. Revisa la conexión e inténtalo de nuevo.")

proc requestChannels*(forcar = false) =
  ## Primeira vez que a guia abre (ou F5): pede a lista ao servidor.
  if loadingChannels and not forcar: return
  if channelsLoaded and not forcar: return
  loadingChannels = true
  enviarComando(CMD_LISTAR_CANAIS)

proc onChannels*(payload: string) =
  ## EV_CANAIS: erro SEP_GRUPO regs.
  let p = payload.split(SEP_GRUPO, 1)
  let eraPrimeira = not channelsLoaded
  loadingChannels = false
  channelsLoaded = true
  channelsError = if p.len > 0: p[0] else: ""
  channelList.setLen(0)
  if p.len > 1 and p[1].len > 0:
    for reg in p[1].split(SEP_REG):
      let f = reg.split(SEP_CAMPO)
      if f.len < 12 or f[0].len == 0: continue
      channelList.add ChannelUi(id: f[0], nome: (if f[1].len > 0: f[1] else: t("Canal sem nome", "Unnamed channel", "Canal sin nombre")),
                              descricao: f[2], seguidores: (try: parseBiggestInt(f[3]) except ValueError: 0'i64),
                              verificado: f[4] == "1", silenciado: f[5] == "1",
                              papel: (try: parseInt(f[6]) except ValueError: 0), convite: f[7],
                              ultTipo: f[8], ultTexto: f[9], ultArquivo: f[10], suspended: f[11] == "1")
  channelList.sort(proc (a, b: ChannelUi): int = cmp(normalizarBusca(a.nome), normalizarBusca(b.nome)))
  inc channelsVersion
  if channelsTabActive():
    renderChannels()
    if eraPrimeira: falar(channelCountText(), false)

proc channelById*(id: string): int =
  for i, c in channelList:
    if c.id == id: return i
  -1

proc postText*(a: ChannelPostUi): string =
  result = shortPostText(a.tipo, a.texto, a.arquivo)
  if a.visualizacoes > 0:
    result &= ". " & (if a.visualizacoes == 1: t("1 visualização", "1 view", "1 visualización")
                      else: spokenNumber(a.visualizacoes) & t(" visualizações", " views", " visualizaciones"))
  if a.reacoes.len > 0:
    var rs: seq[string]
    for r in a.reacoes: rs.add r.emoji & " " & spokenNumber(r.quantos)
    result &= ". " & t("Reações: ", "Reactions: ", "Reacciones: ") & rs.join(", ")

proc onChannelAction*(payload: string) =
  ## EV_CANAL_ACAO: idCanal SEP_CAMPO acao SEP_CAMPO ok SEP_CAMPO detalhe.
  let f = payload.split(SEP_CAMPO, 3)
  if f.len < 3: return
  let canal = f[0]
  let ok = f[2] == "1"
  let detalhe = if f.len > 3: f[3] else: ""
  if not ok:
    case f[1]
    of "link": falar(t("Não foi possível seguir o canal. Confira o link.", "Could not follow the channel. Check the link.", "No se pudo seguir el canal. Revisa el enlace."))
    of "reagir": falar(t("Não foi possível enviar a reação.", "Could not send the reaction.", "No se pudo enviar la reacción."))
    else: falar(t("Não foi possível concluir. Tente de novo.", "Could not complete it. Try again.", "No se pudo completar. Inténtalo de nuevo."))
    return
  case f[1]
  of "seguir": falar(t("Seguindo o canal.", "Following the channel.", "Siguiendo el canal."))
  of "deixar": falar(t("Você deixou de seguir o canal.", "You unfollowed the channel.", "Dejaste de seguir el canal."))
  of "silenciar": falar(t("Canal silenciado.", "Channel muted.", "Canal silenciado."))
  of "ativar": falar(t("Notificações do canal ativadas.", "Channel notifications on.", "Notificaciones del canal activadas."))
  of "link": falar(t("Seguindo o canal ", "Following the channel ", "Siguiendo el canal ") & detalhe & ".")
  of "reagir":
    falar(if detalhe.len > 0: t("Reação enviada.", "Reaction sent.", "Reacción enviada.")
          else: t("Reação removida.", "Reaction removed.", "Reacción quitada."))
    if canal.len > 0: enviarComando(CMD_CANAL_ATUALIZACOES, canal)
  else: discard
