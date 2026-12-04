# LiteZapp — consulta somente leitura da lista de Status.
const ROTA_STATUS_ATIVOS = "/status-updates"
const ROTA_STATUS_MEDIA = "/download-media-file"
const ROTA_STATUS_VISTO = "/status-read"

proc statusSessaoConectada(e: var Estado): bool =
  ## A janela pode manter conversas em cache enquanto o servidor reconecta.
  ## Se o estado interno estiver atrasado, confirma a sessão com o próprio WPPConnect.
  if e.modo == mConectado: return true
  servidorNoAr(e, 1, 2500) and sessaoViva(e)

proc cmdListarStatus(e: var Estado) =
  if not statusSessaoConectada(e):
    enviarEvento(EV_STATUS_LISTA, "{\"status\":\"error\",\"message\":\"Não consegui confirmar a conexão do LiteZapp com o WhatsApp.\"}")
    return
  # A leitura dos Status no WhatsApp Web pode ser lenta quando há muitos contatos
  # com Status ativo (cada um é lido e suas mensagens carregadas); por isso o prazo
  # aqui é bem maior que o de outras chamadas.
  let r = api(e, HttpGet, rotaBase(e) & ROTA_STATUS_ATIVOS, timeoutMs = 60000)
  if falhou(r):
    var detalhe = detalheServidor(r)
    if detalhe.len == 0 and r.erro.len > 0: detalhe = r.erro
    if detalhe.len == 0: detalhe = "Não consegui carregar os Status agora."
    enviarEvento(EV_STATUS_LISTA, "{\"status\":\"error\",\"message\":" & $(%detalhe) & "}")
  else:
    enviarEvento(EV_STATUS_LISTA, r.corpo)

proc enviarErroStatus(evento: int, mensagem: string) =
  enviarEvento(evento, $(%* {"status": "error", "message": mensagem}))

proc cmdAbrirStatusMedia(e: var Estado, payload: string) =
  if not statusSessaoConectada(e):
    enviarErroStatus(EV_STATUS_MEDIA, "Não consegui confirmar a conexão do LiteZapp com o WhatsApp.")
    return
  var dados: JsonNode
  try: dados = parseJson(payload)
  except CatchableError:
    enviarErroStatus(EV_STATUS_MEDIA, "Não consegui identificar este Status.")
    return
  let messageId = dados{"messageId"}.getStr()
  let chatId = dados{"chatId"}.getStr()
  if messageId.len == 0 or chatId.len == 0:
    enviarErroStatus(EV_STATUS_MEDIA, "Este Status não tem uma mídia que possa ser aberta.")
    return
  let pasta = getTempDir() / "LiteZapp" / "Status"
  try: createDir(pasta)
  except CatchableError:
    enviarErroStatus(EV_STATUS_MEDIA, "Não consegui criar a pasta temporária para a mídia.")
    return
  let nome = "status_" & $(int(epochTime() * 1000))
  let corpo = %* {"messageId": messageId, "dir": pasta, "base": nome,
    "statusChatId": chatId, "statusId": messageId}
  let r = api(e, HttpPost, rotaBase(e) & ROTA_STATUS_MEDIA, $corpo, 90000)
  if falhou(r):
    let detalhe = detalheServidor(r)
    enviarErroStatus(EV_STATUS_MEDIA, if detalhe.len > 0: detalhe else: "Não consegui baixar a mídia deste Status.")
  else:
    enviarEvento(EV_STATUS_MEDIA, r.corpo)

proc cmdMarcarStatusVisto(e: var Estado, payload: string) =
  if not statusSessaoConectada(e):
    enviarErroStatus(EV_STATUS_VISTO, "Não consegui confirmar a conexão do LiteZapp com o WhatsApp.")
    return
  let camposStatus = payload.split(SEP_CAMPO, 1)
  if camposStatus.len < 2 or camposStatus[0].len == 0 or camposStatus[1].len == 0:
    enviarErroStatus(EV_STATUS_VISTO, "Este Status não pode ser marcado como visto.")
    return
  let corpo = %* {"chatId": camposStatus[0], "statusId": camposStatus[1]}
  let r = api(e, HttpPost, rotaBase(e) & ROTA_STATUS_VISTO, $corpo, 15000)
  if falhou(r):
    let detalhe = detalheServidor(r)
    enviarErroStatus(EV_STATUS_VISTO, if detalhe.len > 0: detalhe else: "O WhatsApp não confirmou a visualização.")
  else:
    enviarEvento(EV_STATUS_VISTO, r.corpo)

