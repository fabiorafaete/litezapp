import std/unittest
import config

suite "velocidade dos áudios":
  test "V sobe um passo e para em 2x":
    check proximaVelocidade(1.0, 1) == 1.25
    check proximaVelocidade(1.75, 1) == 2.0
    check proximaVelocidade(2.0, 1) == 2.0

  test "Shift+V desce um passo e para em 1x":
    check proximaVelocidade(1.5, -1) == 1.25
    check proximaVelocidade(1.0, -1) == 1.0

  test "valor estranho no arquivo vira o passo mais perto":
    check indiceVelocidade(1.3) == 1
    check indiceVelocidade(9.0) == 4
    check indiceVelocidade(0.1) == 0

  test "texto falado usa vírgula decimal":
    check textoVelocidade(1.0) == "1x"
    check textoVelocidade(1.25) == "1,25x"
    check textoVelocidade(1.5) == "1,5x"
    check textoVelocidade(2.0) == "2x"
