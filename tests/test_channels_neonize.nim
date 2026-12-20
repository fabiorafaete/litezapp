## Canais pelo Neonize: leitura das respostas GetSubscribedNewsletters e GetNewsletterMessages (Neonize.proto).
import std/unittest
import protobuf_mini

proc varint(v: uint64): string =
  var x = v
  while true:
    let b = uint8(x and 0x7F)
    x = x shr 7
    if x == 0:
      result.add char(b)
      return
    result.add char(b or 0x80)

proc campoTexto(n: int, s: string): string = varint(uint64(n shl 3 or 2)) & varint(uint64(s.len)) & s
proc campoNum(n: int, v: uint64): string = varint(uint64(n shl 3)) & varint(v)

suite "canais neonize":
  test "lista de canais: nome, descrição, seguidores, verificado, silenciado e papel":
    let jid = campoTexto(1, "120363") & campoTexto(5, "newsletter")
    let meta = campoTexto(2, "0029VaABC") & campoTexto(3, campoTexto(1, "Notícias")) &
               campoTexto(4, campoTexto(1, "Tudo do dia")) & campoNum(5, 12345) & campoNum(6, 1)
    let visao = campoNum(1, 1) & campoNum(2, 3)
    let canal = campoTexto(1, jid) & campoTexto(2, campoNum(1, 1)) & campoTexto(3, meta) & campoTexto(4, visao)
    let r = decodificarCanaisRet(campoTexto(1, canal))
    check r.erro == ""
    check r.canais.len == 1
    let c = r.canais[0]
    check c.id == "120363@newsletter"
    check c.nome == "Notícias"
    check c.descricao == "Tudo do dia"
    check c.convite == "0029VaABC"
    check c.seguidores == 12345
    check c.verificado
    check c.silenciado
    check c.papel == 3
    check not c.suspenso

  test "a deleted channel is not the same as a suspended one":
    proc withState(state: uint64): PbCanal =
      decodificarCanaisRet(campoTexto(1, campoTexto(2, campoNum(1, state)))).canais[0]
    check withState(0).removido and not withState(0).suspenso
    check not withState(1).removido and not withState(1).suspenso
    check withState(2).suspenso and withState(3).suspenso
    check not withState(2).removido and not withState(3).removido

  test "erro da lista":
    check decodificarCanaisRet(campoTexto(2, "not logged in")).erro == "not logged in"

  test "atualizações: id do servidor, visualizações, reações e texto":
    let msg = campoTexto(1, "Bom dia")           # Message.conversation
    let reacao = campoTexto(1, "👍") & campoNum(2, 30)
    let item = campoNum(1, 77) & campoNum(2, 1500) & campoTexto(3, reacao) & campoTexto(4, msg)
    let r = decodificarAtualizacoesCanalRet(campoTexto(1, item))
    check r.itens.len == 1
    let a = r.itens[0]
    check a.serverId == 77
    check a.visualizacoes == 1500
    check a.reacoes == @[(emoji: "👍", quantos: 30'i64)]
    check a.temMsg
    check a.msg.text == "Bom dia"
