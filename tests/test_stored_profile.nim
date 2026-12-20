## O "~perfil" gravado com a mensagem ao vivo não se perde quando o histórico manda a mesma mensagem sem o
## PushName (database.nim: manterPerfil, UPSERT e substituirMsgs).
import std/[unittest, os]
import app_data, database

proc msg(id, rem: string, cit = ""): MsgInfo =
  MsgInfo(id: id, remetente: rem, remJid: "557790000023@c.us", t: 1, texto: "oi",
          citAutor: cit, citTipo: (if cit.len > 0: "chat" else: ""), citJid: (if cit.len > 0: "1@lid" else: ""))

proc remDe(chat, id: string): tuple[rem, cit: string] =
  for m in carregarMsgs(chat):
    if m.id == id: return (m.remetente, m.citAutor)

suite "perfil gravado não some":
  test "regra":
    check manterPerfil("+55 77 9986-5269", "+55 77 9986-5269 ~nay") == "+55 77 9986-5269 ~nay"
    check manterPerfil("+55 77 9986-5269 ~Nay Silva", "+55 77 9986-5269 ~nay") == "+55 77 9986-5269 ~Nay Silva"
    check manterPerfil("Nay Souza", "+55 77 9986-5269 ~nay") == "Nay Souza"         # salvo depois: vale o salvo
    check manterPerfil("", "+55 77 9986-5269 ~nay") == ""
    check manterPerfil("+55 77 9986-526", "+55 77 9986-5269 ~nay") == "+55 77 9986-526"   # outro número

  test "banco: UPSERT do histórico e regravação da conversa":
    let dirTmp = getTempDir() / "litezapp_test_perfilgravado"
    if dirExists(dirTmp): removeDir(dirTmp)
    createDir(dirTmp)
    putEnv("LOCALAPPDATA", dirTmp)
    fecharBanco()
    check abrirBanco() == ""
    let chat = "557790000023@c.us"
    # ao vivo, com PushName
    gravarMsgsAlteradas(chat, @[msg("a", "+55 77 9986-5269 ~nay", "~Renata +55 93 9100-3265"),
                                msg("b", "+55 77 9986-5269 ~nay")])
    # histórico manda as mesmas sem PushName
    gravarLoteUpsert(@[LoteChat(chatId: chat, ultimoT: 1,
                                msgs: @[msg("a", "+55 77 9986-5269", "+55 93 9100-3265")])])
    check remDe(chat, "a") == ("+55 77 9986-5269 ~nay", "~Renata +55 93 9100-3265")
    # a conversa inteira é regravada a partir de uma cópia sem PushName
    substituirMsgs(chat, @[msg("a", "+55 77 9986-5269"), msg("b", "+55 77 9986-5269")])
    check remDe(chat, "b").rem == "+55 77 9986-5269 ~nay"
    # contato salvo depois: o nome salvo substitui
    gravarLoteUpsert(@[LoteChat(chatId: chat, ultimoT: 1, msgs: @[msg("b", "Nay Souza")])])
    check remDe(chat, "b").rem == "Nay Souza"
    check perfisGravadosBanco().len >= 1
    fecharBanco()
    removeDir(dirTmp)
