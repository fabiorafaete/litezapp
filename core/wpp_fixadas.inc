# LiteZapp — Mensagens fixadas e favoritas.
# Parte do wppapi.nim: é incluído por ele (include) e não compila sozinho. A ordem dos includes importa.

# ---------------------------------------------------------------------------------------------
# Mensagens fixadas (wa-js: pinMsg / unpinMsg / PinInChatStore) e favoritas (star-message).
#
# Contrato esperado do wppconnect-server. A rota de fixar MENSAGEM é diferente de "pin-chat" (que
# fixa a conversa) e precisa chamar WPP.chat.pinMsg / WPP.chat.unpinMsg do wa-js:
#   POST /api/{sessao}/pin-message
#        {phone, isGroup, messageId, pin: true|false,
#         duration: "OneDay" | "SevenDays" | "ThirtyDays", seconds: 86400 | 604800 | 2592000}
#        resposta: {status, response: {pinned: bool, ...}}
#   GET  /api/{sessao}/pinned-messages/{phone}?isGroup=true|false      (lê o PinInChatStore)
#        resposta: {status, response: ["<id>" | {id|msgId|messageId, pinnedAt|t, expiresAt}, ...]}
#        Opcional: sem ela, vale a lista fixada nesta execução do programa.
# O wa-js só aceita 24 h, 7 dias e 30 dias. "Sempre" vai como ThirtyDays (o maior prazo possível).
# ---------------------------------------------------------------------------------------------
const
  LIMITE_FIXADAS = 4
  SEG_24H = 86400'i64
  SEG_7D = 604800'i64
  SEG_30D = 2592000'i64
  TIMEOUT_FIXADAS_MS = 8000   ## espera pela rota pinned-messages (o servidor responde em até 6 s; roda a cada 4 s no laço)

type
  FixadaW = object
    id: string
    fixadoEm, expiraEm: int64   ## segundos (epoch); expiraEm 0 = sem prazo conhecido
    quem, previa: string        ## autor e texto informados pelo servidor (valem quando a mensagem não está no banco local)

var fixadasPorChat {.threadvar.}: Table[string, seq[FixadaW]]

proc agoraSeg(): int64 = int64(epochTime())

proc idBaseMsg*(id: string): string =
  ## Chave estável da mensagem. O mesmo id chega como "true_<chat>_<HASH>_out" (tela), sem o sufixo (servidor) e com o
  ## chat em @lid ou @c.us: só o HASH do meio identifica a mensagem de verdade.
  let i1 = id.find('_')
  if i1 >= 0:
    let i2 = id.find('_', i1 + 1)
    if i2 >= 0:
      let i3 = id.find('_', i2 + 1)
      let fim = if i3 < 0: id.len else: i3
      if fim - (i2 + 1) >= 8: return id[i2 + 1 ..< fim]
  if id.endsWith("_out"): id[0 ..< id.len - 4]
  elif id.endsWith("_in"): id[0 ..< id.len - 3]
  else: id

proc umaLinha(s: string): string = s.multiReplace(("\t", " "), ("\r", " "), ("\n", " "))

proc semId(l: seq[FixadaW], id: string): seq[FixadaW] =
  for x in l:
    if x.id != id: result.add x

proc temId(l: seq[FixadaW], id: string, porBase = false): bool =
  ## porBase: compara só o HASH da mensagem (o id pode vir com ou sem _out/_in).
  for x in l:
    if (if porBase: idBaseMsg(x.id) == idBaseMsg(id) else: x.id == id): return true

proc lerFixadasDoBanco(chat: string): seq[FixadaW] =
  ## Formato gravado: uma fixada por linha, "id<TAB>fixadoEm<TAB>expiraEm<TAB>quem<TAB>prévia".
  try:
    for linha in fixadasLerLocal(chat).splitLines:
      let c = linha.split('\t')
      if c.len < 3 or c[0].len == 0: continue
      var f = FixadaW(id: c[0], fixadoEm: parseBiggestInt(c[1]), expiraEm: parseBiggestInt(c[2]))
      if c.len > 4:
        f.quem = c[3]
        f.previa = c[4]
      result.add f
  except Exception:
    discard

