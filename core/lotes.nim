## Motor de download em lotes paralelos para a sincronização inicial.
##
## Um pequeno conjunto de threads faz SÓ as chamadas HTTP ao WPPConnect (histórico de uma
## conversa, ou download de uma mídia + gravação do arquivo em disco). Os resultados voltam
## ao thread do WPPConnect, que faz o parse e grava no SQLite em transações em bloco.
##
## Comunicação por memória compartilhada manual (allocShared + Lock), igual à fila de
## eventos do wppapi.nim: funciona com qualquer gerenciador de memória do Nim e não depende
## de threadpool/channels. Nenhum thread toca no banco nem em strings do thread principal.
import std/[locks, httpclient, json, strutils, uri, os]
import midia

const
  TAM_CAMPO = 320
  LIMITE_PENDENTES = 12     ## resultados prontos e não coletados: acima disso os threads esperam

type
  Campo = array[TAM_CAMPO, char]

  Texto = object             ## bloco de texto em heap compartilhado
    p: ptr UncheckedArray[char]
    n: int

  TipoJob* = enum
    tjMensagens, tjMidia

  Job* = object
    tipo*: TipoJob
    id*: string              ## id do chat (tjMensagens) ou da mensagem (tjMidia)
    grupo*: bool             ## tjMensagens
    rodadas*: int            ## tjMensagens: pedidos de histórico antigo
    cat*: CategoriaMidia     ## tjMidia

  Resultado* = object
    indice*: int             ## posição do job na lista passada a novoPool
    ok*: bool
    dado*: string            ## tjMensagens: JSON bruto  |  tjMidia: caminho relativo gravado

  Slot = object
    job: Texto
    res: Texto
    ok: bool
    estado: int              ## 0 aguardando, 1 executando, 2 pronto, 3 coletado

  Compart = object
    lock: Lock
    servidor, sessao, token: Campo
    total, proximo, prontos, coletados: int
    cancelar: bool
    slots: ptr UncheckedArray[Slot]

  Pool* = ref object
    sh: ptr Compart
    ths: seq[Thread[ptr Compart]]

  RespHttp = object
    codigo: int
    corpo: string

# ------------------------------------------------------------------ utilidades de memória

proc paraTexto(s: string): Texto =
  result.n = s.len
  if s.len > 0:
    result.p = cast[ptr UncheckedArray[char]](allocShared(s.len))
    copyMem(result.p, unsafeAddr s[0], s.len)

proc deTexto(t: Texto): string =
  result = newString(t.n)
  if t.n > 0: copyMem(addr result[0], t.p, t.n)

proc liberar(t: var Texto) =
  if t.p != nil:
    deallocShared(t.p)
    t.p = nil
  t.n = 0

proc paraCampo(s: string): Campo =
  for i in 0 ..< min(s.len, TAM_CAMPO - 1): result[i] = s[i]

proc deCampo(c: Campo): string =
  for ch in c:
    if ch == '\0': break
    result.add ch

proc serializar(j: Job): string =
  $ord(j.tipo) & "\x1f" & j.id & "\x1f" & (if j.grupo: "1" else: "0") & "\x1f" &
    $j.rodadas & "\x1f" & $ord(j.cat)

proc desserializar(s: string): Job =
  let f = s.split('\x1f')
  Job(tipo: TipoJob(parseInt(f[0])), id: f[1], grupo: f[2] == "1",
      rodadas: parseInt(f[3]), cat: CategoriaMidia(parseInt(f[4])))

# ------------------------------------------------------------------ HTTP (dentro dos threads)

proc requisitar(sh: ptr Compart, metodo: HttpMethod, rota, corpo: string,
                timeoutMs: int): RespHttp =
  var c = newHttpClient(timeout = timeoutMs)
  try:
    c.headers = newHttpHeaders({"Content-Type": "application/json"})
    let tk = deCampo(sh.token)
    if tk.len > 0: c.headers["Authorization"] = "Bearer " & tk
    let url = deCampo(sh.servidor) & "/api/" & deCampo(sh.sessao) & rota
    let r = if metodo == HttpGet: c.request(url, httpMethod = HttpGet)
            else: c.request(url, httpMethod = metodo, body = corpo)
    result.codigo = r.code.int
    result.corpo = r.body
  except Exception:
    result.codigo = 0
  finally:
    c.close()

proc falhou(r: RespHttp): bool = r.codigo == 0 or r.codigo >= 400

proc contarMsgs(corpo: string): int =
  try:
    let j = parseJson(corpo)
    if j.kind == JArray: return j.len
    if j.kind == JObject:
      for k in ["response", "messages", "data"]:
        if j.hasKey(k) and j[k].kind == JArray: return j[k].len
  except Exception:
    discard
  0

