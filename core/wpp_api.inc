# LiteZapp — Chamadas HTTP ao WPPConnect Server (token, api) e utilitários de texto/id.
# Parte do wppapi.nim: é incluído por ele (include) e não compila sozinho. A ordem dos includes importa.

type
  BufTextoStatus = object
    n: int
    buf: array[512, char]

var
  lockCfgStatus: Lock
  cfgSrvStatus: BufTextoStatus
  cfgSesStatus: BufTextoStatus
  cfgSecStatus: BufTextoStatus
  cfgTokStatus: BufTextoStatus

initLock(lockCfgStatus)

proc gravarBufStatus(dst: var BufTextoStatus, s: string) =
  dst.n = min(s.len, dst.buf.len)
  if dst.n > 0:
    copyMem(addr dst.buf[0], unsafeAddr s[0], dst.n)

proc lerBufStatus(src: BufTextoStatus): string =
  if src.n <= 0: return ""
  result = newString(src.n)
  copyMem(addr result[0], unsafeAddr src.buf[0], src.n)

proc atualizarCfgStatus(cfg: Config) =
  acquire(lockCfgStatus)
  try:
    gravarBufStatus(cfgSrvStatus, cfg.servidor)
    gravarBufStatus(cfgSesStatus, cfg.sessao)
    gravarBufStatus(cfgSecStatus, cfg.segredo)
    gravarBufStatus(cfgTokStatus, cfg.token)
  finally:
    release(lockCfgStatus)

proc snapshotCfgStatus(): Config =
  acquire(lockCfgStatus)
  try:
    result = Config(
      servidor: lerBufStatus(cfgSrvStatus),
      sessao: lerBufStatus(cfgSesStatus),
      segredo: lerBufStatus(cfgSecStatus),
      token: lerBufStatus(cfgTokStatus)
    )
  finally:
    release(lockCfgStatus)

proc chamar(cfg: Config, metodo: HttpMethod, rota, corpo: string, timeoutMs: int): Resp =
  var c: HttpClient = nil
  try:
    c = newHttpClient(timeout = timeoutMs)
    c.headers = newHttpHeaders({"Content-Type": "application/json"})
    if cfg.token.len > 0:
      c.headers["Authorization"] = "Bearer " & cfg.token
    let r = if metodo == HttpGet:
              c.request(cfg.servidor & rota, httpMethod = HttpGet)
            else:
              c.request(cfg.servidor & rota, httpMethod = metodo, body = corpo)
    result.recebeu = true
    result.codigo = r.code.int
    result.corpo = r.body
  except Exception:
    result.erro = "Não consegui falar com o servidor WhatsApp em " & cfg.servidor &
      ". Verifique se o WPPConnect Server está rodando."
  finally:
    if c != nil:
      try: c.close()
      except Exception: discard

proc rotaBase(e: Estado): string =
  "/api/" & e.cfg.sessao

proc pararServidor(e: var Estado)
proc garantirServidor(e: var Estado, kind: int, payload: string): bool

proc pedirToken(e: Estado): Resp =
  chamar(e.cfg, HttpPost,
    "/api/" & e.cfg.sessao & "/" & e.cfg.segredo & "/generate-token", "{}", 10000)

proc gerarToken(e: var Estado): string =
  e.cfg.token = ""
  var r = pedirToken(e)
  if r.recebeu and r.codigo == 400:
    var subiu = false
    {.cast(gcsafe).}:
      pararServidor(e)
      subiu = garantirServidor(e, CMD_INICIAR, "")
    if subiu: r = pedirToken(e)
  if not r.recebeu: return r.erro
  if r.codigo != 200 and r.codigo != 201: return "O servidor recusou gerar o token. Código " & $r.codigo
  try:
    e.cfg.token = parseJson(r.corpo){"token"}.getStr()
  except Exception:
    discard
  if e.cfg.token.len == 0: return "Resposta inesperada do servidor ao gerar o token."
  atualizarCfgStatus(e.cfg)
  salvarConfig(e.cfg)
  ""

