## Status: the items received from WhatsApp, their grouping by contact, what was already seen, and which one is
## playing. No window here: the screens read this and draw.
import std/[algorithm, json, os, sets, strutils, tables]
import i18n, status_host
from std/times import epochTime
from dados import dirDados
from banco import DURACAO_STATUS_SEG

const
  NOME_AUTOR_GENERICO = "Contato"   ## i18n-ok: compared with the name the core sends; autor de Status de quem não se sabe nome nem número (igual ao do serviço)
  ARQUIVO_STATUS_VISTOS = "status_vistos.json"

type
  ItemStatusUi* = object
    contato*, chatId*, tipo*, texto*, horario*, messageId*: string
    t*: int64    ## quando o Status foi postado (epoch, segundos) - ordena a lista do mais novo pro mais antigo
    media*: bool
    visto*: bool    ## já reproduzido/aberto (confirmado ao WhatsApp)
    fromMe*: bool   ## status publicado por mim
    viewCount*: int ## total de visualizações conhecidas (meu status)
    curtidasCount*: int ## total de curtidas ❤️ recebidas (meu status)
    reacaoMinha*: string ## curtida ❤️ enviada por mim neste status
    corFundo*, corTexto*: uint32
  GrupoStatusUi* = object
    contato*: string
    visto*: bool    ## true só quando TODOS os status dela já foram vistos
    fromMe*: bool   ## grupo "Meu status" (sempre no topo)
    indices*: seq[int]

var
  itensStatus*: seq[ItemStatusUi]
  gruposStatus*: seq[GrupoStatusUi]
  carregandoStatus* = false
  statusGrupoAtual* = -1        ## grupo (pessoa) selecionado para reprodução, -1 = nenhum
  statusIdxAtual* = -1          ## índice dentro de gruposStatus[statusGrupoAtual].indices
  statusGrupoVeioDeRecentes* = false ## true se o contato aberto veio de Atualizações Recentes (não lidos)
  filaRecentesSessao*: seq[string]   ## chaves (minúsculas) dos contatos na fila de não lidos da sessão
  posFilaRecentesSessao* = -1        ## posição atual em filaRecentesSessao
  statusVistos: HashSet[string]   ## messageId dos Status já vistos (otimista + legado); sincronizado com SQLite
  statusVistosCarregado = false
  statusGruposVisiveis*: seq[int] ## índices de gruposStatus mostrados em hwndListConv na aba Status
  ultimoErroStatusLista* = ""
  statusSincronizadoUmaVez* = false
  statusRemovidosRecentes = initTable[string, float]()

proc naoVistosDoGrupo*(g: GrupoStatusUi, itens: seq[ItemStatusUi]): int =
  for ix in g.indices:
    if ix >= 0 and ix < itens.len and not itens[ix].visto:
      inc result

proc textoLinhaGrupoStatus*(g: GrupoStatusUi, itens: seq[ItemStatusUi]): string =
  if g.fromMe:
    let n = g.indices.len
    var maxViews = 0
    var maxCurt = 0
    for ix in g.indices:
      if ix >= 0 and ix < itens.len:
        if itens[ix].viewCount > maxViews: maxViews = itens[ix].viewCount
        if itens[ix].curtidasCount > maxCurt: maxCurt = itens[ix].curtidasCount
    let hora = if n > 0 and g.indices[^1] >= 0 and g.indices[^1] < itens.len: itens[g.indices[^1]].horario else: ""
    result = t("Meu status — ", "My status — ", "Mi estado — ") & (if n == 1: t("1 atualização", "1 update", "1 actualización") else: $n & t(" atualizações", " updates", " actualizaciones"))
    if hora.len > 0: result &= " — " & hora
    if maxViews == 1: result &= t(" — 1 visualização", " — 1 view", " — 1 visualización")
    elif maxViews > 1: result &= " — " & $maxViews & t(" visualizações", " views", " visualizaciones")
    if maxCurt == 1: result &= t(" — ❤️ 1 curtida", " — ❤️ 1 like", " — ❤️ 1 me gusta")
    elif maxCurt > 1: result &= " — ❤️ " & $maxCurt & t(" curtidas", " likes", " me gusta")
    return
  let naoVistos = naoVistosDoGrupo(g, itens)
  if naoVistos > 0:
    g.contato & " — " & $naoVistos & (if naoVistos == 1: t(" não lida", " unread", " no leída") else: t(" não lidas", " unread", " no leídas"))
  else:
    g.contato & " — " & $g.indices.len & (if g.indices.len == 1: t(" lida", " read", " leída") else: t(" lidas", " read", " leídas"))