proc buscarHistorico(sh: ptr Compart, job: Job, dado: var string): bool =
  ## Mesmos endpoints e mesma lógica de sincronizarUmaConversa(completo): pede mensagens
  ## antigas e relê a conversa, em rodadas, até parar de crescer.
  let idEnc = encodeUrl(job.id, usePlus = false)
  let grp = if job.grupo: "true" else: "false"
  var anterior = 0
  var semCrescer = 0
  for rodada in 1 .. max(job.rodadas, 1):
    let rl = requisitar(sh, HttpGet, "/load-earlier-messages/" & idEnc & "?isGroup=" & grp, "", 15000)
    if not falhou(rl): sleep(500)    # o WhatsApp Web carrega as antigas de forma assíncrona
    let pedido = min(max(anterior, 100) + 600, 20000)
    var r = requisitar(sh, HttpGet, "/get-messages/" & idEnc & "?count=" & $pedido &
                       "&isGroup=" & grp & "&includeMe=true", "", 25000)
    if falhou(r):
      r = requisitar(sh, HttpGet, "/all-messages-in-chat/" & idEnc & "?isGroup=" & grp &
                     "&includeMe=true&includeNotifications=false", "", 25000)
    if falhou(r): break
    dado = r.corpo
    result = true
    let n = contarMsgs(r.corpo)
    if falhou(rl): break
    if n <= anterior:
      inc semCrescer
      if semCrescer >= 2: break
    else:
      semCrescer = 0
    anterior = max(anterior, n)

proc baixarMidia(sh: ptr Compart, job: Job, rel: var string): bool =
  let idEnc = encodeUrl(job.id, usePlus = false)
  var r = requisitar(sh, HttpGet, "/get-media-by-message/" & idEnc, "", 20000)
  if falhou(r):
    r = requisitar(sh, HttpPost, "/download-media", $(%* {"messageId": job.id}), 20000)
  if falhou(r): return false
  var bytes, mime: string
  if not decodificarRespostaMidia(r.corpo, bytes, mime): return false
  rel = salvarBytes(job.id, mime, bytes, job.cat)   # o arquivo é gravado aqui, no thread
  rel.len > 0

proc operario(sh: ptr Compart) {.thread.} =
  while true:
    var idx = -1
    var jobTxt = ""
    acquire(sh.lock)
    if sh.cancelar or sh.proximo >= sh.total:
      release(sh.lock)
      break
    if sh.prontos >= LIMITE_PENDENTES:       # contrapressão: o consumidor está atrasado
      release(sh.lock)
      sleep(15)
      continue
    idx = sh.proximo
    inc sh.proximo
    sh.slots[idx].estado = 1
    jobTxt = deTexto(sh.slots[idx].job)
    liberar(sh.slots[idx].job)
    release(sh.lock)

    var ok = false
    var dado = ""
    try:
      let job = desserializar(jobTxt)
      case job.tipo
      of tjMensagens: ok = buscarHistorico(sh, job, dado)
      of tjMidia: ok = baixarMidia(sh, job, dado)
    except Exception:
      ok = false

    acquire(sh.lock)
    sh.slots[idx].res = paraTexto(dado)
    sh.slots[idx].ok = ok
    sh.slots[idx].estado = 2
    inc sh.prontos
    release(sh.lock)

# ------------------------------------------------------------------ API para o thread do WPPConnect

proc novoPool*(servidor, sessao, token: string, jobs: seq[Job], nThreads: int): Pool =
  new(result)
  result.sh = cast[ptr Compart](allocShared0(sizeof(Compart)))
  let sh = result.sh
  initLock(sh.lock)
  sh.servidor = paraCampo(servidor)
  sh.sessao = paraCampo(sessao)
  sh.token = paraCampo(token)
  sh.total = jobs.len
  if jobs.len > 0:
    sh.slots = cast[ptr UncheckedArray[Slot]](allocShared0(sizeof(Slot) * jobs.len))
    for i, j in jobs: sh.slots[i].job = paraTexto(serializar(j))
  let n = max(1, min(nThreads, max(jobs.len, 1)))
  result.ths = newSeq[Thread[ptr Compart]](n)     # tamanho final antes de criar os threads
  for i in 0 ..< n: createThread(result.ths[i], operario, sh)

proc restantes*(p: Pool): int =
  ## Jobs ainda não coletados (inclui os em andamento).
  if p == nil or p.sh == nil: return 0
  acquire(p.sh.lock)
  try:
    result = p.sh.total - p.sh.coletados
  finally:
    release(p.sh.lock)

proc coletar*(p: Pool, saida: var seq[Resultado]): int =
  ## Não bloqueia. Acrescenta em `saida` os resultados prontos e devolve quantos foram.
  if p == nil or p.sh == nil: return 0
  let sh = p.sh
  acquire(sh.lock)
  try:
    if sh.prontos == 0: return 0
    for i in 0 ..< sh.total:
      if sh.slots[i].estado == 2:
        saida.add Resultado(indice: i, ok: sh.slots[i].ok, dado: deTexto(sh.slots[i].res))
        liberar(sh.slots[i].res)
        sh.slots[i].estado = 3
        dec sh.prontos
        inc sh.coletados
        inc result
  finally:
    release(sh.lock)

proc encerrar*(p: Pool) =
  ## Cancela o que não começou, espera os threads e libera toda a memória compartilhada.
  if p == nil or p.sh == nil: return      # já encerrado: nunca liberar duas vezes
  let sh = p.sh
  acquire(sh.lock)
  sh.cancelar = true
  release(sh.lock)
  joinThreads(p.ths)
  for i in 0 ..< sh.total:
    liberar(sh.slots[i].job)
    liberar(sh.slots[i].res)
  if sh.slots != nil: deallocShared(sh.slots)
  deinitLock(sh.lock)
  deallocShared(sh)
  p.sh = nil
