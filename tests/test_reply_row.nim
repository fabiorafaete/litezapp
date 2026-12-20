## Linha da mensagem com menção e resposta: padrão do WhatsApp, sem símbolos que o leitor de tela fala.
import std/[unittest, tables, sets, strutils]
import mentions

let eu = toHashSet(["5593000000000@c.us"])
var mapa = initTable[string, string]()
mapa["5511999990000@c.us"] = "Maria"

proc linha(quem, texto: string, euMesmo = false, menc: openArray[string] = [],
           citAutor = "", citTexto = "", citTipo = "", citEu = false, voz = false): string =
  formatarTextoMsgComContexto("", quem, texto, euMesmo, menc, citAutor, citTexto, citTipo, citEu,
                              voz, "", mapa, eu)

suite "linha com menção e resposta":
  test "menção":
    check linha("João", "oi @5511999990000 tudo bem?", menc = ["5511999990000@c.us"]) ==
      "João mencionou Maria: oi Maria tudo bem?"
  test "resposta":
    check linha("João", "concordo", citAutor = "Maria", citTexto = "vamos amanhã às 10?", citTipo = "chat") ==
      "João respondeu a Maria: concordo. Mensagem respondida: vamos amanhã às 10?"
  test "menção e resposta, corpo com pontuação":
    check linha("João", "sim, @5511999990000!", menc = ["5511999990000@c.us"], citAutor = "Maria",
                citTexto = "tudo certo", citTipo = "chat") ==
      "João mencionou Maria, e respondeu a Maria: sim, Maria! Mensagem respondida: tudo certo"
  test "resposta a áudio sem texto citado":
    check linha("Você", "ok", euMesmo = true, citTipo = "ptt", citEu = true) ==
      "Você respondeu a você: ok. Mensagem respondida: Mensagem de voz"
  test "resposta a status":
    check linha("João", "valeu", citTexto = "foto legal", citTipo = "status", citEu = true) ==
      "João respondeu ao seu status: valeu. Status: foto legal"
  test "resposta sem corpo":
    check linha("João", "", citTipo = "chat") == "João respondeu a contato. Mensagem respondida: Mensagem"
  test "trecho longo cortado na palavra, sem reticências":
    let l = linha("João", "sim", citAutor = "Maria", citTipo = "chat",
                  citTexto = "esta é uma mensagem bem comprida que passa do limite de caracteres da prévia")
    check l.startsWith("João respondeu a Maria: sim. Mensagem respondida: esta é uma mensagem")
    check not l.endsWith(" ") and "..." notin l
  test "nenhum símbolo falado pelo leitor":
    for l in [linha("João", "a", citAutor = "Maria", citTexto = "b", citTipo = "chat"),
              linha("João", "a", citTexto = "b", citTipo = "status_reacao")]:
      for simb in ["'", "—", "–", "[", "]", "\""]:
        check simb notin l

suite "número oculto pelo WhatsApp":
  test "detecta e não confunde":
    check ehNumeroOculto("+55∙∙∙∙∙∙∙∙92")
    check ehNumeroOculto("~+1∙∙∙∙∙∙∙∙28")
    check pareceTelefone("+55∙∙∙∙∙∙∙∙∙36")
    check not ehNumeroOculto("+55 11 99999-0000")
    check not ehNumeroOculto("Maria ∙ Silva")
    check not ehNumeroOculto("Isadora 💖")
  test "forma legível":
    check numeroOcultoLegivel("+55∙∙∙∙∙∙∙∙92") == "+55 número oculto, final 92"
    check numeroOcultoLegivel("+1∙∙∙∙∙∙∙∙28") == "+1 número oculto, final 28"
  test "na linha da mensagem":
    check linha("+55∙∙∙∙∙∙∙∙92", "veja isto") == "+55 número oculto, final 92: veja isto"
    check linha("João", "ok", citAutor = "+1∙∙∙∙∙∙∙∙28", citTexto = "oi", citTipo = "chat") ==
      "João respondeu a +1 número oculto, final 28: ok. Mensagem respondida: oi"
    check semNumeroOculto("lista: • item 1 • item 2") == "lista: • item 1 • item 2"
    check "∙" notin semNumeroOculto("+55∙∙∙∙∙∙∙∙92 mencionou +1∙∙∙∙∙∙∙∙28")

suite "lista de mencionados":
  test "como se fala":
    check listaFalada(["Ana"]) == "Ana"
    check listaFalada(["Ana", "Bia"]) == "Ana e Bia"
    check listaFalada(["Ana", "Bia", "Caio"]) == "Ana, Bia e Caio"
    check listaFalada(["Ana", "Bia", "Caio", "Davi"]) == "Ana, Bia, Caio e Davi"
    check listaFalada(["Ana", "Bia", "Caio", "Davi", "Edu"]) == "Ana, Bia, Caio, Davi e mais 1 pessoa"
    check listaFalada(["A", "B", "C", "D", "E", "F", "G"]) == "A, B, C, D e mais 3 pessoas"
  test "na linha, com Você primeiro e resposta":
    var m2 = mapa
    m2["5511888880000@c.us"] = "Bia"
    check formatarTextoMsgComContexto("", "João", "oi", false,
      ["5511999990000@c.us", "5593000000000@c.us", "5511888880000@c.us"], "Caio", "e aí", "chat", false, false, "",
      m2, eu) == "João mencionou Você, Maria e Bia, e respondeu a Caio: oi. Mensagem respondida: e aí"

suite "quem enviou no grupo":
  test "com nome de perfil, só ~Nome (o número só aparece sem perfil)":
    check nomeParaMostrar("+1 206-681-3928 ~Davi") == "~Davi"
    check nomeParaMostrar("+55 93 99209-1234 ~Ana Paula") == "~Ana Paula"
  test "outros nomes ficam como estão":
    check nomeParaMostrar("Maria") == "Maria"
    check nomeParaMostrar("+55 93 99209-1234") == "+55 93 99209-1234"
    check nomeParaMostrar("~Davi") == "~Davi"
    check nomeParaMostrar("Clube ~ da Leitura") == "Clube ~ da Leitura"
