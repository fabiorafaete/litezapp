# LiteZapp — Leitura da fila de comandos e controle de início/fim do thread do Neonize.
# Parte do wppapi.nim: é incluído por ele (include) e não compila sozinho. A ordem dos includes importa.

proc haComandoPendente(): bool =
  acquire(lockFilas)
  try:
    result = filaCmd.cnt > 0
  finally:
    release(lockFilas)

proc proximoComando(kind: var int, s: var string): bool =
  acquire(lockFilas)
  try:
    result = tirar(filaCmd, kind, s)
  finally:
    release(lockFilas)

var
  wppIniciado = false
  wppEncerrado = false

proc marcarWppIniciado() =
  acquire(lockFilas)
  try: wppIniciado = true
  finally: release(lockFilas)

proc marcarWppEncerrado() =
  acquire(lockFilas)
  try: wppEncerrado = true
  finally: release(lockFilas)

proc whatsAppThreadEnded*(): bool =
  ## The database did not open, for example: no command is answered any more.
  acquire(lockFilas)
  try: result = wppEncerrado
  finally: release(lockFilas)

proc aguardarEncerramentoWpp*(segundos: float) =
  let limite = epochTime() + segundos
  while epochTime() < limite:
    var iniciado, encerrado: bool
    acquire(lockFilas)
    iniciado = wppIniciado
    encerrado = wppEncerrado
    release(lockFilas)
    if (not iniciado) or encerrado: return
    sleep(50)
