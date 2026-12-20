## Fila simples (1 produtor na thread de atualização, 1 consumidor na thread da GUI) para levar
## fase + percentual até a janela, sem acoplar este módulo à fila do wppapi (core/wpp_queues.inc).
## Mesmo padrão de lock de utils/app_log.nim.
import std/[locks, os, strutils]
import winim/lean

const
  WM_LZ_ATUALIZACAO* = WM_APP + 70
  ARQ_INTERVALO_FALA = "atualizacao_intervalo_fala.txt"   ## "5", "10", "25" ou "extremos"; padrão 10

type
  ItemProgresso = object
    falar: bool
    texto: string

var
  lockFila: Lock
  fila: array[64, ItemProgresso]
  filaIni, filaCnt: int
  hwndDestino: HWND = 0

initLock(lockFila)

proc definirJanelaProgresso*(h: HWND) =
  hwndDestino = h

proc intervaloFalaConfigurado*(): int =
  ## 5, 10, 25 ou 0 (= só início e fim). Guardado num arquivo simples na pasta do app,
  ## mesmo padrão de flags já usado em main.nim (acceptanceFile()).
  try:
    let v = readFile(getAppDir() / ARQ_INTERVALO_FALA).strip()
    case v
    of "5": return 5
    of "10": return 10
    of "25": return 25
    of "extremos": return 0
    else: return 10
  except Exception:
    return 10

proc definirIntervaloFala*(valor: string) =
  try: writeFile(getAppDir() / ARQ_INTERVALO_FALA, valor)
  except Exception: discard

proc enviarProgresso*(texto: string, falar: bool) =
  acquire(lockFila)
  try:
    if filaCnt == fila.len:
      filaIni = (filaIni + 1) mod fila.len
      dec filaCnt
    fila[(filaIni + filaCnt) mod fila.len] = ItemProgresso(falar: falar, texto: texto)
    inc filaCnt
  finally:
    release(lockFila)
  if hwndDestino != 0:
    discard PostMessageW(hwndDestino, WM_LZ_ATUALIZACAO, 0, 0)

proc proximoProgresso*(texto: var string, falar: var bool): bool =
  acquire(lockFila)
  try:
    if filaCnt == 0: return false
    let it = fila[filaIni]
    filaIni = (filaIni + 1) mod fila.len
    dec filaCnt
    texto = it.texto
    falar = it.falar
    true
  finally:
    release(lockFila)

type EstadoFase = object
    fase: string
    ultimoPct: int
    ultimaFaixa: int

var estado {.threadvar.}: EstadoFase

proc reportarFase*(fase: string) =
  ## Sem percentual (ex.: "Verificando atualizações", "Instalando"): sempre fala, uma vez por fase.
  if fase == estado.fase: return
  estado = EstadoFase(fase: fase, ultimoPct: -1, ultimaFaixa: -1)
  enviarProgresso(fase, true)

proc reportarPercentual*(fase: string, pct: int, detalhe: string) =
  ## Fala no máximo a cada N% (intervaloFalaConfigurado(); "extremos" = só 0% e 100%).
  let p = clamp(pct, 0, 100)
  if fase != estado.fase:
    estado = EstadoFase(fase: fase, ultimoPct: -1, ultimaFaixa: -1)
  if p == estado.ultimoPct: return
  estado.ultimoPct = p
  let intervalo = intervaloFalaConfigurado()
  var falarAgora: bool
  if intervalo == 0:
    falarAgora = p == 0 or p == 100
  else:
    let faixa = p div intervalo
    falarAgora = faixa != estado.ultimaFaixa
    if falarAgora: estado.ultimaFaixa = faixa
  let texto = fase & ": " & $p & "%" & (if detalhe.len > 0: " (" & detalhe & ")" else: "")
  enviarProgresso(texto, falarAgora)
