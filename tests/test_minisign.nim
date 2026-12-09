## Testa a verificação de assinatura minisign (src/updater/atualizadorapp/minisign.nim) usando um par Ed25519
## gerado na hora via criptoffi (não depende de ter o executável `minisign` instalado para testar).
import std/[unittest, base64]
import criptoffi
import minisign

proc montarChavePublicaB64(pub: string): string =
  ## 2 bytes "Ed" + 8 bytes key id (zerados, não importa pro teste) + 32 bytes chave pública.
  encode("Ed" & "\0\0\0\0\0\0\0\0" & pub)

proc montarAssinaturaB64(sig: string): string =
  ## 2 bytes "Ed" + 8 bytes key id + 64 bytes assinatura.
  "untrusted comment: teste\n" & encode("Ed" & "\0\0\0\0\0\0\0\0" & sig) & "\n"

suite "verificarAssinaturaMinisign":
  test "assinatura válida passa":
    if not criptoDisponivel():
      skip()
    else:
      let (priv, pub) = gerarParEd25519ParaTeste()
      require priv.len == 32
      let mensagem = "conteudo-de-teste-do-SHA256SUMS\n"
      let sig = assinarEd25519ParaTeste(priv, mensagem)
      require sig.len == 64
      let chavePubB64 = montarChavePublicaB64(pub)
      let assinaturaTxt = montarAssinaturaB64(sig)
      check verificarAssinaturaMinisign(mensagem, assinaturaTxt, chavePubB64)

  test "conteúdo alterado falha":
    if not criptoDisponivel():
      skip()
    else:
      let (priv, pub) = gerarParEd25519ParaTeste()
      let mensagem = "conteudo original\n"
      let sig = assinarEd25519ParaTeste(priv, mensagem)
      let chavePubB64 = montarChavePublicaB64(pub)
      let assinaturaTxt = montarAssinaturaB64(sig)
      check not verificarAssinaturaMinisign("conteudo ALTERADO\n", assinaturaTxt, chavePubB64)

  test "assinatura alterada falha":
    if not criptoDisponivel():
      skip()
    else:
      let (priv, pub) = gerarParEd25519ParaTeste()
      let mensagem = "conteudo\n"
      var sig = assinarEd25519ParaTeste(priv, mensagem)
      sig[0] = char(ord(sig[0]) xor 0xFF)
      let chavePubB64 = montarChavePublicaB64(pub)
      let assinaturaTxt = montarAssinaturaB64(sig)
      check not verificarAssinaturaMinisign(mensagem, assinaturaTxt, chavePubB64)

  test "assinatura de outra chave falha":
    if not criptoDisponivel():
      skip()
    else:
      let (priv1, _) = gerarParEd25519ParaTeste()
      let (_, pub2) = gerarParEd25519ParaTeste()
      let mensagem = "conteudo\n"
      let sig = assinarEd25519ParaTeste(priv1, mensagem)
      let chavePubB64 = montarChavePublicaB64(pub2)   # chave pública de OUTRO par
      let assinaturaTxt = montarAssinaturaB64(sig)
      check not verificarAssinaturaMinisign(mensagem, assinaturaTxt, chavePubB64)
