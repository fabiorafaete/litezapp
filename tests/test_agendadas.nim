## Mensagens agendadas: gravar, listar em ordem, pegar só as vencidas, cancelar; e a leitura da hora digitada.
import std/[unittest, os]
import dados, banco, agendar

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
      let vencidas = carregarAgendadas(2000)
      check vencidas.len == 1
      check vencidas[0].chatId == "a@c.us"
      removerAgendada(vencidas[0].id)
      check carregarAgendadas().len == 1
      fecharBanco()
      check abrirBancoLeitura()            # a lista da tela lê pela conexão somente leitura
      check carregarAgendadas().len == 1
    finally:
      fecharBanco()
      putEnv("LOCALAPPDATA", oldLocal)
      try: removeDir(dirTmp)
      except CatchableError: discard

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
