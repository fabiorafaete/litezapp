# LiteZapp — Sessão: iniciar, reconectar, QR Code e conexão por número.
# Parte do wppapi.nim: é incluído por ele (include) e não compila sozinho. A ordem dos includes importa.

proc cmdInstalarNode(e: var Estado) =
  when defined(windows):
    if findExe("winget").len == 0:
      enviarEvento(EV_ERRO, "Gerenciador winget indisponível. Instale o Node.js manualmente.")
      enviarEvento(EV_PRONTO)
      return
    enviarEvento(EV_STATUS, "Instalando o Node.js automaticamente...")
    discard execCmdEx("winget install -e --id OpenJS.NodeJS.LTS --silent --accept-package-agreements --accept-source-agreements")
    if not nodeDisponivel().disponivel:
      enviarEvento(EV_ERRO, "Instalação automática não concluída.")
      enviarEvento(EV_PRONTO)
      return
    enviarEvento(EV_STATUS, "Node.js pronto! Reiniciando...")
    enviarComando(if e.pendCmd != 0: e.pendCmd else: CMD_INICIAR, e.pendPayload)
    e.pendCmd = 0

proc cmdIniciar(e: var Estado) =
  let cache = lerListaChats()
  if cache.len > 0:
    e.idsBusca.setLen(0)
    for reg in cache.split(SEP_REG):
      let f = reg.split(SEP_CAMPO)
      if f.len >= 3 and f[0].len > 0: e.idsBusca.add f[0]
    e.listaSalva = cache
    enviarEvento(EV_CHATS_CACHE, cache)
  iniciarReconexao(e, true, "Iniciando o servidor do WhatsApp. Aguarde.")

proc sessaoViva(e: var Estado): bool =
  let r = api(e, HttpGet, rotaBase(e) & "/check-connection-session", "", 12000)
  if r.recebeu and r.codigo == 200:
    try:
      let n = parseJson(r.corpo){"status"}
      if not n.isNil and n.kind == JBool: return n.getBool()
    except Exception: discard
    return true
  if r.recebeu and r.codigo == 404:
    let s = api(e, HttpGet, rotaBase(e) & "/status-session", "", 8000)
    return (not falhou(s)) and statusDe(s) == "CONNECTED"
  false

proc desistirReconexao(e: var Estado, motivo: string, fechar: bool) =
  e.saidas.setLen(0)
  if fechar:
    fecharSessao(e)
    apagarEstadoSync()
  e.syncAtiva = false
  e.syncPendente = false
  e.modo = mOciosa
  let inicial = e.reconInicial
  e.reconInicial = false
  e.reconAvisou = false
  if inicial: enviarEvento(EV_PRONTO)
  else: enviarEvento(EV_DESCONECTADO, motivo)

proc concluirReconexao(e: var Estado) =
  let inicial = e.reconInicial
  let avisou = e.reconAvisou
  e.reconInicial = false
  e.reconAvisou = false
  if inicial: entrarConectado(e)
  else:
    retomarConectado(e)
    if avisou: enviarEvento(EV_STATUS, "Conexão com o WhatsApp restabelecida.")

