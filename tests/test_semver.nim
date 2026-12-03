import std/unittest
import semver

suite "compararVersoes":
  test "maior por versão menor, não como texto":
    check compararVersoes("1.10.0", "1.9.3") == 1
    check compararVersoes("1.9.3", "1.10.0") == -1

  test "iguais":
    check compararVersoes("1.2.3", "1.2.3") == 0
    check compararVersoes("v1.2.3", "1.2.3") == 0

  test "pré-lançamento é menor que a versão final":
    check compararVersoes("1.2.0-beta.1", "1.2.0") == -1
    check compararVersoes("1.2.0", "1.2.0-beta.1") == 1

  test "componentes faltantes contam como zero":
    check compararVersoes("1.2", "1.2.0") == 0
    check compararVersoes("1.3", "1.2.9") == 1

  test "versão inválida é tratada como menor que qualquer válida":
    check compararVersoes("", "1.0.0") == -1
    check compararVersoes("abc", "1.0.0") == -1

  test "versaoMaisNova":
    check versaoMaisNova("0.1.0", "0.2.0")
    check not versaoMaisNova("0.2.0", "0.1.0")
    check not versaoMaisNova("0.2.0", "0.2.0")
