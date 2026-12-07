## Mensagens agendadas: data/hora digitadas, texto falado e arquivo.
import std/[unittest, os, times]
import agendamento

proc unix(a, m, d, h, mi: int): int64 =
  dateTime(a, Month(m), MonthdayRange(d), HourRange(h), MinuteRange(mi), 0, 0, local()).toTime.toUnix

suite "agendamento":
  let agora = unix(2026, 12, 6, 10, 0)   # domingo, 06/12/2026 10:00

  test "data e hora válidas":
    var q: int64
    var erro = ""
    check lerDataHora("06/12/2026", "15:30", agora, q, erro)
    check q == unix(2026, 12, 6, 15, 30)
    check lerDataHora("hoje", "15h", agora, q, erro)
    check q == unix(2026, 12, 6, 15, 0)
    check lerDataHora("amanhã", "8:05", agora, q, erro)
    check q == unix(2026, 12, 7, 8, 5)
    check lerDataHora("25/12", "20h30", agora, q, erro)
    check q == unix(2026, 12, 25, 20, 30)
    check lerDataHora("01-01-27", "00:00", agora, q, erro)
    check q == unix(2027, 1, 1, 0, 0)

  test "inválidas e no passado":
    var q: int64
    var erro = ""
    check not lerDataHora("31/02/2027", "10:00", agora, q, erro)
    check not lerDataHora("hoje", "25:00", agora, q, erro)
    check not lerDataHora("hoje", "abc", agora, q, erro)
    check not lerDataHora("hoje", "09:00", agora, q, erro)
    check erro.len > 0
    check not lerDataHora("hoje", "10:00", agora, q, erro)   # agora mesmo: precisa de 1 minuto

  test "texto do horário":
    check textoQuando(unix(2026, 12, 6, 15, 30), agora) == "hoje às 15:30"
    check textoQuando(unix(2026, 12, 7, 8, 0), agora) == "amanhã às 08:00"
    check textoQuando(unix(2026, 12, 12, 9, 0), agora) == "sábado, 12/12 às 09:00"
    check textoQuando(unix(2026, 12, 25, 20, 0), agora) == "25/12 às 20:00"
    check textoQuando(unix(2027, 1, 1, 0, 0), agora) == "01/01/2027 às 00:00"

  test "sugestão inicial: daqui a 1 hora, na meia hora":
    check sugestaoInicial(unix(2026, 12, 6, 10, 10)) == ("06/12/2026", "11:30")
    check sugestaoInicial(unix(2026, 12, 6, 23, 40)) == ("07/12/2026", "01:00")

  test "agendar, listar em ordem, cancelar e tirar vencidas":
    caminhoAgendadasPersonalizado = getTempDir() / "lz_test_agendadas.dat"
    protegerAgendadas = false
    if fileExists(caminhoAgendadasPersonalizado): removeFile(caminhoAgendadasPersonalizado)
    check agendarMensagem("1@c.us", "Ana", false, "depois", agora + 7200)
    check agendarMensagem("2@g.us", "Família", true, "antes", agora + 600)
    var l = carregarAgendadas()
    check l.len == 2
    check l[0].texto == "antes" and l[0].grupo
    check cancelarAgendada(l[1].id)
    check carregarAgendadas().len == 1
    check tirarVencidas(agora).len == 0
    let v = tirarVencidas(agora + 601)
    check v.len == 1 and v[0].nome == "Família"
    check carregarAgendadas().len == 0
    check tirarVencidas(agora + 99999).len == 0