proc tickReconectando(e: var Estado) =
  let agora = epochTime()
  if agora < e.reconProx: return
  inc e.reconTent
  e.reconProx = agora + atrasoReconexao(e.reconTent)
  if e.reconFaseDesde == 0: e.reconFaseDesde = agora
  if e.reconInicial and agora - e.reconInicio > 120.0:
    pararServidor(e)
    enviarEvento(EV_ERRO, "O servidor do WhatsApp demorou demais para responder. Escolha como conectar para tentar de novo.")
    desistirReconexao(e, "", false)
    return
  if not e.reconAvisou and agora - e.reconInicio > 8.0:
    e.reconAvisou = true
    if not e.reconInicial: enviarEvento(EV_STATUS, e.reconMsg)

  if e.reconForcar:
    # O computador acordou (talvez em outra internet): o Chromium guarda conexões mortas. Espera a rede
    # voltar e reinicia o servidor uma vez; a sessão salva reconecta sozinha, sem QR Code.
    if not temInternet():
      e.reconProx = agora + 2.0
      return
    e.reconForcar = false
    pararServidor(e)
    e.reconProx = agora + 1.5
    return

  if not garantirServidor(e, CMD_INICIAR, ""):
    if e.falhaServidor == fsFatal: desistirReconexao(e, "Não foi possível iniciar o servidor do WhatsApp.", false)
    elif e.falhaServidor == fsTransitoria: e.reconProx = agora + 3.0
    return

  if e.reconInicial and not temSessaoSalva(e.cfg):
    desistirReconexao(e, "", false)
    return

  let r = api(e, HttpGet, rotaBase(e) & "/status-session", "", 8000)
  if falhou(r):
    inc e.reconFalhasSessao
    if e.reconFalhasSessao >= 3:
      e.reconFalhasSessao = 0
      pararServidor(e)
      e.reconProx = agora + 2.0
    return
  e.reconFalhasSessao = 0
  let st = statusDe(r)
  if st != e.reconStatus:
    e.reconStatus = st
    e.reconFaseDesde = agora

  case st
  of "CONNECTED":
    e.reconQrDesde = 0
    if sessaoViva(e):
      concluirReconexao(e)
      return
    if e.reconZumbiDesde == 0: e.reconZumbiDesde = agora
    if agora - e.reconZumbiDesde > 30.0:
      inc e.reconZumbis
      if e.reconZumbis >= 2:
        e.reconZumbis = 0
        pararServidor(e)            # fechar a sessão não resolveu: reinicia o servidor inteiro
      else:
        fecharSessao(e)
      e.reconZumbiDesde = 0
      e.reconStartEm = 0
    e.reconProx = agora + 3.0
  of "QRCODE", "PHONECODE":
    if e.reconQrDesde == 0: e.reconQrDesde = agora
    if agora - e.reconQrDesde > 10.0: desistirReconexao(e, "Sua sessão do WhatsApp foi desconectada. Conecte novamente.", true)
    else: e.reconProx = agora + 3.0
  of "INITIALIZING":
    e.reconQrDesde = 0
    if agora - e.reconFaseDesde > 120.0:
      pararServidor(e)
      e.reconFaseDesde = 0
      e.reconProx = agora + 2.0
    else: e.reconProx = agora + 3.0
  of "deviceNotConnected", "desconnectedMobile":
    e.reconQrDesde = 0
    e.reconProx = agora + 10.0
  else:
    e.reconQrDesde = 0
    if agora - e.reconStartEm > 35.0:
      e.reconStartEm = agora
      inc e.reconStarts
      if e.reconStarts mod 4 == 0:
        pararServidor(e)
        e.reconProx = agora + 2.0
        return
      discard api(e, HttpPost, rotaBase(e) & "/start-session", """{"waitQrCode": false}""", 30000)
    e.reconProx = agora + 3.0

proc cmdQr(e: var Estado, forcar: bool) =
  if not garantirServidor(e, CMD_QR, if forcar: "1" else: ""):
    if e.falhaServidor == fsTransitoria:
      enviarEvento(EV_ERRO, "O servidor do WhatsApp ainda não respondeu. Tente novamente em instantes.")
    enviarEvento(EV_PRONTO)
    return
  fecharSessao(e)
  sleep(400)
  let r = api(e, HttpPost, rotaBase(e) & "/start-session", """{"waitQrCode": false}""", 20000)
  if falhou(r):
    fecharSessao(e)
    enviarEvento(EV_ERRO, erroFalado(r, "Não foi possível iniciar a sessão. Desconecte o aparelho anterior no celular se persistir."))
    enviarEvento(EV_PRONTO)
    return
  e.modo = mLogin
  e.viaFone = false
  e.iniciouEm = epochTime()
  e.ultimoRestartQr = epochTime()
  e.ultimoPoll = 0
  e.ultimaUrl = ""
  e.ultimoStatus = ""

proc cmdFone(e: var Estado, fone: string) =
  if not garantirServidor(e, CMD_FONE, fone):
    if e.falhaServidor == fsTransitoria: enviarEvento(EV_ERRO, "O servidor do WhatsApp ainda não respondeu. Tente novamente em instantes.")
    enviarEvento(EV_PRONTO)
    return
  enviarEvento(EV_STATUS, "Solicitando código de pareamento...")
  fecharSessao(e)
  sleep(1500)
  let r = api(e, HttpPost, rotaBase(e) & "/start-session", $(%* {"phone": fone, "waitQrCode": true}), 60000)
  if falhou(r):
    enviarEvento(EV_ERRO, erroFalado(r, "Não foi possível gerar o código."))
    enviarEvento(EV_PRONTO)
    return
  var codigo = ""
  try: codigo = parseJson(r.corpo){"phoneCode"}.getStr()
  except Exception: discard
  e.modo = mLogin
  e.viaFone = true
  e.iniciouEm = epochTime()
  e.ultimoPoll = 0
  e.ultimoStatus = "PHONECODE"
  if codigo.len > 0: enviarEvento(EV_CODIGO, codigo)
  else:
    enviarEvento(EV_ERRO, "O servidor não retornou o código.")
    e.modo = mOciosa
    enviarEvento(EV_PRONTO)

proc baixarQr(e: var Estado): string =
  let r = api(e, HttpGet, rotaBase(e) & "/qrcode-session", "")
  if r.recebeu and r.codigo == 200 and r.corpo.len > 8 and r.corpo[1 .. 3] == "PNG": return r.corpo
  ""
