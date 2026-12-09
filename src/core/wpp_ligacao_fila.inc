# LiteZapp — Ligações de voz e vídeo, parte 1: o que a janela da ligação usa (sem Estado).
# Parte do wppapi.nim: é incluído por ele (include) e não compila sozinho. A ordem dos includes importa.

# ==============================================================================
# Ligações de voz e vídeo, parte 1: o que a janela da ligação usa (sem Estado).
# As regras ficam em chamadas.nim; a janela, em janelachamada.nim. Duas filas próprias, as duas avisadas com
# WM_WPP_CHAMADA: a dos eventos que a thread do WhatsApp produz (respostas aos pedidos) e a da DLL (ligação
# recebida, tocando, conectada, encerrada), esvaziada direto pela janela: o toque começa na hora mesmo com a
# thread do WhatsApp ocupada. A reserva (uma ligação por vez) é protegida por lockFilas.
# ==============================================================================
const CHAMADA_ID_MAX = 96

var
  filaCh: Fila                           ## eventos de ligação -> janela da ligação
  hwndChamada: int = 0
  chamadaReservada = false               ## há uma ligação em curso (ou sendo iniciada)
  chamadaIdTam = 0
  chamadaIdBuf: array[CHAMADA_ID_MAX, char]
  ultimoIdTam = 0                        ## id da última ligação liberada: avisos tardios dela são ignorados
  ultimoIdBuf: array[CHAMADA_ID_MAX, char]
  geracaoCh = 0                          ## +1 a cada reserva: pedidos atrasados de uma ligação antiga são reconhecidos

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

proc canonicoLigacao*(jid: string): string =
  ## Id de quem está na ligação, igual dos dois lados (DLL e conversa): @lid vira telefone quando a base local
  ## do whatsmeow sabe (sem rede).
  result = normalizarJidContato(jid)
  if result.endsWith("@lid"):
    let fone = normalizarJidContato(neonizeGetPnFromLid(result))
    if fone.len > 0 and not fone.endsWith("@lid"): result = fone

proc proximoEventoNeonizeCh*(ev: var EventoNeonizeCh): bool =
  ## Próximo evento de ligação da DLL, com o id de quem liga já normalizado (@lid -> telefone, quando a base
  ## local do whatsmeow sabe; sem rede). Roda na thread da interface.
  var raw = ""
  while popChamadaNeonize(raw):
    if not raw.startsWith("keyframe|"):     # pedido de quadro-chave chega a cada perda de pacote: só polui o log
      escreverLog("LIGACAO evento: " & raw)   # diagnóstico: estado, mídia pronta e motivo do fim vindos da DLL
    if not lerEventoNeonizeCh(raw, ev): continue
    let p = canonicoLigacao(ev.peer)
    if p.len > 0: ev.peer = p
    return true
  false