proc gravarFixadasNoBanco(chat: string, lista: seq[FixadaW]) =
  var linhas: seq[string]
  for f in lista:
    linhas.add f.id & "\t" & $f.fixadoEm & "\t" & $f.expiraEm & "\t" & umaLinha(f.quem) & "\t" & umaLinha(f.previa)
  try: fixadasGravarLocal(chat, linhas.join("\n"))
  except Exception: escreverLog("FIXADAS: não gravou no banco local: " & getCurrentExceptionMsg())

const LIMITE_OCULTAS = 300
var fixadasOcultas {.threadvar.}: Table[string, seq[string]]   ## chaves (idBaseMsg) das fixadas cuja mensagem o usuário apagou
var ultimoPayloadFix {.threadvar.}: Table[string, string]      ## último EV_FIXADAS enviado por conversa

proc ocultasDe(chat: string): seq[string] =
  if not fixadasOcultas.hasKey(chat):
    var l: seq[string]
    try:
      for x in fixadasLerLocal("ocultas:" & chat).splitLines:
        if x.len > 0: l.add x
    except Exception: discard
    fixadasOcultas[chat] = l
  fixadasOcultas[chat]

proc fixadasAtivas(chat: string): seq[FixadaW] =
  ## Lista do chat sem as vencidas e sem as apagadas, da mais recente para a mais antiga.
  ## Na primeira consulta de cada conversa (ou depois de reiniciar o programa) parte do que está no banco local.
  let agora = agoraSeg()
  if not fixadasPorChat.hasKey(chat): fixadasPorChat[chat] = lerFixadasDoBanco(chat)
  let ocultas = ocultasDe(chat)
  for f in fixadasPorChat[chat]:
    if f.id.len > 0 and (f.expiraEm == 0 or f.expiraEm > agora) and idBaseMsg(f.id) notin ocultas:
      result.add f
  result.sort(proc (a, b: FixadaW): int = cmp(b.fixadoEm, a.fixadoEm))
  fixadasPorChat[chat] = result

proc cortarPrevia(texto: string): string =
  var t = limpar(texto).strip()
  if t.len > 80:
    var n = 80
    while n > 0 and (ord(t[n]) and 0xC0) == 0x80: dec n   # não corta no meio de um caractere UTF-8
    t = t[0 ..< n] & "..."
  if t.len == 0: t = "Mensagem"
  t

proc previaFixada(cache: seq[MsgInfo], f: FixadaW): (string, string) =
  ## Autor e texto da fixada: do banco local quando a mensagem está lá; senão do que o servidor informou.
  let base = idBaseMsg(f.id)
  for m in cache:
    if idBaseMsg(m.id) != base: continue
    return ((if m.euMesmo: "Você" elif m.remetente.len > 0: m.remetente else: "Contato"), cortarPrevia(m.texto))
  ((if f.quem.len > 0: f.quem else: "Contato"), (if f.previa.len > 0: cortarPrevia(f.previa) else: "Mensagem fixada"))

proc emitirFixadas(chat: string, forcar: bool) =
  ## Manda para a tela a lista atual. forcar = sempre, mesmo vazia (é assim que a tela se corrige após uma falha);
  ## sem forcar, só se mudou desde o último envio (usado pela atualização periódica).
  var lista = fixadasAtivas(chat)
  var cache: seq[MsgInfo]
  if lista.len > 0:
    try: cache = carregarCacheChat(chat)
    except Exception: cache = @[]
  var vivas: seq[FixadaW]
  var regs: seq[string]
  for f in lista:
    let base = idBaseMsg(f.id)
    var apagada = f.previa == TXT_APAGADA
    for m in cache:
      if idBaseMsg(m.id) == base and m.texto == TXT_APAGADA: apagada = true
    if apagada: continue   # como no WhatsApp: mensagem apagada deixa de estar fixada
    vivas.add f
    let (quem, previa) = previaFixada(cache, f)
    regs.add(f.id & SEP_CAMPO & limpar(quem) & SEP_CAMPO & previa & SEP_CAMPO & $f.fixadoEm & SEP_CAMPO & $f.expiraEm)
  if vivas.len != lista.len: fixadasPorChat[chat] = vivas
  let payload = chat & SEP_GRUPO & regs.join($SEP_REG)
  if not forcar and ultimoPayloadFix.getOrDefault(chat) == payload: return
  ultimoPayloadFix[chat] = payload
  gravarFixadasNoBanco(chat, vivas)   # a lista sobrevive a fechar a conversa e ao reiniciar o programa
  enviarEvento(EV_FIXADAS, payload)

