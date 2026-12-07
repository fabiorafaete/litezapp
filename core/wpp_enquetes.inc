# LiteZapp — Enquetes: ver opções e votos, votar e criar.
# Parte do wppapi.nim: é incluído por ele (include) e não compila sozinho. A ordem dos includes importa.
#
# poll-info e poll-vote vêm do patch updater/patchenquete.nim; criar usa a rota nativa send-poll-message.
# A tela recebe o JSON pronto em EV_ENQUETE; votos de outras pessoas chegam pelo webhook (EV_ENQUETE_VOTO).

const
  ROTA_POLL_INFO = "/poll-info"
  ROTA_POLL_VOTE = "/poll-vote"
  ROTA_POLL_CRIAR = "/send-poll-message"
  MAX_OPCOES_ENQUETE* = 12

proc emitirEnquete(e: var Estado, msgId: string): bool =
  ## Busca pergunta, opções e votos e manda à tela. false (com EV_ERRO falado) se não deu.
  let corpo = %* {"msgId": msgId}
  let r = api(e, HttpPost, rotaBase(e) & ROTA_POLL_INFO, $corpo, 20000)
  if not respostaOk(r):
    logarFalhaServidor("ENQUETE_INFO", ROTA_POLL_INFO, corpo, r)
    enviarEvento(EV_ERRO, erroFalado(r, "Não foi possível abrir a enquete."))
    return false
  var resp: JsonNode
  try: resp = parseJson(r.corpo){"response"}
  except CatchableError: resp = nil
  if resp.isNil or not resp{"ok"}.getBool:
    let codigo = if resp.isNil: "" else: resp{"codigo"}.getStr
    enviarEvento(EV_ERRO, case codigo
      of "nao_enquete": "Esta mensagem não é uma enquete."
      of "sem_mensagem": "A enquete ainda não carregou no WhatsApp. Tente de novo em instantes."
      else: "Não foi possível abrir a enquete.")
    return false
  resp["msgId"] = %msgId
  enviarEvento(EV_ENQUETE, $resp)
  true

proc cmdEnqueteInfo(e: var Estado, payload: string) =
  if payload.len == 0 or offlineAgora(e): return
  discard emitirEnquete(e, payload)

proc cmdEnqueteVotar(e: var Estado, payload: string) =
  let f = campos(payload, 2)
  if f.len < 2 or f[0].len == 0 or offlineAgora(e): return
  var opcoes: seq[int]
  for p in f[1].split(','):
    try: opcoes.add parseInt(p.strip())
    except ValueError: discard
  let corpo = %* {"msgId": f[0], "opcoes": opcoes}
  let r = api(e, HttpPost, rotaBase(e) & ROTA_POLL_VOTE, $corpo, 20000)
  var resp: JsonNode = nil
  if respostaOk(r):
    try: resp = parseJson(r.corpo){"response"}
    except CatchableError: discard
  if resp.isNil or not resp{"ok"}.getBool:
    logarFalhaServidor("ENQUETE_VOTO", ROTA_POLL_VOTE, corpo, r)
    let codigo = if resp.isNil: "" else: resp{"codigo"}.getStr
    enviarEvento(EV_ERRO, if codigo == "sem_voto":
                            "Votar em enquete não está disponível nesta versão do WhatsApp Web."
                          else: erroFalado(r, "Não foi possível enviar o voto."))
    discard emitirEnquete(e, f[0])     # a tela volta a mostrar o voto que vale de verdade
    return
  sleep(600)                           # o WhatsApp Web leva um instante para contar o voto novo
  discard emitirEnquete(e, f[0])

proc cmdEnqueteCriar(e: var Estado, payload: string) =
  let f = campos(payload, 5)
  if f.len < 5 or f[0].len == 0: return
  if e.modo != mConectado:
    enviarEvento(EV_ERRO, "Conecte o WhatsApp antes de criar uma enquete.")
    return
  let pergunta = f[3].strip()
  var opcoes: seq[string]
  for o in f[4].split(SEP_REG):
    if o.strip().len > 0 and opcoes.len < MAX_OPCOES_ENQUETE: opcoes.add o.strip()
  if pergunta.len == 0 or opcoes.len < 2:
    enviarEvento(EV_ERRO, "A enquete precisa de uma pergunta e de pelo menos duas opções.")
    return
  let base = %* {"name": pergunta, "choices": opcoes,
                 "options": {"selectableCount": (if f[2] == "1": 0 else: 1)}}
  let r = enviarParaChat(e, rotaBase(e) & ROTA_POLL_CRIAR, base, f[0], f[1] == "1", 30000)
  if falhou(r):
    enviarEvento(EV_ERRO, erroFalado(r, "Não foi possível enviar a enquete."))
    return
  enviarEvento(EV_ACAO_OK, "Enquete enviada.")
  e.ultimoMsgs = 0