proc carregarStatusVistos() =
  if statusVistosCarregado: return
  statusVistosCarregado = true
  try:
    let arq = dirDados() / ARQUIVO_STATUS_VISTOS
    if fileExists(arq):
      for n in parseJson(readFile(arq)).getElems():
        statusVistos.incl n.getStr()
  except CatchableError: discard

proc statusVistoLocal(messageId: string): bool =
  if messageId.len == 0: return false
  carregarStatusVistos()
  messageId in statusVistos

proc salvarStatusVistos() =
  try:
    var arr = newJArray()
    for m in statusVistos: arr.add(%m)
    writeFile(dirDados() / ARQUIVO_STATUS_VISTOS, $arr)
  except CatchableError: discard

proc marcarStatusVistoLocal*(messageId: string) =
  ## Grava na hora: é o que garante que, mesmo reiniciando o LiteZapp, o Status continua
  ## marcado como visto (a conta pode não devolver esse estado de volta de forma confiável).
  if messageId.len == 0: return
  carregarStatusVistos()
  if messageId in statusVistos: return
  statusVistos.incl messageId
  salvarStatusVistos()

proc temLetra(s: string): bool =
  for c in s:
    if c.isAlphaAscii or ord(c) >= 0x80: return true

proc ehNomeDefinitivo*(nome: string): bool =
  ## Nome de verdade (agenda, perfil): não é vazio, nem só o número, nem o genérico "Contato".
  nome.len > 0 and nome != NOME_AUTOR_GENERICO and temLetra(nome)

proc nomeAutorStatus*(chatId, doServico: string): string =
  ## O nome vem resolvido pelo serviço a cada envio da lista (agenda > "telefone ~perfil" > número), e é refeito
  ## quando a agenda e os perfis chegam. O título da conversa só entra quando o serviço não sabe nada ("Contato")
  ## ou só tem o número e a conversa já tem nome.
  let n = doServico.strip()
  if ehNomeDefinitivo(n): return n
  let daLista = chatScreen.chatTitle(chatId)
  if daLista.len > 0 and (n.len == 0 or n == NOME_AUTOR_GENERICO or temLetra(daLista)): return daLista
  if n.len > 0: n else: NOME_AUTOR_GENERICO

