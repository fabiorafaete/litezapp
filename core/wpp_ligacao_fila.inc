# LiteZapp — Ligações de voz e vídeo, parte 1: o que o webhook e a janela da ligação usam (sem Estado).
# Parte do wppapi.nim: é incluído por ele (include) e não compila sozinho. A ordem dos includes importa.

# ==============================================================================
# Ligações de voz e vídeo, parte 1: o que o webhook e a janela da ligação usam (sem Estado).
# As regras ficam em chamadas.nim; a janela, em janelachamada.nim. Fila própria de eventos: o laço de eventos
# principal não é tocado. Tudo aqui é protegido por lockFilas.
# ==============================================================================
const CHAMADA_ID_MAX = 96

var
  filaCh: Fila                           ## eventos de ligação -> janela da ligação
  hwndChamada: int = 0
  chamadaReservada = false               ## há uma ligação em curso (ou sendo iniciada)
  chamadaIdTam = 0
  chamadaIdBuf: array[CHAMADA_ID_MAX, char]
  ultimoIdTam = 0                        ## id da última ligação liberada: avisos tardios dela (webhook, consulta) são ignorados
  ultimoIdBuf: array[CHAMADA_ID_MAX, char]

type Reserva = enum rvOk, rvMesmaChamada, rvOcupado

proc definirJanelaChamada*(h: HWND) =
  hwndChamada = cast[int](h)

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

proc reservarChamada(id: string): Reserva =
  ## Uma ligação por vez. Devolve rvMesmaChamada quando o webhook repete o aviso da ligação que já está em curso.
  acquire(lockFilas)
  try:
    if not chamadaReservada:
      var ultimo = ""
      for i in 0 ..< ultimoIdTam: ultimo.add ultimoIdBuf[i]
      if id.len > 0 and id == ultimo:
        result = rvMesmaChamada
      else:
        chamadaReservada = true
        guardarIdChamada(id)
        result = rvOk
    else:
      var atual = ""
      for i in 0 ..< chamadaIdTam: atual.add chamadaIdBuf[i]
      result = if id.len > 0 and atual == id: rvMesmaChamada else: rvOcupado
  finally:
    release(lockFilas)

proc revelarIdChamada(id: string) =
  acquire(lockFilas)
  try:
    if chamadaReservada: guardarIdChamada(id)
  finally:
    release(lockFilas)

proc liberarChamada() =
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

proc tratarLigacaoRecebida(j: JsonNode) =
  ## Webhook "incomingcall": a janela já começa a tocar daqui, sem esperar o laço do WPP (que pode estar ocupado).
  var ev: EventoChamada
  if not eventoDoWebhook(j, ev): return
  case reservarChamada(ev.id)
  of rvMesmaChamada: return
  of rvOcupado:
    if recusarNovaEntrada(true): enviarComando(CMD_CHAMADA_RECUSAR_OUTRA, ev.id)   # não há ligação em espera
    return
  of rvOk: discard
  enviarEventoChamada(ev)
  enviarComando(CMD_CHAMADA_ENTRADA, codificar(ev))
