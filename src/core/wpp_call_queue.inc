# LiteZapp — Ligações de voz e vídeo, parte 1: o que a janela da ligação usa (sem Estado).
# Parte do wppapi.nim: é incluído por ele (include) e não compila sozinho. A ordem dos includes importa.

# ==============================================================================
# Ligações de voz e vídeo, parte 1: o que a janela da ligação usa (sem Estado).
# As regras ficam em calls.nim; a janela, em call_screen_window.nim. Duas filas próprias, as duas avisadas com
# WM_WPP_CHAMADA: a dos eventos que a thread do WhatsApp produz (respostas aos pedidos) e a da DLL (ligação
# recebida, tocando, conectada, encerrada), esvaziada direto pela janela: o toque começa na hora mesmo com a
# thread do WhatsApp ocupada. A reserva (uma ligação por vez) é protegida por lockFilas.
# ==============================================================================
const
  CHAMADA_ID_MAX = 96
  CACHE_LID_CAP = 64
  CACHE_JID_MAX = 64

type
  EntradaCacheLid = object
    lidTam, foneTam: int
    lidBuf, foneBuf: array[CACHE_JID_MAX, char]
    expira: float

var
  filaCh: Fila                           ## eventos de ligação -> janela da ligação
  hwndChamada: int = 0
  chamadaReservada = false               ## há uma ligação em curso (ou sendo iniciada)
  chamadaIdTam = 0
  chamadaIdBuf: array[CHAMADA_ID_MAX, char]
  ultimoIdTam = 0                        ## id da última ligação liberada: avisos tardios dela são ignorados
  ultimoIdBuf: array[CHAMADA_ID_MAX, char]
  geracaoCh = 0                          ## +1 a cada reserva: pedidos atrasados de uma ligação antiga são reconhecidos
  midiaReconectando*: Atomic[bool]       ## true somente quando a mídia UDP desta ponta caiu (aeReconexao)
  cacheLidItens: array[CACHE_LID_CAP, EntradaCacheLid] ## QL4: cache LID -> telefone gcsafe sem alocar no heap ORC
  cacheLidTam = 0
  cacheLidProx = 0

type Reserva* = enum rvOk, rvMesmaChamada, rvOcupado

proc definirJanelaChamada*(h: HWND) =
  hwndChamada = cast[int](h)
  definirAvisoChamadaNeonize(cast[pointer](h), uint32(WM_WPP_CHAMADA))

proc enviarEventoChamada*(ev: EventoChamada) =
  let s = codificar(ev)
  acquire(lockFilas)
  try:
    empurrar(filaCh, novoItem(0, s))
  finally:
    release(lockFilas)
  if hwndChamada != 0:
    discard PostMessageW(cast[HWND](hwndChamada), WM_WPP_CHAMADA, 0, 0)

proc proximoEventoChamada*(s: var string): bool =
  var k = 0
  acquire(lockFilas)
  try:
    result = tirar(filaCh, k, s)
  finally:
    release(lockFilas)

proc guardarIdChamada(id: string) =
  ## Chamar com lockFilas preso.
  chamadaIdTam = min(id.len, CHAMADA_ID_MAX)
  for i in 0 ..< chamadaIdTam: chamadaIdBuf[i] = id[i]

proc reservarChamada*(id: string): Reserva =
  ## Uma ligação por vez. rvMesmaChamada: aviso repetido (ou tardio) de uma ligação já conhecida.
  acquire(lockFilas)
  try:
    if not chamadaReservada:
      var ultimo = ""
      for i in 0 ..< ultimoIdTam: ultimo.add ultimoIdBuf[i]
      if id.len > 0 and id == ultimo:
        result = rvMesmaChamada
      else:
        chamadaReservada = true
        inc geracaoCh
        guardarIdChamada(id)
        midiaReconectando.store(false)
        result = rvOk
    else:
      var atual = ""
      for i in 0 ..< chamadaIdTam: atual.add chamadaIdBuf[i]
      result = if id.len > 0 and atual == id: rvMesmaChamada else: rvOcupado
  finally:
    release(lockFilas)

proc revelarIdChamada*(id: string) =
  acquire(lockFilas)
  try:
    if chamadaReservada: guardarIdChamada(id)
  finally:
    release(lockFilas)

