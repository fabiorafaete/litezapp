## Dados da conversa: em que aba cada mensagem entra, texto das linhas, aba Geral, participantes e o patch do
## servidor igual ao espelho em wppconnect-server/src/lzDados.ts.
import std/[unittest, os, strutils, json, tables]
import dados, dadosregras, patchdados

proc msg(id, tipo, texto: string, t: int64 = 1731422400, eu = false, remetente = "Ana",
         audio = false, duracao = 0): tuple[m: MsgInfo, arquivo: string] =
  (MsgInfo(id: id, tipo: tipo, texto: texto, t: t, euMesmo: eu, remetente: remetente, ehAudio: audio,
           duracao: duracao), "")

suite "dados da conversa":
  test "cada mensagem vai para a aba certa":
    let itens = itensDasMensagens(@[
      msg("1", "image", "Imagem: praia"),
      msg("2", "ptt", "Mensagem de voz", audio = true, duracao = 65),
      msg("3", "document", "Documento relatorio.pdf (2,4 MB)"),
      msg("4", "chat", "olha isso https://exemplo.com.br/pagina"),
      msg("5", "document", "Áudio", audio = true),
      msg("6", "revoked", "Mensagem apagada"),
      msg("7", "sticker", "Figurinha")])
    check itens[adMidia].len == 1
    check itens[adAudios].len == 2
    check itens[adDocumentos].len == 1
    check itens[adLinks].len == 1
    check itens[adLinks][0].url == "https://exemplo.com.br/pagina"
    check itens[adLinks][0].msgId == "4"
    check "1 minuto e 5 segundos" in itens[adAudios][0].linha or "1 minuto e 5 segundos" in itens[adAudios][1].linha

  test "mais nova primeiro, conteúdo antes do autor e da data":
    let itens = itensDasMensagens(@[msg("a", "image", "Imagem: antiga", t = 1000),
                                    msg("b", "image", "Imagem: nova", t = 2000, eu = true)])
    check itens[adMidia][0].msgId == "b"
    check itens[adMidia][0].linha.startsWith("Imagem: nova, de Você")

  test "abas: participantes só em grupo":
    check adParticipantes notin abasDe(false)
    check adParticipantes in abasDe(true)
    check abasDe(false)[0] == adGeral

  test "data por extenso em português":
    let d = dataExtenso(1731422400, false)
    check " de novembro de 2024" in d

  test "geral do contato com dados do servidor":
    let j = parseJson("""{"ok": true, "id": "5511@c.us", "tipo": "contato",
      "conversa": {"silenciadoAte": -1, "fixada": true, "arquivada": false, "trancada": false, "temporarias": 604800},
      "contato": {"perfil": "Ana P.", "telefone": "5511999990000", "recado": "Disponível", "comercial": false,
                  "bloqueado": false, "usuario": "", "gruposEmComum": ["Família", "Trabalho"]}}""")
    var cont: array[adMidia .. adLinks, int]
    cont[adMidia] = 3
    let linhas = block:
      var r: seq[string]
      for it in itensGerais(j, "Ana", "", false, cont, 2): r.add it.linha
      r
    check "Nome: Ana" in linhas
    check "Telefone: 5511999990000" in linhas
    check "Recado: Disponível" in linhas
    check "2 grupos em comum: Família, Trabalho" in linhas
    check "Silenciada para sempre" in linhas
    check "Conversa fixada" in linhas
    check "Mensagens temporárias: 7 dias" in linhas
    check "2 mensagens favoritas" in linhas

  test "geral sem servidor diz que está carregando ou sem conexão":
    var cont: array[adMidia .. adLinks, int]
    var achou = false
    for it in itensGerais(nil, "Ana", "5511", false, cont, 0):
      if it.linha.startsWith("Carregando"): achou = true
    check achou
    achou = false
    for it in itensGerais(parseJson("""{"ok": false, "codigo": "offline"}"""), "Ana", "5511", false, cont, 0):
      if it.linha.startsWith("Sem conexão"): achou = true
    check achou

  test "participantes: você primeiro, depois admins, depois por nome":
    let j = parseJson("""{"ok": true, "grupo": {"euAdmin": true, "participantes": [
      {"id": "1@lid", "numero": "551", "nome": "Zeca", "admin": false, "dono": false, "eu": false},
      {"id": "2@lid", "numero": "552", "nome": "Bia", "admin": true, "dono": true, "eu": false},
      {"id": "3@lid", "numero": "553", "nome": "Eu", "admin": false, "dono": false, "eu": true},
      {"id": "4@lid", "numero": "554", "nome": "Ana", "admin": false, "dono": false, "eu": false}]}}""")
    let ps = itensParticipantes(j)
    check ps.len == 4
    check ps[0].linha == "Você"
    check ps[1].linha == "Bia, 552, criador do grupo"
    check ps[2].linha.startsWith("Ana")
    check ps[3].linha.startsWith("Zeca")

  test "favoritas usam o texto local quando a mensagem já está aqui":
    var locais = initTable[string, MsgInfo]()
    locais["x"] = MsgInfo(id: "x", tipo: "chat", texto: "combinado", t: 1731422400, remetente: "Ana")
    let fs = itensFavoritas(parseJson("""[{"id": "x", "t": 1, "tipo": "chat"},
                                          {"id": "y", "t": 1731422400, "tipo": "image", "texto": "foto", "eu": true}]"""),
                            locais, false)
    check fs.len == 2
    check fs[0].linha.startsWith("combinado, de Ana")
    check fs[1].linha.startsWith("Imagem: foto, de Você")

  test "patch do servidor igual ao espelho e com a marca":
    check MARCA_DADOS in PATCH_DADOS_TS
    for (rota, handler) in ROTAS_DADOS:
      check handler in PATCH_DADOS_CTRL_TS
    check ROTAS_DADOS.len == 2
    let espelho = currentSourcePath().parentDir / ".." / "wppconnect-server" / "src" / "lzDados.ts"
    check readFile(espelho).replace("\r\n", "\n").strip() == PATCH_DADOS_TS.replace("\r\n", "\n").strip()