proc ocultarFixadas(chat: string, ids: seq[string]) {.gcsafe.} =
  ## Apagar a mensagem (para mim ou para todos) tira a fixação da tela, como no WhatsApp. Não chama o servidor:
  ## "para todos" já remove a fixação lá, e "para mim" não pode desafixar para os outros participantes.
  var oc = ocultasDe(chat)
  for id in ids:
    let b = idBaseMsg(id)
    if b.len > 0 and b notin oc: oc.add b
  if oc.len > LIMITE_OCULTAS: oc = oc[oc.len - LIMITE_OCULTAS .. ^1]
  fixadasOcultas[chat] = oc
  try: fixadasGravarLocal("ocultas:" & chat, oc.join("\n"))
  except Exception: discard
  emitirFixadas(chat, true)

proc idItemFixado(n: JsonNode): string =
  if n.isNil: return ""
  if n.kind == JString: return n.getStr()
  if n.kind == JObject:
    for k in ["id", "msgId", "messageId", "msgKey", "key"]:
      let s = idDe(n{k})
      if s.len > 0: return s
  ""

proc segDe(n: JsonNode, chaves: openArray[string]): int64 =
  if n.isNil or n.kind != JObject: return 0
  for k in chaves:
    let v = n{k}
    if v.isNil: continue
    var x = 0'i64
    if v.kind == JInt: x = v.getBiggestInt()
    elif v.kind == JFloat: x = int64(v.getFloat())
    if x > 100_000_000_000'i64: x = x div 1000   # veio em milissegundos
    if x > 0: return x
  0

proc arrayDaResposta(j: JsonNode): JsonNode =
  if j.isNil: return nil
  if j.kind == JArray: return j
  if j.kind == JObject:
    for k in ["response", "messages", "pinned", "data"]:
      let r = arrayDaResposta(j{k})
      if not r.isNil: return r
  nil

proc fixarConfirmado(r: Resp, pin: bool): bool =
  ## O servidor pode responder 200 e mesmo assim dizer que não valeu (status error / pinned diferente do pedido).
  try:
    let j = parseJson(r.corpo)
    if j.kind != JObject: return true
    if j{"status"}.getStr("").toLowerAscii() == "error": return false
    var no = j{"response"}
    if no.isNil or no.kind != JObject: no = j
    let p = no{"pinned"}
    if not p.isNil and p.kind == JBool and p.getBool() != pin: return false
  except Exception:
    discard
  true

proc fixarFalhou(r: Resp, pin: bool): bool = falhou(r) or not fixarConfirmado(r, pin)

proc chamarFixar(e: var Estado, chat: string, grupo: bool, idMsg: string, pin: bool, dur: string): Resp =
  var corpo = %* {"phone": chat, "isGroup": grupo, "messageId": idMsg, "pin": pin}
  if pin:
    let (nome, seg) = if dur == "24h": ("OneDay", SEG_24H)
                      elif dur == "sempre": ("ThirtyDays", SEG_30D)
                      else: ("SevenDays", SEG_7D)
    corpo["duration"] = %nome
    corpo["seconds"] = %seg
  let nomeLog = if pin: "FIXAR" else: "DESAFIXAR"
  try:
    result = api(e, HttpPost, rotaBase(e) & ROTA_FIXAR, $corpo, 20000)
  except Exception:
    result = Resp(erro: "Falha inesperada ao falar com o servidor WhatsApp.")
    escreverLog(nomeLog & ": exceção: " & getCurrentExceptionMsg())
  if fixarFalhou(result, pin): logarFalhaServidor(nomeLog, ROTA_FIXAR, corpo, result)

proc erroFixar(r: Resp, pin, grupo: bool): string =
  if r.recebeu and r.codigo in [404, 405]:
    return "O servidor WPPConnect não tem a rota de mensagens fixadas, a pin-message. Atualize o servidor para usar este recurso."
  result = erroFalado(r, if pin: "Falha ao fixar a mensagem." else: "Falha ao desafixar a mensagem.")
  if grupo and r.recebeu and r.codigo == 403:
    result.add " Em alguns grupos só os administradores podem fixar mensagens."

var ultimaAssinaturaFix {.threadvar.}: Table[string, string]   ## última lista crua de fixadas já gravada no log, por conversa
var falhasSeguidasFix {.threadvar.}: int                       ## leituras das fixadas que falharam em sequência

