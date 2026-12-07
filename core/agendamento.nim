## Mensagens agendadas: o texto sai sozinho no dia e hora escolhidos (enquanto o LiteZapp estiver aberto;
## se estiver fechado na hora, sai assim que abrir, com aviso de atraso).
## Ficam em agendadas.dat, cifradas pelo DPAPI (só a mesma conta do Windows abre), como as chaves de API.
## Só regras e arquivo: quem mostra é ui/agendadas.nim e quem envia é o main (CMD_ENVIAR).
import std/[json, os, strutils, times, algorithm, sequtils]
import dados, cripto, registro

type
  Agendada* = object
    id*, chatId*, nome*, texto*: string
    grupo*: bool
    quando*: int64           ## segundos Unix

var
  caminhoAgendadasPersonalizado*: string = ""   ## usado por testes automatizados
  protegerAgendadas*: bool = true               ## testes desligam o DPAPI

const DIAS_SEMANA = ["segunda-feira", "terça-feira", "quarta-feira", "quinta-feira", "sexta-feira",
                     "sábado", "domingo"]

proc arquivoAgendadas(): string =
  if caminhoAgendadasPersonalizado.len > 0: return caminhoAgendadasPersonalizado
  dirDados() / "agendadas.dat"

proc carregarAgendadas*(): seq[Agendada] =
  ## Em ordem de horário (a próxima primeiro).
  let arq = arquivoAgendadas()
  if not fileExists(arq): return
  try:
    var bruto = readFile(arq)
    if protegerAgendadas: bruto = abrirTextoProtegido(parseHexStr(bruto.strip()))
    for j in parseJson(bruto).getElems:
      result.add Agendada(id: j{"id"}.getStr, chatId: j{"chatId"}.getStr, nome: j{"nome"}.getStr,
                          texto: j{"texto"}.getStr, grupo: j{"grupo"}.getBool, quando: j{"quando"}.getBiggestInt)
  except CatchableError:
    escreverLog("AGENDADAS: não foi possível ler as mensagens agendadas")
  result.sort(proc (a, b: Agendada): int = cmp(a.quando, b.quando))

proc salvarAgendadas*(lista: seq[Agendada]): bool =
  var arr = newJArray()
  for a in lista:
    arr.add(%* {"id": a.id, "chatId": a.chatId, "nome": a.nome, "texto": a.texto,
                 "grupo": a.grupo, "quando": a.quando})
  try:
    let arq = arquivoAgendadas()
    if lista.len == 0:
      if fileExists(arq): removeFile(arq)
      return true
    let tmp = arq & ".tmp"
    writeFile(tmp, if protegerAgendadas: toHex(protegerTexto($arr)) else: $arr)
    moveFile(tmp, arq)
    true
  except CatchableError:
    escreverLog("AGENDADAS: não foi possível salvar as mensagens agendadas")
    false

proc agendarMensagem*(chatId, nome: string, grupo: bool, texto: string, quando: int64): bool =
  var l = carregarAgendadas()
  l.add Agendada(id: $(epochTime() * 1000).int64, chatId: chatId, nome: nome, grupo: grupo,
                 texto: texto, quando: quando)
  salvarAgendadas(l)

proc cancelarAgendada*(id: string): bool =
  var l = carregarAgendadas()
  let antes = l.len
  l.keepItIf(it.id != id)
  l.len < antes and salvarAgendadas(l)

proc tirarVencidas*(agora: int64): seq[Agendada] =
  ## Devolve as que já chegaram na hora e as tira do arquivo (cada uma sai uma vez só).
  var l = carregarAgendadas()
  var ficam: seq[Agendada]
  for a in l:
    if a.quando <= agora: result.add a else: ficam.add a
  if result.len > 0: discard salvarAgendadas(ficam)

# ---------------------------------------------------------------------------------------------
# Data e hora digitadas
# ---------------------------------------------------------------------------------------------

proc lerHora(s: string, h, mi: var int): bool =
  ## "15:30", "15h30", "15h", "15", "8:05".
  var t = s.strip().toLowerAscii().replace(" ", "")
  if t.endsWith("h"): t = t[0 ..< ^1]
  let p = t.split({':', 'h', '.'})
  if p.len notin 1 .. 2: return false
  try:
    h = parseInt(p[0])
    mi = if p.len == 2 and p[1].len > 0: parseInt(p[1]) else: 0
  except ValueError: return false
  h in 0 .. 23 and mi in 0 .. 59

proc lerData(s: string, agora: DateTime, d, m, a: var int): bool =
  ## "hoje", "amanhã", "06/12/2026", "6/12" (este ano), "06-12-26".
  let t = s.strip().toLowerAscii()
  if t == "hoje" or t.len == 0:
    d = agora.monthday; m = ord(agora.month); a = agora.year
    return true
  if t in ["amanhã", "amanha"]:
    let am = agora + 1.days
    d = am.monthday; m = ord(am.month); a = am.year
    return true
  let p = t.split({'/', '-', '.'})
  if p.len notin 2 .. 3: return false
  try:
    d = parseInt(p[0])
    m = parseInt(p[1])
    a = if p.len == 3: parseInt(p[2]) else: agora.year
  except ValueError: return false
  if a < 100: a += 2000
  if m notin 1 .. 12 or a notin 2000 .. 2100: return false
  d in 1 .. getDaysInMonth(Month(m), a)

proc lerDataHora*(data, hora: string, agora: int64, quando: var int64, erro: var string): bool =
  ## Horário local do Windows. Precisa ser no futuro (pelo menos 1 minuto à frente).
  let ag = fromUnix(agora).local
  var d, m, a, h, mi: int
  if not lerData(data, ag, d, m, a):
    erro = "Data inválida. Use dia/mês/ano, por exemplo 25/12/2026, ou escreva hoje ou amanhã."
    return false
  if not lerHora(hora, h, mi):
    erro = "Hora inválida. Use horas e minutos, por exemplo 15:30."
    return false
  let alvo = dateTime(a, Month(m), MonthdayRange(d), HourRange(h), MinuteRange(mi), 0, 0, local())
  let q = alvo.toTime.toUnix
  if q < agora + 60:
    erro = "Esse horário já passou. Escolha um horário pelo menos 1 minuto à frente."
    return false
  quando = q
  true

proc textoQuando*(quando, agora: int64): string =
  ## "hoje às 15:30", "amanhã às 08:00", "sábado, 13/12 às 15:30", "25/12/2027 às 10:00".
  let q = fromUnix(quando).local
  let ag = fromUnix(agora).local
  let hora = q.format("HH:mm")
  let hoje = dateTime(ag.year, ag.month, ag.monthday, 0, 0, 0, 0, local())
  let dias = int((dateTime(q.year, q.month, q.monthday, 0, 0, 0, 0, local()) - hoje).inHours div 24)
  if dias == 0: "hoje às " & hora
  elif dias == 1: "amanhã às " & hora
  elif dias in 2 .. 6: DIAS_SEMANA[ord(q.weekday)] & ", " & q.format("dd/MM") & " às " & hora
  elif q.year == ag.year: q.format("dd/MM") & " às " & hora
  else: q.format("dd/MM/yyyy") & " às " & hora

proc sugestaoInicial*(agora: int64): tuple[data, hora: string] =
  ## Para preencher a janela: daqui a 1 hora, arredondado para a próxima meia hora.
  var t = fromUnix(agora + 3600).local
  let resto = t.minute mod 30
  if resto != 0: t = t + (30 - resto).minutes
  (t.format("dd/MM/yyyy"), t.format("HH:mm"))
