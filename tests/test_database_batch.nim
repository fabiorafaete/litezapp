## Lote de gravações (mensagens acumuladas ao reabrir o app): tudo numa transação, sem perder a proteção de cada parte.
import std/[unittest, os, times]
import database, app_data

proc msg(id: string, t: int64): MsgInfo =
  MsgInfo(id: id, remetente: "+55 11 90000-0001 ~Ana", texto: "oi " & id, hora: "10:00", t: t, ack: -1, tipo: "chat")

suite "lote do banco":
  let dirTmp = getTempDir() / "litezapp_lote_" & $getCurrentProcessId()
  createDir(dirTmp)
  let antes = getEnv("LOCALAPPDATA")
  putEnv("LOCALAPPDATA", dirTmp)
  check abrirBanco() == ""

  test "as gravações do lote ficam depois de fechar":
    abrirLoteBanco()
    check loteBancoAberto()
    for i in 1 .. 5: gravarMsgsAlteradas("c1@c.us", @[msg("a" & $i, i)])
    fecharLoteBanco()
    check not loteBancoAberto()
    check contarMsgsChat("c1@c.us") == 5
    expect IOError: execSql("COMMIT")      # não sobrou transação aberta

  test "falha numa parte desfaz só essa parte":
    abrirLoteBanco()
    gravarMsgsAlteradas("c2@c.us", @[msg("b1", 1)])
    expect ValueError:
      emTransacao:
        execSql("DELETE FROM mensagens")
        raise newException(ValueError, "falha no meio")
    gravarMsgsAlteradas("c2@c.us", @[msg("b2", 2)])
    fecharLoteBanco()
    check contarMsgsChat("c1@c.us") == 5
    check contarMsgsChat("c2@c.us") == 2

  test "abrir duas vezes e fechar sem lote não fazem mal":
    abrirLoteBanco()
    abrirLoteBanco()
    gravarMsgsAlteradas("c3@c.us", @[msg("d1", 1)])
    fecharLoteBanco()
    fecharLoteBanco()
    check contarMsgsChat("c3@c.us") == 1

  test "sem lote, a transação comum continua igual":
    expect ValueError:
      emTransacao:
        execSql("DELETE FROM mensagens")
        raise newException(ValueError, "falha")
    check contarMsgsChat("c1@c.us") == 5

  test "fechar o banco grava o lote que estava aberto":
    abrirLoteBanco()
    gravarMsgsAlteradas("c4@c.us", @[msg("e1", 1)])
    fecharBanco()
    check abrirBanco() == ""
    check contarMsgsChat("c4@c.us") == 1

  test "regravar uma mensagem preserva a transcrição e o perfil já salvos":
    var m = msg("f1", 1)
    m.transcricao = "bom dia"
    gravarMsgsAlteradas("c5@c.us", @[m])
    m.transcricao = ""
    m.remetente = "+55 11 90000-0001"
    m.ack = 3
    gravarMsgsAlteradas("c5@c.us", @[m])
    let salvas = carregarMsgs("c5@c.us")
    check salvas.len == 1
    check salvas[0].transcricao == "bom dia"
    check salvas[0].remetente == "+55 11 90000-0001 ~Ana"
    check salvas[0].ack == 3

  when defined(medir):
    test "medir":
      var muitas: seq[MsgInfo]
      for i in 0 ..< 20000: muitas.add msg("g" & $i, i)
      for c in 0 ..< 5:
        for m in muitas.mitems: m.id = $c & m.id
        gravarMsgsAlteradas("m" & $c & "@g.us", muitas)
      for lote in [false, true, false, true]:
        let t0 = epochTime()
        for i in 0 ..< 1000:
          if lote and i mod 20 == 0:
            fecharLoteBanco()
            abrirLoteBanco()
          let id = "m" & $lote & $i & $t0
          gravarMsgsAlteradas("m" & $(i mod 5) & "@g.us", @[msg(id, i)])
          registrarMidiaProtos(@[RegMidiaProto(msgId: id, chatId: "x@g.us", mime: "", proto: "0123456789")])
        fecharLoteBanco()
        echo "lote=", lote, " 1000 msgs em ", epochTime() - t0, " s"

  fecharBanco()
  putEnv("LOCALAPPDATA", antes)
  removeDir(dirTmp)