proc logarFixadas(situacao, chat: string, r: Resp, ms: int) =
  ## Grava no log o que o servidor respondeu à leitura das fixadas: código, tempo e o corpo cru (cortado).
  ## Respostas normais (HTTP 200) só entram com LOG_FIXADAS_DETALHADO; falhas sempre.
  if not LOG_FIXADAS_DETALHADO and r.recebeu and r.codigo < 400: return
  try:
    escreverLog("FIXADAS: " & situacao & " | chat=" & chat & " | " & $ms & " ms | " &
      (if r.recebeu: "HTTP " & $r.codigo & " " & r.corpo[0 ..< min(5000, r.corpo.len)] else: r.erro))
  except Exception: discard

proc registrarFalhaFixadas(e: var Estado) =
  ## Falha ou timeout: espaça as próximas leituras (6 s, 12 s... até 60 s) para não travar o laço a cada 4 s.
  ## O laço lê de novo quando passam 4 s de ultimoFixadas, por isso o desconto.
  inc falhasSeguidasFix
  e.ultimoFixadas = epochTime() + min(60.0, 6.0 * float(falhasSeguidasFix)) - 4.0

proc atualizarFixadasDoServidor(e: var Estado, chat: string, grupo: bool) =
  ## GET pinned-messages: traz também o que foi fixado pelo celular e mescla com a lista local.
  ## Resposta vazia, falha ou sem a rota: preserva a lista local.
  if e.modo != mConectado: return
  try:
    let t0 = epochTime()
    let r = api(e, HttpGet, rotaBase(e) & ROTA_FIXADAS & "/" & encodeUrl(chat, usePlus = false) &
                "?isGroup=" & (if grupo: "true" else: "false"), "", TIMEOUT_FIXADAS_MS)
    let ms = int((epochTime() - t0) * 1000)
    if falhou(r):
      if r.recebeu and r.codigo in [404, 405]:
        e.ultimoFixadas = epochTime() + 120   # servidor sem a rota: não insiste
      else:
        registrarFalhaFixadas(e)
      logarFixadas("falhou (" & $falhasSeguidasFix & " em sequência)", chat, r, ms)
      return
    falhasSeguidasFix = 0
    let jr = parseJson(r.corpo)
    let arr = arrayDaResposta(jr)
    if arr.isNil:
      logarFixadas("resposta sem a lista de fixadas", chat, r, ms)
      return
    # diag.lido: o servidor conseguiu ler a conversa por inteiro (lista vazia = nada fixado, e não "não consegui ler").
    # diag.cobreDesde: a mensagem mais antiga que ele enxergou; fixações anteriores a isso ele não vê e ficam como estão.
    # Isolado: falha na leitura do diag/assinatura nunca pode impedir a sincronização das fixadas.
    var lido = false
    var cobreDesde = 0'i64
    var assinatura = $arr   # só grava no log quando a lista muda (ou demorou); o diag conta, menos os tempos
    try:
      let dg = jr{"diag"}
      if not dg.isNil and dg.kind == JObject:
        lido = dg{"lido"}.getBool(false)
        cobreDesde = dg{"cobreDesde"}.getBiggestInt(0)
        var d = newJObject()
        for k, v in dg:
          if k notin ["ms", "msNoNavegador"]: d[k] = v
        assinatura.add "|" & $d
    except Exception: discard
    if ultimaAssinaturaFix.getOrDefault(chat) != assinatura or ms > 3000:
      ultimaAssinaturaFix[chat] = assinatura
      logarFixadas("resposta", chat, r, ms)
    let antigas = fixadasPorChat.getOrDefault(chat)
    let agora = agoraSeg()
    # Fixada há poucos segundos pode ainda não ter chegado ao PinInChatStore, e as anteriores ao que o servidor enxerga: não as perde.
    template preservar(a: FixadaW): bool = agora - a.fixadoEm <= 30 or (cobreDesde > 0 and a.fixadoEm < cobreDesde)
    if arr.len == 0:
      if not lido: return   # não conseguiu ler: preserva a lista local
      # Leu e não há nenhuma fixada: foi desafixada pelo celular.
      var mantidas: seq[FixadaW]
      for a in antigas:
        if preservar(a): mantidas.add a
      if mantidas.len != antigas.len: fixadasPorChat[chat] = mantidas
      return
    let cache = try: carregarCacheChat(chat) except Exception: @[]
    var nova: seq[FixadaW]
    var ordem = 0'i64
    for it in arr:
      var id = idItemFixado(it)
      if id.len == 0: continue
      let base = idBaseMsg(id)
      for m in cache:
        if idBaseMsg(m.id) == base:
          id = m.id   # usa o mesmo ID da tela (com _out/_in, se houver)
          break
      var fx = FixadaW(id: id,
        fixadoEm: segDe(it, ["pinnedAt", "pinTimestamp", "pin_timestamp", "timestamp", "t"]),
        expiraEm: segDe(it, ["expiresAt", "expireAt", "expiration", "expiry", "pinExpiry"]),
        previa: limpar(it{"text"}.getStr("")),
        quem: (if it{"fromMe"}.getBool(false): "Você" else: limpar(it{"author"}.getStr(""))))
      for a in antigas:
        if idBaseMsg(a.id) == base:
          if fx.fixadoEm == 0: fx.fixadoEm = a.fixadoEm
          if fx.expiraEm == 0: fx.expiraEm = a.expiraEm
          if fx.previa.len == 0: fx.previa = a.previa
          if fx.quem.len == 0: fx.quem = a.quem
      if fx.fixadoEm == 0: fx.fixadoEm = agora - ordem   # sem hora: mantém a ordem recebida
      # Servidor antigo manda a DURAÇÃO (86400, 604800...) em vez da data: sem esta conversão a fixada
      # parecia vencida em 1970 e sumia ao reabrir a conversa.
      if fx.expiraEm > 0 and fx.expiraEm < 1_000_000_000'i64: fx.expiraEm = fx.fixadoEm + fx.expiraEm
      inc ordem
      nova.add fx
    for a in antigas:
      if preservar(a) and not temId(nova, a.id, true): nova.add a
    fixadasPorChat[chat] = nova
  except Exception:
    registrarFalhaFixadas(e)
    escreverLog("FIXADAS: resposta ilegível do servidor: " & getCurrentExceptionMsg())

