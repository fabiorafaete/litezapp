## transfer_progress.nim - Regra do progresso de envio/download de mídia: texto na tela e tempo restante.
## Módulo puro (sem eventos, sem threads): quem controla estado e travas é o wppapi.nim.

import i18n

const
  EST_MAX_AMOSTRAS = 48
  EST_JANELA_SEG = 15.0        ## só as leituras dos últimos 15 s entram no ritmo
  EST_MIN_JANELA_SEG = 3.0     ## ritmo só vale com pelo menos 3 s de leituras
  EST_MIN_ENVIO_SEG = 4.0      ## nada de tempo restante nos primeiros 4 s
  EST_MIN_PCT = 3.0
  ETA_PASSO_SEG = 5            ## o tempo restante muda de 5 em 5 segundos

type
  Estimador* = object
    inicio: float
    etaSeg, etaT: float        ## última estimativa de tempo restante e quando foi calculada
    n: int
    t, p: array[EST_MAX_AMOSTRAS, float]

  TransferPhase* = enum tpPreparing, tpSending, tpFinishing   ## an upload never goes back to an earlier one

proc uploadPhase*(done, total: int64): TransferPhase =
  if done <= 0: tpPreparing elif done >= total: tpFinishing else: tpSending

proc iniciarEstimador*(est: var Estimador, agora: float) =
  est = Estimador()
  est.inicio = agora

proc reiniciarAmostras*(est: var Estimador) =
  est.n = 0
  est.etaT = 0.0

proc registrarAmostra*(est: var Estimador, pf, agora: float) =
  ## Guarda (hora, %) e descarta as leituras que saíram da janela.
  var corte = 0
  while corte < est.n and agora - est.t[corte] > EST_JANELA_SEG: inc corte
  if corte == 0 and est.n == EST_MAX_AMOSTRAS: corte = 1
  if corte > 0:
    for i in corte ..< est.n:
      est.t[i - corte] = est.t[i]
      est.p[i - corte] = est.p[i]
    est.n -= corte
  est.t[est.n] = agora
  est.p[est.n] = pf
  inc est.n

proc estimarEta*(est: var Estimador, pf, agora: float): float =
  ## Segundos que faltam (-1 = ainda sem estimativa). Sem ritmo novo, segue da última estimativa
  ## descontando o tempo que passou.
  if est.n >= 2:
    let dt = est.t[est.n - 1] - est.t[0]
    let dp = est.p[est.n - 1] - est.p[0]
    if pf >= EST_MIN_PCT and agora - est.inicio >= EST_MIN_ENVIO_SEG and dt >= EST_MIN_JANELA_SEG and dp > 0.0:
      est.etaSeg = (100.0 - pf) * dt / dp
      est.etaT = agora
      return est.etaSeg
  if est.etaT > 0.0: max(0.0, est.etaSeg - (agora - est.etaT)) else: -1.0

proc etaArredondado*(seg: float): int =
  ## Tempo restante em segundos, múltiplo de 5 e no mínimo 5 (-1 = sem estimativa).
  if seg < 0.0: return -1
  max(ETA_PASSO_SEG, (int(seg) + ETA_PASSO_SEG div 2) div ETA_PASSO_SEG * ETA_PASSO_SEG)

proc unidade(n: int, singular, plural: string): string =
  $n & " " & (if n == 1: singular else: plural)

proc textoEta*(seg: float): string =
  ## "faltam 25 segundos", "falta 1 minuto e 20 segundos", "faltam 2 horas, 5 minutos e 10 segundos".
  let s = etaArredondado(seg)
  if s < 0: return ""
  let h = s div 3600
  let m = (s mod 3600) div 60
  let sec = s mod 60
  var partes: seq[string]
  if h > 0: partes.add unidade(h, t("hora", "hour", "hora"), t("horas", "hours", "horas"))
  if m > 0: partes.add unidade(m, t("minuto", "minute", "minuto"), t("minutos", "minutes", "minutos"))
  if sec > 0: partes.add unidade(sec, t("segundo", "second", "segundo"), t("segundos", "seconds", "segundos"))
  let primeiro = if h > 0: h elif m > 0: m else: sec
  result = if primeiro == 1: t("falta ", "", "falta ") else: t("faltam ", "", "faltan ")
  let e = t(" e ", " and ", " y ")
  case partes.len
  of 1: result.add partes[0]
  of 2: result.add partes[0] & e & partes[1]
  else: result.add partes[0] & ", " & partes[1] & e & partes[2]
  result.add t("", " left", "")

proc textoMB(b: int64): string =
  if b < 1024 * 1024: return $max(1'i64, (b + 512) div 1024) & " KB"
  let dec = (b * 10 + 512 * 1024) div (1024 * 1024)
  $(dec div 10) & t(",", ".", ",") & $(dec mod 10) & " MB"

proc textoProgresso*(baixando: bool, pct: int, eta: string, feito: int64 = -1, total: int64 = 0): string =
  ## "Baixando: 45% (12,4 MB de 27,5 MB), faltam 10 segundos" (English: "Downloading: 45% (12.4 MB of 27.5 MB), 10 seconds left") — o mesmo texto no envio e no download.
  result = (if baixando: t("Baixando: ", "Downloading: ", "Descargando: ") else: t("Enviando: ", "Sending: ", "Enviando: ")) & $max(0, min(100, pct)) & "%"
  if feito >= 0 and total > 0:
    result.add " (" & textoMB(min(feito, total)) & t(" de ", " of ", " de ") & textoMB(total) & ")"
  else: result.add t(" concluído", " complete", " completado")
  if eta.len > 0: result.add ", " & eta
