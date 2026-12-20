## Channels tab: the list and what the server answers.

import winim/lean
import std/strutils
import acessibilidade, winutil, wppapi, status_data, chat_list, i18n
import chat_controls, chat_list_state, chat_tab_info, chat_windows
from std/algorithm import sort
from std/unicode import runeOffset

const LINHA_SEGUIR_LINK* = -1        ## em canaisVisiveis: a linha "Seguir um canal pelo link"

type
  CanalUi* = object
    id*, nome*, descricao*, convite*: string
    seguidores*: int64
    verificado*, silenciado*: bool
    papel*: int                      ## 3 admin, 4 dono
    ultTipo*, ultTexto*, ultArquivo*: string   ## a atualização mais recente (prévia da lista)
  AtualizacaoCanalUi* = object
    serverId*: int64
    tipo*, texto*, arquivo*: string
    visualizacoes*: int64
    reacoes*: seq[tuple[emoji: string, quantos: int64]]

var
  canaisLista*: seq[CanalUi]
  canaisVisiveis*: seq[int]          ## linha da lista -> índice em canaisLista (ou LINHA_SEGUIR_LINK)
  carregandoCanais, canaisCarregados: bool
  erroCanais: string
  canaisVersao*: int                 ## sobe a cada EV_CANAIS (a tela do canal aberta se atualiza)

proc numeroFalado*(n: int64): string =
  ## 12345 -> "12.345" (o leitor de tela lê o número inteiro).
  let s = $n
  var grupos: seq[string]
  var i = s.len
  while i > 3:
    grupos.insert(s[i - 3 ..< i], 0)
    i -= 3
  grupos.insert(s[0 ..< i], 0)
  grupos.join(".")

proc textoSeguidores*(n: int64): string =
  if n == 1: t("1 seguidor", "1 follower", "1 seguidor")
  else: numeroFalado(n) & t(" seguidores", " followers", " seguidores")

proc textoAtualizacaoCurta*(tipo, texto, arquivo: string): string =
  ## O conteúdo da atualização em palavras: o texto, ou o tipo (foto, vídeo...) e a legenda.
  case tipo
  of "image": t("Foto", "Photo", "Foto") & (if texto.len > 0: ". " & texto else: "")
  of "video": t("Vídeo", "Video", "Video") & (if texto.len > 0: ". " & texto else: "")
  of "ptt", "audio": t("Áudio", "Audio", "Audio") & (if texto.len > 0: ". " & texto else: "")
  of "document": t("Documento", "Document", "Documento") & (if arquivo.len > 0: " " & arquivo else: "") &
                 (if texto.len > 0: ". " & texto else: "")
  of "sticker": t("Figurinha", "Sticker", "Sticker")
  of "poll": t("Enquete", "Poll", "Encuesta") & (if texto.len > 0: ": " & texto else: "")
  else: (if texto.len > 0: texto else: t("Atualização sem texto", "Update with no text", "Actualización sin texto"))

proc previaCanal(c: CanalUi): string =
  if c.ultTipo.len == 0 and c.ultTexto.len == 0: return ""
  result = textoAtualizacaoCurta(c.ultTipo, c.ultTexto, c.ultArquivo)
  let corte = result.runeOffset(110)   # prévia curta: o resto se lê abrindo o canal
  if corte > 0: result = result[0 ..< corte] & "…"

proc textoLinhaCanal(c: CanalUi): string =
  result = c.nome
  if c.verificado: result &= t(", verificado", ", verified", ", verificado")
  if c.seguidores > 0: result &= ", " & textoSeguidores(c.seguidores)   # 0: the server did not send the count
  if c.silenciado: result &= t(", silenciado", ", muted", ", silenciado")
  if c.papel == 4: result &= t(", você é o dono", ", you are the owner", ", eres el dueño")
  elif c.papel == 3: result &= t(", você é admin", ", you are an admin", ", eres admin")
  let p = previaCanal(c)
  if p.len > 0: result &= ". " & p

proc textoContagemCanais*(): string =
  var n = 0
  for ix in canaisVisiveis:
    if ix >= 0: inc n
  if n == 0:
    if carregandoCanais: t("Carregando canais...", "Loading channels...", "Cargando canales...")
    elif erroCanais.len > 0: t("Não foi possível carregar os canais.", "Could not load the channels.", "No se pudieron cargar los canales.")
    else: t("Você não segue nenhum canal.", "You do not follow any channel.", "No sigues ningún canal.")
  elif n == 1: t("1 canal.", "1 channel.", "1 canal.")
  else: $n & t(" canais.", " channels.", " canales.")