proc desafixouOuSumiu(r: Resp): bool =
  ## Desafixar vale também quando a mensagem já não existe no WhatsApp Web (foi apagada): a fixação some com ela.
  if not fixarFalhou(r, false): return true
  r.recebeu and "não encontrada" in r.corpo

proc desafixarNoServidor(e: var Estado, chat: string, grupo: bool, id, dur: string): bool =
  ## Desafixa no servidor; se ele recusou mas a mensagem já não existe, esconde a fixada. false = erro já avisado.
  let r = chamarFixar(e, chat, grupo, id, false, dur)
  if not desafixouOuSumiu(r):
    enviarEvento(EV_ERRO, erroFixar(r, false, grupo))
    return false
  if fixarFalhou(r, false): ocultarFixadas(chat, @[id])
  true

proc cmdListarFixadas(e: var Estado, payload: string) =
  let f = campos(payload, 2)
  if f.len < 2 or f[0].len == 0: return
  let chat = f[0]
  emitirFixadas(chat, true)   # mostra já o que está guardado; o servidor confirma ou corrige logo abaixo
  e.ultimoFixadas = epochTime()
  atualizarFixadasDoServidor(e, chat, f[1] == "1")
  emitirFixadas(chat, true)

proc tickFixadas(e: var Estado) {.gcsafe.} =
  ## Conversa aberta: relê as fixadas a cada poucos segundos (pega o que foi fixado ou desafixado pelo celular)
  ## e só avisa a tela se algo mudou.
  if e.chatId.len == 0: return
  atualizarFixadasDoServidor(e, e.chatId, e.chatGrupo)
  emitirFixadas(e.chatId, false)
  # O laço relê quando passam 4 s de ultimoFixadas; empurrar para o futuro dá o intervalo longo.
  # max(): preserva o recuo maior que falha/rota inexistente (404) já tenha definido.
  e.ultimoFixadas = max(e.ultimoFixadas, epochTime() + INTERVALO_FIXADAS_SEG - 4.0)

