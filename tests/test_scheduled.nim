## Mensagens agendadas: gravar, listar em ordem, pegar só as vencidas, cancelar; e a leitura da hora digitada.
import std/[unittest, os, times]
import database, schedule_dialog, wppapi, protobuf_mini, message_status

suite "agendadas":
  test "banco: grava, lista em ordem, vencidas e cancelar":
    let dirTmp = getTempDir() / "litezapp_test_agendadas_db"
    if dirExists(dirTmp): removeDir(dirTmp)
    createDir(dirTmp)
    let oldLocal = getEnv("LOCALAPPDATA")
    putEnv("LOCALAPPDATA", dirTmp)
    fecharBanco()
    try:
      check abrirBanco() == ""
      registrarAgendada(Agendada(chatId: "b@c.us", nome: "Bruno", texto: "depois", quando: 3000, msgId: "M1", rkid: "R1"))
      registrarAgendada(Agendada(chatId: "a@c.us", nome: "Ana", texto: "antes", quando: 1000, grupo: true))
      registrarAgendada(Agendada(chatId: "", texto: "sem conversa", quando: 10))   # ignorada
      let todas = carregarAgendadas()
      check todas.len == 2
      check todas[0].texto == "antes"
      check todas[0].grupo
      check todas[1].nome == "Bruno"
      check todas[1].msgId == "M1" and todas[1].rkid == "R1"   # agendada no servidor do WhatsApp
      check todas[0].rkid == ""
      anotarAckAgendada(@["M1"], ACK_LIDA)       # recibo antes de ela entrar na conversa: só avança
      anotarAckAgendada(@["M1", "outra"], ACK_ENTREGUE)
      check carregarAgendadas()[1].ack == ACK_LIDA
      check carregarAgendadas()[0].ack == 0
      anotarAckAgendada(@["M1"], ACK_FALHA)      # recusada pelo WhatsApp: recibo atrasado não apaga a recusa
      anotarAckAgendada(@["M1"], ACK_ENTREGUE)
      check carregarAgendadas()[1].ack == ACK_FALHA
      let vencidas = carregarAgendadas(2000)
      check vencidas.len == 1
      check vencidas[0].chatId == "a@c.us"
      removerAgendada(vencidas[0].id)
      check carregarAgendadas().len == 1
      fecharBanco()
      check abrirBancoLeitura()            # a lista da tela lê pela conexão somente leitura
      check carregarAgendadas().len == 1
      check temAgendadas()                 # com pendente, a opção aparece no menu Anexar
      fecharBanco()
      check abrirBanco() == ""
      removerAgendada(carregarAgendadas()[0].id)
      fecharBanco()
      check not temAgendadas()             # sem nenhuma, some
    finally:
      fecharBanco()
      putEnv("LOCALAPPDATA", oldLocal)
      try: removeDir(dirTmp)
      except CatchableError: discard

  test "prazo do servidor do WhatsApp: de 10 minutos a 14 dias":
    check not agendaCabeNoServidor(1000 + 599, 1000)
    check agendaCabeNoServidor(1000 + 600, 1000)
    check agendaCabeNoServidor(1000 + 14 * 86400, 1000)
    check not agendaCabeNoServidor(1000 + 14 * 86400 + 1, 1000)

  test "hora sugerida sempre cabe no servidor e é hora cheia":
    for minuto in 0 ..< 24 * 60:
      let agora = dateTime(2026, mDec, 16, minuto div 60, minuto mod 60, 30, 0, local())
      let s = horaSugerida(agora)
      check s.minute == 0 and agendaCabeNoServidor(s.toTime.toUnix, agora.toTime.toUnix)
    check horaSugerida(dateTime(2026, mDec, 16, 18, 6, 0, 0, local())).hour == 19
    check horaSugerida(dateTime(2026, mDec, 16, 18, 55, 0, 0, local())).hour == 20
    check horaSugerida(dateTime(2026, mDec, 16, 23, 10, 0, 0, local())).monthday == 17

  test "aviso do servidor: enviada ou recusada":
    check decodificarAvisoAgendada("\x0a\x03R1\x1f") == ("R1", "")
    check decodificarAvisoAgendada("\x0a\x0aR1\x1fstatus X") .rkid == "R1"
    check decodificarAvisoAgendada("\x0a\x0bR1\x1fstatus X") == ("R1", "status X")
    check decodificarAvisoAgendada("") == ("", "")

  test "recebida: junta a mensagem e a chave em qualquer ordem":
    let dirTmp = getTempDir() / "litezapp_test_agendadas_recebidas_db"
    if dirExists(dirTmp): removeDir(dirTmp)
    createDir(dirTmp)
    let oldLocal = getEnv("LOCALAPPDATA")
    putEnv("LOCALAPPDATA", dirTmp)
    fecharBanco()
    try:
      check abrirBanco() == ""
      check guardarAgendadaRecebida(AgendadaRecebida(rkid: "R1", eventoB64: "ZXY=")).chave == ""
      fecharBanco()                        # fechar e abrir o LiteZapp não perde o que chegou
      check abrirBanco() == ""
      let a = guardarAgendadaRecebida(AgendadaRecebida(rkid: "R1", chave: "Y2g=", quando: 50))
      check a.eventoB64 == "ZXY=" and a.chave == "Y2g=" and a.quando == 50
      discard guardarAgendadaRecebida(AgendadaRecebida(rkid: "R2", chave: "Y2g=", quando: 60))
      let b = guardarAgendadaRecebida(AgendadaRecebida(rkid: "R2", eventoB64: "ZXY="))
      check b.eventoB64 == "ZXY=" and b.chave == "Y2g=" and b.quando == 60
      removerAgendadaRecebida("R1")
      check guardarAgendadaRecebida(AgendadaRecebida(rkid: "R1")).eventoB64 == ""
    finally:
      fecharBanco()
      putEnv("LOCALAPPDATA", oldLocal)
      try: removeDir(dirTmp)
      except CatchableError: discard

  test "recebida: mensagem trancada e aviso da chave":
    let m = decodificarE2EMessage("\xc2\x07\x04\x22\x02R1")   # campo 120, com o id da chave (4)
    check m.kind == "agendada" and m.targetId == "R1"
    check decodificarAgendadaRevelada("\x0a\x09R1\x1fAQID\x1f7") == ("R1", "AQID", 7'i64)
    check decodificarAgendadaRevelada("\x0a\x02R1") == ("", "", 0'i64)

  test "hora digitada":
    var h, m: int
    check lerHora("14:30", h, m) and h == 14 and m == 30
    check lerHora("9h05", h, m) and h == 9 and m == 5
    check lerHora("1430", h, m) and h == 14 and m == 30
    check lerHora("7", h, m) and h == 7 and m == 0
    check lerHora("14h", h, m) and h == 14 and m == 0
    check not lerHora("25:00", h, m)
    check not lerHora("10:75", h, m)
    check not lerHora("abc", h, m)
    check not lerHora("", h, m)
