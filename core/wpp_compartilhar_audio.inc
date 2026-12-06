# LiteZapp — Compartilhar o áudio de um aplicativo na ligação (call-share-audio).
# Parte do wppapi.nim: é incluído por ele (include) e não compila sozinho. A ordem dos includes importa.
#
# O laço do WPP só inicia/para (CMD_CHAMADA_COMPARTILHAR): ele faz pedidos que esperam até 40 s e não pode
# transmitir áudio. Quem envia é uma thread própria, com cliente HTTP próprio: a cada ~50 ms lê o PCM já
# misturado (capturaprocesso.lerBlocoMisturado) e manda ao servidor. Ela para sozinha quando a ligação acaba,
# quando o aplicativo compartilhado fecha ou quando a página não puxa o áudio, e avisa a janela da ligação
# com aeCompartilhamento (a frase vai pronta, de chamadas.nim).

type
  DadosCompartilhar = object
    url, token, fonte: string
    volume: float
    comLeitor: bool

const
  INTERVALO_ENVIO_MS = 50
  ESPERA_OUVIR_SEG = 4.0        ## sem a página puxar o áudio por este tempo: a ligação não tem a mistura
  FALHAS_SERVIDOR_MAX = 40      ## ~2 s de pedidos falhando seguidos

var
  lockCompartilhar: Lock
  thrCompartilhar: Thread[DadosCompartilhar]
  compartilharRodando = false   ## protegidos por lockCompartilhar
  compartilharParar = false
  threadJaCriada = false        ## só a thread do WPP mexe: a anterior é recolhida antes de criar outra

initLock(lockCompartilhar)

proc avisarCompartilhamento(ativo: bool, texto: string) =
  {.cast(gcsafe).}:
    enviarEventoChamada(EventoChamada(acao: aeCompartilhamento, compartilhando: ativo, texto: texto))

proc pedidoDeParar(): bool =
  acquire(lockCompartilhar)
  try: result = compartilharParar
  finally: release(lockCompartilhar)

proc ligacaoEmCurso(): bool =
  acquire(lockFilas)
  try: result = chamadaReservada
  finally: release(lockFilas)

proc threadCompartilharAudio(d: DadosCompartilhar) {.thread.} =
  var cli: HttpClient = nil
  var textoFim = TEXTO_COMPARTILHAR_PAROU
  try:
    cli = newHttpClient(timeout = 2000)
    cli.headers = newHttpHeaders({"Content-Type": "application/json", "Authorization": "Bearer " & d.token})
    let inicio = epochTime()
    var ouviu = false
    var falhas = 0
    while not pedidoDeParar():
      sleep(INTERVALO_ENVIO_MS)
      if not ligacaoEmCurso():
        textoFim = ""                      # a janela já falou o fim da ligação
        break
      if fonteCompartilhadaFechou():
        textoFim = textoFonteFechou(d.fonte)
        break
      let bloco = lerBlocoMisturado(d.volume, d.volume)
      if bloco.len == 0: continue
      var ouvindo = false
      try:
        let r = cli.request(d.url, httpMethod = HttpPost, body = $dadosCompartilharAudio(bloco))
        if r.code.int >= 400: inc falhas
        else:
          falhas = 0
          let resp = parseJson(r.body){"response"}
          ouvindo = not resp.isNil and resp{"ouvindo"}.getBool
      except CatchableError:
        inc falhas
      if falhas >= FALHAS_SERVIDOR_MAX:
        textoFim = TEXTO_COMPARTILHAR_SEM_SERVIDOR
        break
      if ouvindo and not ouviu:
        ouviu = true
        avisarCompartilhamento(true, textoCompartilhando(d.fonte, d.comLeitor))
      if not ouviu and epochTime() - inicio > ESPERA_OUVIR_SEG:
        textoFim = TEXTO_COMPARTILHAR_SEM_CHEGAR
        break
  except Exception:
    registrarExcecao("Erro na thread de compartilhamento de áudio")
  try:
    if cli != nil:
      discard cli.request(d.url, httpMethod = HttpPost, body = $dadosPararCompartilhamento())
  except Exception: discard
  if cli != nil:
    try: cli.close()
    except Exception: discard
  pararTodasCapturasCompartilhadas()
  acquire(lockCompartilhar)
  compartilharRodando = false
  release(lockCompartilhar)
  avisarCompartilhamento(false, textoFim)

proc pararCompartilhamento(esperar: bool) =
  ## Pede à thread que pare (ela avisa a janela). esperar = só volta quando ela terminou.
  acquire(lockCompartilhar)
  let rodando = compartilharRodando
  if rodando: compartilharParar = true
  release(lockCompartilhar)
  if rodando and esperar:
    {.cast(gcsafe).}: joinThread(thrCompartilhar)   # só a thread do WPP usa thrCompartilhar

proc cmdChamadaCompartilhar(e: var Estado, payload: string) =
  ## payload: pid SEP_CAMPO pid do leitor (0 = sem) SEP_CAMPO volume % SEP_CAMPO nome da fonte; "" = parar.
  if payload.len == 0:
    pararCompartilhamento(false)
    return
  let f = payload.split(SEP_CAMPO)
  if f.len < 4: return
  let fonte = f[3]
  if not e.chamada.ativo:
    avisarCompartilhamento(false, "Não há ligação em andamento para compartilhar o áudio.")
    return
  if not suportaCompartilharAudio():
    avisarCompartilhamento(false, TEXTO_COMPARTILHAR_SEM_SUPORTE)
    return
  pararCompartilhamento(true)              # trocar de fonte: a anterior para antes
  let pid = try: uint32(parseInt(f[0])) except ValueError: 0'u32
  let pidLeitor = try: uint32(parseInt(f[1])) except ValueError: 0'u32
  let volume = (try: parseInt(f[2]) except ValueError: VOLUME_COMPARTILHAR_PADRAO) / 100
  let codigo = iniciarCapturaCompartilhadaCodigo(pid)
  if codigo != 0:
    escreverLog("COMPARTILHAR: falha ao capturar PID " & $pid & " (" & fonte & "): " & $codigo)
    avisarCompartilhamento(false, textoFalhaCaptura(fonte, codigo))
    return
  var comLeitor = false
  if pidLeitor != 0:
    comLeitor = iniciarCapturaCompartilhada(pidLeitor, leitorTela = true)
    if not comLeitor: escreverLog("COMPARTILHAR: não consegui capturar o leitor de tela (PID " & $pidLeitor & ")")
  if e.cfg.token.len == 0:
    let err = gerarToken(e)
    if err.len > 0:
      pararTodasCapturasCompartilhadas()
      avisarCompartilhamento(false, err)
      return
  if threadJaCriada:
    {.cast(gcsafe).}: joinThread(thrCompartilhar)   # já terminou (compartilharRodando = false): volta na hora
  acquire(lockCompartilhar)
  compartilharParar = false
  compartilharRodando = true
  release(lockCompartilhar)
  threadJaCriada = true
  let dados = DadosCompartilhar(url: e.cfg.servidor & rotaBase(e) & "/call-share-audio", token: e.cfg.token,
                                fonte: fonte, volume: volume, comLeitor: comLeitor)
  {.cast(gcsafe).}: createThread(thrCompartilhar, threadCompartilharAudio, dados)