proc renderizarCanaisNaListaConv*() =
  ## Mostra os canais na lista principal quando a guia Canais está ativa. A última linha segue um canal pelo link.
  if hwndLblConv != 0: setWinText(hwndLblConv, nomesGuias()[TAB_CHANNELS])
  definirRotuloBusca(t("Pesquisar canais", "Search channels", "Buscar canales"))
  if hwndListConv == 0: return
  let q = normalizarBusca(getWinText(hwndEditBusca).strip())
  let selAntes = SendMessageW(hwndListConv, LB_GETCURSEL, 0, 0).int
  let idAntes =
    if selAntes >= 0 and selAntes < canaisVisiveis.len and canaisVisiveis[selAntes] >= 0: canaisLista[canaisVisiveis[selAntes]].id
    else: ""
  chatVisiveis.setLen(0)
  statusGruposVisiveis.setLen(0)
  listaConvIds.setLen(0)
  listaConvLinhas.setLen(0)
  canaisVisiveis.setLen(0)
  var linhas: seq[string]
  var pos = 0
  for ix, c in canaisLista:
    if q.len > 0 and q notin normalizarBusca(c.nome): continue
    if c.id == idAntes: pos = linhas.len
    canaisVisiveis.add ix
    linhas.add textoLinhaCanal(c)
  if linhas.len == 0: linhas.add textoContagemCanais()   # linha informativa (não abre nada)
  linhas.add t("Seguir um canal pelo link", "Follow a channel by link", "Seguir un canal por enlace")
  if canaisVisiveis.len < linhas.len - 1: canaisVisiveis.add -2   # a linha informativa
  canaisVisiveis.add LINHA_SEGUIR_LINK
  discard SendMessageW(hwndListConv, WM_SETREDRAW, 0, 0)
  try:
    replaceListRows(hwndListConv, linhas, pos)
    discard SendMessageW(hwndListConv, LB_SETCARETINDEX, pos.WPARAM, 0)
  finally:
    discard SendMessageW(hwndListConv, WM_SETREDRAW, 1, 0)
    discard InvalidateRect(hwndListConv, nil, TRUE)
  if GetFocus() == hwndListConv:
    notifyWinEvent(EVENT_OBJECT_NAMECHANGE, hwndListConv, OBJID_CLIENT, int32(pos + 1))

proc pedirCanais*(forcar = false) =
  ## Primeira vez que a guia abre (ou F5): pede a lista ao servidor.
  if carregandoCanais and not forcar: return
  if canaisCarregados and not forcar: return
  carregandoCanais = true
  enviarComando(CMD_LISTAR_CANAIS)

proc aoCanais*(payload: string) =
  ## EV_CANAIS: erro SEP_GRUPO regs.
  let p = payload.split(SEP_GRUPO, 1)
  let eraPrimeira = not canaisCarregados
  carregandoCanais = false
  canaisCarregados = true
  erroCanais = if p.len > 0: p[0] else: ""
  canaisLista.setLen(0)
  if p.len > 1 and p[1].len > 0:
    for reg in p[1].split(SEP_REG):
      let f = reg.split(SEP_CAMPO)
      if f.len < 11 or f[0].len == 0: continue
      canaisLista.add CanalUi(id: f[0], nome: (if f[1].len > 0: f[1] else: t("Canal sem nome", "Unnamed channel", "Canal sin nombre")),
                              descricao: f[2], seguidores: (try: parseBiggestInt(f[3]) except ValueError: 0'i64),
                              verificado: f[4] == "1", silenciado: f[5] == "1",
                              papel: (try: parseInt(f[6]) except ValueError: 0), convite: f[7],
                              ultTipo: f[8], ultTexto: f[9], ultArquivo: f[10])
  canaisLista.sort(proc (a, b: CanalUi): int = cmp(normalizarBusca(a.nome), normalizarBusca(b.nome)))
  inc canaisVersao
  if abaCanaisAtiva():
    renderizarCanaisNaListaConv()
    if eraPrimeira: falar(textoContagemCanais(), false)

proc canalPorId*(id: string): int =
  for i, c in canaisLista:
    if c.id == id: return i
  -1

proc textoAtualizacao*(a: AtualizacaoCanalUi): string =
  result = textoAtualizacaoCurta(a.tipo, a.texto, a.arquivo)
  if a.visualizacoes > 0:
    result &= ". " & (if a.visualizacoes == 1: t("1 visualização", "1 view", "1 visualización")
                      else: numeroFalado(a.visualizacoes) & t(" visualizações", " views", " visualizaciones"))
  if a.reacoes.len > 0:
    var rs: seq[string]
    for r in a.reacoes: rs.add r.emoji & " " & numeroFalado(r.quantos)
    result &= ". " & t("Reações: ", "Reactions: ", "Reacciones: ") & rs.join(", ")

proc aoCanalAcao*(payload: string) =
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