proc liberarChamada*() =
  acquire(lockFilas)
  try:
    if chamadaIdTam > 0:
      ultimoIdTam = chamadaIdTam
      for i in 0 ..< chamadaIdTam: ultimoIdBuf[i] = chamadaIdBuf[i]
    chamadaReservada = false
    chamadaIdTam = 0
    midiaReconectando.store(false)
    cacheLidTam = 0
    cacheLidProx = 0
  finally:
    release(lockFilas)

proc reservarLigacaoSaida*(): bool =
  ## Chamada pela janela no instante em que o usuário pede para ligar: garante uma ligação por vez antes de tudo.
  reservarChamada("") == rvOk

proc chamadaOcupada*(): bool =
  acquire(lockFilas)
  try:
    result = chamadaReservada
  finally:
    release(lockFilas)

proc geracaoChamada*(): int =
  ## Geração da reserva atual: a janela manda junto com LIGAR/ENCERRAR e o worker só age se ainda for a mesma.
  acquire(lockFilas)
  try: result = geracaoCh
  finally: release(lockFilas)

proc idChamadaReservada(): string =
  acquire(lockFilas)
  try:
    if chamadaReservada:
      for i in 0 ..< chamadaIdTam: result.add chamadaIdBuf[i]
  finally:
    release(lockFilas)

proc igualBufJid(buf: array[CACHE_JID_MAX, char], tam: int, s: string): bool =
  if tam != s.len: return false
  for i in 0 ..< tam:
    if buf[i] != s[i]: return false
  true

proc canonicoLigacao*(jid: string): string =
  ## Id de quem está na ligação, igual dos dois lados (DLL e conversa): @lid vira telefone quando a base local
  ## do whatsmeow sabe (sem rede). Cache estático em memória (QL4, sem ponteiros ORC) alivia a thread da UI/NVDA.
  result = normalizarJidContato(jid)
  if result.endsWith("@lid") and result.len <= CACHE_JID_MAX:
    let agora = epochTime()
    var achou = false
    var cacheado = ""
    acquire(lockFilas)
    try:
      for idx in 0 ..< cacheLidTam:
        if igualBufJid(cacheLidItens[idx].lidBuf, cacheLidItens[idx].lidTam, result):
          if cacheLidItens[idx].foneTam > 0 or agora < cacheLidItens[idx].expira:
            achou = true
            for k in 0 ..< cacheLidItens[idx].foneTam:
              cacheado.add cacheLidItens[idx].foneBuf[k]
          break
    finally:
      release(lockFilas)
    if achou:
      if cacheado.len > 0: result = cacheado
      return
    let fone = normalizarJidContato(neonizeGetPnFromLid(result))
    let valido = if fone.len > 0 and fone.len <= CACHE_JID_MAX and not fone.endsWith("@lid"): fone else: ""
    acquire(lockFilas)
    try:
      var pos = -1
      for idx in 0 ..< cacheLidTam:
        if igualBufJid(cacheLidItens[idx].lidBuf, cacheLidItens[idx].lidTam, result):
          pos = idx
          break
      if pos < 0:
        if cacheLidTam < CACHE_LID_CAP:
          pos = cacheLidTam
          inc cacheLidTam
        else:
          pos = cacheLidProx
          cacheLidProx = (cacheLidProx + 1) mod CACHE_LID_CAP
      cacheLidItens[pos].lidTam = result.len
      for k in 0 ..< result.len: cacheLidItens[pos].lidBuf[k] = result[k]
      cacheLidItens[pos].foneTam = valido.len
      for k in 0 ..< valido.len: cacheLidItens[pos].foneBuf[k] = valido[k]
      cacheLidItens[pos].expira = if valido.len > 0: 0.0 else: agora + 3.0
    finally:
      release(lockFilas)
    if valido.len > 0: result = valido
  elif result.endsWith("@lid"):
    let fone = normalizarJidContato(neonizeGetPnFromLid(result))
    if fone.len > 0 and not fone.endsWith("@lid"): result = fone

proc proximoEventoNeonizeCh*(ev: var EventoNeonizeCh): bool =
  ## Próximo evento de ligação da DLL, com o id de quem liga já normalizado (@lid -> telefone, quando a base
  ## local do whatsmeow sabe; sem rede). Roda na thread da interface.
  var raw = ""
  while popChamadaNeonize(raw):
    if not lerEventoNeonizeCh(raw, ev): continue
    let p = canonicoLigacao(ev.peer)
    if p.len > 0: ev.peer = p
    return true
  false