proc analisarStatusPayload*(payload: string, erro: var string): seq[ItemStatusUi] =
  result = @[]
  try:
    let resposta = parseJson(payload)
    if resposta{"status"}.getStr() != "success":
      erro = resposta{"message"}.getStr(t("Não foi possível carregar os Status.", "Could not load status.", "No se pudieron cargar los estados."))
    else:
      let itens = resposta{"response"}
      if not itens.isNil and itens.kind == JArray:
        for item in itens.getElems():
          let chatId = item{"chatId"}.getStr()
          let meu = item{"fromMe"}.getBool(false) or chatScreen.isOwnChat(chatId)
          let messageId = item{"messageId"}.getStr()
          # "visto" vem de duas fontes: o que o próprio WhatsApp Web devolver (melhor esforço,
          # pode não existir em toda versão) OU o que o LiteZapp já confirmou e guardou em
          # disco (garantido, sobrevive a reiniciar o app).
          let rawReac = item{"myReaction"}.getStr("")
          let curtidaMinha = if rawReac in ["❤️", "❤", "💚", "🩷"]: "❤️" else: ""
          var nCurtidas = 0
          let rArr = item{"reactions"}
          if not rArr.isNil and rArr.kind == JArray:
            for rIt in rArr:
              if rIt{"emoji"}.getStr("").len > 0: inc nCurtidas
          result.add ItemStatusUi(
            contato: (if meu: t("Meu status", "My status", "Mi estado") else: nomeAutorStatus(chatId, item{"contact"}.getStr())),
            chatId: chatId,
            tipo: item{"type"}.getStr(t("Status", "Status", "Estado")),
            texto: item{"text"}.getStr(),
            horario: item{"time"}.getStr(),
            t: item{"t"}.getBiggestInt(0),
            messageId: messageId,
            media: item{"media"}.getBool(false),
            visto: item{"visto"}.getBool(false) or meu or statusVistoLocal(messageId),   # i18n-ok: JSON key
            fromMe: meu,
            viewCount: item{"viewCount"}.getInt(0),
            curtidasCount: nCurtidas,
            reacaoMinha: curtidaMinha,
            corFundo: uint32(item{"backgroundColor"}.getBiggestInt(0) and 0xFFFFFFFF'i64),
            corTexto: uint32(item{"textColor"}.getBiggestInt(0) and 0xFFFFFFFF'i64))
  except CatchableError:
    erro = t("Não consegui interpretar a resposta da lista de Status.", "Could not read the status list response.", "No pude interpretar la respuesta de la lista de estados.")

proc agruparStatus*(itens: seq[ItemStatusUi]): seq[GrupoStatusUi] =
  result = @[]
  var gruposPorNome = initTable[string, int]()
  for i, item in itens:
    let nome = if item.fromMe: t("Meu status", "My status", "Mi estado")
               elif item.contato.strip().len > 0: item.contato.strip()
               else: NOME_AUTOR_GENERICO
    # Agrupa pelo contato (chatId), não pelo nome: dois contatos com o mesmo nome não viram um só.
    let chave = if item.fromMe: "__meu_status__"
                elif item.chatId.len > 0: item.chatId
                else: nome.toLowerAscii()
    var grupoIx: int
    if gruposPorNome.hasKey(chave):
      grupoIx = gruposPorNome[chave]
    else:
      grupoIx = result.len
      gruposPorNome[chave] = grupoIx
      result.add GrupoStatusUi(contato: nome, fromMe: item.fromMe, indices: @[])
    result[grupoIx].indices.add i
  for grupo in result.mitems:
    # Ordem cronológica natural (mais antigo -> mais recente) para o player e para a navegação.
    grupo.indices.sort(proc (a, b: int): int =
      let ct = cmp(itens[a].t, itens[b].t)
      if ct != 0: return ct
      cmp(a, b))
    grupo.visto = true
    for ix in grupo.indices:
      if not itens[ix].visto:
        grupo.visto = false
        break
  result.sort(proc (a, b: GrupoStatusUi): int =
    if a.fromMe != b.fromMe: return cmp(b.fromMe, a.fromMe)   # Meu status sempre no topo
    if a.visto != b.visto: return cmp(a.visto, b.visto)       # Não lidos primeiro, 100% lidos depois
    let ta = itens[a.indices[^1]].t
    let tb = itens[b.indices[^1]].t
    let c = cmp(tb, ta)
    if c != 0: return c
    cmp(a.contato.toLowerAscii(), b.contato.toLowerAscii()))

proc podarStatusExpiradosMemoria*(): bool {.discardable.} =
  ## Remove imediatamente da UI qualquer Status cujo prazo de 24h acabou de vencer.
  if itensStatus.len == 0: return false
  let corte24h = int64(epochTime()) - DURACAO_STATUS_SEG
  var ativos: seq[ItemStatusUi]
  var mudou = false
  for it in itensStatus:
    if it.t > 0 and it.t < corte24h:
      mudou = true
      continue
    ativos.add it
  if mudou:
    itensStatus = ativos
    gruposStatus = agruparStatus(itensStatus)
  mudou

proc mesclarStatus*(novos: seq[ItemStatusUi], reconciliarAusentes = false): bool {.discardable.} =
  ## Junta novidades sem perder o estado otimista local; na resposta completa, poda expirados/apagados.
  let agora = int64(epochTime())
  let corte24h = agora - DURACAO_STATUS_SEG
  let margemWebhook = agora - 120'i64
  var mudou = false

  if reconciliarAusentes:
    var idsSrv = initHashSet[string]()
    for item in novos:
      if item.messageId.len > 0: idsSrv.incl item.messageId
    var filtrados: seq[ItemStatusUi]
    for item in itensStatus:
      if item.t > 0 and item.t < corte24h:
        mudou = true
        continue
      if item.messageId.len > 0 and item.messageId notin idsSrv and item.t > 0 and item.t < margemWebhook:
        mudou = true
        continue
      filtrados.add item
    itensStatus = filtrados
  else:
    var ativos: seq[ItemStatusUi]
    for item in itensStatus:
      if item.t <= 0 or item.t >= corte24h: ativos.add item
      else: mudou = true
    itensStatus = ativos

  var posPorId = initTable[string, int]()
  for i, item in itensStatus:
    if item.messageId.len > 0: posPorId[item.messageId] = i
  let agoraF = epochTime()
  for item in novos:
    if item.t > 0 and item.t < corte24h: continue
    if item.messageId.len > 0 and statusRemovidosRecentes.hasKey(item.messageId):
      if agoraF < statusRemovidosRecentes[item.messageId]: continue
      statusRemovidosRecentes.del(item.messageId)
    if item.messageId.len > 0 and posPorId.hasKey(item.messageId):
      let ix = posPorId[item.messageId]
      if item.visto and not itensStatus[ix].visto:
        itensStatus[ix].visto = true
        marcarStatusVistoLocal(item.messageId)
        mudou = true
      if item.fromMe and not itensStatus[ix].fromMe:
        itensStatus[ix].fromMe = true
        itensStatus[ix].contato = t("Meu status", "My status", "Mi estado")
        mudou = true
      elif not itensStatus[ix].fromMe and item.contato.len > 0 and item.contato != itensStatus[ix].contato:
        # Nome do autor que chegou depois (agenda ou perfil sincronizados após a primeira lista).
        itensStatus[ix].contato = item.contato
        mudou = true
      if item.viewCount > itensStatus[ix].viewCount:
        itensStatus[ix].viewCount = item.viewCount
        mudou = true
      if item.curtidasCount != itensStatus[ix].curtidasCount:
        itensStatus[ix].curtidasCount = item.curtidasCount
        mudou = true
      if item.reacaoMinha.len > 0 and itensStatus[ix].reacaoMinha != item.reacaoMinha:
        itensStatus[ix].reacaoMinha = item.reacaoMinha
        mudou = true
      continue
    if item.messageId.len > 0: posPorId[item.messageId] = itensStatus.len
    itensStatus.add item
    mudou = true
  gruposStatus = agruparStatus(itensStatus)
  if reconciliarAusentes and statusVistos.len > 0:
    var idsAtivos = initHashSet[string]()
    for it in itensStatus:
      if it.messageId.len > 0: idsAtivos.incl it.messageId
    var removeuVisto = false
    var mantidos = initHashSet[string]()
    for sid in statusVistos:
      if sid in idsAtivos: mantidos.incl sid
      else: removeuVisto = true
    if removeuVisto:
      statusVistos = mantidos
      salvarStatusVistos()
  mudou

proc acharGrupoPorChave*(chave: string): int =
  let k = chave.toLowerAscii()
  for i, g in gruposStatus:
    if g.contato.toLowerAscii() == k:
      return i
  -1

proc primeiroIdxNaoVisto*(g: GrupoStatusUi): int =
  for sIx, itemIx in g.indices:
    if itemIx >= 0 and itemIx < itensStatus.len and not itensStatus[itemIx].visto:
      return sIx
  0

proc proximoContatoNaoLidoNaFila*(): tuple[posFila, grupoIx: int] =
  result = (-1, -1)
  if not statusGrupoVeioDeRecentes: return
  for p in (posFilaRecentesSessao + 1) ..< filaRecentesSessao.len:
    let gx = acharGrupoPorChave(filaRecentesSessao[p])
    if gx >= 0 and not gruposStatus[gx].fromMe and naoVistosDoGrupo(gruposStatus[gx], itensStatus) > 0:
      return (p, gx)
  for gx, g in gruposStatus:
    if not g.fromMe and naoVistosDoGrupo(g, itensStatus) > 0:
      let ch = g.contato.toLowerAscii()
      if ch notin filaRecentesSessao:
        filaRecentesSessao.add ch
        return (filaRecentesSessao.high, gx)

proc proximoItemStatusParaPrefetch*(): tuple[chatId, messageId: string] =
  if statusGrupoAtual < 0 or statusGrupoAtual >= gruposStatus.len: return ("", "")
  let grupo = gruposStatus[statusGrupoAtual]
  if statusIdxAtual + 1 < grupo.indices.len:
    let it = itensStatus[grupo.indices[statusIdxAtual + 1]]
    if it.media: return (it.chatId, it.messageId)
  elif statusGrupoVeioDeRecentes:
    let prox = proximoContatoNaoLidoNaFila()
    if prox.grupoIx >= 0:
      let gProx = gruposStatus[prox.grupoIx]
      if gProx.indices.len > 0:
        let sIx = primeiroIdxNaoVisto(gProx)
        let it = itensStatus[gProx.indices[sIx]]
        if it.media: return (it.chatId, it.messageId)
  ("", "")

proc localizarStatusPosReagrupamento*(msgIdAlvo, contatoAlvo: string) =
  ## Mantém statusGrupoAtual e statusIdxAtual apontando para o item correto após reordenação.
  if msgIdAlvo.len > 0:
    for gIx, g in gruposStatus:
      for sIx, itemIx in g.indices:
        if itensStatus[itemIx].messageId == msgIdAlvo:
          statusGrupoAtual = gIx
          statusIdxAtual = sIx
          return
  if contatoAlvo.len > 0:
    for gIx, g in gruposStatus:
      if g.contato.toLowerAscii() == contatoAlvo:
        statusGrupoAtual = gIx
        if statusIdxAtual < 0 or statusIdxAtual >= g.indices.len:
          statusIdxAtual = 0
        return
  statusGrupoAtual = -1
  statusIdxAtual = -1

proc capturarReproducaoAtiva*(): tuple[ativa: bool, msgId, contato: string] =
  if statusGrupoAtual >= 0 and statusGrupoAtual < gruposStatus.len:
    result.ativa = true
    result.contato = gruposStatus[statusGrupoAtual].contato.toLowerAscii()
    if statusIdxAtual >= 0 and statusIdxAtual < gruposStatus[statusGrupoAtual].indices.len:
      result.msgId = itensStatus[gruposStatus[statusGrupoAtual].indices[statusIdxAtual]].messageId

proc chatIdGrupoAtivo*(fallback = ""): string =
  if statusGrupoAtual >= 0 and statusGrupoAtual < gruposStatus.len and gruposStatus[statusGrupoAtual].indices.len > 0:
    return itensStatus[gruposStatus[statusGrupoAtual].indices[0]].chatId
  fallback

proc ignoreRemovedStatus*(messageId: string) =
  ## A list requested before the deletion may still bring this Status: it is ignored for one minute.
  statusRemovidosRecentes[messageId] = epochTime() + 60.0

proc resetStatusData*() =
  ## Account signed out: forgets everything that came from it.
  statusVistos.clear()
  statusVistosCarregado = false
  itensStatus.setLen(0)
  gruposStatus.setLen(0)
  statusGruposVisiveis.setLen(0)
  ultimoErroStatusLista = ""
  statusSincronizadoUmaVez = false