proc cmdFixar(e: var Estado, payload: string) =
  ## payload: chatId, msgId, fixar(1/0), duração("24h"/"7d"/"sempre"), id a substituir (quando já há 4)
  let f = campos(payload, 5)
  if f.len < 3 or f[0].len == 0 or f[1].len == 0: return
  let chat = f[0]
  let id = f[1]
  let fixar = f[2] == "1"
  let dur = if f.len > 3 and f[3].len > 0: f[3] else: "7d"
  let substituir = if f.len > 4: f[4] else: ""
  let grupo = ehGrupo(chat)
  if offlineAgora(e):
    emitirFixadas(chat, true)
    return
  try:
    var lista = fixadasAtivas(chat)
    if fixar:
      var aviso = ""
      if not temId(lista, id) and lista.len >= LIMITE_FIXADAS:
        if substituir.len == 0:
          enviarEvento(EV_ERRO, "Limite de " & $LIMITE_FIXADAS & " mensagens fixadas. Desafixe uma para fixar outra.")
          return
        # Como no WhatsApp: no limite, a mais antiga é desafixada para dar lugar à nova.
        let velha = if temId(lista, substituir): substituir else: lista[^1].id
        if not desafixarNoServidor(e, chat, grupo, velha, dur): return
        lista = semId(lista, velha)
        fixadasPorChat[chat] = lista
        aviso = " A mais antiga foi desafixada."
      let r = chamarFixar(e, chat, grupo, id, true, dur)
      if fixarFalhou(r, true):
        enviarEvento(EV_ERRO, erroFixar(r, true, grupo))
        return
      let agora = agoraSeg()
      let expira = if dur == "24h": agora + SEG_24H elif dur == "7d": agora + SEG_7D else: 0'i64
      fixadasPorChat[chat] = semId(lista, id) & FixadaW(id: id, fixadoEm: agora, expiraEm: expira)
      enviarEvento(EV_ACAO_OK, "Mensagem fixada." & aviso)
    else:
      if not desafixarNoServidor(e, chat, grupo, id, dur): return
      fixadasPorChat[chat] = semId(lista, id)
      enviarEvento(EV_ACAO_OK, "Mensagem desafixada.")
    e.ultimoMsgs = 0
  except Exception:
    registrarExcecao("Falha ao fixar mensagem")
    enviarEvento(EV_ERRO, "Falha inesperada ao fixar a mensagem.")
  finally:
    emitirFixadas(chat, true)   # sucesso ou falha: a tela sempre recebe o estado real

proc cmdFavoritar(e: var Estado, payload: string) =
  ## payload: chatId, marcar(1/0), ids separados por vírgula. POST star-message {messageId, star}.
  let f = campos(payload, 3)
  if f.len < 3 or f[2].len == 0: return
  let marcar = f[1] == "1"
  if offlineAgora(e):
    enviarEvento(EV_FAVORITAS, f[1] & SEP_CAMPO & f[2])   # nada foi enviado: a tela desfaz o estado local
    return
  var total = 0
  var falhos: seq[string]
  var ultima = Resp()
  for id in f[2].split(','):
    if id.len == 0: continue
    inc total
    var r = Resp()
    let corpoStar = %* {"phone": f[0], "messageId": id, "star": marcar}
    try:
      r = api(e, HttpPost, rotaBase(e) & ROTA_FAVORITAR, $corpoStar, 15000)
    except Exception:
      r = Resp(erro: "Falha inesperada ao falar com o servidor WhatsApp.")
      escreverLog("FAVORITAR: exceção: " & getCurrentExceptionMsg())
    if falhou(r) or statusDe(r).toLowerAscii() == "error":
      logarFalhaServidor("FAVORITAR", ROTA_FAVORITAR, corpoStar, r)
      falhos.add id
      ultima = r
  if falhos.len > 0:
    enviarEvento(EV_FAVORITAS, f[1] & SEP_CAMPO & falhos.join(","))
    let acao = if marcar: "Falha ao favoritar." else: "Falha ao desfavoritar."
    if total == 1 or falhos.len == 1:
      var txt = erroFalado(ultima, acao)
      if ultima.recebeu and ultima.codigo in [404, 405]:
        txt = "O servidor WPPConnect não tem a rota star-message. Atualize o servidor."
      enviarEvento(EV_ERRO, txt)
    else:
      enviarEvento(EV_ERRO, acao & " " & $falhos.len & " de " & $total & " mensagens.")
  else:
    enviarEvento(EV_ACAO_OK, if marcar: "Favoritada." else: "Removida dos favoritos.")
