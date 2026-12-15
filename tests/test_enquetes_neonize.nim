## Enquetes pelo Neonize: hash dos votos, leitura da enquete e do voto, e o MessageInfo para votar.
import std/[unittest, strutils]
import protobuf_mini, sha256_mini

proc varint(v: uint64): string =
  var x = v
  while true:
    let b = uint8(x and 0x7F)
    x = x shr 7
    if x == 0:
      result.add char(b)
      break
    result.add char(b or 0x80)

proc campoTexto(campo: int, s: string): string =
  varint(uint64(campo shl 3 or 2)) & varint(uint64(s.len)) & s

proc campoNum(campo: int, v: uint64): string =
  varint(uint64(campo shl 3)) & varint(v)

proc hex(s: string): string =
  for c in s: result.add toHex(ord(c), 2).toLowerAscii()

suite "enquetes neonize":
  test "SHA-256 bate com o valor de referência":
    check hex(sha256Bytes("abc")) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
    check hex(sha256Bytes("")) == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
    check sha256Bytes("Sábado").len == 32

  test "enquete recebida: pergunta, opções e uma resposta":
    let enquete = campoTexto(2, "Onde vamos?") & campoTexto(3, campoTexto(1, "Praia")) &
                  campoTexto(3, campoTexto(1, "Cinema")) & campoNum(4, 1)
    for campo in [49, 60, 64, 111, 119]:
      let m = decodificarE2EMessage(campoTexto(campo, enquete))
      check m.kind == "poll"
      check m.text == "Onde vamos?"
      check m.pollOpcoes == @["Praia", "Cinema"]
      check m.pollMax == 1

  test "voto recebido aponta a enquete":
    let chave = campoTexto(1, "123@g.us") & campoNum(2, 0) & campoTexto(3, "ENQ1")
    let m = decodificarE2EMessage(campoTexto(50, campoTexto(1, chave)))
    check m.kind == "poll_vote"
    check m.targetId == "ENQ1"
    check m.targetChat == "123@g.us"

  test "voto aberto: hash das opções escolhidas":
    let h = sha256Bytes("Praia")
    let r = decodificarVotoAbertoRet(campoTexto(3, campoTexto(1, h)))
    check r.erro == ""
    check r.opcoes == @[h]
    check decodificarVotoAbertoRet(campoTexto(1, "falhou")).erro == "falhou"

  test "MessageInfo mínimo tem chat, autor e id":
    let info = codificarMessageInfoMinima("123@g.us", "555@s.whatsapp.net", false, true, "ENQ1")
    let src = campoBytes(info, 1)
    check src.len > 0
    check campoBytes(info, 2) == "ENQ1"
    check "123" in campoBytes(src, 1)
    check "555" in campoBytes(src, 2)

  test "voto que vem no histórico: quem votou e as opções":
    let h = sha256Bytes("Cinema")
    let chave = campoTexto(1, "123@g.us") & campoNum(2, 0) & campoTexto(3, "VOTO1") & campoTexto(4, "555@s.whatsapp.net")
    let v = decodificarVotoHistorico(campoTexto(1, chave) & campoTexto(2, campoTexto(1, h)))
    check v.participant == "555@s.whatsapp.net"
    check not v.fromMe
    check v.opcoes == @[h]
