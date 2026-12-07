# LiteZapp — Apagar, reagir e responder mensagens.
# Parte do wppapi.nim: é incluído por ele (include) e não compila sozinho. A ordem dos includes importa.

proc ocultarFixadas(chat: string, ids: seq[string]) {.gcsafe.}   # definida junto das demais rotinas de fixadas

proc cmdApagarMensagem(e: var Estado, payload: string) =
  let f = campos(payload, 3)
  if f.len < 3: return
  if offlineAgora(e): return
  var total, falhas = 0
  var paraTodos, soMim: seq[string]
  for it in f[2].split(','):
    if it.len < 2: continue
    inc total
    let id = it[1 .. ^1]
    # "para mim" (onlyLocal) apaga da conta no servidor do WhatsApp (some também no celular);
    # "para todos" revoga. Os dois nomes de campo vão juntos porque variam entre versões do servidor.
    let r = api(e, HttpPost, rotaBase(e) & "/delete-message",
                $(%* {"phone": f[0], "isGroup": f[1] == "1", "messageId": id,
                      "onlyLocal": it[0] != '1', "revoke": it[0] == '1',
                      "deleteMediaInPhone": true}), 15000)
    if falhou(r):
      inc falhas
    elif it[0] == '1': paraTodos.add id
    else: soMim.add id

  for id in soMim: apagadasParaMim.add id
  var novo: seq[MsgInfo]
  for m in carregarCacheChat(f[0]):
    if m.id in soMim: continue
    var mm = m
    if m.id in paraTodos:
      mm.texto = TXT_APAGADA
      mm.ehAudio = false
      mm.duracao = 0
    novo.add mm
  salvarCacheChat(f[0], novo)
  if e.chatId == f[0]: emitirListaMsgsParaGui(f[0], novo)
  if paraTodos.len + soMim.len > 0: ocultarFixadas(f[0], paraTodos & soMim)   # apagou a fixada: ela deixa de estar fixada

  if falhas > 0: enviarEvento(EV_ERRO, "Falha ao apagar " & $falhas & " de " & $total & " mensagens.")
  else: enviarEvento(EV_APAGADO, (if total == 1: "Mensagem apagada." else: $total & " mensagens apagadas."))
  e.ultimoMsgs = 0

# ---------------------------------------------------------------------------------------------
# Ações sobre mensagens (menu da tecla Aplicação). CONFIRMAR as rotas/campos na documentação.
# ---------------------------------------------------------------------------------------------
const
  ROTA_REAGIR    = "/react-message"     # {msgId, reaction}  (reaction "" remove)
  ROTA_RESPONDER = "/send-reply"        # {phone, isGroup, message, messageId}
  ROTA_EDITAR    = "/edit-message"      # {id, newText}
  ROTA_FIXAR     = "/pin-message"       # mensagem individual (NÃO é o pin-chat); contrato abaixo
  ROTA_FIXADAS   = "/pinned-messages"   # GET /pinned-messages/{phone}?isGroup=
  ROTA_FAVORITAR = "/star-msg"          # {phone, messageId, star}  (rota criada pelo patch; /star-message usa função antiga do wppconnect)
  ROTA_DENUNCIAR = "/report-message"     # {phone, messageId}

proc chamarAcaoMsg(e: var Estado, rota: string, corpo: JsonNode, ok, erro: string): bool =
  if offlineAgora(e): return false
  let r = api(e, HttpPost, rotaBase(e) & rota, $corpo, 20000)
  if falhou(r) or statusDe(r).toLowerAscii() == "error":
    logarFalhaServidor("ACAO", rota, corpo, r)
    enviarEvento(EV_ERRO, erroFalado(r, erro))
    return false
  enviarEvento(EV_ACAO_OK, ok)
  e.ultimoMsgs = 0
  true

proc cmdReagir(e: var Estado, payload: string) =
  let f = campos(payload, 3)
  if f.len < 3: return
  if ehCanal(f[0]):
    reagirNoCanal(e, f[1], f[2])
    return
  discard chamarAcaoMsg(e, ROTA_REAGIR, %* {"msgId": f[1], "reaction": f[2]},
                        (if f[2].len > 0: "Reação enviada." else: "Reação removida."), "Falha ao reagir.")

proc cmdResponder(e: var Estado, payload: string): ResEnvio =
  let f = payload.split(SEP_CAMPO)
  if f.len < 4 or f[3].len == 0: return reFalhou
  let chatId = f[0]
  let grupo = f[1] == "1"
  let quotedId = f[2]
  let msg = f[3]
  let mencoes = if f.len >= 5: parsearJidsCsv(f[4]) else: @[]
  if mencoes.len > 0:
    let rg = enviarMensagemComMencoes(e.cfg, chatId, grupo, msg, mencoes, quotedId, 30000)
    return resultadoEnvio(e, respDeGrupo(rg), "Falha ao responder.", "Resposta enviada.")
  let r = enviarParaChat(e, rotaBase(e) & ROTA_RESPONDER, %* {"message": msg, "messageId": quotedId},
                         chatId, grupo, 30000)
  resultadoEnvio(e, r, "Falha ao responder.", "Resposta enviada.")