proc api(e: var Estado, metodo: HttpMethod, rota: string, corpo: string = "",
         timeoutMs: int = 10000): Resp =
  if e.cfg.token.len == 0:
    let err = gerarToken(e)
    if err.len > 0:
      result.erro = err
      return
  result = chamar(e.cfg, metodo, rota, corpo, timeoutMs)
  if result.recebeu and result.codigo == 401:
    let err = gerarToken(e)
    if err.len > 0: return Resp(erro: err)
    result = chamar(e.cfg, metodo, rota, corpo, timeoutMs)

proc falhou(r: Resp): bool = (not r.recebeu) or r.codigo >= 400

proc detalheServidor(r: Resp): string =
  var t = ""
  try:
    let j = parseJson(r.corpo)
    for k in ["message", "error", "msg", "response"]:
      let n = j{k}
      if n.isNil: continue
      if n.kind == JString: t = n.getStr()
      elif n.kind == JObject: t = n{"message"}.getStr()
      if t.strip().len > 0: break
  except Exception:
    if not r.corpo.strip().startsWith("<"): t = r.corpo
  var limpo = ""
  for c in t.strip():
    limpo.add(if c < ' ': ' ' else: c)
  if limpo.len > 160: limpo = limpo[0 ..< 160] & "..."
  limpo

proc erroFalado(r: Resp, acao: string): string =
  if not r.recebeu: return r.erro
  result = acao
  if r.codigo >= 400: result.add " O servidor respondeu com erro " & $r.codigo & "."
  else: result.add " O servidor não confirmou a operação."
  let det = detalheServidor(r)
  if det.len > 0: result.add " Motivo: " & det

proc logarFalhaServidor(contexto, rota: string, corpo: JsonNode, r: Resp) =
  ## Grava rota, parâmetros (textos só com o tamanho) e a resposta crua do servidor.
  try:
    var partes: seq[string]
    if not corpo.isNil and corpo.kind == JObject:
      for k, v in corpo:
        if v.kind == JString and k in ["newText", "message", "base64"]:
          partes.add(k & "=<" & $v.getStr().len & " chars>")
        else:
          partes.add(k & "=" & $v)
    escreverLog(contexto & ": " & rota & " [" & partes.join(" ") & "] -> " &
      (if r.recebeu: $r.codigo & " " & r.corpo[0 ..< min(5000, r.corpo.len)] else: r.erro))
  except Exception: discard

proc statusDe(r: Resp): string =
  try: parseJson(r.corpo){"status"}.getStr()
  except Exception: ""

proc idDe(n: JsonNode): string =
  if n.isNil: return ""
  case n.kind
  of JString: n.getStr()
  of JObject: n{"_serialized"}.getStr()
  else: ""

proc primeiroNaoVazio(xs: varargs[string]): string =
  for x in xs:
    if x.strip().len > 0: return x.strip()

proc limpar(s: string): string =
  result = s
  for c in [SEP_REG, SEP_CAMPO, SEP_GRUPO, '\r', '\n']:
    result = result.replace(c, ' ')

proc parteUsuario(id: string): string =
  let i = id.find('@')
  if i > 0: id[0 ..< i] else: id

proc ehGrupo(id: string): bool = id.endsWith("@g.us")

proc traduzirStatus(st: string): string =
  case st
  of "INITIALIZING": "Aguarde."
  of "QRCODE": "Aguardando a leitura do QR Code."
  of "PHONECODE": "Aguardando você digitar o código no celular."
  of "qrReadSuccess": "QR Code lido com sucesso. Conectando..."
  of "CLOSED": "Sessão fechada."
  else: ""

proc decodeDataUrl(s: string): string =
  let i = s.find("base64,")
  if i < 0: return ""
  try: decode(s[i + 7 .. ^1])
  except Exception: ""
