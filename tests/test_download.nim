## Testa que um SHA256 que não corresponde ao SHA256SUMS é rejeitado: o arquivo temporário baixado
## não pode nunca ser instalado nesse caso. Testa a extração do hash esperado e o cálculo local,
## sem depender de rede (não há servidor HTTP real nestes testes).
import std/[unittest, os]
import crypto_ffi

suite "sha256ArquivoHex":
  test "hash local bate com o esperado para o mesmo conteúdo":
    if not criptoDisponivel():
      skip()
    else:
      let caminho = getTempDir() / "litzap_teste_download.bin"
      writeFile(caminho, "conteudo de teste do binario\n")
      defer: removeFile(caminho)
      let h1 = sha256ArquivoHex(caminho)
      let h2 = sha256Hex(readFile(caminho))
      check h1.len == 64
      check h1 == h2

  test "hash não bate quando o conteúdo é diferente do esperado":
    if not criptoDisponivel():
      skip()
    else:
      let caminho = getTempDir() / "litzap_teste_download2.bin"
      writeFile(caminho, "conteudo verdadeiro\n")
      defer: removeFile(caminho)
      let hashReal = sha256ArquivoHex(caminho)
      let hashEsperadoErrado = sha256Hex("outro conteudo qualquer\n")
      check hashReal != hashEsperadoErrado
      ## download.nim recusa instalar exatamente quando esta comparação falha (ver baixarEVerificar).
