# LiteZapp — consulta somente leitura da lista de Status.
const ROTA_STATUS_ATIVOS = "/status-updates"

proc cmdListarStatus(e: var Estado) =
  if e.modo != mConectado:
    enviarEvento(EV_STATUS_LISTA, "{\"status\":\"error\",\"message\":\"Conecte o LiteZapp ao WhatsApp para consultar Status.\"}")
    return
  let r = api(e, HttpGet, rotaBase(e) & ROTA_STATUS_ATIVOS, timeoutMs = 15000)
  if falhou(r):
    let detalhe = detalheServidor(r)
    enviarEvento(EV_STATUS_LISTA, "{\"status\":\"error\",\"message\":" & $(%detalhe) & "}")
  else:
    enviarEvento(EV_STATUS_LISTA, r.corpo)
