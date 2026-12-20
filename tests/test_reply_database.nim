## O id da mensagem respondida (Alt+Shift+Q) fica no banco, e um banco de antes dele abre sem perder mensagens.
import std/[unittest, os]
import app_data, database

suite "id da mensagem respondida no banco":
  test "banco antigo ganha a coluna e guarda o id":
    let dirTmp = getTempDir() / "litezapp_test_citacao_banco"
    if dirExists(dirTmp): removeDir(dirTmp)
    createDir(dirTmp)
    putEnv("LOCALAPPDATA", dirTmp)
    fecharBanco()
    check abrirBanco() == ""
    let chat = "557790000023@c.us"
    gravarMsgsAlteradas(chat, @[MsgInfo(id: "a", t: 1, texto: "antiga")])
    execSql("ALTER TABLE mensagens DROP COLUMN cit_id")     # como era antes desta versão
    fecharBanco()
    check abrirBanco() == ""
    check carregarMsgs(chat).len == 1
    check carregarMsgs(chat)[0].texto == "antiga"
    gravarMsgsAlteradas(chat, @[MsgInfo(id: "b", t: 2, texto: "resposta", citTipo: "chat", citTexto: "antiga", citId: "a")])
    # o histórico do celular manda a mesma mensagem sem o id: o guardado continua
    gravarMsgsAlteradas(chat, @[MsgInfo(id: "b", t: 2, texto: "resposta", citTipo: "chat", citTexto: "antiga")])
    let ms = carregarMsgs(chat)
    check ms.len == 2
    check ms[1].citId == "a"
    fecharBanco()
