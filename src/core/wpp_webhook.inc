# LiteZapp — Progresso de envio/download de arquivos grandes.
# Parte do wppapi.nim: é incluído por ele (include) e não compila sozinho. A ordem dos includes importa.

const
  UP_ALVO_MAX = 160

type
  UpEstado = object
    ativo, baixando: bool
    tagTam, alvoTam, idTam: int
    tag: array[24, char]
    alvo: array[UP_ALVO_MAX, char]   ## mensagem na tela que recebe o progresso (chave local ou id)
    idMsg: array[UP_ALVO_MAX, char]  ## id real da mensagem em envio
    est: Estimador
    fase: int                        ## envio: 0 preparando, 1 enviando, 2 finalizando (nunca volta atrás)
    pct: int                         ## último % recebido
    pctTela, etaTela: int            ## último % e último tempo restante (s, -1 = nenhum) enviados à tela

var
  upEst: UpEstado
  lockUp: Lock
initLock(lockUp)

proc paraTexto(a: openArray[char], n: int): string =
  for i in 0 ..< n: result.add a[i]

proc guardarTexto(a: var openArray[char], s: string): int =
  result = min(s.len, a.len)
  for i in 0 ..< result: a[i] = s[i]

proc upAvisarTela(alvo: string, pct: int, texto: string, idMsg: string = "") =
  ## Chamado com lockUp preso: o aviso final nunca é ultrapassado por um aviso atrasado.
  if alvo.len > 0:
    enviarEvento(EV_MIDIA_PROG, alvo & SEP_CAMPO & $pct & SEP_CAMPO & texto & SEP_CAMPO & idMsg)

proc upIniciar(baixando: bool, alvo: string = ""): string =
  result = $int64(epochTime() * 1000.0)
  let a = if alvo.len <= UP_ALVO_MAX: alvo else: ""
  acquire(lockUp)
  try:
    upEst = UpEstado()
    upEst.ativo = true
    upEst.baixando = baixando
    upEst.tagTam = guardarTexto(upEst.tag, result)
    upEst.alvoTam = guardarTexto(upEst.alvo, a)
    upEst.etaTela = -1
    iniciarEstimador(upEst.est, epochTime())
    upAvisarTela(a, 0, textoProgresso(baixando, 0, ""))
  finally:
    release(lockUp)

proc upAlvoAtual(): string =
  paraTexto(upEst.alvo, upEst.alvoTam)

proc upIdMsgAtual(): string =
  paraTexto(upEst.idMsg, upEst.idTam)

proc upEncerrar() =
  acquire(lockUp)
  try:
    if upEst.ativo: upAvisarTela(upAlvoAtual(), -1, "", upIdMsgAtual())
    upEst.ativo = false
  finally: release(lockUp)

proc upTagConfere(tag: string): bool =
  upEst.ativo and tag == paraTexto(upEst.tag, upEst.tagTam)

proc upRegistrar(tag: string, pct0: int, carregado, total: float, fase0, idMsg: string, agora: float) =
  ## Uma leitura de progresso vira o texto "Enviando: 45% (12,4 MB de 27,5 MB), faltam ..." na linha da mensagem.
  try:
    var pct = pct0
    if pct < 0 or pct > 100: return
    var pf = if total > 0.0 and carregado >= 0.0: min(100.0, carregado * 100.0 / total) else: float(pct)
    acquire(lockUp)
    try:
      if not upTagConfere(tag): return
      if idMsg.len > 0 and idMsg.len <= UP_ALVO_MAX and upEst.idTam == 0:
        upEst.idTam = guardarTexto(upEst.idMsg, idMsg)
      var calcularEta = true
      if upEst.baixando:
        if pct < upEst.pct: reiniciarAmostras(upEst.est)
        if pct == 0 and total <= 0.0: return
      else:
        var fase = fase0
        if fase notin ["preparando", "enviando", "finalizando"]:   # i18n-ok: internal upload phases
          fase = if pct > 0: "enviando" else: "preparando"   # i18n-ok: internal upload phases
        let rank = if fase == "finalizando": 2 elif fase == "enviando": 1 else: 0   # i18n-ok: internal upload phases
        if rank < upEst.fase: return
        upEst.fase = rank
        if rank == 2:
          pct = 100
          pf = 100.0
          calcularEta = false
        else:
          pct = max(pct, upEst.pct)
      upEst.pct = pct
      var eta = -1.0
      if calcularEta:
        if pf > 0.0: registrarAmostra(upEst.est, pf, agora)
        eta = estimarEta(upEst.est, pf, agora)
      let etaTela = etaArredondado(eta)
      if pct == upEst.pctTela and etaTela == upEst.etaTela: return
      upEst.pctTela = pct
      upEst.etaTela = etaTela
      let txt = textoProgresso(upEst.baixando, pct, textoEta(eta),
                               (if total > 0.0: int64(carregado) else: -1'i64), int64(total))
      upAvisarTela(upAlvoAtual(), pct, txt, upIdMsgAtual())
    finally:
      release(lockUp)
  except Exception: discard

# ---- Transferência pela DLL: um thread lê os bytes já transferidos e alimenta o mesmo progresso ----
const UP_INTERVALO_MS = 300   ## leitura a cada 300 ms; a tela só muda quando o % ou o tempo restante mudam

var thrMonitorUp: Thread[(string, int64)]

proc monitorTransferencia(arg: (string, int64)) {.thread.} =
  let (tag, total) = arg
  while true:
    sleep(UP_INTERVALO_MS)
    acquire(lockUp)
    let ativo = upTagConfere(tag)
    release(lockUp)
    if not ativo: break
    let feito = neonizeBytesTransferidos(tag)
    if feito < 0: continue
    let pct = int(min(100'i64, feito * 100 div max(1'i64, total)))
    let fase = if feito <= 0: "preparando" elif feito >= total: "finalizando" else: "enviando"   # i18n-ok: internal upload phase
    upRegistrar(tag, pct, float(min(feito, total)), float(total), fase, "", epochTime())

proc upIniciarTransferencia(baixando: bool, alvo: string, total: int64): string =
  ## Começa o progresso de uma transferência pela DLL e devolve a tag a passar para ela.
  result = upIniciar(baixando, alvo)
  if total > 0:
    {.cast(gcsafe).}:   # thrMonitorUp só é usado pelo thread do WhatsApp (inicia e espera terminar)
      createThread(thrMonitorUp, monitorTransferencia, (result, total))

proc upEncerrarTransferencia() =
  upEncerrar()
  {.cast(gcsafe).}:
    if thrMonitorUp.running: joinThread(thrMonitorUp)

proc cancelarTransferenciaAtual*(): bool =
  ## Chamado pela tela (outro thread): interrompe o envio/download em andamento. false = nenhum.
  var tag = ""
  acquire(lockUp)
  try:
    if upEst.ativo: tag = paraTexto(upEst.tag, upEst.tagTam)
  finally: release(lockUp)
  if tag.len == 0: return false
  neonizeCancelarTransferencia(tag)
  true

